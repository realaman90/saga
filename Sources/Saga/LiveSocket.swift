import Foundation

// The first message configures the session. A single foreground voice
// session owns one socket, with no silent retries or transport switches.
struct LiveStream {
  enum State { case idle, connecting, ready, closing, closed }
  private(set) var state: State = .idle

  mutating func begin(client: Bool, silent: Bool = false, earlier: [[String: String]] = [])
    throws -> Payload
  {
    guard state == .idle else { throw Stop.changed }
    state = .connecting
    var session = LiveWire.openAISession(
      client: client, video: false, silent: silent, earlier: earlier)
    session["audio"] =
      [
        "format": ["type": "audio/pcm", "rate": LivePCM.rate] as Payload,
        "output": ["voice": "marin"],
      ] as Payload
    return ["type": "session.start", "event_id": UUID().uuidString, "session": session]
  }

  func input(_ pcm: Data) throws -> Payload {
    guard state == .ready, !pcm.isEmpty, pcm.count.isMultiple(of: 2), pcm.count <= LivePCM.rate * 2
    else { throw Stop.changed }
    return ["type": "session.input_audio.append", "audio": pcm.base64EncodedString()]
  }

  enum Incoming {
    case start(Payload)
    case event(Payload)
    case audio(Data)
    case end, ignore
  }

  mutating func receive(_ message: URLSessionWebSocketTask.Message) throws -> Incoming {
    let bytes: Data
    switch message {
    case .string(let value): bytes = Data(value.utf8)
    case .data(let data): bytes = data
    @unknown default: throw Stop.providerEnvelope
    }
    guard bytes.count <= 512_000,
      let value = try? JSONSerialization.jsonObject(with: bytes) as? Payload,
      let kind = value["type"] as? String
    else { throw Stop.providerEnvelope }
    if kind == "session.closed" {
      state = .closed
      return .end
    }
    guard state == .connecting || state == .ready else { return .ignore }
    guard kind != "error", kind != "session.error" else { throw Stop.providerRejected }
    if kind == "session.started" {
      guard state == .connecting else { throw Stop.changed }
      state = .ready
      return .start(value)
    }
    guard state == .ready else { return .ignore }
    if kind == "session.output_audio.delta" {
      guard let encoded = value["delta"] as? String, let data = Data(base64Encoded: encoded),
        !data.isEmpty, data.count.isMultiple(of: 2), data.count <= LivePCM.rate * 2 * 6
      else { throw Stop.providerEnvelope }
      return .audio(data)
    }
    return .event(value)
  }

  mutating func ended() { state = .closed }

  mutating func close() -> Payload? {
    guard state == .ready else {
      state = .closed
      return nil
    }
    state = .closing
    return ["type": "session.close"]
  }
}

@MainActor final class LiveSocket {
  let meter = LevelMeter()
  var speaking: Bool { !silent && device.speaking }
  private var silent = false
  private let connection: URLSession
  private let socket: URLSessionWebSocketTask
  private let device = LiveAudio()
  private var stream = LiveStream()
  private var read: Task<Void, Never>?
  private var write: Task<Void, Never>?
  private var deadline: Task<Void, Never>?
  private var queue = [String]()
  private let active: () -> Bool
  private let deliver: (Payload) -> Void
  private let failure: (Stop) -> Void

  init(
    request: URLRequest, active: @escaping () -> Bool, deliver: @escaping (Payload) -> Void,
    failure: @escaping (Stop) -> Void
  ) {
    self.active = active
    self.deliver = deliver
    self.failure = failure
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.urlCache = nil
    config.urlCredentialStorage = nil
    config.httpCookieStorage = nil
    config.waitsForConnectivity = false
    // Longer than Saga ever listens in one go, with room for a task at the end.
    config.timeoutIntervalForResource = Writer.longestVoice + 600
    connection = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    socket = connection.webSocketTask(with: request)
    socket.maximumMessageSize = 512_000
  }

  func start(client: Bool, silent: Bool = false, earlier: [[String: String]] = []) throws {
    guard active() else { throw Stop.cancelled }
    self.silent = silent
    let handshake = try stream.begin(client: client, silent: silent, earlier: earlier)
    socket.resume()
    try enqueue(handshake)
    read = Task { [weak self, socket] in
      while !Task.isCancelled {
        do {
          let message = try await socket.receive()
          guard let self else { return }
          try receive(message)
        } catch {
          self?.fail(error)
          return
        }
      }
    }
  }

  private func receive(_ message: URLSessionWebSocketTask.Message) throws {
    if stream.state != .closing && !active() { throw Stop.cancelled }
    switch try stream.receive(message) {
    case .start(let value):
      do {
        try device.start(
          send: { [weak self] data in self?.audio(data) },
          failure: { [weak self] in self?.fail(Stop.unreadable) })
      } catch { throw Stop.unreadable }
      deliver(value)
    case .audio(let data):
      if !silent { try device.play(data) }
    case .event(let value):
      if value["type"] as? String == "session.input_transcript.delta" { device.interrupt() }
      deliver(value)
    case .end:
      if active() { deliver(["type": "session.closed"]) }
      finish()
    case .ignore: break
    }
  }

  private func audio(_ data: Data) {
    guard stream.state == .ready else { return }
    guard active() else {
      close()
      return
    }
    do {
      try enqueue(stream.input(data))
      data.withUnsafeBytes { raw in
        meter.push(raw.bindMemory(to: Int16.self))
      }
    } catch { fail(error) }
  }

  func send(_ events: [Payload]) throws {
    guard stream.state == .ready, active() else { throw Stop.cancelled }
    for event in events { try enqueue(event) }
  }

  private func enqueue(_ value: Payload) throws {
    guard queue.count < 48 else { throw Stop.timeout }
    let bytes = try JSONSerialization.data(withJSONObject: value)
    guard bytes.count <= 512_000 else { throw Stop.providerEnvelope }
    queue.append(String(decoding: bytes, as: UTF8.self))
    guard write == nil else { return }
    write = Task { [weak self] in
      guard let self else { return }
      defer { self.write = nil }
      while !Task.isCancelled, !queue.isEmpty {
        do {
          if stream.state != .closing && !active() { throw Stop.cancelled }
          let next = queue.removeFirst()
          try await socket.send(.string(next))
        } catch {
          fail(error)
          return
        }
      }
    }
  }

  private func fail(_ error: Error) {
    let notify = stream.state != .closing && stream.state != .closed
    let code = (socket.response as? HTTPURLResponse)?.statusCode
    finish()
    guard notify else { return }
    if let code, code >= 400 {
      do { try Network.check(status: code, hasImage: false) } catch let stop as Stop {
        failure(stop)
        return
      } catch {}
    }
    failure(error as? Stop ?? .network)
  }

  func close() {
    guard stream.state != .closing else { return }
    device.stop()
    queue.removeAll()
    guard let last = stream.close() else {
      finish()
      return
    }
    do { try enqueue(last) } catch {
      finish()
      return
    }
    // Allow only the final acknowledgment after the mic and player stop.
    deadline = Task { [self] in
      do { try await Task.sleep(for: .seconds(2)) } catch { return }
      finish()
    }
  }

  private func finish() {
    stream.ended()
    device.stop()
    queue.removeAll()
    deadline?.cancel()
    deadline = nil
    write?.cancel()
    read?.cancel()
    socket.cancel(with: .normalClosure, reason: nil)
    connection.invalidateAndCancel()
  }
}

import Foundation

// Only finalized, non-translated tokens from the chosen stream can become a
// command. Never use a partial hypothesis if the connection ends abruptly.
struct SonioxResult {
  private var transcript = ""
  private var finished = false
  mutating func receive(_ data: Data) throws -> String? {
    guard !finished, data.count <= 131_072,
      let object = (try? JSONSerialization.jsonObject(with: data)) as? Payload
    else { throw Stop.model }
    if let status = object["error_code"] as? Int {
      try Network.check(status: status, hasImage: false)
      throw Stop.model
    }
    guard object.absentOrNull("error_code"), object.absentOrNull("error_message"),
      object.providerSucceeded, object["tokens"] == nil || object["tokens"] is [Payload]
    else { throw Stop.model }
    for token in object["tokens"] as? [Payload] ?? [] {
      guard let final = token["is_final"] as? Bool, let text = token["text"] as? String else {
        throw Stop.model
      }
      guard final, token["translation_status"] as? String != "translation", text != "<end>",
        text != "<fin>"
      else { continue }
      guard transcript.utf8.count + text.utf8.count <= 6000 else { throw Stop.model }
      transcript += text
    }
    finished = object["finished"] as? Bool == true
    return finished ? transcript : nil
  }
}

struct SonioxStream {
  let request: URLRequest
  let config: String
  init(_ selection: SpeechSelection, credential: Credential, conversation: Bool = false) throws {
    guard selection.provider == .soniox, !selection.model.contains(credential.key),
      let url = URL(string: "wss://stt-rt.soniox.com/transcribe-websocket")
    else { throw Stop.invalidModel }
    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    req.setValue("Bearer " + credential.key, forHTTPHeaderField: "Authorization")
    req.httpShouldHandleCookies = false
    request = req
    // WAV supplies the audio format, sample rate and channels. Authentication
    // belongs in the WebSocket handshake, outside all config and audio frames.
    // Let the recognizer distinguish short computer commands from names or
    // conversation. No app inventory, personal context or expected answers.
    let context =
      conversation
      ? [
        ["key": "setting", "value": "A call or a video playing on a computer"],
        ["key": "topic", "value": "Natural conversation between people, in any language."],
      ]
      : [
        ["key": "setting", "value": "A voice assistant on a Mac computer"],
        ["key": "topic", "value": "Short spoken instructions and questions about using software, editing documents and controlling windows."],
      ]
    let json = try JSONSerialization.data(withJSONObject: [
      "model": selection.model, "audio_format": "auto",
      "context": ["general": context],
    ])
    config = String(decoding: json, as: UTF8.self)
  }

  func recognize(_ audio: SpeechAudio) async throws -> String {
    try Task.checkCancellation()
    let configSession = URLSessionConfiguration.ephemeral
    configSession.httpShouldSetCookies = false
    configSession.urlCache = nil
    configSession.urlCredentialStorage = nil
    configSession.httpCookieStorage = nil
    configSession.waitsForConnectivity = false
    let session = URLSession(
      configuration: configSession, delegate: NoRedirect(), delegateQueue: nil)
    let socket = session.webSocketTask(with: request)
    socket.maximumMessageSize = 131_072
    let deadline = Task {
      do { try await Task.sleep(nanoseconds: 25_000_000_000) } catch { return }
      socket.cancel(with: .goingAway, reason: nil)
    }
    defer {
      deadline.cancel()
      socket.cancel(with: .goingAway, reason: nil)
      session.invalidateAndCancel()
    }
    do {
      return try await withTaskCancellationHandler(
        operation: {
          try Task.checkCancellation()
          socket.resume()
          try await socket.send(.string(config))
          let wave = audio.wav
          for start in stride(from: 0, to: wave.count, by: 9600) {
            try Task.checkCancellation()
            try await socket.send(.data(wave.subdata(in: start..<min(wave.count, start + 9600))))
          }
          // Soniox requires an empty *text* frame to finalize the recording.
          try await socket.send(.string(""))
          var result = SonioxResult()
          for _ in 0..<1024 {
            try Task.checkCancellation()
            let data: Data
            switch try await socket.receive() {
            case .string(let value): data = Data(value.utf8)
            case .data(let value): data = value
            @unknown default: throw Stop.model
            }
            if let text = try result.receive(data) { return text }
          }
          throw Stop.model
        }, onCancel: { socket.cancel(with: .goingAway, reason: nil) })
    } catch let reason as Stop { throw reason } catch {
      if Task.isCancelled { throw Stop.cancelled }
      if let status = (socket.response as? HTTPURLResponse)?.statusCode, status >= 400 {
        try Network.check(status: status, hasImage: false)
      }
      throw Stop.network
    }
  }
}

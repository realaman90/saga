import Darwin
import Foundation

// The page the browser comes back to after somebody signed in, with ChatGPT or with a Saga account.

/// Listens on this Mac only, on any free port, until the browser brings the answer to this one try.
/// Anything else that knocks gets a short no, and the wait goes on.
final class BrowserReturn: @unchecked Sendable {
  struct Answer: Equatable {
    var code: String?
    /// Only from OpenAI: the client ID it made for this Mac. It can be missing when it already has one.
    var client: String?
    var error: String?
  }

  let port: UInt16
  var address: String { "http://127.0.0.1:\(port)" + path }
  private let state: String
  private let path: String
  /// The sign-in has a last page of its own. The browser waits here until `goOn` names it.
  private let goesOn: Bool
  private let bell = NSCondition()
  private var onward: URL?
  private let came = Once<Answer>()
  private let door: DispatchSourceRead
  private let rooms = DispatchQueue(label: "com.realaman90.saga.browser.return", attributes: .concurrent)
  private let lock = NSLock()
  private var guests = 0
  private var shut = false

  init(state: String, path: String, goesOn: Bool = false) throws {
    self.state = state
    self.path = path
    self.goesOn = goesOn
    let listener = socket(AF_INET, SOCK_STREAM, 0)
    guard listener >= 0 else { throw ChatGPTFailure.ended }
    var place = sockaddr_in()
    place.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    place.sin_family = sa_family_t(AF_INET)
    // This Mac only. Port 0 lets the system pick a free one.
    place.sin_addr.s_addr = inet_addr("127.0.0.1")
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    let ready = withUnsafeMutablePointer(to: &place) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(listener, $0, size) == 0 && listen(listener, 8) == 0
          && getsockname(listener, $0, &size) == 0
      }
    }
    guard ready, fcntl(listener, F_SETFL, O_NONBLOCK) == 0, fcntl(listener, F_SETFD, FD_CLOEXEC) == 0
    else {
      Darwin.close(listener)
      throw ChatGPTFailure.ended
    }
    port = UInt16(bigEndian: place.sin_port)
    door = DispatchSource.makeReadSource(
      fileDescriptor: listener, queue: DispatchQueue(label: "com.realaman90.saga.browser.door"))
    door.setCancelHandler { Darwin.close(listener) }
    door.setEventHandler { [weak self] in
      while true {
        let guest = accept(listener, nil, nil)
        guard guest >= 0 else { return }
        guard let self, self.enter() else {
          Darwin.close(guest)
          continue
        }
        self.rooms.async {
          self.serve(guest)
          self.lock.withLock { self.guests -= 1 }
        }
      }
    }
    door.resume()
  }
  deinit { close() }

  private func enter() -> Bool {
    lock.withLock {
      guard !shut, guests < 16 else { return false }
      guests += 1
      return true
    }
  }

  func close() {
    let first = lock.withLock {
      defer { shut = true }
      return !shut
    }
    guard first else { return }
    door.cancel()
    came.finish(.failure(ChatGPTFailure.cancelled))
  }

  func wait(_ limit: Duration) async throws -> Answer {
    let timer = DispatchWorkItem { [weak came] in came?.finish(.failure(ChatGPTFailure.slow)) }
    DispatchQueue.global().asyncAfter(deadline: .now() + limit.seconds, execute: timer)
    defer {
      timer.cancel()
      close()
    }
    return try await withTaskCancellationHandler {
      try await came.value()
    } onCancel: {
      came.finish(.failure(ChatGPTFailure.cancelled))
    }
  }

  /// Sends the waiting browser to the last page, once Saga knows how the sign-in went.
  func goOn(to page: URL) {
    bell.lock()
    defer { bell.unlock() }
    onward = page
    bell.broadcast()
  }
  private func lastPage() -> URL? {
    bell.lock()
    defer { bell.unlock() }
    let end = Date().addingTimeInterval(45)
    while onward == nil, bell.wait(until: end) {}
    return onward
  }

  private func serve(_ guest: Int32) {
    defer { Darwin.close(guest) }
    _ = fcntl(guest, F_SETFL, 0)
    _ = fcntl(guest, F_SETFD, FD_CLOEXEC)
    var on: Int32 = 1
    setsockopt(guest, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    var pause = timeval(tv_sec: 3, tv_usec: 0)
    for side in [SO_RCVTIMEO, SO_SNDTIMEO] {
      setsockopt(guest, SOL_SOCKET, side, &pause, socklen_t(MemoryLayout<timeval>.size))
    }
    var heard = Data()
    var bytes = [UInt8](repeating: 0, count: 4096)
    let end = Date().addingTimeInterval(8)
    let blank = Data("\r\n\r\n".utf8)
    while heard.range(of: blank) == nil {
      guard heard.count < 32768, Date() < end else { return }
      let count = recv(guest, &bytes, bytes.count, 0)
      guard count > 0 else { return }
      heard.append(contentsOf: bytes[0..<count])
    }
    let (status, page, answer) = read(String(decoding: heard, as: UTF8.self))
    var reply = Data(Self.page(status, page).utf8)
    if goesOn, let answer {
      came.finish(.success(answer))
      if let next = lastPage() { reply = Data(Self.move(to: next).utf8) }
    }
    while !reply.isEmpty {
      let sent = reply.withUnsafeBytes { send(guest, $0.baseAddress, $0.count, 0) }
      guard sent > 0 else { break }
      reply.removeFirst(sent)
    }
    // The person sees the page first. Then Saga stops listening.
    if let answer { came.finish(.success(answer)) }
  }

  private enum Page { case done, declined, none }

  private func read(_ request: String) -> (Int, Page, Answer?) {
    let lines = request.components(separatedBy: "\r\n")
    let first = lines[0].split(separator: " ", omittingEmptySubsequences: false)
    let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
      .map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }
    guard first.count == 3, first[0] == "GET", hosts == ["127.0.0.1:\(port)"],
      let parts = URLComponents(string: "http://127.0.0.1" + first[1]), parts.path == path
    else { return (404, .none, nil) }
    var fields = [String: String]()
    for item in parts.queryItems ?? [] {
      // Said twice, it could mean two things.
      guard fields.updateValue(item.value ?? "", forKey: item.name) == nil else { return (400, .none, nil) }
    }
    guard fields["state"] == state else { return (400, .none, nil) }
    let answer = Answer(code: fields["code"], client: fields["client_id"], error: fields["error"])
    return (200, answer.error == nil ? .done : .declined, answer)
  }

  private static func move(to page: URL) -> String {
    """
    HTTP/1.1 302 Found\r\nLocation: \(page.absoluteString)\r\nContent-Length: 0\r\n\
    Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n
    """
  }

  private static func page(_ status: Int, _ page: Page) -> String {
    let words =
      switch page {
      case .done: (translated("Back to Saga"), translated("You can close this page."))
      case .declined: (translated("Nothing changed"), translated("You can close this page."))
      case .none: (translated("Nothing here"), "")
      }
    let body = """
      <!doctype html><html lang="\(SagaLanguage.code)"><meta charset="utf-8"><title>Saga</title>
      <meta name="viewport" content="width=device-width"><style>
      :root{color-scheme:light dark}body{margin:0;min-height:100vh;display:grid;place-content:center;\
      text-align:center;font:500 17px -apple-system,sans-serif;background:light-dark(#fff,#0b1020);\
      color:light-dark(#0b1a3b,#fff)}h1{font-size:34px;font-weight:900;margin:0 0 8px}p{margin:0}
      </style><h1>\(words.0)</h1><p>\(words.1)</p></html>
      """
    let reason = [200: "OK", 400: "Bad Request"][status] ?? "Not Found"
    return """
      HTTP/1.1 \(status) \(reason)\r\nContent-Type: text/html; charset=utf-8\r\n\
      Content-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n\
      Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'\r\n\
      X-Content-Type-Options: nosniff\r\nConnection: close\r\n\r\n\(body)
      """
  }
}

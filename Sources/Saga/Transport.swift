import Foundation

// Every task has an ephemeral session, no cookies, no credentials shared
// with other apps, no HTTP cache and no cross-host or same-host redirects.
final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

// A nullable field is represented by NSNull in Foundation. A missing key
// and an explicit JSON null both mean that the provider reported no error.
extension Dictionary where Key == String, Value == Any {
  func absentOrNull(_ key: String) -> Bool { self[key] == nil || self[key] is NSNull }

  var providerSucceeded: Bool {
    guard absentOrNull("error") else { return false }
    guard let success = self["success"] else { return true }
    guard let flag = success as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else {
      return false
    }
    return flag.boolValue
  }
}

protocol Transport {
  func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload
  func cancel()
  /// Somebody at the other end answered, also when the answer was no.
  var answered: Bool { get }
}
extension Transport { var answered: Bool { false } }

final class Network: Transport {
  private let session: URLSession
  private(set) var answered = false
  init() {
    let conf = URLSessionConfiguration.ephemeral
    conf.httpShouldSetCookies = false
    conf.urlCache = nil
    conf.urlCredentialStorage = nil
    conf.httpCookieStorage = nil
    conf.timeoutIntervalForResource = 35
    conf.waitsForConnectivity = false
    session = URLSession(configuration: conf, delegate: NoRedirect(), delegateQueue: nil)
  }
  deinit { cancel() }
  func cancel() { session.invalidateAndCancel() }
  static func check(status: Int, hasImage: Bool) throws {
    switch status {
    case 200...299: break
    case 401, 403: throw Stop.keyUnavailable
    case 402: throw Stop.paymentRequired
    case 429: throw Stop.rateLimit
    case 400, 413, 415, 422: throw hasImage ? Stop.incompatible : Stop.providerRejected
    case 404: throw Stop.invalidModel
    case 408, 504: throw Stop.timeout
    default: throw Stop.network
    }
  }

  static func decode(_ data: Data) throws -> Payload {
    guard let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    else { throw Stop.providerJSON }
    guard let object = json as? Payload else { throw Stop.providerEnvelope }
    guard object.providerSucceeded else { throw Stop.providerRejected }
    return object
  }

  func send(_ request: URLRequest, hasImage: Bool = false) async throws -> Payload {
    try Task.checkCancellation()
    do {
      let (bytes, result) = try await session.bytes(for: request)
      guard let response = result as? HTTPURLResponse, response.url == request.url else {
        throw Stop.network
      }
      answered = true
      try Self.check(status: response.statusCode, hasImage: hasImage)
      let limit = request.httpMethod == "GET" ? 6_000_000 : 1_000_000
      guard response.expectedContentLength <= limit else { throw Stop.providerEnvelope }
      var data = Data()
      for try await byte in bytes {
        guard data.count < limit else { throw Stop.providerEnvelope }
        data.append(byte)
      }
      try Task.checkCancellation()
      return try Self.decode(data)
    } catch let reason as Stop { throw reason } catch is CancellationError {
      throw Stop.cancelled
    } catch let error as URLError where error.code == .timedOut { throw Stop.timeout } catch {
      if Task.isCancelled { throw Stop.cancelled }
      throw Stop.network
    }
  }
}

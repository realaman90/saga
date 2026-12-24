import Foundation
import Security
import CryptoKit

// The parts of "Continue with ChatGPT" that decide nothing: the addresses, the page the browser
// comes back to, and the check of who signed in. What Saga does with them is in ChatGPTPlan.swift.
//
// OpenAI's sign-in for apps that run on the person's own computer, checked 2026-12-22:
// https://developers.openai.com/siwc/token-sharing-open-source
// Saga signs in by itself. It never reads the login of the ChatGPT app or of Codex.

/// Every address is written down here. Nothing that comes back can choose another one.
enum ChatGPTAddress {
  static let issuer = "https://auth.openai.com"
  static let authorize = URL(string: "https://auth.openai.com/api/accounts/authorize")!
  static let token = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
  static let revoke = URL(string: "https://auth.openai.com/api/accounts/oauth/revoke")!
  static let keys = URL(string: "https://auth.openai.com/.well-known/jwks.json")!
  static let models = URL(string: "https://api.openai.com/v1/models")!
  static let responses = URL(string: "https://api.openai.com/v1/responses")!
  static let usage = URL(string: "https://chatgpt.com/settings/usage")!
  static let resource = "https://api.openai.com/v1"
  static let back = "/auth/callback"

  /// Only for the very first time. OpenAI then gives this Mac a client ID of its own.
  static let newcomer = "dynamic_agent_client"
  static let planUse = "chatgpt.tokens.use.direct"
  static let scopes = "openid profile email offline_access resource.invoke " + planUse

  /// Everything outside this set is escaped, also what a URL would let through.
  private static let plain = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
  static func form(_ fields: [(String, String)]) -> String {
    fields.map { name, value in
      name + "=" + (value.addingPercentEncoding(withAllowedCharacters: plain) ?? "")
    }.joined(separator: "&")
  }

  static func isClient(_ id: String) -> Bool {
    id != newcomer && id.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_.-]{3,199}/) != nil
  }
}

/// What belongs to one try to sign in, and to no other.
struct ChatGPTAttempt {
  let state = Self.secret()
  let nonce = Self.secret()
  let verifier = Self.secret()

  static func secret() -> String {
    var bytes = [UInt8](repeating: 0, count: 32)
    precondition(SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess)
    return Data(bytes).base64URL
  }

  /// The page to open in the browser. `client` is nil the first time.
  /// `asking` shows OpenAI's question about the plan once more, for somebody who said no before.
  func page(back: String, host: String, client: String?, hint: String?, asking: Bool = false) -> URL {
    var fields = [("client_id", client ?? ChatGPTAddress.newcomer)]
    if client == nil { fields.append(("agent_name_hint", "Saga")) }
    fields += [
      ("ext_agent_host_id", host), ("response_type", "code"), ("redirect_uri", back),
      ("scope", ChatGPTAddress.scopes), ("resource", ChatGPTAddress.resource), ("state", state),
      ("nonce", nonce), ("code_challenge_method", "S256"),
      ("code_challenge", Data(SHA256.hash(data: Data(verifier.utf8))).base64URL),
    ]
    if client != nil, let hint { fields.append(("id_token_hint", hint)) }
    if client != nil, asking { fields.append(("prompt", "consent")) }
    var page = URLComponents(url: ChatGPTAddress.authorize, resolvingAgainstBaseURL: false)!
    page.percentEncodedQuery = ChatGPTAddress.form(fields)
    return page.url!
  }
}

extension Data {
  var base64URL: String {
    base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
  }
  init?(base64URL text: String) {
    guard text.wholeMatch(of: /[A-Za-z0-9_-]*/) != nil else { return nil }
    let plain = text.replacing("-", with: "+").replacing("_", with: "/")
    self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
  }
}

// MARK: - Who signed in

/// The signed note that says who somebody is. It is believed only when OpenAI signed it, for this
/// Mac's own client and for this one try.
enum ChatGPTIdentity {
  struct Person: Equatable {
    let subject: String
    let email: String?
  }

  static func check(
    _ token: String, keys: Data, client: String, nonce: String, now: Date
  ) throws -> Person {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 3, let head = object(parts[0]), head["alg"] as? String == "RS256",
      head["crit"] == nil, let name = head["kid"] as? String,
      let signature = Data(base64URL: parts[2]),
      let key = key(name, in: keys),
      SecKeyVerifySignature(
        key, .rsaSignatureMessagePKCS1v15SHA256, Data((parts[0] + "." + parts[1]).utf8) as CFData,
        signature as CFData, nil),
      let claims = object(parts[1]), claims["nonce"] as? String == nonce,
      let person = person(claims, client: client),
      let ends = seconds(claims["exp"]), let began = seconds(claims["iat"]),
      // Two clocks are never quite the same.
      ends > now.timeIntervalSince1970 - 60, began < now.timeIntervalSince1970 + 300
    else { throw ChatGPTFailure.unsafe }
    return person
  }

  /// For a note that came with a renewed login, straight from OpenAI. It must be about the same one.
  static func glance(_ token: String, client: String, now: Date) -> (who: Person, current: Bool)? {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 3, let claims = object(parts[1]), let who = person(claims, client: client)
    else { return nil }
    return (who, (seconds(claims["exp"]) ?? 0) > now.timeIntervalSince1970 - 60)
  }

  private static func person(_ claims: Payload, client: String) -> Person? {
    let listed = claims["aud"] as? [String] ?? (claims["aud"] as? String).map { [$0] } ?? []
    guard claims["iss"] as? String == ChatGPTAddress.issuer, listed.contains(client),
      listed.count == 1 || claims["azp"] as? String == client,
      let subject = claims["sub"] as? String, (1...256).contains(subject.utf8.count)
    else { return nil }
    return Person(subject: subject, email: Catalog.shown(claims["email"]))
  }

  private static func object(_ part: String) -> Payload? {
    guard part.utf8.count <= 32768, let data = Data(base64URL: part) else { return nil }
    return (try? JSONSerialization.jsonObject(with: data)) as? Payload
  }
  private static func seconds(_ value: Any?) -> TimeInterval? {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
    return number.doubleValue
  }

  private static func key(_ name: String, in list: Data) -> SecKey? {
    let rows = ((try? JSONSerialization.jsonObject(with: list)) as? Payload)?["keys"] as? [Payload] ?? []
    let found = rows.filter {
      $0["kid"] as? String == name && $0["kty"] as? String == "RSA"
        && $0["use"] as? String ?? "sig" == "sig" && $0["alg"] as? String ?? "RS256" == "RS256"
    }
    guard found.count == 1, let n = (found[0]["n"] as? String).flatMap(Data.init(base64URL:)),
      let e = (found[0]["e"] as? String).flatMap(Data.init(base64URL:)),
      (256...1024).contains(n.drop { $0 == 0 }.count), (1...8).contains(e.count)
    else { return nil }
    let options: [CFString: Any] = [
      kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic,
    ]
    return SecKeyCreateWithData(der(0x30, whole(n) + whole(e)) as CFData, options as CFDictionary, nil)
  }
  // The shape Security wants an RSA key in: two whole numbers in a row (PKCS #1).
  private static func whole(_ number: Data) -> Data {
    let digits = Data(number.drop { $0 == 0 })
    return der(0x02, (digits.first ?? 0) > 127 ? Data([0]) + digits : digits)
  }
  private static func der(_ tag: UInt8, _ content: Data) -> Data {
    var size = Data()
    var count = content.count
    if count < 128 { return Data([tag, UInt8(count)]) + content }
    while count > 0 {
      size.insert(UInt8(count & 255), at: 0)
      count >>= 8
    }
    return Data([tag, 128 | UInt8(size.count)]) + size + content
  }
}

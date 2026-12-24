import AppKit
import CryptoKit
import SwiftUI

// A made-up OpenAI, keychain and browser. None of these checks reaches the internet, a real sign-in
// or anything this Mac keeps.

/// Answers like OpenAI's sign-in and API do, and writes down everything it was asked.
final class FakeOpenAI: ChatGPTWire, @unchecked Sendable {
  struct Call {
    let address: String
    let form: [String: String]
    let body: Payload
    let bearer: String?
  }
  private let lock = NSLock()
  private var all = [Call]()
  private var made = 0
  var calls: [Call] { lock.withLock { all } }
  func calls(_ end: String) -> [Call] { calls.filter { $0.address.hasSuffix(end) } }

  var subject = "user-ada"
  var nonce = ""
  var scopes: String? = ChatGPTAddress.scopes
  var lasts = 3600
  /// What the signed note says, changed for one check.
  var claims: (inout Payload) -> Void = { _ in }
  var head: Payload = ["alg": "RS256", "typ": "JWT", "kid": "one"]
  var signer = FakeOpenAI.key
  /// Something other than the usual answer.
  var instead: (Call) throws -> (Int, Data)? = { _ in nil }
  var delay = Duration.zero
  var lines: (Call) -> String = { _ in FakeOpenAI.said("{}") }

  static func newKey() -> SecKey {
    // Only in memory. Nothing is added to a keychain.
    SecKeyCreateRandomKey(
      [
        kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048,
        kSecPrivateKeyAttrs: [kSecAttrIsPermanent: false],
      ] as [CFString: Any] as CFDictionary, nil)!
  }
  static let key = newKey()
  /// The two numbers of the public half: 30 len 02 len n 02 len e.
  static let numbers: (n: Data, e: Data) = {
    let data = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data
    let bytes = [UInt8](data)
    var at = 0
    func size() -> Int {
      at += 1
      let first = Int(bytes[at])
      at += 1
      guard first > 127 else { return first }
      var total = 0
      for _ in 0..<(first & 127) {
        total = total << 8 | Int(bytes[at])
        at += 1
      }
      return total
    }
    _ = size()
    let n = size()
    let first = Data(bytes[at..<at + n])
    at += n
    let e = size()
    return (Data(first.drop { $0 == 0 }), Data(bytes[at..<at + e]))
  }()
  static var keys: Data {
    json([
      "keys": [
        [
          "kid": "one", "kty": "RSA", "use": "sig", "alg": "RS256", "n": numbers.n.base64URL,
          "e": numbers.e.base64URL,
        ]
      ]
    ])
  }
  static func json(_ fields: Payload) -> Data { try! JSONSerialization.data(withJSONObject: fields) }

  func note(client: String, now: Date = Date()) -> String {
    var body: Payload = [
      "iss": ChatGPTAddress.issuer, "aud": client, "sub": subject, "email": "ada@example.invalid",
      "nonce": nonce, "iat": Int(now.timeIntervalSince1970),
      "exp": Int(now.timeIntervalSince1970) + 3600,
    ]
    claims(&body)
    let text = Self.json(head).base64URL + "." + Self.json(body).base64URL
    let mark = SecKeyCreateSignature(
      signer, .rsaSignatureMessagePKCS1v15SHA256, Data(text.utf8) as CFData, nil)! as Data
    return text + "." + mark.base64URL
  }

  static let list = json([
    "models": [
      [
        "slug": "gpt-6.3-astra", "display_name": "GPT-6.3 Astra", "visibility": "list",
        "input_modalities": ["text", "image"],
        "supported_reasoning_levels": [["effort": "low"], ["effort": "high"], ["effort": "ultra"]],
      ],
      ["slug": "gpt-hidden", "display_name": "Hidden", "visibility": "hide"],
      [
        "slug": "gpt-6.1-terra", "display_name": "GPT-6.1 Terra", "visibility": "list",
        "input_modalities": ["text", "image"],
        "supported_reasoning_levels": [["effort": "low"], ["effort": "medium"], ["effort": "high"]],
      ],
      [
        "slug": "gpt-6-luna", "display_name": "GPT-6 Luna", "visibility": "list",
        "input_modalities": ["text"],
      ],
      ["slug": "https://evil.example/x", "display_name": "No", "visibility": "list"],
    ]
  ])

  private func note(_ request: URLRequest) -> Call {
    let raw = request.httpBody ?? Data()
    let isForm = request.value(forHTTPHeaderField: "Content-Type")?.hasSuffix("form-urlencoded") == true
    var form = [String: String]()
    if isForm {
      var parts = URLComponents()
      parts.percentEncodedQuery = String(decoding: raw, as: UTF8.self)
      for item in parts.queryItems ?? [] { form[item.name] = item.value }
    }
    let call = Call(
      address: request.url!.absoluteString, form: form,
      body: (try? JSONSerialization.jsonObject(with: raw)) as? Payload ?? [:],
      bearer: request.value(forHTTPHeaderField: "Authorization").map { String($0.dropFirst(7)) })
    precondition(["auth.openai.com", "api.openai.com"].contains(request.url!.host()))
    precondition(!request.httpShouldHandleCookies)
    lock.withLock { all.append(call) }
    return call
  }

  func send(_ request: URLRequest) async throws -> (status: Int, body: Data) {
    let call = note(request)
    if delay > .zero { try await Task.sleep(for: delay) }
    if let other = try instead(call) { return other }
    switch call.address {
    case ChatGPTAddress.keys.absoluteString: return (200, Self.keys)
    case ChatGPTAddress.models.absoluteString: return (200, Self.list)
    case ChatGPTAddress.revoke.absoluteString: return (200, Data())
    case ChatGPTAddress.token.absoluteString:
      let count = lock.withLock {
        made += 1
        return made
      }
      var fields: Payload = [
        "access_token": "access-made-\(count)", "refresh_token": "refresh-made-\(count)",
        "id_token": note(client: call.form["client_id"] ?? ""), "token_type": "Bearer",
        "expires_in": lasts,
      ]
      if let scopes { fields["scope"] = scopes }
      return (200, Self.json(fields))
    default: preconditionFailure("Asked for \(call.address)")
    }
  }

  func stream(_ request: URLRequest, line: (Data) throws -> Bool) async throws
    -> (status: Int, body: Data)
  {
    let call = note(request)
    precondition(call.address == ChatGPTAddress.responses.absoluteString)
    if delay > .zero { try await Task.sleep(for: delay) }
    if let other = try instead(call) { return other }
    for text in lines(call).split(separator: "\n", omittingEmptySubsequences: false) {
      guard try line(Data((text + "\n").utf8)) else { break }
    }
    return (200, Data())
  }

  static func event(_ fields: Payload) -> String {
    "event: \(fields["type"] ?? "")\ndata: " + String(decoding: json(fields), as: UTF8.self) + "\n\n"
  }
  /// One whole answer, as it is streamed.
  static func said(_ text: String) -> String {
    event(["type": "response.created", "response": ["status": "in_progress"] as Payload])
      + event(["type": "response.output_text.delta", "delta": text])
      + event(["type": "response.completed", "response": NativeChecks.message(text)])
  }
  static func failed(_ code: String) -> String {
    event([
      "type": "response.failed",
      "response": ["status": "failed", "error": ["code": code, "message": "words"]] as Payload,
    ])
  }
  static func refusal(_ code: String, param: String? = nil) -> Data {
    json(["error": ["code": code, "param": param as Any? ?? NSNull(), "message": "words"]])
  }
}

final class FakeChatGPTVault: ChatGPTVault, @unchecked Sendable {
  private let lock = NSLock()
  private var kept: ChatGPTRecord?
  var deny = false
  var record: ChatGPTRecord? {
    get { lock.withLock { kept } }
    set { lock.withLock { kept = newValue } }
  }
  func read() throws -> ChatGPTRecord? { record }
  func write(_ record: ChatGPTRecord) throws {
    guard !deny else { throw Stop.keyUnavailable }
    self.record = record
  }
}

/// A ChatGPT plan with everything around it made up.
@MainActor final class ChatGPTStand {
  let openAI = FakeOpenAI()
  let vault = FakeChatGPTVault()
  var pages = [[String: String]]()
  var found = true
  var now = Date()
  var patience = Duration.seconds(20)
  var signedOut = 0
  var accounts = [String]()
  /// The login that could be used at the moment Settings heard about somebody new.
  var usable = [String?]()
  var brought = 0
  /// What the browser brings back. Nil never comes back.
  var comes: ([String: String]) -> [String: String]? = { page in
    ["code": "code-one", "client_id": page["client_id"] == ChatGPTAddress.newcomer ? "oaiapp_one" : ""]
      .filter { !$0.value.isEmpty }
  }
  var settings: Preferences?
  private(set) lazy var plan = ChatGPTPlan(allowed: true, mac: mac)

  private var mac: ChatGPTPlan.Mac {
    ChatGPTPlan.Mac(
      found: { [weak self] in self?.found == true },
      open: { [weak self] in self?.visit($0) == true },
      back: { [weak self] in self?.brought += 1 },
      wire: openAI, vault: vault, now: { [clock] in clock.now }, patience: patience,
      pause: .milliseconds(1),
      signedOut: { [weak self] in
        self?.signedOut += 1
        self?.settings?.forgetChatGPTConsent()
      },
      account: { [weak self] in
        self?.accounts.append($0)
        self?.usable.append(self?.vault.record?.tokens?.access)
        self?.settings?.chatGPTAccount($0)
      })
  }
  let clock = Clock()
  final class Clock: @unchecked Sendable {
    var ahead: TimeInterval = 0
    var now: Date { Date().addingTimeInterval(ahead) }
  }

  private func visit(_ page: URL) -> Bool {
    let parts = URLComponents(url: page, resolvingAgainstBaseURL: false)!
    precondition(page.absoluteString.hasPrefix(ChatGPTAddress.authorize.absoluteString + "?"))
    var fields = [String: String]()
    for item in parts.queryItems! { fields[item.name] = item.value }
    pages.append(fields)
    openAI.nonce = fields["nonce"]!
    guard let back = comes(fields) else { return true }
    let state = fields["state"]!
    Task.detached {
      _ = try? await Self.knock(fields["redirect_uri"]!, ["state": state].merging(back) { $1 })
    }
    return true
  }
  nonisolated static func knock(_ address: String, _ fields: [String: String]) async throws -> (Int, String) {
    let page = URL(string: address + "?" + ChatGPTAddress.form(fields.map { ($0.key, $0.value) }))!
    let (data, answer) = try await URLSession(configuration: .ephemeral).data(from: page)
    return ((answer as! HTTPURLResponse).statusCode, String(decoding: data, as: UTF8.self))
  }

  /// Already signed in, without going through the pages.
  func signedIn(_ minutes: Double = 60, plan mayUse: Bool = true) -> ChatGPTStand {
    vault.record = ChatGPTRecord(
      client: "oaiapp_one", subject: "user-ada", email: "ada@example.invalid",
      tokens: .init(
        access: "access-first", refresh: "refresh-first", identity: "a.b.c",
        scopes: mayUse ? [ChatGPTAddress.planUse] : ["openid"],
        expires: Date().addingTimeInterval(minutes * 60), saved: Date(timeIntervalSinceNow: -1)))
    return self
  }
}

extension NativeChecks {
  @MainActor static func chatGPTChecks() async throws {
    try await returnPage()
    try await signingIn()
    try await wrongNotes()
    try await endingBadly()
    try await renewing()
    try await signingOut()
    try await listedModels()
    try answersInPieces()
    try sentToChatGPT()
    try await chatGPTRoutes()
    try chatGPTSettings()
    try await chatGPTRoom()
    try onlyOpenAI()
    print("Your ChatGPT plan: sign-in, renewal, answers, settings and pages passed.")
  }

  // MARK: The page the browser comes back to

  @MainActor private static func returnPage() async throws {
    let door = try BrowserReturn(state: "right", path: ChatGPTAddress.back)
    precondition(door.address.hasPrefix("http://127.0.0.1:") && door.address.hasSuffix("/auth/callback"))
    let waiting = Task { try await door.wait(.seconds(20)) }
    let root = "http://127.0.0.1:\(door.port)"
    // Somebody who connects and says nothing keeps nobody else out.
    let silent = socket(AF_INET, SOCK_STREAM, 0)
    var place = sockaddr_in()
    place.sin_family = sa_family_t(AF_INET)
    place.sin_port = door.port.bigEndian
    place.sin_addr.s_addr = inet_addr("127.0.0.1")
    _ = withUnsafePointer(to: &place) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(silent, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
      }
    }
    defer { close(silent) }
    for (address, fields, status) in [
      (root + "/favicon.ico", [:], 404), (root + "/callback", ["state": "right", "code": "x"], 404),
      (door.address, ["state": "wrong", "code": "x"], 400), (door.address, ["code": "x"], 400),
      // The right answer under another name could come from any web page.
      ("http://localhost:\(door.port)/auth/callback", ["state": "right", "code": "x"], 404),
    ] as [(String, [String: String], Int)] {
      let answer = try? await ChatGPTStand.knock(address, fields)
      precondition(answer == nil || answer!.0 == status, "\(address) \(fields)")
    }
    let twice = URL(string: door.address + "?state=right&code=a&code=b")!
    let (_, answer) = try await URLSession(configuration: .ephemeral).data(from: twice)
    precondition((answer as! HTTPURLResponse).statusCode == 400)
    let good = try await ChatGPTStand.knock(
      door.address, ["state": "right", "code": "a+b/c=", "client_id": "oaiapp_one"])
    precondition(good.0 == 200 && good.1.contains("You can close this page.") && !good.1.contains("a+b"))
    let came = try await waiting.value
    precondition(came == .init(code: "a+b/c=", client: "oaiapp_one", error: nil))
    // It is closed after that.
    let late = try? await ChatGPTStand.knock(door.address, ["state": "right", "code": "x"])
    precondition(late == nil)
    // Nobody comes, or the person stops waiting.
    do {
      _ = try await BrowserReturn(state: "s", path: ChatGPTAddress.back).wait(.milliseconds(30))
      preconditionFailure()
    } catch { precondition(error as? ChatGPTFailure == .slow) }
    let left = Task { try await BrowserReturn(state: "s", path: ChatGPTAddress.back).wait(.seconds(20)) }
    try await Task.sleep(for: .milliseconds(20))
    left.cancel()
    do {
      _ = try await left.value
      preconditionFailure()
    } catch { precondition(error as? ChatGPTFailure == .cancelled) }
  }

  // MARK: Signing in

  @MainActor private static func signingIn() async throws {
    let stand = ChatGPTStand()
    let plan = stand.plan
    await plan.check()
    precondition(plan.state == .signedOut && plan.found && !plan.known)
    precondition(plan.words.hasPrefix("ChatGPT is on this Mac."))
    precondition(stand.openAI.calls.isEmpty)
    stand.found = false
    await plan.check()
    precondition(plan.words.hasPrefix("Sign in once"))

    let worked = await plan.signIn().value
    precondition(worked && plan.state == .ready && plan.email == "ada@example.invalid" && stand.brought == 1)
    let page = stand.pages[0]
    precondition(page["client_id"] == "dynamic_agent_client" && page["agent_name_hint"] == "Saga")
    precondition(page["response_type"] == "code" && page["code_challenge_method"] == "S256")
    precondition(page["scope"] == "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct")
    precondition(page["resource"] == "https://api.openai.com/v1" && page["id_token_hint"] == nil)
    precondition(page["redirect_uri"]!.wholeMatch(of: /http:\/\/127\.0\.0\.1:[0-9]+\/auth\/callback/) != nil)
    let host = page["ext_agent_host_id"]!
    precondition(host.wholeMatch(of: /urn:uuid:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f-]{21}/) != nil)
    precondition(Set([page["state"]!, page["nonce"]!, page["code_challenge"]!]).count == 3)
    let traded = stand.openAI.calls("/oauth/token")
    precondition(traded.count == 1 && traded[0].bearer == nil)
    let form = traded[0].form
    precondition(form["grant_type"] == "authorization_code" && form["client_id"] == "oaiapp_one")
    precondition(form["code"] == "code-one" && form["redirect_uri"] == page["redirect_uri"])
    precondition(form["resource"] == page["resource"] && form["client_secret"] == nil)
    let challenge = Data(SHA256.hash(data: Data(form["code_verifier"]!.utf8))).base64URL
    precondition(challenge == page["code_challenge"])
    let kept = stand.vault.record!
    precondition(kept.client == "oaiapp_one" && kept.subject == "user-ada" && kept.host == host)
    precondition(kept.tokens?.access == "access-made-1" && kept.tokens?.mayUsePlan == true)
    precondition("\(kept)" == "<private>" && String(reflecting: kept) == "<private>")
    precondition(stand.accounts == ["oaiapp_one user-ada"] && stand.signedOut == 0)
    precondition(page["prompt"] == nil)

    // The same account again: its own client, nobody's name, and the note from before as a hint.
    let again = await plan.signIn().value
    precondition(again && stand.pages[1]["client_id"] == "oaiapp_one")
    precondition(stand.pages[1]["prompt"] == nil && stand.accounts.count == 1)
    precondition(stand.pages[1]["agent_name_hint"] == nil && stand.pages[1]["ext_agent_host_id"] == host)
    precondition(stand.pages[1]["id_token_hint"] == kept.tokens?.identity)
    precondition(stand.pages[1]["state"] != page["state"] && stand.pages[1]["nonce"] != page["nonce"])
    await settle { stand.openAI.calls("/revoke").count == 1 }
    precondition(stand.openAI.calls("/revoke")[0].form["token"] == "refresh-made-1")

    // Another account starts over. The old one stays in use until the new one is really there.
    stand.comes = { _ in ["error": "access_denied"] }
    let declined = await plan.signIn(another: true).value
    precondition(!declined && plan.state == .ready && plan.problem?.contains("nothing changed") == true)
    precondition(stand.vault.record?.tokens?.access == "access-made-2")
    precondition(stand.pages[2]["client_id"] == "dynamic_agent_client" && stand.pages[2]["id_token_hint"] == nil)
    stand.comes = { _ in ["code": "code-two", "client_id": "oaiapp_two"] }
    stand.openAI.subject = "user-grace"
    let other = await plan.signIn(another: true).value
    precondition(other && stand.vault.record?.client == "oaiapp_two" && plan.problem == nil)
    precondition(stand.accounts.last == "oaiapp_two user-grace" && stand.vault.record?.host == host)
    // Settings hears about somebody new before their login can be used.
    precondition(stand.usable.last == "access-made-2")
    // The same person with another workspace is somebody new as well.
    stand.comes = { _ in ["code": "code-three", "client_id": "oaiapp_three"] }
    let work = await plan.signIn(another: true).value
    precondition(work && stand.accounts.last == "oaiapp_three user-grace" && stand.accounts.count == 3)
    // Signed out, and then another account that isn't who it says: the old one is still known.
    _ = await plan.signOut()
    stand.comes = { _ in ["code": "code-four", "client_id": "oaiapp_four"] }
    stand.openAI.claims = { $0["nonce"] = "old" }
    let stranger = await plan.signIn(another: true).value
    precondition(!stranger && stand.vault.record?.client == "oaiapp_three")

    // Without a yes for the plan it is only a sign-in, and nothing is asked with it.
    let half = ChatGPTStand()
    half.openAI.scopes = "openid profile email"
    let use = await half.plan.signIn().value
    precondition(!use && half.plan.state == .noUse && half.plan.known)
    do {
      _ = try await half.plan.access()
      preconditionFailure()
    } catch { precondition(error as? ChatGPTFailure == .noUse) }
    // Asked again with everything, like the first time.
    half.openAI.scopes = ChatGPTAddress.scopes
    let yes = await half.plan.signIn().value
    precondition(yes && half.pages[1]["scope"] == ChatGPTAddress.scopes)
    // OpenAI shows its question again, or it would give the same half yes for ever.
    precondition(half.pages[0]["prompt"] == nil && half.pages[1]["prompt"] == "consent")
    // A missing list of what was allowed is no yes either.
    let silent = ChatGPTStand()
    silent.openAI.scopes = nil
    _ = await silent.plan.signIn().value
    precondition(silent.plan.state == .noUse)
    // Switched off, nothing happens at all.
    let off = ChatGPTPlan(allowed: false, mac: .init(found: { fatalError() }, open: { _ in fatalError() }))
    await off.check()
    let never = await off.signIn().value
    precondition(!never && off.state == .signedOut)
  }

  @MainActor private static func wrongNotes() async throws {
    let now = Int(Date().timeIntervalSince1970)
    let other = FakeOpenAI.newKey()
    let wrong: [(String, (FakeOpenAI) -> Void)] = [
      ("audience", { $0.claims = { $0["aud"] = "oaiapp_two" } }),
      ("two audiences", { $0.claims = { $0["aud"] = ["oaiapp_one", "oaiapp_two"] } }),
      ("issuer", { $0.claims = { $0["iss"] = "https://auth.openai.com.evil.example" } }),
      ("nonce", { $0.claims = { $0["nonce"] = "old" } }),
      ("no nonce", { $0.claims = { $0["nonce"] = nil } }),
      ("expired", { $0.claims = { $0["exp"] = now - 120 } }),
      ("from tomorrow", { $0.claims = { $0["iat"] = now + 86_400 } }),
      ("nobody", { $0.claims = { $0["sub"] = "" } }),
      ("another key", { $0.signer = other }),
      ("unknown key", { $0.head["kid"] = "two" }),
      ("no signature", { $0.head["alg"] = "none" }),
      ("a shared secret", { $0.head["alg"] = "HS256" }),
    ]
    for (name, change) in wrong {
      let stand = ChatGPTStand()
      change(stand.openAI)
      let worked = await stand.plan.signIn().value
      precondition(!worked && stand.plan.state == .signedOut, name)
      precondition(stand.vault.record?.tokens == nil && stand.accounts.isEmpty, name)
      precondition(stand.plan.problem == "The sign-in didn’t work. Try again.", name)
      // What OpenAI had already handed out is ended.
      await settle { !stand.openAI.calls("/revoke").isEmpty }
      precondition(stand.openAI.calls("/revoke").first?.form["token"] == "refresh-made-1", name)
      // The client it got is used for the next try.
      stand.openAI.claims = { _ in }
      stand.openAI.head = ["alg": "RS256", "kid": "one"]
      stand.openAI.signer = FakeOpenAI.key
      let next = await stand.plan.signIn().value
      precondition(next && stand.pages[1]["client_id"] == "oaiapp_one", name)
    }
    // Two people in one list, and this one it was made for.
    let shared = ChatGPTStand()
    shared.openAI.claims = {
      $0["aud"] = ["oaiapp_one", "other"]
      $0["azp"] = "oaiapp_one"
    }
    let fine = await shared.plan.signIn().value
    precondition(fine)
    // Somebody else came back than who signed in before.
    let mixed = ChatGPTStand().signedIn()
    mixed.openAI.subject = "user-grace"
    let stranger = await mixed.plan.signIn().value
    precondition(!stranger && mixed.plan.state == .ready && mixed.plan.problem?.contains("another ChatGPT account") == true)
    precondition(mixed.vault.record?.tokens?.access == "access-first")
    precondition(!mixed.accounts.contains { $0.contains("user-grace") })
    let swapped = ChatGPTStand().signedIn()
    swapped.comes = { _ in ["code": "x", "client_id": "oaiapp_two"] }
    let swap = await swapped.plan.signIn().value
    precondition(!swap && swapped.openAI.calls.isEmpty)
    // The first time there has to be a client, and a real one.
    for client in [nil, "dynamic_agent_client", "a b", "https://evil.example/"] {
      let stand = ChatGPTStand()
      stand.comes = { _ in ["code": "x", "client_id": client ?? ""].filter { client != nil || $0.key == "code" } }
      let worked = await stand.plan.signIn().value
      precondition(!worked && stand.openAI.calls.isEmpty)
    }
  }

  @MainActor private static func endingBadly() async throws {
    let stand = ChatGPTStand()
    // Stopped halfway.
    stand.comes = { _ in nil }
    let signing = stand.plan.signIn()
    await settle { !stand.pages.isEmpty }
    precondition(stand.plan.state == .signingIn && stand.plan.words == "Finish in your browser.")
    await stand.plan.check()
    precondition(stand.plan.state == .signingIn)
    stand.plan.cancelSignIn()
    let stopped = await signing.value
    precondition(!stopped && stand.plan.state == .signedOut && stand.plan.problem == nil)
    // Nobody came back.
    let late = ChatGPTStand()
    late.patience = .milliseconds(40)
    late.comes = { _ in nil }
    let waited = await late.plan.signIn().value
    precondition(!waited && late.plan.problem == "That took too long. Try again.")
    // The code was turned down, OpenAI is away, or this Mac can't keep it.
    let turned = ChatGPTStand()
    turned.openAI.instead = { $0.address.hasSuffix("/token") ? (400, FakeOpenAI.json(["error": "invalid_grant"])) : nil }
    _ = await turned.plan.signIn().value
    precondition(turned.plan.state == .signedOut && turned.vault.record?.client == "oaiapp_one")
    turned.openAI.instead = { _ in throw ChatGPTFailure.offline }
    _ = await turned.plan.signIn().value
    precondition(turned.plan.problem == "I can’t reach ChatGPT right now.")
    precondition(turned.pages.last?["client_id"] == "oaiapp_one")
    // OpenAI doesn't know this client any more: the next try is a first one again.
    turned.openAI.instead = { $0.address.hasSuffix("/token") ? (401, FakeOpenAI.json(["error": "invalid_client"])) : nil }
    _ = await turned.plan.signIn().value
    turned.openAI.instead = { _ in nil }
    let fresh = await turned.plan.signIn().value
    precondition(fresh && turned.pages.last?["client_id"] == "dynamic_agent_client")
    let locked = ChatGPTStand()
    locked.vault.deny = true
    _ = await locked.plan.signIn().value
    precondition(locked.pages.isEmpty && locked.plan.problem?.contains("keychain") == true)
  }

  // MARK: Staying signed in

  @MainActor private static func renewing() async throws {
    // Still good for a while: nothing is sent.
    let good = ChatGPTStand().signedIn()
    let first = try await good.plan.access()
    precondition(first == "access-first" && good.openAI.calls.isEmpty)

    // About to end: five questions at once renew it once, and the new one is kept before it is used.
    let stand = ChatGPTStand().signedIn(4)
    stand.openAI.delay = .milliseconds(20)
    let plan = stand.plan
    let all = try await withThrowingTaskGroup(of: String.self) { group in
      for _ in 0..<5 { group.addTask { try await plan.access() } }
      return try await group.reduce(into: Set<String>()) { $0.insert($1) }
    }
    precondition(all == ["access-made-1"] && stand.openAI.calls.count == 1)
    let form = stand.openAI.calls[0].form
    precondition(form["grant_type"] == "refresh_token" && form["refresh_token"] == "refresh-first")
    precondition(form["client_id"] == "oaiapp_one" && form["scope"] == nil && form["resource"] != nil)
    precondition(stand.vault.record?.tokens?.refresh == "refresh-made-1")
    precondition(stand.vault.record?.subject == "user-ada")

    // Stopping a question doesn't stop the renewal: OpenAI has already ended the old login.
    stand.clock.ahead = 3500
    let asked = Task { try await plan.access() }
    await settle { stand.openAI.calls.count == 2 }
    asked.cancel()
    do {
      _ = try await asked.value
      preconditionFailure()
    } catch { precondition(error as? ChatGPTFailure == .cancelled) }
    await settle { stand.vault.record?.tokens?.access == "access-made-2" }
    precondition(stand.vault.record?.tokens?.refresh == "refresh-made-2")

    // Another copy of Saga renewed it already.
    let two = ChatGPTStand().signedIn(4)
    await two.plan.check()
    _ = two.signedIn(60)
    two.vault.record?.tokens?.access = "access-elsewhere"
    let shared = try await two.plan.access()
    precondition(shared == "access-elsewhere" && two.openAI.calls.isEmpty)

    // It was faster while this one was asking. Its login stays, and is used.
    let late = ChatGPTStand().signedIn(4)
    late.openAI.instead = { [vault = late.vault] _ in
      vault.record?.tokens?.access = "access-elsewhere"
      vault.record?.tokens?.refresh = "refresh-elsewhere"
      vault.record?.tokens?.saved = Date(timeIntervalSinceNow: 1)
      vault.record?.tokens?.expires = Date(timeIntervalSinceNow: 3600)
      return (400, FakeOpenAI.json(["error": "invalid_grant"]))
    }
    let theirs = try await late.plan.access()
    precondition(theirs == "access-elsewhere" && late.signedOut == 0)
    precondition(late.vault.record?.tokens?.refresh == "refresh-elsewhere")
    // It changed to another account. That login isn't thrown away, and it starts without a yes.
    let swapped = ChatGPTStand().signedIn(4)
    swapped.openAI.instead = { [vault = swapped.vault] _ in
      vault.record?.client = "oaiapp_two"
      vault.record?.subject = "user-grace"
      vault.record?.tokens?.refresh = "refresh-grace"
      vault.record?.tokens?.saved = Date(timeIntervalSinceNow: 1)
      return (400, FakeOpenAI.json(["error": "invalid_grant"]))
    }
    let mine = try? await swapped.plan.access()
    precondition(mine == nil && swapped.vault.record?.tokens?.refresh == "refresh-grace")
    precondition(swapped.accounts == ["oaiapp_one user-ada", "oaiapp_two user-grace"])
    // A renewed note that has run out isn't kept as a hint.
    let old = ChatGPTStand().signedIn(4)
    old.openAI.claims = { $0["exp"] = Int(Date().timeIntervalSince1970) - 3600 }
    _ = try await old.plan.access()
    precondition(old.vault.record?.tokens?.access == "access-made-1")
    precondition(old.vault.record?.tokens?.identity == "a.b.c")

    // Trouble on the way is no reason to sign out.
    for (answer, reason) in [
      (nil, .offline), ((503, Data()), .busy), ((429, Data()), .busy), ((400, Data("no".utf8)), .ended),
    ] as [((Int, Data)?, ChatGPTFailure)] {
      let away = ChatGPTStand().signedIn(4)
      away.openAI.instead = { _ in
        guard let answer else { throw ChatGPTFailure.offline }
        return answer
      }
      do {
        _ = try await away.plan.access()
        preconditionFailure()
      } catch { precondition(error as? ChatGPTFailure == reason) }
      precondition(away.vault.record?.tokens?.refresh == "refresh-first" && away.signedOut == 0)
    }
    // These say that it is over. The client stays for the next sign-in.
    for code in [
      "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
      "refresh_token_invalidated", "refresh_token_reused",
    ] {
      for body in [FakeOpenAI.json(["error": code]), FakeOpenAI.refusal(code)] {
        let over = ChatGPTStand().signedIn(4)
        over.openAI.instead = { _ in (400, body) }
        do {
          _ = try await over.plan.access()
          preconditionFailure()
        } catch { precondition(error as? ChatGPTFailure == .signedOut, code) }
        precondition(over.vault.record?.tokens == nil && over.vault.record?.client == "oaiapp_one")
        precondition(over.signedOut == 1)
        await over.plan.check()
        precondition(over.plan.state == .signedOut && over.plan.known)
      }
    }
    // A renewed login for somebody else isn't this person's.
    let changed = ChatGPTStand().signedIn(4)
    changed.openAI.subject = "user-grace"
    let wrong = try? await changed.plan.access()
    precondition(wrong == nil && changed.vault.record?.tokens == nil)
    // A keychain that is locked just now: it works, and goes on from the newest one.
    let shut = ChatGPTStand().signedIn(4)
    await shut.plan.check()
    shut.vault.deny = true
    let kept = try await shut.plan.access()
    let next = try await shut.plan.access(instead: kept)
    precondition(kept == "access-made-1" && next == "access-made-2")
    precondition(shut.openAI.calls.last?.form["refresh_token"] == "refresh-made-1")
  }

  @MainActor private static func signingOut() async throws {
    let stand = ChatGPTStand().signedIn()
    let host = stand.vault.record!.host
    await stand.plan.check()
    let end = await stand.plan.signOut()
    precondition(end == .done && stand.plan.state == .signedOut && stand.signedOut == 1)
    let told = stand.openAI.calls("/revoke")
    precondition(told.count == 1 && told[0].form == [
      "token": "refresh-first", "token_type_hint": "refresh_token", "client_id": "oaiapp_one",
    ])
    let kept = stand.vault.record!
    precondition(kept.tokens == nil && kept.email == nil && kept.host == host)
    precondition(kept.client == "oaiapp_one" && kept.subject == "user-ada")
    let gone = try? await stand.plan.access()
    precondition(gone == nil)
    // The next sign-in is the same client, without the note that was thrown away.
    _ = await stand.plan.signIn().value
    precondition(stand.pages[0]["client_id"] == "oaiapp_one" && stand.pages[0]["id_token_hint"] == nil)

    // A question at the same moment doesn't bring the login back.
    for _ in 0..<12 {
      let busy = ChatGPTStand().signedIn(4)
      await busy.plan.check()
      let asked = Task { @MainActor in try? await busy.plan.access() }
      let over = await busy.plan.signOut()
      _ = await asked.value
      precondition(over == .done && busy.vault.record?.tokens == nil)
    }

    // OpenAI can't be told. It is over here all the same, and Saga says so.
    let away = ChatGPTStand().signedIn()
    away.openAI.instead = { _ in (503, Data()) }
    let untold = await away.plan.signOut()
    precondition(untold == .untold && away.openAI.calls.count == 3 && away.vault.record?.tokens == nil)
    let locked = ChatGPTStand().signedIn()
    await locked.plan.check()
    locked.vault.deny = true
    let stuck = await locked.plan.signOut()
    precondition(stuck == .kept)
  }

  // MARK: What the plan has

  @MainActor private static func listedModels() async throws {
    let stand = ChatGPTStand().signedIn()
    let rows = try await stand.plan.models()
    precondition(rows.map(\.id) == ["gpt-6.3-astra", "gpt-6.1-terra", "gpt-6-luna"])
    precondition(rows.map(\.name) == ["GPT-6.3 Astra", "GPT-6.1 Terra", "GPT-6 Luna"])
    precondition(rows.map(\.support) == [.images, .images, .text])
    precondition(rows[0].efforts == [.low, .high] && rows[2].efforts == nil)
    precondition(stand.openAI.calls[0].bearer == "access-first")
    let secret = FakeOpenAI.json([
      "models": [["slug": "gpt-6-luna", "display_name": "access-first", "visibility": "list"]]
    ])
    let hidden = try ChatGPTPlan.entries(secret, hiding: "access-first")
    precondition(hidden.first?.name == nil)
    // Ended early: renewed once, and asked again.
    stand.openAI.instead = { $0.bearer == "access-first" ? (401, Data()) : nil }
    let again = try await stand.plan.models()
    precondition(again.count == 3 && stand.openAI.calls.last?.bearer == "access-made-1")
    // Still no. That isn't tried a third time.
    let no = ChatGPTStand().signedIn()
    no.openAI.instead = { $0.address.hasSuffix("/models") ? (401, Data()) : nil }
    await no.plan.check()
    do {
      _ = try await no.plan.models()
      preconditionFailure()
    } catch { precondition(error as? Stop == .keyUnavailable) }
    precondition(no.openAI.calls("/models").count == 2 && no.plan.state == .signedOut)
    await no.plan.check()
    precondition(no.plan.state == .signedOut && no.vault.record?.tokens != nil)
    // Not for this account, and OpenAI away.
    for (answer, state) in [
      ((403, FakeOpenAI.json(["detail": "words"])), .notEligible),
      ((403, FakeOpenAI.refusal("chatpass_v2_scope_not_authorized")), .noUse), (nil, .offline),
    ] as [((Int, Data)?, ChatGPTPlan.State)] {
      let stand = ChatGPTStand().signedIn()
      await stand.plan.check()
      stand.openAI.instead = { _ in
        guard let answer else { throw ChatGPTFailure.offline }
        return answer
      }
      let rows = try? await stand.plan.models()
      precondition(rows == nil && stand.plan.state == state)
    }
  }

  // MARK: Answers

  @MainActor private static func answersInPieces() throws {
    func read(_ text: String, pictured: Bool = false, end: String = "\n") -> ChatGPTEvents {
      var events = ChatGPTEvents(pictured: pictured)
      for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
        guard events.take(Data((line + end).utf8)) else { break }
      }
      return events
    }
    let whole = read(FakeOpenAI.said("hello"))
    precondition(try! ProviderAPI.chatGPTReply(whole.answer!) == "hello")
    precondition(read(FakeOpenAI.said("hello"), end: "\r\n").answer != nil)
    precondition(read(": a comment\nretry: 5\n\n" + FakeOpenAI.said("x")).answer != nil)
    // One event over two lines, and one without its closing line.
    let split = "data: {\"type\":\"response.completed\",\ndata: \"response\":{\"status\":\"completed\"}}\n"
    var cut = read(split.trimmingCharacters(in: .newlines))
    precondition(cut.answer == nil && !cut.take(Data()) && cut.answer?["status"] as? String == "completed")
    // Only the pieces carried the text.
    let item = (message("piece")["output"] as! [Payload])[0]
    let pieces = read(
      FakeOpenAI.event(["type": "response.output_item.done", "item": ["type": "reasoning"] as Payload])
        + FakeOpenAI.event(["type": "response.output_item.done", "item": item])
        + FakeOpenAI.event([
          "type": "response.completed", "response": ["status": "completed", "output": [Any]()] as Payload,
        ]))
    precondition(try! ProviderAPI.chatGPTReply(pieces.answer!) == "piece")
    // The last event can come without its closing line. One that was cut off is no answer.
    let done = FakeOpenAI.event(["type": "response.completed", "response": message("end")])
      .trimmingCharacters(in: .newlines)
    var last = read(done)
    last.end()
    precondition(last.answer != nil)
    var broken = read(String(done.dropLast(9)))
    broken.end()
    precondition(broken.answer == nil && broken.failure == nil)
    // Something in the middle was damaged, so the rest isn't trusted.
    precondition(read("data: {\"type\":\"resp\n\n" + FakeOpenAI.said("x")).failure == .unsafe)
    precondition(read("data: [DONE]\n\n" + FakeOpenAI.said("x")).answer != nil)
    // Half an answer is no answer.
    let half = read(FakeOpenAI.event(["type": "response.output_text.delta", "delta": "{\"op\":"]))
    precondition(half.answer == nil && half.failure == nil)
    precondition(read(FakeOpenAI.event(["type": "response.incomplete"])).failure == .ended)
    precondition(read(FakeOpenAI.failed("subscription_sharing_usage_limit_exceeded")).failure == .usedUp)
    precondition(
      read(FakeOpenAI.event(["type": "error", "code": "server_error", "message": "x"])).failure == .busy)
    // A tool, a refusal or two messages are turned away like anywhere else.
    for output in [
      [["type": "function_call", "name": "shell", "arguments": "{}"] as Payload], [item, item],
      [["type": "message", "role": "assistant", "content": [["type": "refusal", "refusal": "no"]]] as Payload],
    ] {
      let reply = try? ProviderAPI.chatGPTReply(["status": "completed", "output": output])
      precondition(reply == nil)
    }
    for (status, code, param, pictured, reason) in [
      (429, "subscription_sharing_usage_limit_exceeded", nil, false, .usedUp),
      (403, "subscription_sharing_user_not_eligible", nil, false, .notEligible),
      (503, "subscription_sharing_usage_unavailable", nil, false, .busy),
      (503, "subscription_sharing_user_unavailable", nil, false, .busy),
      (400, "subscription_sharing_unsupported_capability", "model", false, .model),
      (400, "subscription_sharing_unsupported_capability", "text.format", false, .rejected),
      (400, "subscription_sharing_unsupported_capability", "input", true, .picture),
      (403, "subscription_sharing_route_not_supported", nil, false, .rejected),
      (401, "subscription_sharing_invalid_user", nil, false, .signedOut),
      (403, "chatpass_v2_scope_not_authorized", nil, false, .noUse),
      (403, nil, nil, false, .notEligible), (503, nil, nil, false, .busy), (429, nil, nil, false, .busy),
      (404, nil, nil, false, .model), (400, nil, nil, true, .picture), (400, nil, nil, false, .rejected),
      (302, nil, nil, false, .ended),
    ] as [(Int, String?, String?, Bool, ChatGPTFailure)] {
      precondition(
        ChatGPTFailure.reason(status: status, code: code, param: param, pictured: pictured) == reason,
        "\(status) \(code ?? "")")
    }
  }

  @MainActor private static func sentToChatGPT() throws {
    let picture = "/9j/" + Data(repeating: 7, count: 30).base64EncodedString()
    let options = TaskModelOptions(
      .openAI, "gpt-6.1-terra", selection: .init(effort: .low, advertisedEfforts: [.low, .high]), plan: true)
    let request = try ProviderAPI.chatGPTRequest(
      "access-first", model: "gpt-6.1-terra", system: "Rules.", data: "Words", image: picture,
      options: options, jsonMode: true)
    precondition(request.url == ChatGPTAddress.responses && request.httpMethod == "POST")
    precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer access-first")
    let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! Payload
    // Exactly these. The plan turns away a length, a tier and most of the rest.
    precondition(Set(body.keys) == ["model", "store", "stream", "instructions", "input", "text", "reasoning"])
    precondition(body["store"] as? Bool == false && body["stream"] as? Bool == true)
    precondition((body["reasoning"] as? Payload)?["effort"] as? String == "low")
    let input = body["input"] as! [Payload]
    precondition(input.count == 1 && input[0]["role"] as? String == "user")
    precondition((input[0]["content"] as? [Payload])?.count == 2)
    let plain = try ProviderAPI.chatGPTRequest(
      "access-first", model: "gpt-6-luna", system: "Rules.", data: "Words", image: nil, options: nil,
      jsonMode: false)
    let fields = try JSONSerialization.jsonObject(with: plain.httpBody!) as! Payload
    precondition(Set(fields.keys) == ["model", "store", "stream", "instructions", "input"])
    for (model, data) in [("sk-abc", "x"), ("gpt-6-luna", "has access-first in it")] {
      let bad = try? ProviderAPI.chatGPTRequest(
        "access-first", model: model, system: "", data: data, image: nil, options: nil, jsonMode: false)
      precondition(bad == nil)
    }
    // Options that were made for a key, with their faster way that costs more, don't fit.
    let paid = TaskModelOptions(.openAI, "gpt-6.1-terra", selection: .init(fast: true))
    let mixed = try? ProviderAPI.chatGPTRequest(
      "access-first", model: "gpt-6.1-terra", system: "", data: "x", image: nil, options: paid,
      jsonMode: false)
    precondition(paid.fast && mixed == nil)
    precondition(options.fastRate == nil && options.efforts == [.low, .high] && options.fastestEffort == .low)
    precondition(options.withEffort(.high).plan && options.withEffort(.high).effort == .high)
    precondition(!TaskModelOptions(.openAI, "gpt-6.1-terra", plan: true).efforts.contains(.off))
  }

  @MainActor private static func chatGPTPreferences() throws -> (Preferences, UserDefaults, TestVault) {
    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let prefs = Preferences.forTest(defaults: defaults, vault: vault)
    try prefs.useChatGPTPlan(
      CatalogEntry("gpt-6.1-terra", support: .images, efforts: [.low, .medium, .high]))
    return (prefs, defaults, vault)
  }

  @MainActor private static func chatGPTRoutes() async throws {
    let (prefs, _, _) = try chatGPTPreferences()
    // An OpenAI key is there as well. It must never be used instead.
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    precondition(prefs.isChatGPTTask && prefs.isReady)
    let start: Payload = [
      "mode": "live", "input": "typed", "text": "Open Notes", "sharing": "map", "quick": false,
    ]
    let stand = ChatGPTStand().signedIn()
    stand.settings = prefs
    await stand.plan.check()
    let network = FixtureTransport()
    func brain() throws -> Brain {
      try Brain(
        preferences: prefs, transport: network, bundle: policy, chatGPT: { ChatGPTBrain(stand.plan) })
    }
    // A whole small task.
    stand.openAI.lines = { _ in FakeOpenAI.said("Sure:\n{\"op\":\"focus\",\"target\":\"Notes\"}") }
    let one = try brain()
    let step = try await one.ask(start)
    precondition(step["op"] == "focus" && step["target"] == "Notes")
    stand.openAI.lines = { _ in FakeOpenAI.said(#"{"op":"done"}"#) }
    let end = try await one.ask(["turn": 1, "result": "opened", "controls": [], "foreground": "Notes"])
    precondition(end["type"] == "complete" && network.calls.isEmpty)
    one.close()
    let sent = stand.openAI.calls("/responses")
    precondition(sent.count == 2 && sent.allSatisfy { $0.body["model"] as? String == "gpt-6.1-terra" })
    precondition(prefs.latest?.chatGPTTask == true && prefs.latest?.plannerCount == 2)

    // An answer that asks for a tool is only text.
    stand.openAI.lines = { _ in FakeOpenAI.said(#"{"tool":"shell","command":"rm -rf ~"}"#) }
    let odd = try brain()
    let turned = try await odd.ask(start)
    precondition(turned["type"] == "result" && turned["op"] == nil)
    odd.close()

    // The plan can't answer. Nothing goes to the key, and Saga knows why.
    for (answer, stop, state, words) in [
      (429, .rateLimit, .usedUp, "reached a limit"), (403, .keyUnavailable, .notEligible, "can’t share"),
      (503, .rateLimit, .ready, "busy"), (404, .invalidModel, .ready, "doesn’t include"),
    ] as [(Int, Stop, ChatGPTPlan.State, String)] {
      let code =
        answer == 429
        ? "subscription_sharing_usage_limit_exceeded"
        : answer == 403 ? "subscription_sharing_user_not_eligible" : ""
      stand.openAI.instead = { _ in (answer, FakeOpenAI.refusal(code)) }
      await stand.plan.check(again: true)
      let no = try brain()
      do {
        _ = try await no.ask(start)
        preconditionFailure()
      } catch { precondition(error as? Stop == stop) }
      no.close()
      precondition(network.calls.isEmpty && stand.plan.state == state, "\(answer) \(stand.plan.state)")
      precondition(stand.plan.note(for: stop)?.contains(words) == true, words)
      precondition(prefs.isChatGPTTask && stand.plan.note(for: .focus) == nil)
    }
    // Looking at the page again doesn't take a limit away. An answer does. Until the person looks
    // again, or some minutes have gone by, OpenAI isn't asked.
    await stand.plan.check(again: true)
    stand.openAI.instead = { _ in (429, FakeOpenAI.refusal("subscription_sharing_usage_limit_exceeded")) }
    let helper = ChatGPTBrain(stand.plan)
    let limited = try? await helper.reply(
      model: "gpt-6-luna", system: "", data: "x", options: nil, allowed: {})
    await stand.plan.check()
    precondition(limited == nil && stand.plan.state == .usedUp)
    stand.openAI.instead = { _ in nil }
    let sofar = stand.openAI.calls.count
    let paused = try? await helper.reply(
      model: "gpt-6-luna", system: "", data: "x", options: nil, allowed: {})
    precondition(paused == nil && stand.openAI.calls.count == sofar && stand.plan.resting == .usedUp)
    stand.clock.ahead = 301
    precondition(stand.plan.resting == nil)
    stand.clock.ahead = 0
    await stand.plan.check(again: true)
    precondition(stand.plan.resting == nil)
    let fine = try await helper.reply(
      model: "gpt-6-luna", system: "", data: "x", options: nil, allowed: {})
    precondition(!fine.isEmpty && stand.plan.state == .ready && stand.plan.note(for: .rateLimit) == nil)

    // Ended early: renewed once and asked again, and `allowed` is asked each time.
    stand.openAI.instead = { $0.bearer == "access-first" ? (401, Data()) : nil }
    var asks = 0
    _ = try await helper.reply(
      model: "gpt-6-luna", system: "", data: "x", options: nil, allowed: { asks += 1 })
    precondition(asks == 2 && stand.vault.record?.tokens?.access == "access-made-1")
    // A model that doesn't know JSON mode is asked once more without it.
    stand.openAI.instead = { $0.body["text"] != nil ? (400, FakeOpenAI.refusal("x")) : nil }
    let before = stand.openAI.calls.count
    _ = try await helper.reply(model: "gpt-6-luna", system: "", data: "x", options: nil, allowed: {})
    precondition(stand.openAI.calls.count == before + 2)
    stand.openAI.lines = { _ in FakeOpenAI.said(#"{"op":"focus","target":"Notes"}"#) }
    let both = try brain()
    let focus = try await both.ask(start)
    precondition(focus["op"] == "focus")
    both.close()
    stand.openAI.instead = { _ in nil }
    // No longer allowed: nothing is sent, and the reason comes back as it was.
    let quiet = stand.openAI.calls.count
    do {
      _ = try await helper.reply(
        model: "gpt-6-luna", system: "", data: "x", options: nil, allowed: { throw Stop.sensitive })
      preconditionFailure()
    } catch { precondition(error as? Stop == .sensitive && stand.openAI.calls.count == quiet) }
    // Stop ends it at once.
    stand.openAI.delay = .seconds(20)
    let slow = Task { @MainActor in
      try await helper.reply(model: "gpt-6-luna", system: "", data: "x", options: nil, allowed: {})
    }
    await settle { stand.openAI.calls.count == quiet + 1 }
    helper.close()
    do {
      _ = try await slow.value
      preconditionFailure()
    } catch { precondition(error as? Stop == .cancelled) }
    precondition(stand.plan.state == .ready)
    stand.openAI.delay = .zero
    let shut = try? await helper.reply(
      model: "gpt-6-luna", system: "", data: "x", options: nil, allowed: {})
    precondition(shut == nil)

    // The small question, pointing, and captions take the same way.
    stand.openAI.lines = { _ in FakeOpenAI.said(#"{"ok":true}"#) }
    _ = try await ModelCheck.verify(
      .task, settings: prefs, via: network, chatGPT: { ChatGPTBrain(stand.plan) })
    stand.openAI.lines = { _ in FakeOpenAI.said(#"{"answer":"A lamp"}"#) }
    let pointing = PointAnswer(
      transport: network, settings: prefs, chatGPT: { ChatGPTBrain(stand.plan) })
    let lamp = try await pointing.answer(
      "Translate", about: PointTarget(text: "Lampa", line: "Lampa", box: .zero), while: { true })
    precondition(lamp == "A lamp")
    let low = stand.openAI.calls.last?.body["reasoning"] as? Payload
    precondition(low?["effort"] as? String == "low")
    do {
      _ = try await pointing.answer(
        "Translate", about: PointTarget(text: "Dörr", line: "Dörr", box: .zero), while: { false })
      preconditionFailure()
    } catch is CancellationError {}
    pointing.close()
    let words = TaskWordsModel(
      settings: prefs, transport: network, chatGPT: { ChatGPTBrain(stand.plan) })
    let said = try await words.reply(system: "Translate.", data: "{}", limit: 100)
    precondition(said.contains("A lamp"))
    words.close()
    precondition(network.calls.isEmpty)

    // Signing out in the middle stops the task.
    let going = try brain()
    let left = await stand.plan.signOut()
    precondition(left == .done && prefs.isChatGPTTask)
    do {
      _ = try await going.ask(start)
      preconditionFailure()
    } catch { precondition(error as? Stop == .cancelled) }
    going.close()
  }

  // MARK: Settings

  @MainActor private static func chatGPTSettings() throws {
    let (prefs, defaults, vault) = try chatGPTPreferences()
    precondition(prefs.brain == .chatGPT && prefs.taskID == "gpt-6.1-terra" && prefs.taskProvider == .openAI)
    precondition(prefs.taskSourceLabel == "Your ChatGPT plan" && !prefs.activated && prefs.connected.isEmpty)
    precondition(prefs.taskOptions.efforts == [.low, .medium, .high] && prefs.sharingStep == .ready)
    prefs.setTaskOptions(prefs.taskOptions, effort: .high)
    prefs.setTaskOptions(prefs.taskOptions, fast: true)
    precondition(prefs.taskOptions.effort == .high && !prefs.taskOptions.fast && prefs.taskOptions.plan)
    prefs.useMemory(true)
    prefs.share(true)
    prefs.setPassiveContextOptIn(true)
    func again() -> Preferences { .forTest(defaults: defaults, vault: vault) }
    let next = again()
    precondition(next.brain == .chatGPT && next.taskID == "gpt-6.1-terra" && next.sharing && next.memoryEnabled)
    precondition(next.taskOptions == prefs.taskOptions && next.imageSupport == .images)

    // A key for OpenAI comes and goes without touching any of it.
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    precondition(prefs.brain == .chatGPT && prefs.sharing && prefs.memoryEnabled && prefs.passiveContextOptIn)
    precondition(prefs.taskOptions.effort == .high)
    try prefs.remove(.openAI)
    precondition(prefs.brain == .chatGPT && prefs.sharing && prefs.memoryEnabled && prefs.isReady)
    // The same choice again takes nothing back. Another model does.
    let entry = CatalogEntry("gpt-6.1-terra", support: .images, efforts: [.low, .medium, .high])
    try prefs.useChatGPTPlan(entry)
    precondition(prefs.sharing && prefs.memoryEnabled && prefs.taskOptions.effort == .high)
    try prefs.useChatGPTPlan(CatalogEntry("gpt-6-luna", support: .text))
    precondition(!prefs.sharing && !prefs.memoryEnabled && prefs.sharingStep == .imageModel)
    precondition(prefs.passiveContextOptIn)
    try prefs.useChatGPTPlan(entry)
    precondition(prefs.sharing && prefs.taskOptions.effort == .high)

    // Somebody else signed in, or this one signed out: a new conversation, and every other yes is
    // asked for again.
    prefs.chatGPTAccount("user-ada")
    prefs.useMemory(true)
    prefs.chatGPTAccount("user-ada")
    precondition(prefs.sharing && prefs.memoryEnabled)
    let revision = prefs.revision, talk = prefs.talkRevision
    prefs.chatGPTAccount("user-grace")
    precondition(prefs.sharing && !prefs.memoryEnabled && !prefs.passiveContextOptIn)
    precondition(prefs.talkRevision != talk)
    precondition(prefs.revision > revision && prefs.brain == .chatGPT)
    precondition(!defaults.dictionaryRepresentation().description.contains("user-grace"))

    // Any other brain ends it, and its key or plan is a choice of its own.
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    for change in [
      { try prefs.useClaudePlan(.sonnet) }, { try prefs.useLocalTask(model: "gemma4:e4b") },
      { try prefs.use(.openAI, model: "gpt-6-luna") },
    ] as [() throws -> Void] {
      try prefs.useChatGPTPlan(entry)
      prefs.setPassiveContextOptIn(true)
      try change()
      precondition(!prefs.useChatGPTTask && prefs.brain != .chatGPT && !prefs.passiveContextOptIn)
      precondition(again().brain == prefs.brain)
    }
    precondition(prefs.taskOptions.fastRate != nil && !prefs.taskOptions.plan)
    // Undo writes down the plan like any other brain.
    try prefs.useChatGPTPlan(entry)
    let before = JobChoices(prefs)
    precondition(before.brain == .chatGPT(CatalogEntry("gpt-6.1-terra", support: .images, efforts: [.low, .medium, .high])))
    try JobChoices(brain: .plan(.haiku)).apply(to: prefs)
    try before.apply(to: prefs)
    precondition(prefs.brain == .chatGPT)
    // Switched off, a saved choice is ignored and no key steps in.
    let off = Preferences(
      defaults: defaults, vault: vault, memory: MemoryStore(files: ownMemory()), chatGPTPlans: false)
    precondition(!off.isReady && off.brain == nil && !Job.think.helpers(off).contains(.chatGPT))
    do {
      try off.useChatGPTPlan(entry)
      preconditionFailure()
    } catch { precondition(error as? Stop == .unsupported) }
    precondition(ReadyMade.plan.needs(off) == "Your Claude plan" && ReadyMade.plan.needs(prefs) == "Claude or ChatGPT")
    // It only thinks.
    precondition(Job.allCases.filter { $0.helpers(prefs).contains(.chatGPT) } == [.think])
    precondition(NotebookWords.gets(prefs).hasPrefix("Your ChatGPT plan gets"))
    prefs.share(true)
    precondition(TalkSettings.seeingWords(prefs).contains("Pictures go to ChatGPT."))
  }

  // MARK: The pages

  @MainActor private static func chatGPTRoom() async throws {
    let stand = try SettingsStand([.openAI])
    defer { stand.close() }
    let prefs = stand.prefs
    let chat = ChatGPTStand()
    chat.settings = prefs
    let room = stand.room(nil, chatGPT: chat.plan)
    // Claude Code isn't here and ChatGPT is, so that is the first guess.
    room.open(.think)
    await settle { room.pick == .chatGPT && chat.plan.state == .signedOut }
    precondition(room.pick == .chatGPT && room.press(.think) == .continueWithChatGPT)
    precondition(room.note(.chatGPT, .think) == "found on this Mac, sign in")
    precondition(chat.pages.isEmpty && chat.openAI.calls.isEmpty)
    // Whoever comes back from the browser uses it right away, and is told once what that means.
    room.go(.think)
    await settle { room.card == .greet }
    precondition(room.card == .greet && prefs.brain == .chatGPT && prefs.chatGPTModel == "gpt-6.1-terra")
    precondition(room.page == .jobs && prefs.chatGPTGreeted && room.line(.think).mark == .good("your plan"))
    precondition(room.line(.quick).mark == .good("does these too") && prefs.quick == .off)
    room.putAway()
    room.open(.think)
    await settle { room.press(.think) == .done }
    precondition(room.press(.think) == .done && room.origin(.think) == "In use" && !room.canType(.think))
    room.go(.think)
    precondition(room.card == nil)

    // A limit: the way to ChatGPT's own page comes first.
    chat.plan.stopped(.usedUp)
    room.open(.think)
    precondition(room.press(.think) == .usage && room.line(.think).mark == .bad("reached a limit"))
    room.go(.think)
    precondition(stand.desk.visited.last?.absoluteString == "https://chatgpt.com/settings/usage")
    room.lookAgain(.think)
    await settle { room.press(.think) == .done }
    precondition(room.press(.think) == .done)
    // An account that can't: a key is the other way, and only if the person picks it.
    chat.plan.stopped(.notEligible)
    precondition(room.press(.think) == .ownKey && prefs.brain == .chatGPT)
    room.go(.think)
    precondition(room.pick == .company(.openAI) && prefs.brain == .chatGPT)
    await chat.plan.check(again: true)

    // Out, asked once. What was allowed goes with it. The screen is one switch for everybody.
    prefs.share(true)
    prefs.useMemory(true)
    room.openKeys()
    room.askToLeaveChatGPT()
    precondition(room.card == .leave)
    room.leaveChatGPT()
    await settle { room.news != nil }
    precondition(room.card == nil && room.news?.text.hasPrefix("You’re signed out of ChatGPT.") == true)
    precondition(room.news?.text.contains("Remembering is off now") == true && !prefs.memoryEnabled)
    precondition(prefs.sharing)
    precondition(room.line(.think).mark == .bad("signed out") && chat.vault.record?.tokens == nil)
    // Back in: it was chosen already, so nothing is chosen again and no card comes back.
    room.open(.think)
    await settle { room.press(.think) == .continueWithChatGPT }
    room.go(.think)
    await settle { room.page == .jobs }
    precondition(room.page == .jobs && room.card == nil && room.line(.think).mark == .good("your plan"))
    // Leaving the page halfway ends the sign-in.
    chat.comes = { _ in nil }
    room.anotherChatGPT()
    await settle { room.press(.think) == .cancelSignIn }
    precondition(room.press(.think) == .cancelSignIn)
    room.home()
    await settle { chat.plan.state == .ready }
    precondition(chat.plan.state == .ready && prefs.brain == .chatGPT)
    // Breaking it off on OpenAI's page leaves everything as it was, the list too.
    chat.comes = { _ in ["error": "access_denied"] }
    room.anotherChatGPT()
    await settle { chat.plan.state == .ready && chat.plan.problem != nil }
    await settle { room.press(.think) == .done }
    precondition(room.press(.think) == .done)
    // The same person's other workspace: memory needs a new yes, and a model it doesn't have goes.
    prefs.useMemory(true)
    chat.comes = { _ in ["code": "code-w", "client_id": "oaiapp_work"] }
    stand.desk.lists[.init(role: .task, helper: .chatGPT)] = [
      CatalogEntry("gpt-6-luna", support: .images, name: "GPT-6 Luna")
    ]
    room.anotherChatGPT()
    await settle { chat.accounts.last == "oaiapp_work user-ada" && !prefs.memoryEnabled }
    precondition(chat.accounts.last == "oaiapp_work user-ada" && !prefs.memoryEnabled && prefs.sharing)
    await settle { prefs.chatGPTModel == "gpt-6-luna" && room.news != nil }
    precondition(prefs.chatGPTModel == "gpt-6-luna" && prefs.brain == .chatGPT)
    precondition(room.news?.text.hasPrefix("This account doesn’t have GPT-6.1 Terra") == true)

    // The ready-made card: the one plan that works, or a question when both do.
    let both = try SettingsStand()
    defer { both.close() }
    let mine = ChatGPTStand().signedIn()
    let only = both.room(nil, chatGPT: mine.plan)
    only.setUp(.plan)
    await settle { both.prefs.brain == .chatGPT }
    precondition(both.prefs.brain == .chatGPT && ReadyMade.plan.isOn(both.prefs))
    let fake = try FakeClaude()
    let claude = fake.plan()
    let two = try SettingsStand()
    defer { two.close() }
    let theirs = ChatGPTStand().signedIn()
    let choose = two.room(claude, chatGPT: theirs.plan)
    choose.setUp(.plan)
    await settle { choose.page == .pick(.think) }
    for _ in 0..<40 where choose.page != .pick(.think) { try await Task.sleep(for: .milliseconds(50)) }
    precondition(choose.page == .pick(.think) && two.prefs.brain == nil)
    // "The plan you have" before anybody signed in: afterwards nothing is paid with the key.
    let paid = try SettingsStand([.openAI])
    defer { paid.close() }
    paid.prefs.chooseQuick(.openAI, model: "gpt-6-luna")
    precondition(paid.prefs.quick == .openAI)
    let coming = ChatGPTStand()
    coming.settings = paid.prefs
    let later = paid.room(nil, chatGPT: coming.plan)
    later.setUp(.plan)
    await settle { later.page == .pick(.think) && later.press(.think) == .continueWithChatGPT }
    later.go(.think)
    await settle { paid.prefs.brain == .chatGPT }
    precondition(paid.prefs.brain == .chatGPT && paid.prefs.quick == .off)
    // Neither works, and nothing is chosen for the person.
    let none = try SettingsStand()
    defer { none.close() }
    let nobody = ChatGPTStand()
    let empty = none.room(nil, chatGPT: nobody.plan)
    empty.setUp(.plan)
    await settle { empty.page == .pick(.think) }
    precondition(empty.pick == .chatGPT && none.prefs.brain == nil)
  }

  /// Every address is in the open, and nobody else's login is touched.
  private static func onlyOpenAI() throws {
    var hosts = Set<String>()
    for name in ["ChatGPTPlan", "ChatGPTSignIn", "BrowserReturn"] {
      let code = try String(contentsOfFile: "Sources/Saga/\(name).swift", encoding: .utf8)
      for match in code.matches(of: /https?:\/\/([A-Za-z0-9.-]+)/) { hosts.insert(String(match.1)) }
      precondition(!code.contains("auth.json") && !code.contains(".codex/"))
    }
    precondition(
      hosts == ["auth.openai.com", "api.openai.com", "chatgpt.com", "developers.openai.com", "127.0.0.1"])
  }
}

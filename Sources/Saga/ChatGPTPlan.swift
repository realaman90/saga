import AppKit
import Combine
import Foundation
import Security

// A person's own ChatGPT plan, through OpenAI's "Continue with ChatGPT".
//
// The person signs in at OpenAI, in their own browser. Saga keeps what comes back in the keychain,
// and it only ever goes to OpenAI. ChatGPT only answers and Saga acts: no tools are asked for, and
// every answer passes the same checks as one that was bought with a key. When the plan can't
// answer, Saga says so. It never pays with a key instead.
//
// https://developers.openai.com/siwc/token-sharing-open-source, checked 2026-12-22.

enum ChatGPTFailure: Error, Equatable {
  case signedOut, noUse, notEligible, usedUp, busy, model, picture, rejected
  case offline, slow, ended, unsafe, cancelled

  // Existing reasons only. The words for the plan itself live in ChatGPTPlan.State.
  var stop: Stop {
    switch self {
    case .signedOut, .noUse, .notEligible: return .keyUnavailable
    case .usedUp, .busy: return .rateLimit
    case .model: return .invalidModel
    case .picture: return .incompatible
    case .rejected: return .providerRejected
    case .offline: return .network
    case .slow: return .timeout
    case .ended: return .providerIncomplete
    case .unsafe: return .providerEnvelope
    case .cancelled: return .cancelled
    }
  }

  /// What a refusal means. OpenAI's own words are never shown, only compared here.
  static func reason(
    status: Int = 0, code: String? = nil, param: String? = nil, pictured: Bool = false
  ) -> ChatGPTFailure {
    let input: ChatGPTFailure = pictured ? .picture : .rejected
    switch code {
    case "subscription_sharing_usage_limit_exceeded": return .usedUp
    case "subscription_sharing_user_not_eligible": return .notEligible
    case "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context": return .noUse
    case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable",
      "rate_limit_exceeded", "server_error", "server_is_overloaded":
      return .busy
    case "subscription_sharing_invalid_user": return .signedOut
    case "subscription_sharing_route_not_supported": return .rejected
    case "subscription_sharing_unsupported_capability": return param == "model" ? .model : input
    case "model_not_found": return .model
    case "context_length_exceeded", "invalid_prompt": return .rejected
    default: break
    }
    switch status {
    case 401: return .signedOut
    case 403: return .notEligible
    case 404: return .model
    case 408, 504: return .slow
    case 429, 500...599: return .busy
    case 400, 413, 415, 422: return input
    default: return .ended
    }
  }
}

// MARK: - What is kept

/// Everything Saga keeps about one ChatGPT account. Nothing in it can be printed by accident.
struct ChatGPTRecord: Codable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
  struct Tokens: Codable, Equatable {
    var access: String
    var refresh: String
    var identity: String
    var scopes: [String]
    var expires: Date
    var saved: Date
    var mayUsePlan: Bool { scopes.contains(ChatGPTAddress.planUse) }
  }
  /// This Mac, as a made-up number. Made once and kept, also after signing out.
  var host = "urn:uuid:" + UUID().uuidString.lowercased()
  /// The client ID OpenAI made for this account on this Mac.
  var client: String?
  var subject: String?
  var email: String?
  /// Gone after signing out.
  var tokens: Tokens?
  var description: String { "<private>" }
  var debugDescription: String { description }
}

protocol ChatGPTVault: Sendable {
  /// Nil when nothing was ever kept.
  func read() throws -> ChatGPTRecord?
  func write(_ record: ChatGPTRecord) throws
}

struct ChatGPTKeychain: ChatGPTVault {
  private func query() -> [CFString: Any] {
    RealData.openingKeys()
    return [
      kSecClass: kSecClassGenericPassword, kSecAttrService: "com.realaman90.saga.chatgpt",
      kSecAttrAccount: "plan", kSecAttrSynchronizable: false,
    ]
  }
  func read() throws -> ChatGPTRecord? {
    var options = query()
    options[kSecReturnData] = true
    options[kSecMatchLimit] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(options as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else { throw Stop.keyUnavailable }
    // From another version, or damaged. Signing in once more puts it right.
    return try? JSONDecoder().decode(ChatGPTRecord.self, from: data)
  }
  func write(_ record: ChatGPTRecord) throws {
    var entry = query()
    let payload: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(record)]
    var status = SecItemUpdate(entry as CFDictionary, payload as CFDictionary)
    if status == errSecItemNotFound {
      entry[kSecAttrLabel] = "Saga · ChatGPT"
      entry.merge(payload) { _, new in new }
      status = SecItemAdd(entry as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw Stop.keyUnavailable }
  }
}

// MARK: - The way to OpenAI

protocol ChatGPTWire: Sendable {
  func send(_ request: URLRequest) async throws -> (status: Int, body: Data)
  /// Hands over an answer line by line while it is being written, until `line` says it has enough.
  /// A refusal comes back whole instead.
  func stream(_ request: URLRequest, line: (Data) throws -> Bool) async throws
    -> (status: Int, body: Data)
}

final class ChatGPTNetwork: ChatGPTWire, @unchecked Sendable {
  private let session: URLSession
  init() {
    let conf = URLSessionConfiguration.ephemeral
    conf.httpShouldSetCookies = false
    conf.urlCache = nil
    conf.urlCredentialStorage = nil
    conf.httpCookieStorage = nil
    // The same time every plan gets for one answer.
    conf.timeoutIntervalForResource = 45
    conf.waitsForConnectivity = false
    session = URLSession(configuration: conf, delegate: NoRedirect(), delegateQueue: nil)
  }
  deinit { session.invalidateAndCancel() }

  func send(_ request: URLRequest) async throws -> (status: Int, body: Data) {
    try await open(request) { bytes, status in (status, try await Self.whole(bytes, 6_000_000)) }
  }

  func stream(_ request: URLRequest, line: (Data) throws -> Bool) async throws
    -> (status: Int, body: Data)
  {
    try await open(request) { bytes, status in
      guard status == 200 else { return (status, try await Self.whole(bytes, 65536)) }
      var next = Data()
      var count = 0
      for try await byte in bytes {
        count += 1
        guard count <= 4_000_000 else { throw ChatGPTFailure.unsafe }
        next.append(byte)
        guard byte == 10 else { continue }
        if try !line(next) { return (status, Data()) }
        next.removeAll(keepingCapacity: true)
      }
      // The last line can come without its end.
      if !next.isEmpty { _ = try line(next) }
      return (status, Data())
    }
  }

  private func open(
    _ request: URLRequest,
    read: (URLSession.AsyncBytes, Int) async throws -> (status: Int, body: Data)
  ) async throws -> (status: Int, body: Data) {
    do {
      try Task.checkCancellation()
      let (bytes, answer) = try await session.bytes(for: request)
      defer { bytes.task.cancel() }
      guard let answer = answer as? HTTPURLResponse, answer.url == request.url else {
        throw ChatGPTFailure.offline
      }
      return try await read(bytes, answer.statusCode)
    } catch let failure as ChatGPTFailure { throw failure } catch {
      if Task.isCancelled || error is CancellationError { throw ChatGPTFailure.cancelled }
      throw (error as? URLError)?.code == .timedOut ? ChatGPTFailure.slow : .offline
    }
  }
  private static func whole(_ bytes: URLSession.AsyncBytes, _ limit: Int) async throws -> Data {
    var data = Data()
    for try await byte in bytes {
      guard data.count < limit else { throw ChatGPTFailure.unsafe }
      data.append(byte)
    }
    return data
  }
}

/// Puts one streamed answer together. Only `response.completed` is an answer.
struct ChatGPTEvents {
  private(set) var answer: Payload?
  private(set) var failure: ChatGPTFailure?
  let pictured: Bool
  private var data = Data()
  private var items = [Payload]()

  init(pictured: Bool = false) { self.pictured = pictured }

  /// False once there is nothing more to wait for.
  mutating func take(_ line: Data) -> Bool {
    var line = line
    while let last = line.last, last == 10 || last == 13 { line.removeLast() }
    if line.isEmpty {
      defer { data.removeAll() }
      if let event = (try? JSONSerialization.jsonObject(with: data)) as? Payload {
        heard(event)
      } else if !data.isEmpty, data != Data("[DONE]".utf8) {
        // Something is missing, so what follows can't be trusted to be the whole answer.
        failure = .unsafe
      }
      return answer == nil && failure == nil
    }
    let mark = Data("data:".utf8)
    guard line.starts(with: mark) else { return true }
    line = Data(line.dropFirst(mark.count))
    if line.first == 32 { line.removeFirst() }
    if !data.isEmpty { data.append(10) }
    data.append(line)
    return true
  }

  /// The stream is over. An event that was cut off is no answer.
  mutating func end() {
    defer { data.removeAll() }
    guard answer == nil, failure == nil else { return }
    if let event = (try? JSONSerialization.jsonObject(with: data)) as? Payload { heard(event) }
  }

  private mutating func heard(_ event: Payload) {
    switch event["type"] as? String {
    case "response.output_item.done":
      if let item = event["item"] as? Payload { items.append(item) }
    case "response.completed":
      guard var body = event["response"] as? Payload else { return failure = .unsafe }
      // The last event can leave out what was already sent piece by piece.
      if (body["output"] as? [Any])?.isEmpty != false { body["output"] = items }
      answer = body
    case "response.failed":
      let error = (event["response"] as? Payload)?["error"] as? Payload
      failure = .reason(code: error?["code"] as? String, pictured: pictured)
    case "response.incomplete": failure = .ended
    case "error":
      let error = event["error"] as? Payload ?? event
      failure = .reason(
        code: error["code"] as? String, param: error["param"] as? String, pictured: pictured)
    default: break
    }
  }
}

// MARK: - The plan, for any screen to show

@MainActor final class ChatGPTPlan: ObservableObject {
  enum State: Equatable {
    case unknown, checking, ready, signingIn, signedOut
    /// Signed in, but the person didn't let Saga use the plan, or OpenAI doesn't for this account.
    case noUse, notEligible
    case usedUp, stopped, slow, offline

    // Can be chosen. A plan that is used up today is still the person's plan tomorrow.
    var usable: Bool {
      switch self {
      case .ready, .usedUp, .stopped, .slow, .offline: return true
      default: return false
      }
    }

    func line(found: Bool = false) -> String {
      switch self {
      case .unknown, .checking: return translated("Looking for ChatGPT…")
      case .ready: return translated("ChatGPT is ready.")
      case .signingIn: return translated("Finish in your browser.")
      case .signedOut:
        return found
          ? translated("ChatGPT is on this Mac. Sign in, and I can think with your plan.")
          : translated("Sign in once, and I can think with your plan.")
      case .noUse: return translated("I may not use your ChatGPT plan yet. Sign in again, and say yes to it.")
      case .notEligible: return translated("This ChatGPT account can’t share its plan with me.")
      case .usedUp: return translated("You reached a limit of your ChatGPT plan. See your usage, or pick another brain for now.")
      case .stopped: return translated("ChatGPT stopped before it finished. Try again.")
      case .slow: return translated("ChatGPT took too long. Try again.")
      case .offline: return translated("I can’t reach ChatGPT right now.")
      }
    }
  }

  /// Why a sign-in ended without one.
  private enum Trouble: Error {
    case declined, late, stranger, browser, keychain, offline, broken
    var line: String {
      switch self {
      case .declined: translated("You said no in the browser, so nothing changed.")
      case .late: translated("That took too long. Try again.")
      case .stranger: translated("That was another ChatGPT account than last time.")
      case .browser: translated("I couldn’t open your browser.")
      case .keychain: translated("This Mac couldn’t keep the sign-in. Is your keychain unlocked?")
      case .offline: translated("I can’t reach ChatGPT right now.")
      case .broken: translated("The sign-in didn’t work. Try again.")
      }
    }
  }

  // What is touched outside of Saga, so tests never reach the real browser, keychain or OpenAI.
  struct Mac {
    var found: @MainActor () -> Bool = { ChatGPTPlan.isHere() }
    var open: @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
    /// The person was in the browser. Bring them back to where they started.
    var back: @MainActor () -> Void = { Front.come() }
    var wire: ChatGPTWire = ChatGPTNetwork()
    var vault: ChatGPTVault = ChatGPTKeychain()
    var now: @Sendable () -> Date = { Date() }
    var patience = Duration.seconds(600)
    var pause = Duration.seconds(1)
    // Someone else may sign in next. They get asked before ChatGPT sees the screen or memory.
    var signedOut: @MainActor () -> Void = { Preferences.shared.forgetChatGPTConsent() }
    var account: @MainActor (String) -> Void = { Preferences.shared.chatGPTAccount($0) }
  }

  static let shared = ChatGPTPlan()
  // Off for everyone in one place: add SagaChatGPTPlan = NO to Info.plist. Nothing is looked for,
  // shown or asked then, and a saved choice of the plan is ignored.
  nonisolated static let allowed =
    Bundle.main.object(forInfoDictionaryKey: "SagaChatGPTPlan") as? Bool ?? true

  @Published private(set) var state = State.unknown
  /// ChatGPT or Codex is on this Mac, so its owner probably has a plan. Only looked for, not opened.
  @Published private(set) var found = false
  @Published private(set) var email: String?
  /// What went wrong with the last sign-in.
  @Published private(set) var problem: String?
  @Published private(set) var leaving = false
  /// Somebody signed in here before, so "another account" means something.
  @Published private(set) var known = false
  let allowed: Bool
  private let mac: Mac
  private var record: ChatGPTRecord?
  private var failed: ChatGPTFailure?
  /// Refused even after it was renewed. Looking at it again doesn't make it good.
  private var refused: String?
  private var signing: Task<Bool, Never>?
  private var refreshing: Task<String, Error>?
  private var checks = 0
  /// Which registration the consent in Settings belongs to. One person can have several workspaces.
  private var seen: String?
  /// After a limit or a no, nothing is asked for a while, unless the person looks again.
  private var rest: (why: ChatGPTFailure, until: Date)?
  var resting: ChatGPTFailure? { rest.flatMap { mac.now() < $0.until ? $0.why : nil } }
  var wire: ChatGPTWire { mac.wire }

  init(allowed: Bool = ChatGPTPlan.allowed, mac: Mac = Mac()) {
    self.allowed = allowed
    self.mac = mac
  }

  /// The words for the page: what just went wrong, or else how things are.
  var words: String { state == .signingIn ? state.line() : problem ?? state.line(found: found) }

  static func isHere() -> Bool {
    // The ChatGPT app of today is Codex with another name. The older one has its own.
    for app in ["com.openai.codex", "com.openai.chat"]
    where NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) != nil { return true }
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return [home + "/.local/bin/codex", "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
      .contains(where: FileManager.default.isExecutableFile)
  }

  // The better words for a task that just stopped because of the plan. Nil for anything else.
  func note(for reason: Stop) -> String? {
    guard let failed, failed.stop == reason else { return nil }
    switch failed {
    case .busy: return translated("ChatGPT is busy right now. Try again in a moment.")
    case .model: return translated("Your ChatGPT plan doesn’t include that model. Pick another one.")
    case .signedOut: return translated("ChatGPT is signed out. Sign in again in Settings, under Brain.")
    case .picture, .rejected, .offline, .cancelled, .unsafe: return nil
    default: return state.line()
    }
  }

  // MARK: Looking

  // For a settings or first-run screen. Sends nothing.
  func check(again: Bool = false) async {
    guard allowed else { return state = .signedOut }
    guard signing == nil, !leaving else { return }
    checks += 1
    let mine = checks
    let before = state
    found = mac.found()
    if again {
      problem = nil
      rest = nil
    }
    if before == .unknown { state = .checking }
    let next: State
    do {
      let kept = try await newest()
      next = standing(kept)
    } catch { next = .signedOut }
    guard mine == checks, signing == nil, !leaving else { return }
    // Only an answer, or the person who looks again, knows better than the last refusal.
    let holds = !again && next == .ready && [.usedUp, .notEligible].contains(before)
    state = holds ? before : next
  }

  private func standing(_ kept: ChatGPTRecord?) -> State {
    known = kept?.subject != nil
    guard let tokens = kept?.tokens, tokens.access != refused else {
      email = nil
      return .signedOut
    }
    email = kept?.email
    return tokens.mayUsePlan ? .ready : .noUse
  }

  /// What the keychain has. Another copy of Saga may have signed in, renewed or signed out.
  private func newest() async throws -> ChatGPTRecord? {
    let vault = mac.vault
    let kept = try await Task.detached(priority: .userInitiated) { try vault.read() }.value
    // A renewed login that the keychain didn't take is still the newest one.
    if let mine = record?.tokens, let theirs = kept?.tokens, record?.client == kept?.client,
      mine.saved > theirs.saved
    {
      return record
    }
    if let kept { recognise(kept) }
    record = kept
    return kept
  }
  /// Another account, or another workspace of the same one, starts without the yeses of the last.
  private func recognise(_ kept: ChatGPTRecord) {
    guard kept.tokens != nil, let client = kept.client, let subject = kept.subject else { return }
    let who = client + " " + subject
    guard who != seen else { return }
    seen = who
    mac.account(who)
  }
  private func keep(_ next: ChatGPTRecord) async throws {
    record = next
    let vault = mac.vault
    try await Task.detached(priority: .userInitiated) { try vault.write(next) }.value
  }

  // MARK: Signing in

  /// Opens OpenAI's page in the person's own browser and waits for them. True when it worked.
  @discardableResult
  func signIn(another: Bool = false) -> Task<Bool, Never> {
    if let signing { return signing }
    guard allowed, !leaving else { return Task { false } }
    problem = nil
    state = .signingIn
    let task = Task { @MainActor [weak self] () -> Bool in
      guard let self else { return false }
      var trouble: Trouble?
      do { try await self.register(another) } catch {
        trouble =
          switch error {
          case let known as Trouble: known
          case ChatGPTFailure.cancelled, is CancellationError: nil
          case ChatGPTFailure.offline, ChatGPTFailure.slow, ChatGPTFailure.busy: .offline
          default: .broken
          }
        self.signing = nil
        self.state = .checking
        await self.check(again: true)
        self.problem = trouble?.line
        return false
      }
      self.signing = nil
      self.refused = nil
      self.failed = nil
      self.rest = nil
      self.state = self.standing(self.record)
      self.mac.back()
      return self.state == .ready
    }
    signing = task
    return task
  }
  func cancelSignIn() { signing?.cancel() }

  private func register(_ another: Bool) async throws {
    var old: ChatGPTRecord
    do {
      old = try await newest() ?? ChatGPTRecord()
      // Kept before the first try, so this Mac never looks like two.
      try await keep(old)
    } catch { throw Trouble.keychain }
    let client = another ? nil : old.client
    let attempt = ChatGPTAttempt()
    // The door is open before anyone is sent to it.
    let door = try BrowserReturn(state: attempt.state, path: ChatGPTAddress.back)
    defer { door.close() }
    try Task.checkCancellation()
    guard
      mac.open(
        attempt.page(
          back: door.address, host: old.host, client: client, hint: old.tokens?.identity,
          asking: old.tokens?.mayUsePlan == false))
    else { throw Trouble.browser }
    let answer: BrowserReturn.Answer
    do { answer = try await door.wait(mac.patience) } catch ChatGPTFailure.slow { throw Trouble.late }
    if answer.error == "access_denied" { throw Trouble.declined }
    guard answer.error == nil, let code = answer.code, (1...4096).contains(code.utf8.count) else {
      throw Trouble.broken
    }
    let issued: String
    if let client {
      guard answer.client == nil || answer.client == client else { throw Trouble.stranger }
      issued = client
    } else {
      guard let fresh = answer.client, ChatGPTAddress.isClient(fresh) else { throw Trouble.broken }
      issued = fresh
    }
    // A first try that breaks off here goes on with the client it already got.
    if old.client == nil {
      old.client = issued
      do { try await keep(old) } catch { throw Trouble.keychain }
    }
    let (status, body) = try await mac.wire.send(
      Self.post(
        ChatGPTAddress.token,
        [
          ("grant_type", "authorization_code"), ("client_id", issued), ("code", code),
          ("code_verifier", attempt.verifier), ("redirect_uri", door.address),
          ("resource", ChatGPTAddress.resource),
        ]))
    guard status == 200 else {
      if Self.codes(body).contains("invalid_client") { await forgetClient(issued) }
      throw status >= 500 ? Trouble.offline : Trouble.broken
    }
    guard let tokens = Self.tokens(body, now: mac.now()) else { throw Trouble.broken }
    // From here on OpenAI keeps a session for Saga. If it can't be used, it is ended as well.
    var before: ChatGPTRecord?
    do {
      let list = try await mac.wire.send(Self.get(ChatGPTAddress.keys))
      guard list.status == 200 else { throw Trouble.offline }
      let person = try ChatGPTIdentity.check(
        tokens.identity, keys: list.body, client: issued, nonce: attempt.nonce, now: mac.now())
      if client != nil, let subject = old.subject, subject != person.subject { throw Trouble.stranger }
      // One that is being renewed right now would take the place of this one otherwise.
      if let refreshing { _ = try? await refreshing.value }
      try Task.checkCancellation()
      before = record
      var next = old
      next.client = issued
      next.subject = person.subject
      next.email = person.email
      next.tokens = tokens
      // Before anything can use the new login.
      recognise(next)
      do { try await keep(next) } catch {
        record = before
        throw Trouble.keychain
      }
    } catch {
      let send = mac.wire
      let end = Self.revoke(tokens.refresh, issued)
      Task.detached { _ = try? await send.send(end) }
      throw error
    }
    // The login from before isn't used any more.
    if let gone = before?.tokens?.refresh, let client = before?.client, gone != tokens.refresh {
      let send = mac.wire
      let end = Self.revoke(gone, client)
      Task.detached { _ = try? await send.send(end) }
    }
  }

  private func forgetClient(_ client: String) async {
    guard var next = record, next.client == client else { return }
    next.client = nil
    next.subject = nil
    next.tokens = nil
    try? await keep(next)
  }

  // MARK: Signing out

  enum Farewell { case done, untold, kept }
  /// Ends the session at OpenAI first, while Saga still can, and then forgets the login here.
  func signOut() async -> Farewell {
    guard !leaving else { return .kept }
    cancelSignIn()
    leaving = true
    defer { leaving = false }
    mac.signedOut()
    // One that is being renewed right now would come back otherwise.
    if let refreshing { _ = try? await refreshing.value }
    guard let old = try? await newest() ?? record else { return .kept }
    var told = old.tokens == nil
    if let tokens = old.tokens, let client = old.client {
      for wait in [0, 1, 2] where !told {
        if wait > 0 { try? await Task.sleep(for: mac.pause * wait) }
        let answer = try? await mac.wire.send(Self.revoke(tokens.refresh, client))
        told = answer?.status == 200
        if let status = answer?.status, status < 500 { break }
      }
    }
    var next = old
    next.tokens = nil
    next.email = nil
    do { try await keep(next) } catch {
      record = old
      return .kept
    }
    failed = nil
    refused = nil
    problem = nil
    rest = nil
    state = standing(next)
    return told ? .done : .untold
  }

  // MARK: The login that every question needs

  /// A login that is still good, renewed when it is about to end. `refused` is one that OpenAI just
  /// turned down.
  func access(instead refused: String? = nil) async throws -> String {
    guard allowed, !leaving else { throw ChatGPTFailure.signedOut }
    func good(_ tokens: ChatGPTRecord.Tokens?) -> String? {
      guard let tokens, tokens.access != refused,
        tokens.expires.timeIntervalSince(mac.now()) > 300
      else { return nil }
      return tokens.access
    }
    if refreshing == nil, good(record?.tokens) == nil {
      _ = try? await newest()
      // Somebody may have signed out in the meantime.
      guard !leaving else { throw ChatGPTFailure.signedOut }
    }
    if let tokens = record?.tokens, !tokens.mayUsePlan { throw ChatGPTFailure.noUse }
    if refreshing == nil, let access = good(record?.tokens) { return access }
    guard let old = record, let tokens = old.tokens, let client = old.client else {
      throw ChatGPTFailure.signedOut
    }
    // Everybody waits for the same one. It goes on when the question that needed it was stopped,
    // because the old login is over as soon as OpenAI made the new one.
    let work =
      refreshing
      ?? Task { @MainActor in
        defer { self.refreshing = nil }
        return try await self.renew(old, tokens, client)
      }
    refreshing = work
    let wait = Once<String>()
    Task { @MainActor in
      do { wait.finish(.success(try await work.value)) } catch { wait.finish(.failure(error)) }
    }
    return try await withTaskCancellationHandler {
      try await wait.value()
    } onCancel: {
      wait.finish(.failure(ChatGPTFailure.cancelled))
    }
  }

  private func renew(_ old: ChatGPTRecord, _ tokens: ChatGPTRecord.Tokens, _ client: String)
    async throws -> String
  {
    let (status, body) = try await mac.wire.send(
      Self.post(
        ChatGPTAddress.token,
        [
          ("grant_type", "refresh_token"), ("client_id", client), ("refresh_token", tokens.refresh),
          ("resource", ChatGPTAddress.resource),
        ]))
    guard status == 200 else {
      let codes = Set(Self.codes(body))
      if codes.contains("invalid_client") { await forgetClient(client) }
      guard !codes.isDisjoint(with: Self.over) else {
        // Busy, or something at OpenAI. The login may still be fine, so it stays.
        throw status == 429 || status >= 500 ? ChatGPTFailure.busy : .ended
      }
      // Another copy of Saga may have been a moment faster. Then its login is the good one.
      // It may still be on its way to the keychain.
      for wait in 0...2 {
        if wait > 0 { try? await Task.sleep(for: mac.pause) }
        if let kept = try? await newest(), kept.subject == old.subject, kept.client == client,
          let theirs = kept.tokens, theirs.saved > tokens.saved, theirs.mayUsePlan
        {
          return theirs.access
        }
      }
      await forgetTokens(old)
      throw ChatGPTFailure.signedOut
    }
    guard var next = Self.tokens(body, now: mac.now(), after: tokens) else {
      throw ChatGPTFailure.ended
    }
    if next.identity != tokens.identity {
      guard let note = ChatGPTIdentity.glance(next.identity, client: client, now: mac.now()),
        note.who.subject == old.subject
      else {
        await forgetTokens(old)
        throw ChatGPTFailure.signedOut
      }
      if !note.current { next.identity = tokens.identity }
    }
    next.saved = max(next.saved, tokens.saved.addingTimeInterval(0.001))
    var changed = old
    changed.tokens = next
    // Without the keychain it still works until Saga quits.
    try? await keep(changed)
    guard next.mayUsePlan else { throw ChatGPTFailure.noUse }
    return next.access
  }

  /// After these the login can't be renewed any more.
  private static let over: Set<String> = [
    "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
    "refresh_token_invalidated", "refresh_token_reused", "invalid_client",
  ]

  private func forgetTokens(_ old: ChatGPTRecord) async {
    var next = record ?? old
    // Another copy of Saga may have put a different login there since.
    guard next.tokens?.refresh == old.tokens?.refresh else { return }
    next.tokens = nil
    try? await keep(next)
    mac.signedOut()
  }

  // MARK: What the plan includes

  /// OpenAI's own list for this account, in OpenAI's order.
  func models() async throws -> [CatalogEntry] {
    do {
      var refused: String?
      while true {
        let access = try await access(instead: refused)
        let (status, body) = try await mac.wire.send(Self.get(ChatGPTAddress.models, access))
        if status == 401, refused == nil {
          refused = access
          continue
        }
        guard status == 200 else {
          if status == 401 { self.refused = access }
          throw ChatGPTFailure.reason(status: status, code: Self.codes(body).first)
        }
        let rows = try Self.entries(body, hiding: access)
        if state == .offline { state = .ready }
        return rows
      }
    } catch {
      let reason = Self.failure(error)
      show(reason)
      throw reason.stop
    }
  }

  static func entries(_ body: Data, hiding secret: String) throws -> [CatalogEntry] {
    guard let list = (try? JSONSerialization.jsonObject(with: body)) as? Payload,
      let rows = list["models"] as? [Payload], rows.count <= 2000
    else { throw ChatGPTFailure.unsafe }
    var seen = Set<String>()
    return rows.compactMap { row in
      guard row["visibility"] as? String == "list", let id = row["slug"] as? String,
        Provider.openAI.allows(id), !id.contains(secret), seen.insert(id).inserted
      else { return nil }
      let levels = (row["supported_reasoning_levels"] as? [Payload])?.compactMap { $0["effort"] as? String }
      let kinds = row["input_modalities"] as? [String]
      return CatalogEntry(
        id, support: kinds.map { $0.contains("image") ? .images : .text } ?? .unknown,
        efforts: levels.map { levels in
          ThinkingEffort.allCases.filter { $0 != .automatic && levels.contains($0.rawValue) }
        }, name: Catalog.shown(row["display_name"], excluding: secret))
    }
  }

  // MARK: How it went

  static func failure(_ error: Error) -> ChatGPTFailure {
    error is CancellationError || error as? Stop == .cancelled
      ? .cancelled : error as? ChatGPTFailure ?? .ended
  }

  private func show(_ reason: ChatGPTFailure) {
    guard signing == nil, !leaving else { return }
    switch reason {
    case .signedOut: state = .signedOut
    case .noUse: state = .noUse
    case .notEligible: state = .notEligible
    case .usedUp: state = .usedUp
    case .slow: state = .slow
    case .offline: state = .offline
    case .ended, .unsafe: state = .stopped
    case .busy, .model, .picture, .rejected, .cancelled: break
    }
  }
  func stopped(_ reason: ChatGPTFailure, refused: String? = nil) {
    if let refused { self.refused = refused }
    // OpenAI asks apps to pause after these. A call with captions would ask every few seconds.
    if [.usedUp, .notEligible].contains(reason) { rest = (reason, mac.now().addingTimeInterval(300)) }
    failed = reason
    show(reason)
  }
  func answered() {
    rest = nil
    failed = nil
    refused = nil
    if state != .ready, signing == nil, !leaving { state = .ready }
  }

  // MARK: What is sent

  private static func post(_ address: URL, _ fields: [(String, String)]) -> URLRequest {
    var request = get(address)
    request.httpMethod = "POST"
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(ChatGPTAddress.form(fields).utf8)
    return request
  }
  private static func get(_ address: URL, _ access: String? = nil) -> URLRequest {
    var request = URLRequest(
      url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
    request.httpShouldHandleCookies = false
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let access { request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization") }
    return request
  }
  private static func revoke(_ refresh: String, _ client: String) -> URLRequest {
    var request = post(
      ChatGPTAddress.revoke,
      [("token", refresh), ("token_type_hint", "refresh_token"), ("client_id", client)])
    // Somebody waits for this one, and it is tried again.
    request.timeoutInterval = 8
    return request
  }

  /// `after` is the login that was renewed. What the answer leaves out stays as it was.
  private static func tokens(
    _ body: Data, now: Date, after old: ChatGPTRecord.Tokens? = nil
  ) -> ChatGPTRecord.Tokens? {
    func secret(_ value: Any?) -> String? {
      guard let text = value as? String, (8...32768).contains(text.utf8.count),
        text.utf8.allSatisfy({ (33...126).contains($0) })
      else { return nil }
      return text
    }
    guard let fields = (try? JSONSerialization.jsonObject(with: body)) as? Payload,
      let access = secret(fields["access_token"]),
      let refresh = secret(fields["refresh_token"]) ?? old?.refresh,
      let identity = secret(fields["id_token"]) ?? old?.identity,
      (fields["token_type"] as? String)?.lowercased() == "bearer",
      let lasts = fields["expires_in"] as? NSNumber, CFGetTypeID(lasts) != CFBooleanGetTypeID(),
      (1...86_400).contains(lasts.doubleValue)
    else { return nil }
    let scopes = (fields["scope"] as? String).map { $0.split(separator: " ").map(String.init) }
    return .init(
      access: access, refresh: refresh, identity: identity, scopes: scopes ?? old?.scopes ?? [],
      expires: now.addingTimeInterval(lasts.doubleValue), saved: now)
  }

  /// Sign-in answers name what is wrong as text, the others inside an object.
  static func codes(_ body: Data) -> [String] {
    guard let fields = (try? JSONSerialization.jsonObject(with: body)) as? Payload else { return [] }
    let error = fields["error"] as? Payload
    return [error?["code"], fields["error"], fields["code"], error?["type"]].compactMap { $0 as? String }
  }
  static func param(_ body: Data) -> String? {
    (((try? JSONSerialization.jsonObject(with: body)) as? Payload)?["error"] as? Payload)?["param"]
      as? String
  }
}

// MARK: - For planning and pointing

@MainActor protocol ChatGPTAnswering: AnyObject {
  // The reply has the same shape as OpenAI's own API. Read it with ProviderAPI.chatGPTReply.
  // The login may have to be renewed first, so `allowed` is asked right before anything is sent.
  func ask(
    model: String, system: String, data: String, image: String?, options: TaskModelOptions?,
    jsonMode: Bool, allowed: () throws -> Void
  ) async throws -> Payload
  func close()
}

extension ChatGPTAnswering {
  /// One short answer about words. Asked once more without JSON mode for a model that doesn't know it.
  func reply(
    model: String, system: String, data: String, options: TaskModelOptions?,
    allowed: () throws -> Void
  ) async throws -> String {
    do {
      return try ProviderAPI.chatGPTReply(
        try await ask(
          model: model, system: system, data: data, image: nil, options: options, jsonMode: true,
          allowed: allowed))
    } catch let error as Stop where error == .providerRejected || error == .incompatible {
      try Task.checkCancellation()
      return try ProviderAPI.chatGPTReply(
        try await ask(
          model: model, system: system, data: data, image: nil, options: options, jsonMode: false,
          allowed: allowed))
    }
  }
}

@MainActor final class ChatGPTBrain: ChatGPTAnswering {
  typealias Maker = @MainActor () -> ChatGPTAnswering
  nonisolated static let make: Maker = { ChatGPTBrain() }

  private let plan: ChatGPTPlan
  private var running = [UUID: Task<(Int, Data, ChatGPTEvents), Error>]()
  private var closed = false

  init(_ plan: ChatGPTPlan? = nil) { self.plan = plan ?? .shared }
  deinit { running.values.forEach { $0.cancel() } }

  func close() {
    closed = true
    running.values.forEach { $0.cancel() }
    running.removeAll()
  }

  private struct Refused: Error { let why: Error }

  func ask(
    model: String, system: String, data: String, image: String?, options: TaskModelOptions?,
    jsonMode: Bool, allowed: () throws -> Void
  ) async throws -> Payload {
    guard !closed else { throw Stop.cancelled }
    guard plan.allowed else { throw Stop.notConfigured }
    if let why = plan.resting { throw why.stop }
    var refused: String?
    do {
      while true {
        let access = try await plan.access(instead: refused)
        guard !closed, !Task.isCancelled else { throw ChatGPTFailure.cancelled }
        let request: URLRequest
        do {
          try allowed()
          request = try ProviderAPI.chatGPTRequest(
            access, model: model, system: system, data: data, image: image, options: options,
            jsonMode: jsonMode)
        } catch { throw Refused(why: error) }
        let (status, body, heard) = try await send(request, pictured: image != nil)
        guard !closed, !Task.isCancelled else { throw ChatGPTFailure.cancelled }
        if status == 200 {
          if let answer = heard.answer {
            plan.answered()
            return answer
          }
          throw heard.failure ?? .ended
        }
        // It ended early. Renew it once, and ask again.
        if status == 401, refused == nil {
          refused = access
          continue
        }
        if status == 401 { refused = access }
        throw ChatGPTFailure.reason(
          status: status, code: ChatGPTPlan.codes(body).first, param: ChatGPTPlan.param(body),
          pictured: image != nil)
      }
    } catch let refused as Refused {
      throw refused.why
    } catch {
      let reason = closed || Task.isCancelled ? .cancelled : ChatGPTPlan.failure(error)
      plan.stopped(reason, refused: reason == .signedOut ? refused : nil)
      throw reason.stop
    }
  }

  private func send(_ request: URLRequest, pictured: Bool) async throws -> (Int, Data, ChatGPTEvents) {
    let wire = plan.wire
    let id = UUID()
    let work = Task.detached(priority: .userInitiated) { () -> (Int, Data, ChatGPTEvents) in
      var events = ChatGPTEvents(pictured: pictured)
      let (status, body) = try await wire.stream(request) { events.take($0) }
      // The last event can come without the empty line that closes it.
      events.end()
      return (status, body, events)
    }
    running[id] = work
    defer { running[id] = nil }
    return try await withTaskCancellationHandler {
      try await work.value
    } onCancel: {
      work.cancel()
    }
  }
}

extension Preferences {
  /// The better words for a task that stopped because of the plan that thinks. Nil for a key.
  func planNote(for reason: Stop) -> String? {
    isClaudeTask
      ? ClaudePlan.shared.note(for: reason)
      : isChatGPTTask ? ChatGPTPlan.shared.note(for: reason) : nil
  }
}

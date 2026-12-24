import AppKit
import CryptoKit
import Foundation
import Security

// A Saga account is an email address and nothing more. Nobody needs one, and nothing in Saga waits
// for it. What Saga says, sees, remembers and which keys it holds never go to this server.

/// Where the account server is. Written down here, so nothing that comes back can choose another.
enum AccountPlace: String {
  case live
  /// The server on the developer's own Mac, for trying it out.
  case local

  var root: String {
    switch self {
    case .live: "https://id.heysaga.app"
    case .local: "http://127.0.0.1:8787"
    }
  }
  func page(_ path: String) -> URL { URL(string: root + path)! }

  /// Nil in a build without accounts. Then nothing about them is shown, read or sent.
  static let here = (Bundle.main.object(forInfoDictionaryKey: "SagaAccounts") as? String)
    .flatMap(AccountPlace.init)

  /// Google's button waits until Google knows this Saga. The server on this Mac only pretends.
  var google: Bool {
    self == .local || Bundle.main.object(forInfoDictionaryKey: "SagaGoogle") as? Bool == true
  }
}

/// What the server knows about somebody.
struct AccountOwner: Codable, Equatable {
  var email: String
  var google: Bool
  var byCode: Bool
  /// They asked for an email when there is a new version.
  var news: Bool

  init(email: String, google: Bool = false, byCode: Bool = false, news: Bool = false) {
    self.email = email
    self.google = google
    self.byCode = byCode
    self.news = news
  }
  init?(_ me: Any?) {
    guard let me = me as? Payload, let email = me["email"] as? String, EmailAddress.shows(email),
      let news = me["release_emails"] as? Bool, let ways = me["signs_in_with"] as? [String]
    else { return nil }
    self.init(email: email, google: ways.contains("google"), byCode: ways.contains("email"), news: news)
  }

  var how: String {
    switch (google, byCode) {
    case (true, true): translated("Signed in with Google or an email code")
    case (true, false): translated("Signed in with Google")
    default: translated("Signed in with an email code")
    }
  }
}

enum EmailAddress {
  static func clean(_ typed: String) -> String? {
    let address = typed.trimmingCharacters(in: .whitespaces)
    let parts = address.split(separator: "@", omittingEmptySubsequences: false)
    guard address.utf8.count <= 254, parts.count == 2, parts[0].utf8.count <= 64,
      parts[0].wholeMatch(of: /[a-zA-Z0-9_%+'-]+(?:\.[a-zA-Z0-9_%+'-]+)*/) != nil,
      parts[1].wholeMatch(of: /(?:[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?\.)+[a-zA-Z]{2,63}/)
        != nil
    else { return nil }
    return address
  }

  /// Safe to put on the screen: one plain line that looks like an address.
  static func shows(_ text: String) -> Bool {
    text.contains("@") && text.utf8.count <= 254
      && text.unicodeScalars.allSatisfy { (33...126).contains($0.value) }
  }

  private static let slips = [
    "gmial.com": "gmail.com", "gmal.com": "gmail.com", "gamil.com": "gmail.com",
    "gmai.com": "gmail.com", "gnail.com": "gmail.com", "gmail.con": "gmail.com",
    "gmail.co": "gmail.com", "hotnail.com": "hotmail.com", "hotmial.com": "hotmail.com",
    "hotmail.con": "hotmail.com", "outlok.com": "outlook.com", "outlook.con": "outlook.com",
    "iclod.com": "icloud.com", "icloud.con": "icloud.com", "yaho.com": "yahoo.com",
    "yahoo.con": "yahoo.com",
  ]
  /// The likely spelling, only ever suggested.
  static func likely(_ address: String) -> String? {
    let parts = address.split(separator: "@")
    guard parts.count == 2, let better = slips[parts[1].lowercased()] else { return nil }
    return parts[0] + "@" + better
  }
}

/// What belongs to one try to sign in, and to no other.
struct AccountAttempt: Equatable {
  let state = ChatGPTAttempt.secret()
  let verifier = ChatGPTAttempt.secret()
  var challenge: String { Data(SHA256.hash(data: Data(verifier.utf8))).base64URL }
}

// MARK: - What stays on this Mac

struct AccountRecord: Codable, Equatable {
  var session: String
  var owner: AccountOwner
}

protocol AccountVault: Sendable {
  func read() throws -> AccountRecord?
  func write(_ record: AccountRecord) throws
  func remove() throws
}

/// One entry in the login keychain. A trial server gets an entry of its own.
struct AccountKeychain: AccountVault {
  let place: AccountPlace

  private func query() -> [CFString: Any] {
    RealData.openingKeys()
    return [
      kSecClass: kSecClassGenericPassword, kSecAttrService: "com.realaman90.saga.account",
      kSecAttrAccount: place.rawValue, kSecAttrSynchronizable: false,
    ]
  }
  func read() throws -> AccountRecord? {
    var options = query()
    options[kSecReturnData] = true
    options[kSecMatchLimit] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(options as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data else { throw AccountFailure.keychain }
    // From another version, or damaged. Signing in once more puts it right.
    return try? JSONDecoder().decode(AccountRecord.self, from: data)
  }
  func write(_ record: AccountRecord) throws {
    var entry = query()
    let payload: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(record)]
    var status = SecItemUpdate(entry as CFDictionary, payload as CFDictionary)
    if status == errSecItemNotFound {
      entry[kSecAttrLabel] = "Saga · Account"
      entry.merge(payload) { _, new in new }
      status = SecItemAdd(entry as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw AccountFailure.keychain }
  }
  func remove() throws {
    let status = SecItemDelete(query() as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw AccountFailure.keychain
    }
  }
}

// MARK: - What the server says

enum AccountFailure: Error, Equatable {
  case wrongCode(left: Int?), oldCode, tooMany, address, signedOut, later, paused
  case googleOff, noEmail, notThrough, browser, keychain, offline, broken, cancelled

  init(status: Int, _ reply: Payload) {
    self =
      switch (status, reply["error"] as? String) {
      case (400, "wrong_code"): .wrongCode(left: reply["tries_left"] as? Int)
      case (400, "code_expired"): .oldCode
      case (400, "too_many_tries"): .tooMany
      case (400, "invalid_request"): .address
      // Only in the server's own words. A hotel's network page can also answer 401.
      case (401, "signed_out"): .signedOut
      case (429, _): .later
      case (503, "paused"): .paused
      case (500..., _): .offline
      default: .broken
      }
  }
  /// What the browser brings back instead of a code.
  init(browser error: String?) {
    self =
      switch error {
      case "paused": .paused
      case "google_off": .googleOff
      case "google_no_email": .noEmail
      case "try_later": .later
      default: .notThrough
      }
  }

  var line: String? {
    switch self {
    case .wrongCode(let left):
      switch left {
      case 1: translated("That code isn’t right. One more try.")
      case .some(let left): translated("That code isn’t right. \(left) tries left.")
      case nil: translated("That code isn’t right.")
      }
    case .address: translated("Check the address. Something in it isn’t right.")
    case .signedOut: translated("You’re signed out now. Sign in again whenever you like.")
    case .later: translated("That was a lot of tries. Give it a while, then try again.")
    case .paused: translated("New sign-ins are off right now. I work the same without one.")
    case .googleOff: translated("Google isn’t available right now. Use your email.")
    case .noEmail: translated("Google didn’t share an email address. Use your email instead.")
    case .browser: translated("I couldn’t open your browser.")
    case .keychain: translated("I couldn’t use this Mac’s keychain. Is it unlocked?")
    case .offline: translated("I can’t get through right now. Signing in can wait.")
    case .broken: translated("That didn’t work. Try again.")
    case .oldCode, .tooMany, .notThrough, .cancelled: nil
    }
  }
}

// MARK: - The account, for any screen to show

@MainActor final class SagaAccount: ObservableObject {
  enum Step: Equatable {
    /// Nothing has been looked up yet, or the keychain didn't open.
    case unknown, locked
    case out, browser, notThrough
    case email, code, codeOld, codeSpent
    case signedIn
    /// Deleted just now. The address is shown once more, crossed out.
    case gone(String)
  }
  enum Card: Equatable { case delete, notDeleted }

  // What is touched outside of Saga, so tests never reach the real browser, keychain or server.
  struct Mac {
    var open: @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
    /// The person was in the browser. Bring them back to where they started.
    var back: @MainActor () -> Void = { Front.come() }
    var wire: ChatGPTWire = ChatGPTNetwork()
    var vault: AccountVault
    var now: @Sendable () -> Date = { Date() }
    var patience = Duration.seconds(600)
    /// The emails come in the language Saga is in.
    var language = SagaLanguage.code
  }

  static let shared = SagaAccount(AccountPlace.here)
  static let consent = "saga-release-emails-v1"
  /// The server sends one code a minute to an address, and says nothing about the others.
  static let pause: TimeInterval = 60

  /// False in a build without accounts.
  var offered: Bool { place != nil }
  /// Whether Google is a way in at all. Without it, email is the one big button.
  let hasGoogle: Bool
  @Published private(set) var step = Step.unknown
  @Published private(set) var owner: AccountOwner?
  /// What went wrong, in one line.
  @Published private(set) var line: String?
  @Published private(set) var busy = false
  /// Asks one thing over the page.
  @Published private(set) var card: Card?
  @Published private(set) var googleOff = false
  /// The address that was typed, or the one Google gave.
  @Published var address = "" {
    didSet { if address != oldValue, step == .email { (line, guess) = (nil, nil) } }
  }
  /// "Did you mean …?"
  @Published private(set) var guess: String?
  /// Google asked for a code as well, because it can't promise whose address it is now.
  @Published private(set) var toBeSure = false
  /// Goes up with every wrong code, so the boxes empty themselves.
  @Published private(set) var wrong = 0
  /// Signed in just now.
  @Published private(set) var welcome = false
  /// When another code can be sent.
  @Published private(set) var again: Date?

  private let place: AccountPlace?
  private let mac: Mac
  private var session: String?
  private var attempt = AccountAttempt()
  private var page: URL?
  private var work: Task<Void, Never>?
  private var turn = 0
  private let keyring = DispatchQueue(label: "com.realaman90.saga.account.keys", qos: .userInitiated)
  /// Until the one thing that is going on is done.
  func rest() async { await work?.value }

  init(_ place: AccountPlace?, _ mac: Mac? = nil, google: Bool? = nil) {
    self.place = place
    hasGoogle = google ?? place?.google ?? false
    self.mac = mac ?? Mac(vault: AccountKeychain(place: place ?? .live))
  }

  // MARK: Coming and going

  /// The page about the account is open. Before that, nothing is read or sent.
  func arrive() {
    guard offered, work == nil else { return }
    switch step {
    case .unknown, .locked:
      begin { [self] mine in
        let kept = try await keys { try $0.read() }
        try still(mine)
        guard let kept else { return step = .out }
        session = kept.session
        owner = kept.owner
        step = .signedIn
        busy = false
        try await refresh(mine)
      }
    case .signedIn: begin(quiet: true) { [self] mine in try await refresh(mine) }
    case .out:
      // Google may be back by now.
      if googleOff { (googleOff, line) = (false, nil) }
    default: break
    }
  }

  /// Looks in the keychain and says what it found, without waiting for the server.
  func known() async -> Step {
    arrive()
    for await found in $step.values where found != .unknown { return found }
    return step
  }

  /// The window closed. Somebody who went to read the email comes back to the same code.
  func close() {
    card = nil
    welcome = false
    // On the way to the browser, or waiting for it.
    if work != nil, [.out, .notThrough, .browser].contains(step) { cancel() }
    if case .gone = step { step = .out }
  }

  /// Keeps what is shown when the server can't be reached. Only a real "signed out" ends it.
  private func refresh(_ mine: Int) async throws {
    do {
      let fresh = try await ask("GET", "/me", signed: true).reply
      try still(mine)
      guard let now = AccountOwner(fresh), now != owner else { return }
      await keep(now)
    } catch AccountFailure.signedOut { throw AccountFailure.signedOut } catch {}
  }

  // MARK: Google

  func google() {
    guard let place, hasGoogle else { return }
    begin { [self] mine in
      let health = try await ask("GET", "/health").reply
      try still(mine)
      guard health["service"] as? String == "saga-accounts" else { throw AccountFailure.offline }
      guard health["accepting"] as? Bool == true else { throw AccountFailure.paused }
      guard health["google"] as? Bool == true else { throw AccountFailure.googleOff }
      let attempt = AccountAttempt()
      self.attempt = attempt
      // The door is open before anyone is sent to it.
      let door: BrowserReturn
      do {
        door = try BrowserReturn(state: attempt.state, path: "/saga/signed-in", goesOn: true)
      } catch { throw AccountFailure.broken }
      // Whatever happens, a browser that came back hears how it went.
      var last = "/google/done?unfinished"
      var cameBack = false
      defer {
        door.goOn(to: place.page(last))
        door.close()
        if cameBack, mine == turn { mac.back() }
      }
      var way = URLComponents(url: place.page("/google/start"), resolvingAgainstBaseURL: false)!
      way.queryItems = [
        URLQueryItem(name: "challenge", value: attempt.challenge),
        URLQueryItem(name: "port", value: String(door.port)),
        URLQueryItem(name: "state", value: attempt.state),
      ]
      try still(mine)
      guard mac.open(way.url!) else { throw AccountFailure.browser }
      page = way.url
      step = .browser
      busy = false
      let answer: BrowserReturn.Answer
      do { answer = try await door.wait(mac.patience) } catch ChatGPTFailure.cancelled {
        throw AccountFailure.cancelled
      } catch { throw AccountFailure.notThrough }
      cameBack = true
      try still(mine)
      busy = true
      guard let code = answer.code, code.wholeMatch(of: /[A-Za-z0-9_-]{16,128}/) != nil else {
        throw AccountFailure(browser: answer.error)
      }
      let (status, reply) = try await ask(
        "POST", "/session",
        ["code": code, "verifier": attempt.verifier, "language": mac.language])
      if status == 202 {
        try still(mine)
        guard let email = reply["email"] as? String, EmailAddress.shows(email) else {
          throw AccountFailure.broken
        }
        address = email
        toBeSure = true
        again = mac.now().addingTimeInterval(Self.pause)
        step = .code
        return
      }
      try await adopt(reply, mine)
      last = "/google/done"
    }
  }
  /// The tab got lost. The same page works again.
  func openAgain() {
    guard step == .browser, let page else { return }
    line = mac.open(page) ? nil : AccountFailure.browser.line
  }

  // MARK: Email

  func email() {
    begin { [self] _ in
      toBeSure = false
      guess = nil
      step = .email
    }
  }

  /// `meant` is the suggested spelling, when somebody took it.
  func sendCode(meant: String? = nil) {
    guard !busy else { return }
    if let meant { address = meant }
    guard let clean = EmailAddress.clean(address) else {
      line = translated("That doesn’t look like an email address yet.")
      return
    }
    // Suggested once. Sending the same address again sends it as it is.
    if guess == nil, let better = EmailAddress.likely(clean) {
      guess = better
      return
    }
    address = clean
    attempt = AccountAttempt()
    askForCode()
  }
  /// The same try, with a new code.
  func sendAgain() {
    guard again.map({ $0 <= mac.now() }) != false else { return }
    askForCode()
  }
  private func askForCode() {
    // What is typed meanwhile doesn't change where the code goes.
    let email = address
    begin { [self] mine in
      _ = try await ask("POST", "/email/start", ["email": email, "challenge": attempt.challenge])
      try still(mine)
      address = email
      again = mac.now().addingTimeInterval(Self.pause)
      guess = nil
      step = .code
    }
  }

  func check(_ code: String) {
    guard step == .code, !busy, code.wholeMatch(of: /[0-9]{6}/) != nil else { return }
    begin { [self] mine in
      let sent = [
        "email": address, "code": code, "verifier": attempt.verifier, "language": mac.language,
      ]
      try await adopt(try await ask("POST", "/email/check", sent).reply, mine)
    }
  }

  /// Back to the start. What was going on stops, and a late answer changes nothing.
  func cancel() {
    work?.cancel()
    work = nil
    turn += 1
    busy = false
    line = nil
    guess = nil
    page = nil
    step = owner == nil ? .out : .signedIn
  }

  // MARK: Signed in

  func setNews(_ on: Bool) {
    guard let owner, owner.news != on else { return }
    begin { [self] mine in
      let choice: Payload = on
        ? ["release_emails": true, "consent": Self.consent, "language": mac.language]
        : ["release_emails": false]
      do {
        guard let now = AccountOwner(try await ask("PATCH", "/me", choice, signed: true).reply) else {
          throw AccountFailure.broken
        }
        try still(mine)
        await keep(now)
      } catch AccountFailure.offline {
        // It may have arrived all the same. Then the switch has to show it.
        try await refresh(mine)
        if self.owner?.news != on { throw AccountFailure.offline }
      }
    }
  }

  /// The key leaves this Mac, also when the server can't be told. There it ends by itself.
  func signOut() {
    guard let key = session else { return }
    begin { [self] _ in
      var ended = true
      do { _ = try await ask("DELETE", "/session", signed: true, wait: 8) } catch {
        ended = (error as? AccountFailure) == .signedOut
      }
      // A key that still works must not be left behind unseen.
      do { try await remove(key) } catch where ended {}
      if session == key { signedOut() }
    }
  }

  func askToDelete() { if step == .signedIn, !busy { card = .delete } }
  func dismissCard() { if !busy { card = nil } }
  func delete() {
    guard card == .delete, let owner, let key = session else { return }
    begin { [self] _ in
      do { _ = try await ask("DELETE", "/me", signed: true) } catch AccountFailure.signedOut {
        throw AccountFailure.signedOut
      } catch AccountFailure.cancelled { throw AccountFailure.cancelled } catch {
        // It may have arrived all the same, so nothing is claimed either way.
        card = .notDeleted
        return
      }
      card = nil
      // If the keychain keeps the key, it opens nothing any more.
      try? await remove(key)
      guard session == key else { return }
      signedOut()
      step = .gone(owner.email)
    }
  }
  func done() { if case .gone = step { step = .out } }

  // MARK: One thing at a time

  private func begin(quiet: Bool = false, _ job: @escaping @MainActor (Int) async throws -> Void) {
    work?.cancel()
    turn += 1
    let mine = turn
    if !quiet { (busy, line, welcome) = (true, nil, false) }
    work = Task { @MainActor [weak self] in
      var trouble: Error?
      do { try await job(mine) } catch { trouble = error }
      guard let self, mine == self.turn else { return }
      if let trouble { await self.explain(trouble as? AccountFailure ?? .cancelled) }
      guard mine == self.turn else { return }
      self.busy = false
      self.work = nil
    }
  }

  /// Somebody pressed Cancel, or started something else, while an answer was on its way.
  private func still(_ mine: Int) throws {
    guard mine == turn else { throw AccountFailure.cancelled }
  }

  private func explain(_ failure: AccountFailure) async {
    line = failure == .offline && owner != nil
      ? translated("I can’t get through right now. Try that again in a bit.") : failure.line
    switch failure {
    case .wrongCode: wrong += 1
    case .oldCode: step = step == .browser ? .notThrough : .codeOld
    case .tooMany: step = .codeSpent
    case .notThrough: step = .notThrough
    case .googleOff:
      googleOff = true
      step = .out
    case .signedOut:
      // First what is on the screen, so nobody can press something that is already over.
      let key = session
      card = nil
      signedOut()
      if let key { try? await remove(key) }
    case .keychain where step == .unknown: step = .locked
    default: if step == .browser { step = failure == .broken ? .notThrough : .out }
    }
  }

  // MARK: The session

  private func adopt(_ reply: Payload, _ mine: Int) async throws {
    guard let key = reply["session"] as? String, key.wholeMatch(of: /[A-Za-z0-9_-]{65}/) != nil else {
      throw AccountFailure.broken
    }
    guard let now = AccountOwner(reply["me"]) else {
      end(key)
      throw AccountFailure.broken
    }
    // Nothing here changes until the key is safe and still wanted.
    var before: AccountRecord?
    do {
      try still(mine)
      before = try await keys { vault in
        let before = try vault.read()
        try vault.write(AccountRecord(session: key, owner: now))
        return before
      }
      try still(mine)
    } catch {
      // The server opened a session that nobody will use.
      end(key)
      if let before { end(before.session) }
      try? await remove(key)
      throw error
    }
    // One that couldn't be read earlier, and now has no place to live.
    if let before { end(before.session) }
    session = key
    owner = now
    toBeSure = false
    again = nil
    page = nil
    address = ""
    attempt = AccountAttempt()
    welcome = true
    step = .signedIn
  }

  /// What the server said is what counts. The copy on this Mac is only for the next time.
  private func keep(_ now: AccountOwner) async {
    guard let session else { return }
    owner = now
    _ = try? await keys { vault in
      guard try vault.read()?.session == session else { return }
      try vault.write(AccountRecord(session: session, owner: now))
    }
  }
  private func signedOut() {
    session = nil
    owner = nil
    step = .out
  }
  /// Never takes away the key of somebody who signed in since.
  private func remove(_ key: String) async throws {
    try await keys { vault in if try vault.read()?.session == key { try vault.remove() } }
  }
  /// The keychain can be slow. This keeps the screen moving and takes one thing after the other, in
  /// the order they were asked for.
  private func keys<Found: Sendable>(
    _ job: @escaping @Sendable (AccountVault) throws -> Found
  ) async throws -> Found {
    let vault = mac.vault
    return try await withCheckedThrowingContinuation { found in
      keyring.async {
        found.resume(with: Result { try job(vault) }.mapError { _ in AccountFailure.keychain })
      }
    }
  }
  private func end(_ key: String) {
    guard let place else { return }
    let wire = mac.wire
    let bye = Self.request(place, "DELETE", "/session", key: key)
    Task.detached { _ = try? await wire.send(bye) }
  }

  private func ask(
    _ method: String, _ path: String, _ fields: Payload? = nil, signed: Bool = false,
    wait: TimeInterval = 20
  ) async throws -> (status: Int, reply: Payload) {
    guard let place else { throw AccountFailure.offline }
    if signed, session == nil { throw AccountFailure.signedOut }
    let answer: (status: Int, body: Data)
    let request = Self.request(place, method, path, fields, key: signed ? session : nil, wait: wait)
    let wire = mac.wire
    do {
      // Something that changes the account is always heard to the end, also after Cancel. A session
      // that was opened just then can only be ended by somebody who knows about it.
      answer = method == "GET"
        ? try await wire.send(request) : try await Task.detached { try await wire.send(request) }.value
    } catch {
      throw error is CancellationError || (error as? ChatGPTFailure) == .cancelled
        ? AccountFailure.cancelled : .offline
    }
    let reply = (try? JSONSerialization.jsonObject(with: answer.body)) as? Payload ?? [:]
    guard (200...299).contains(answer.status) else {
      throw AccountFailure(status: answer.status, reply)
    }
    return (answer.status, reply)
  }

  static func request(
    _ place: AccountPlace, _ method: String, _ path: String, _ fields: Payload? = nil,
    key: String? = nil, wait: TimeInterval = 20
  ) -> URLRequest {
    var request = URLRequest(
      url: place.page(path), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: wait)
    request.httpMethod = method
    request.httpShouldHandleCookies = false
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    if let key { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
    if let fields {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try? JSONSerialization.data(withJSONObject: fields)
    }
    return request
  }
}

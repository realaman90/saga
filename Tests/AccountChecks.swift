import AppKit
import Combine
import CryptoKit
import SwiftUI

// A made-up account server, keychain and browser. Only `--accounts-live` talks to a real server, the
// account server running on this Mac with a pretend Google.

/// Answers like the account server does, and writes down everything it was asked.
final class FakeAccounts: ChatGPTWire, @unchecked Sendable {
  struct Call {
    let method: String
    let address: String
    let fields: Payload
    let bearer: String?
    let headers: [String: String]
    var route: String { method + " " + URL(string: address)!.path }
  }
  private let lock = NSLock()
  private var all = [Call]()
  var calls: [Call] { lock.withLock { all } }
  func calls(_ route: String) -> [Call] { calls.filter { $0.route == route } }
  static let key = String(repeating: "k", count: 65)
  var me: Payload = [
    "email": "ada@saga.example", "plan": "free", "release_emails": false, "signs_in_with": ["google"],
  ]
  /// The session the next sign-in gets.
  var issues = FakeAccounts.key
  /// Something other than the usual answer.
  var instead: (Call) throws -> (Int, Payload)? = { _ in nil }
  var delay = Duration.zero
  /// An answer that was already on its way when somebody pressed Cancel.
  var late = false

  func send(_ request: URLRequest) async throws -> (status: Int, body: Data) {
    let body = request.httpBody ?? Data()
    let call = Call(
      method: request.httpMethod!, address: request.url!.absoluteString,
      fields: (try? JSONSerialization.jsonObject(with: body)) as? Payload ?? [:],
      bearer: request.value(forHTTPHeaderField: "Authorization"),
      headers: request.allHTTPHeaderFields ?? [:])
    lock.withLock { all.append(call) }
    precondition(!request.httpShouldHandleCookies)
    if late {
      let wait = delay
      await Task.detached { try? await Task.sleep(for: wait) }.value
    } else if delay > .zero {
      do { try await Task.sleep(for: delay) } catch { throw ChatGPTFailure.cancelled }
    }
    if let (status, fields) = try instead(call) { return (status, FakeOpenAI.json(fields)) }
    let answer: (Int, Payload) =
      switch call.route {
      case "GET /health": (200, ["service": "saga-accounts", "accepting": true, "google": true])
      case "POST /email/start": (202, ["status": "check_email"])
      case "POST /email/check", "POST /session": (200, ["session": issues, "me": me])
      case "GET /me": (200, me)
      case "PATCH /me":
        {
          me["release_emails"] = call.fields["release_emails"]
          return (200, me)
        }()
      case "DELETE /session": (200, ["status": "signed_out"])
      case "DELETE /me": (200, ["status": "deleted"])
      default: (404, ["error": "not_found"])
      }
    return (answer.0, FakeOpenAI.json(answer.1))
  }
  func stream(_ request: URLRequest, line: (Data) throws -> Bool) async throws -> (status: Int, body: Data) {
    preconditionFailure("nothing here is streamed")
  }
}

final class FakeAccountVault: AccountVault, @unchecked Sendable {
  private let lock = NSLock()
  private var kept: AccountRecord?
  var record: AccountRecord? {
    get { lock.withLock { kept } }
    set { lock.withLock { kept = newValue } }
  }
  var locked = false
  /// A keychain that takes its time over changes.
  var slow: TimeInterval = 0
  /// The Mac asks for a password before it opens.
  var waits: TimeInterval = 0
  func read() throws -> AccountRecord? {
    if waits > 0 { Thread.sleep(forTimeInterval: waits) }
    guard !locked else { throw AccountFailure.keychain }
    return record
  }
  func write(_ new: AccountRecord) throws {
    guard !locked else { throw AccountFailure.keychain }
    if slow > 0 { Thread.sleep(forTimeInterval: slow) }
    record = new
  }
  func remove() throws {
    guard !locked else { throw AccountFailure.keychain }
    if slow > 0 { Thread.sleep(forTimeInterval: slow) }
    record = nil
  }
}

@MainActor final class AccountStand {
  let server = FakeAccounts()
  let vault = FakeAccountVault()
  var opened = [URL]()
  var opens = true
  var returned = 0
  /// What the browser does with the page it is given.
  var browser: ((URL) -> Void)?
  nonisolated(unsafe) var clock = Date(timeIntervalSince1970: 1_798_000_000)
  private let google: Bool
  private(set) lazy var account = make(google: google)
  init(google: Bool = true) { self.google = google }

  func make(
    _ place: AccountPlace? = .live, patience: Duration = .seconds(20), google: Bool = true
  ) -> SagaAccount {
    SagaAccount(
      place,
      .init(
        open: { [unowned self] page in
          opened.append(page)
          browser?(page)
          return opens
        }, back: { [unowned self] in returned += 1 }, wire: server, vault: vault,
        now: { [unowned self] in clock }, patience: patience,
        language: "fi"), google: google)
  }
  static let ada = AccountRecord(
    session: FakeAccounts.key, owner: AccountOwner(email: "ada@saga.example", google: true))

  static func asked(_ page: URL) -> [String: String] {
    let items = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
  }
  /// Comes back to Saga the way the server sends the browser, and says where it was sent next.
  static func comeBack(_ page: URL, _ fields: [String: String], state: String? = nil) async throws
    -> (status: Int, next: String?)
  {
    let asked = asked(page)
    var back = URLComponents(string: "http://127.0.0.1:\(asked["port"]!)/saga/signed-in")!
    back.queryItems = [URLQueryItem(name: "state", value: state ?? asked["state"])]
      + fields.map { URLQueryItem(name: $0.key, value: $0.value) }
    let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let (_, answer) = try await session.data(from: back.url!)
    let http = answer as! HTTPURLResponse
    return (http.statusCode, http.value(forHTTPHeaderField: "Location"))
  }
}

extension NativeChecks {
  @MainActor static func accountChecks() async throws {
    try await accountOff()
    try await accountHello()
    try accountToTheFront()
    try await accountComesBack()
    try await accountByEmail()
    try await accountByGoogle()
    try await accountWithoutGoogle()
    try await accountInterrupted()
    try await accountChoices()
    try accountWords()
    print("Your Saga account: Google, email codes, staying in, signing out and deleting passed.")
  }

  // MARK: Before anything

  @MainActor private static func accountOff() async throws {
    // A build without accounts, which is every build until its server is live.
    try require(AccountPlace.here == nil && !SagaAccount.shared.offered)
    let stand = AccountStand()
    let off = stand.make(nil)
    off.arrive()
    off.google()
    await off.rest()
    try require(off.step == .unknown && stand.server.calls.isEmpty && stand.opened.isEmpty)
    // Making one reads and sends nothing. Only opening its page does.
    let account = stand.account
    try require(account.step == .unknown && account.offered)
    account.arrive()
    await account.rest()
    try require(account.step == .out && account.owner == nil && stand.server.calls.isEmpty)
  }

  /// After the browser Saga opens itself, because macOS ignores an app that only asks to be in front.
  @MainActor private static func accountToTheFront() throws {
    let really = Front.open
    defer { Front.open = really }
    var opened = [URL]()
    Front.open = { opened.append($0) }
    try require(!Front.openedItself())
    SagaAccount.Mac(vault: FakeAccountVault()).back()
    ChatGPTPlan.Mac().back()
    try require(opened == [Bundle.main.bundleURL, Bundle.main.bundleURL])
    // It answers for one opening. The next one is somebody who clicked the icon.
    try require(Front.openedItself() && !Front.openedItself())
    Front.come()
    try require(!Front.openedItself(now: Date().addingTimeInterval(6)) && opened.count == 3)

    // The window they left comes back as it was, and nothing opens that wasn't there.
    let setup = Setup(welcome: Welcome(account: AccountStand().account, defaults: .forTest()) { _ in })
    setup.section = .account
    setup.comeBack()
    try require(!setup.window.isVisible && setup.section == .account)
  }

  /// The window at the first start: who sees it, how they leave it, and what comes after.
  @MainActor private static func accountHello() async throws {
    let kept = UserDefaults.forTest()
    var stand = AccountStand()
    var shown = 0
    var after = [String]()
    func hello(_ account: SagaAccount) -> Welcome {
      Welcome(account: account, defaults: kept) { _ in shown += 1 }
    }
    func seen() -> Bool { kept.bool(forKey: Welcome.seen) }

    // Without accounts everything goes on at once, as it always did.
    hello(stand.make(nil)).greet { after.append("off") }
    try require(after == ["off"] && shown == 0 && !seen())

    // Somebody new is asked first. Nothing goes on before they choose.
    var welcome = hello(stand.account)
    welcome.greet { after.append("new") }
    await settle { welcome.window != nil }
    try require(shown == 1 && after == ["off"] && !seen() && stand.account.step == .out)
    try require(stand.server.calls.isEmpty)
    // Settings and the permissions wait for it. The window comes forward and says so.
    let setup = Setup(welcome: welcome)
    setup.showGuide()
    setup.show()
    try require(shown == 3 && setup.wanted != nil && !setup.window.isVisible && after == ["off"])
    // Coming back from the email with a code asks for nothing else.
    try require(welcome.comesFirst() && shown == 4 && after == ["off"])
    // Closing the window is going on without an account.
    welcome.window?.close()
    try require(after == ["off", "new"] && seen() && welcome.window == nil)
    try require(!welcome.comesFirst())
    // It is asked once, also after another start.
    hello(stand.make()).greet { after.append("again") }
    try require(after == ["off", "new", "again"] && shown == 4)

    // Started with the Mac it asks nothing, until somebody opens it. Then hello comes first.
    kept.removeObject(forKey: Welcome.seen)
    welcome = hello(stand.make())
    let quiet = Setup(welcome: welcome)
    quiet.startSetup(quietly: true)
    try await Task.sleep(for: .milliseconds(50))
    try require(welcome.window == nil && !welcome.comesFirst() && shown == 4 && !seen())
    quiet.show()
    await settle { welcome.window != nil }
    try require(shown == 5 && quiet.wanted != nil && !quiet.window.isVisible)
    welcome.window?.delegate = nil
    welcome.window?.close()
    // Asking for the permissions first makes no difference.
    welcome = hello(stand.make())
    let asked = Setup(welcome: welcome)
    asked.startSetup(quietly: true)
    asked.showGuide()
    await settle { welcome.window != nil }
    try require(shown == 6 && asked.wanted != nil && !asked.waits)
    welcome.window?.delegate = nil
    welcome.window?.close()
    shown = 4

    // Signing up in it, and then going on.
    kept.removeObject(forKey: Welcome.seen)
    after = []
    stand = AccountStand()
    welcome = hello(stand.account)
    welcome.greet { after.append("in") }
    await settle { welcome.window != nil }
    stand.account.email()
    await stand.account.rest()
    stand.account.address = "ada@saga.example"
    stand.account.sendCode()
    await stand.account.rest()
    stand.account.check("482913")
    await stand.account.rest()
    try require(stand.account.step == .signedIn && stand.account.welcome && after.isEmpty && !seen())
    welcome.window?.close()
    try require(after == ["in"] && seen() && !stand.account.welcome && stand.account.step == .signedIn)

    // Leaving while the browser is open ends that sign-in as well.
    kept.removeObject(forKey: Welcome.seen)
    stand = AccountStand()
    welcome = hello(stand.account)
    welcome.greet { after.append("left") }
    await settle { welcome.window != nil }
    stand.account.google()
    await settle { stand.account.step == .browser }
    welcome.window?.close()
    try require(after == ["in", "left"] && stand.account.step == .out && !stand.account.busy)

    // So does leaving while a code is being checked, even when the server says yes a moment later.
    kept.removeObject(forKey: Welcome.seen)
    stand = AccountStand()
    welcome = hello(stand.account)
    welcome.greet { after.append("late yes") }
    await settle { welcome.window != nil }
    stand.account.email()
    await stand.account.rest()
    stand.account.address = "ada@saga.example"
    stand.account.sendCode()
    await stand.account.rest()
    stand.vault.slow = 0.1
    stand.account.check("482913")
    welcome.window?.close()
    try require(after.last == "late yes" && stand.account.step == .out)
    for _ in 0..<100 where !stand.server.calls.contains(where: { $0.route == "DELETE /session" }) {
      try await Task.sleep(for: .milliseconds(10))
    }
    try await Task.sleep(for: .milliseconds(250))
    try require(stand.account.step == .out && stand.account.owner == nil && stand.vault.record == nil)
    try require(stand.server.calls.contains { $0.route == "DELETE /session" })

    // A keychain that waits for a password keeps nobody out. The question comes at another start.
    kept.removeObject(forKey: Welcome.seen)
    shown = 0
    stand = AccountStand()
    stand.vault.waits = 1.3
    welcome = hello(stand.account)
    welcome.greet { after.append("waited") }
    try require(welcome.comesFirst())
    try await Task.sleep(for: .milliseconds(1_050))
    try require(!welcome.comesFirst())
    await stand.account.rest()
    try await Task.sleep(for: .milliseconds(50))
    try require(shown == 0 && !seen() && after.last == "late yes" && welcome.window == nil)

    // Somebody who already has an account isn't asked, and doesn't wait for a slow server.
    kept.removeObject(forKey: Welcome.seen)
    shown = 0
    stand = AccountStand()
    stand.vault.record = AccountStand.ada
    welcome = hello(stand.account)
    welcome.greet { after.append("known") }
    await settle { after.last == "known" }
    try require(after.last == "known" && shown == 0 && seen())
    await stand.account.rest()

    // With a locked keychain nobody can tell, so it goes on and asks at another start.
    kept.removeObject(forKey: Welcome.seen)
    stand = AccountStand()
    stand.vault.locked = true
    welcome = hello(stand.account)
    welcome.greet { after.append("locked") }
    await settle { after.last == "locked" }
    try require(after.last == "locked" && shown == 0 && !seen())
  }

  @MainActor private static func accountComesBack() async throws {
    let stand = AccountStand()
    stand.vault.record = AccountStand.ada
    stand.server.me["signs_in_with"] = ["email", "google"]
    var account = stand.account
    account.arrive()
    await account.rest()
    try require(account.step == .signedIn && !account.welcome && !account.busy)
    try require(account.owner?.how == "Signed in with Google or an email code")
    try require(stand.vault.record?.owner.byCode == true)
    try require(stand.server.calls.map(\.route) == ["GET /me"])
    try require(stand.server.calls[0].bearer == "Bearer " + FakeAccounts.key)
    // No internet, a broken server and a hotel's own page all leave somebody signed in.
    for answer in [(500, [:]), (401, [:]), (401, ["error": "login"]), (302, [:]), (200, [:])] as [(Int, Payload)] {
      stand.server.instead = { _ in answer }
      account = stand.make()
      account.arrive()
      await account.rest()
      try require(account.step == .signedIn && stand.vault.record != nil && account.line == nil)
    }
    stand.server.instead = { _ in throw ChatGPTFailure.offline }
    account.arrive()
    await account.rest()
    try require(account.step == .signedIn && stand.vault.record != nil)
    // Only the server's own words end it.
    stand.server.instead = { _ in (401, ["error": "signed_out"]) }
    account.arrive()
    await account.rest()
    try require(account.step == .out && stand.vault.record == nil && account.owner == nil)
    try require(account.line == AccountFailure.signedOut.line)
    // Signed out on another Mac, and noticed the first time the page opens.
    stand.vault.record = AccountStand.ada
    stand.vault.slow = 0.1
    account = stand.make()
    account.arrive()
    await settle { account.step == .out }
    // The screen says so before the slow keychain is done, and nothing old can be pressed.
    try require(account.step == .out && account.owner == nil && stand.vault.record != nil)
    account.signOut()
    account.askToDelete()
    try require(account.card == nil)
    await account.rest()
    try require(account.step == .out && stand.vault.record == nil)
    stand.vault.slow = 0
    // A locked keychain is said, not hidden, and opened again later.
    stand.server.instead = { _ in nil }
    stand.vault.record = AccountStand.ada
    stand.vault.locked = true
    account = stand.make()
    account.arrive()
    await account.rest()
    try require(account.step == .locked && account.line == AccountFailure.keychain.line && !account.busy)
    stand.vault.locked = false
    account.arrive()
    await account.rest()
    try require(account.step == .signedIn && account.owner == stand.vault.record?.owner)
  }

  // MARK: Email

  @MainActor private static func accountByEmail() async throws {
    let stand = AccountStand()
    let (account, server) = (stand.account, stand.server)
    account.arrive()
    await account.rest()
    account.email()
    await account.rest()
    try require(account.step == .email)
    for bad in ["", "ada", "ada@saga", "a@b@c.com", "ada@saga.example\nBcc:x@y.com", "☃@saga.example"] {
      account.address = bad
      account.sendCode()
      await account.rest()
      try require(account.line != nil && server.calls.isEmpty && account.step == .email)
    }
    // A slip is suggested once and never forced.
    account.address = "ada@gmial.com"
    try require(account.line == nil)
    account.sendCode()
    try require(account.guess == "ada@gmail.com" && server.calls.isEmpty)
    account.sendCode()
    await account.rest()
    try require(server.calls[0].fields["email"] as? String == "ada@gmial.com" && account.step == .code)
    account.email()
    await account.rest()
    account.sendCode()
    account.sendCode(meant: account.guess)
    await account.rest()
    try require(server.calls.last?.fields["email"] as? String == "ada@gmail.com")
    account.email()
    await account.rest()
    account.address = " ada@saga.example "
    account.sendCode()
    await account.rest()
    let asked = server.calls.last!
    try require(Set(asked.fields.keys) == ["email", "challenge"])
    try require(asked.fields["email"] as? String == "ada@saga.example" && asked.bearer == nil)
    let challenge = asked.fields["challenge"] as! String
    try require(challenge.wholeMatch(of: /[A-Za-z0-9_-]{43}/) != nil)
    // Every address gets a secret of its own.
    try require(Set(server.calls.map { $0.fields["challenge"] as! String }).count == 3)

    // Typing on while the code is being sent changes nothing about where it goes.
    server.delay = .milliseconds(40)
    account.email()
    await account.rest()
    account.sendCode()
    account.address = "someone@else.example"
    await account.rest()
    server.delay = .zero
    try require(server.calls.last!.fields["email"] as? String == "ada@saga.example")
    try require(account.step == .code && account.address == "ada@saga.example")
    let newest = server.calls.last!.fields["challenge"] as! String

    // Too soon for another code. After a minute it goes out for the same try.
    let before = server.calls.count
    account.sendAgain()
    await account.rest()
    try require(server.calls.count == before)
    stand.clock.addTimeInterval(61)
    account.sendAgain()
    await account.rest()
    try require(server.calls.count == before + 1)
    try require(newest != challenge && server.calls.last!.fields["challenge"] as? String == newest)

    // Only six digits are ever sent.
    for bad in ["", "12345", "1234567", "12345a", "１２３４５６"] { account.check(bad) }
    await account.rest()
    try require(server.calls.count == before + 1)
    server.instead = { _ in (400, ["error": "wrong_code", "tries_left": 4]) }
    account.check("000000")
    await account.rest()
    try require(account.line == "That code isn’t right. 4 tries left." && account.wrong == 1)
    try require(account.step == .code)
    server.instead = { _ in (400, ["error": "wrong_code", "tries_left": 1]) }
    account.check("000001")
    await account.rest()
    try require(account.line == "That code isn’t right. One more try.")
    server.instead = { _ in (429, ["error": "try_later"]) }
    account.check("000002")
    await account.rest()
    try require(account.step == .code && account.line == AccountFailure.later.line && account.wrong == 2)
    for (word, step) in [("too_many_tries", SagaAccount.Step.codeSpent), ("code_expired", .codeOld)] {
      server.instead = { _ in (400, ["error": word]) }
      account.check("000003")
      await account.rest()
      try require(account.step == step)
      server.instead = { _ in nil }
      stand.clock.addTimeInterval(61)
      account.sendAgain()
      await account.rest()
      try require(account.step == .code)
    }
    account.check("482913")
    await account.rest()
    let check = server.calls.last { $0.route == "POST /email/check" }!
    try require(Set(check.fields.keys) == ["email", "code", "verifier", "language"])
    try require(check.fields["language"] as? String == "fi")
    let verifier = check.fields["verifier"] as! String
    try require(Data(SHA256.hash(data: Data(verifier.utf8))).base64URL == newest)
    try require(account.step == .signedIn && account.welcome && account.address.isEmpty)
    try require(stand.vault.record == AccountStand.ada && account.again == nil)
    // The secret of that try is not used twice, and is never kept.
    try require(!String(decoding: try JSONEncoder().encode(stand.vault.record), as: UTF8.self).contains(verifier))
    account.close()
    try require(account.step == .signedIn && !account.welcome)
  }

  // MARK: Google

  /// Until Google knows Saga, its button isn't there and nothing is asked about it. Email works.
  @MainActor private static func accountWithoutGoogle() async throws {
    let stand = AccountStand()
    let account = stand.make(google: false)
    try require(account.offered && !account.hasGoogle && stand.account.hasGoogle)
    try require(AccountPlace.local.google && !AccountPlace.live.google)
    account.arrive()
    await account.rest()
    account.google()
    await account.rest()
    try require(account.step == .out && account.line == nil && stand.opened.isEmpty && stand.server.calls.isEmpty)
    account.email()
    await account.rest()
    account.address = "ada@saga.example"
    account.sendCode()
    await account.rest()
    try require(stand.server.calls("POST /email/start").count == 1)
    account.cancel()
  }

  @MainActor private static func accountByGoogle() async throws {
    var stand = AccountStand()
    /// Signs in once, with what the browser brings back.
    func trip(_ fields: [String: String], _ first: AccountStand) async throws -> (Int, String?) {
      stand = first
      let account = stand.account
      account.arrive()
      await account.rest()
      account.google()
      await settle { account.step == .browser }
      try require(account.step == .browser && !account.busy)
      let answer = try await AccountStand.comeBack(stand.opened[0], fields)
      await account.rest()
      return answer
    }
    let code = String(repeating: "c", count: 43)
    var answer = try await trip(["code": code], AccountStand())
    try require(answer == (302, "https://id.heysaga.app/google/done"))
    try require(stand.account.step == .signedIn && stand.account.welcome && stand.returned == 1)
    let page = stand.opened[0]
    let asked = AccountStand.asked(page)
    try require(page.absoluteString.hasPrefix("https://id.heysaga.app/google/start?"))
    try require(Set(asked.keys) == ["challenge", "port", "state"])
    let swap = stand.server.calls("POST /session")[0]
    try require(Set(swap.fields.keys) == ["code", "verifier", "language"])
    try require(swap.fields["code"] as? String == code && swap.fields["language"] as? String == "fi")
    let verifier = swap.fields["verifier"] as! String
    try require(Data(SHA256.hash(data: Data(verifier.utf8))).base64URL == asked["challenge"])
    // The page in the browser never holds the secret or the session.
    try require(!page.absoluteString.contains(verifier) && answer.1?.contains(FakeAccounts.key) == false)
    try require(stand.vault.record == AccountStand.ada)

    // Google can't promise whose address it is, so a code follows with the same secret.
    let careful = AccountStand()
    careful.server.instead = { call in
      call.route == "POST /session"
        ? (202, ["status": "email_code_needed", "email": "robin@elsewhere.example"]) : nil
    }
    answer = try await trip(["code": code], careful)
    try require(answer.1 == "https://id.heysaga.app/google/done?unfinished")
    try require(stand.account.step == .code && stand.account.toBeSure)
    try require(stand.account.address == "robin@elsewhere.example")
    stand.account.check("482913")
    await stand.account.rest()
    let check = stand.server.calls("POST /email/check")[0]
    try require(check.fields["verifier"] as? String == stand.server.calls("POST /session")[0].fields["verifier"] as? String)
    try require(stand.account.step == .signedIn && !stand.account.toBeSure)

    // What the browser can bring instead.
    for (word, step, line) in [
      ("cancelled", .notThrough, nil), ("google_failed", .notThrough, nil), ("<script>", .notThrough, nil),
      ("paused", .out, AccountFailure.paused.line), ("google_off", .out, AccountFailure.googleOff.line),
      ("google_no_email", .out, AccountFailure.noEmail.line), ("try_later", .out, AccountFailure.later.line),
    ] as [(String, SagaAccount.Step, String?)] {
      answer = try await trip(["error": word], AccountStand())
      try require(answer.1 == "https://id.heysaga.app/google/done?unfinished")
      try require(stand.account.step == step && stand.account.line == line)
      try require(stand.server.calls("POST /session").isEmpty && stand.vault.record == nil)
      try require(stand.account.googleOff == (word == "google_off"))
    }
    // The server is asked first, so nobody is sent to a page that can't work.
    for (health, line) in [
      (["service": "saga-accounts", "accepting": false, "google": true], AccountFailure.paused.line),
      (["service": "saga-accounts", "accepting": true, "google": false], AccountFailure.googleOff.line),
      (["service": "someone-else", "accepting": true, "google": true], AccountFailure.offline.line),
    ] as [(Payload, String?)] {
      let shut = AccountStand()
      shut.server.instead = { _ in (200, health) }
      shut.account.arrive()
      await shut.account.rest()
      shut.account.google()
      await shut.account.rest()
      try require(shut.opened.isEmpty && shut.account.step == .out && shut.account.line == line)
      // Opening the page again asks again.
      shut.account.arrive()
      try require(!shut.account.googleOff)
    }
  }

  @MainActor private static func accountInterrupted() async throws {
    let code = String(repeating: "c", count: 43)
    // Somebody else's page knocks, then the lost tab is opened again, then the right one comes.
    let stand = AccountStand()
    let account = stand.account
    account.arrive()
    await account.rest()
    account.google()
    await settle { account.step == .browser }
    let page = stand.opened[0]
    let stranger = try await AccountStand.comeBack(page, ["code": code], state: "wrong-state-wrong-state")
    try require(stranger == (400, nil) && account.step == .browser)
    account.openAgain()
    try require(stand.opened == [page, page])
    // Cancel closes the door, and nothing that comes later counts.
    account.cancel()
    try require(account.step == .out && !account.busy)
    try await Task.sleep(for: .milliseconds(30))
    let late = try? await AccountStand.comeBack(page, ["code": code])
    try require(late == nil && stand.server.calls("POST /session").isEmpty)

    // Cancel while the session is on its way.
    account.google()
    await settle { account.step == .browser }
    stand.server.delay = .milliseconds(80)
    let coming = Task { try await AccountStand.comeBack(stand.opened[2], ["code": code]) }
    await settle { !stand.server.calls("POST /session").isEmpty }
    account.cancel()
    let end = try await coming.value
    try require(end.next == "https://id.heysaga.app/google/done?unfinished")
    try await Task.sleep(for: .milliseconds(120))
    try require(account.step == .out && stand.vault.record == nil && account.owner == nil)
    // The server had opened a session by then. It is ended, not left behind.
    try require(stand.server.calls("DELETE /session").map(\.bearer) == ["Bearer " + FakeAccounts.key])

    // Google is given up for an email code, and the server's first answer comes late.
    let switched = AccountStand()
    switched.account.arrive()
    await switched.account.rest()
    (switched.server.delay, switched.server.late) = (.milliseconds(60), true)
    switched.account.google()
    await settle { !switched.server.calls("GET /health").isEmpty }
    switched.account.cancel()
    (switched.server.delay, switched.server.late) = (.zero, false)
    switched.account.email()
    await switched.account.rest()
    switched.account.address = "ada@saga.example"
    switched.account.sendCode()
    await switched.account.rest()
    try await Task.sleep(for: .milliseconds(100))
    try require(switched.opened.isEmpty && switched.account.step == .code)
    switched.account.check("482913")
    await switched.account.rest()
    let sent = switched.server.calls("POST /email/start")[0].fields["challenge"] as! String
    let shows = switched.server.calls("POST /email/check")[0].fields["verifier"] as! String
    try require(Data(SHA256.hash(data: Data(shows.utf8))).base64URL == sent)

    // Settings closes before the browser is even open. Then it doesn't open.
    let shown = stand.opened.count
    account.google()
    account.close()
    try await Task.sleep(for: .milliseconds(150))
    try require(stand.opened.count == shown && account.step == .out && !account.busy)
    stand.server.delay = .zero

    // One person cancels while the slow keychain writes, and another signs in right after.
    let two = AccountStand()
    func enter(_ address: String, _ key: String) async {
      two.account.email()
      await two.account.rest()
      two.account.address = address
      two.account.sendCode()
      await two.account.rest()
      two.server.issues = key
      two.server.me["email"] = address
      two.account.check("482913")
    }
    two.account.arrive()
    await two.account.rest()
    two.vault.slow = 0.12
    let (first, second) = (String(repeating: "a", count: 65), String(repeating: "b", count: 65))
    await enter("first@saga.example", first)
    await settle { !two.server.calls("POST /email/check").isEmpty }
    try await Task.sleep(for: .milliseconds(30))
    two.account.cancel()
    // Nobody follows at first: the late write must not sign anybody in.
    try await Task.sleep(for: .milliseconds(300))
    try require(two.account.step == .out && two.account.owner == nil && two.vault.record == nil)
    try require(two.server.calls("DELETE /session").map(\.bearer) == ["Bearer " + first])
    // Now somebody else is quicker than the keychain. The first name never shows, not even briefly.
    var names = [String]()
    let watching = two.account.$owner.sink { if let name = $0?.email { names.append(name) } }
    defer { watching.cancel() }
    await enter("first@saga.example", first)
    await settle { two.server.calls("POST /email/check").count == 2 }
    try await Task.sleep(for: .milliseconds(30))
    two.account.cancel()
    await enter("second@saga.example", second)
    await two.account.rest()
    try await Task.sleep(for: .milliseconds(200))
    try require(two.account.step == .signedIn && two.account.owner?.email == "second@saga.example")
    try require(names == ["second@saga.example"])
    try require(two.vault.record?.session == second && two.vault.record?.owner == two.account.owner)
    let ended = Set(two.server.calls("DELETE /session").map(\.bearer))
    try require(ended == ["Bearer " + first])
    two.account.setNews(true)
    await two.account.rest()
    try require(two.server.calls("PATCH /me").map(\.bearer) == ["Bearer " + second])

    // Nobody comes back.
    let slow = stand.make(patience: .milliseconds(40))
    slow.arrive()
    await slow.rest()
    slow.google()
    await slow.rest()
    try require(slow.step == .notThrough)
    // Closing the window ends the wait for the browser, but keeps the place while reading the email.
    slow.google()
    await settle { slow.step == .browser }
    slow.close()
    try require(slow.step == .out)
    slow.email()
    await slow.rest()
    slow.address = "ada@saga.example"
    slow.sendCode()
    await slow.rest()
    slow.close()
    try require(slow.step == .code && slow.address == "ada@saga.example")
    // No browser.
    stand.opens = false
    account.google()
    await account.rest()
    try require(account.step == .out && account.line == AccountFailure.browser.line)

    // This Mac can't keep it, so the server is told to end it.
    let locked = AccountStand()
    locked.account.arrive()
    await locked.account.rest()
    locked.account.email()
    await locked.account.rest()
    locked.account.address = "ada@saga.example"
    locked.account.sendCode()
    await locked.account.rest()
    locked.vault.locked = true
    locked.account.check("482913")
    await locked.account.rest()
    await settle { !locked.server.calls("DELETE /session").isEmpty }
    try require(locked.account.step == .code && locked.account.line == AccountFailure.keychain.line)
    try require(locked.server.calls("DELETE /session")[0].bearer == "Bearer " + FakeAccounts.key)
    try require(locked.account.owner == nil)
    // Something that isn't a session is never kept or sent on.
    var ends = locked.server.calls("DELETE /session").count
    for bad in [
      ["session": "short", "me": locked.server.me],
      ["session": FakeAccounts.key + "\r\nX: y", "me": locked.server.me],
      ["session": FakeAccounts.key],
      ["session": FakeAccounts.key, "me": ["email": "a@b.c\u{202E}", "release_emails": false, "signs_in_with": []]],
    ] as [Payload] {
      locked.vault.locked = false
      locked.server.instead = { _ in (200, bad) }
      locked.account.check("482913")
      await locked.account.rest()
      try require(locked.vault.record == nil && locked.account.line == AccountFailure.broken.line)
      // A session that did open, without the rest, is ended.
      let count = locked.server.calls("DELETE /session").count
      try await Task.sleep(for: .milliseconds(20))
      if bad["session"] as? String == FakeAccounts.key {
        try require(locked.server.calls("DELETE /session").count > ends)
      }
      ends = max(count, locked.server.calls("DELETE /session").count)
    }
  }

  // MARK: Signed in

  @MainActor private static func accountChoices() async throws {
    func signedIn() async -> AccountStand {
      let stand = AccountStand()
      stand.vault.record = AccountStand.ada
      stand.account.arrive()
      await stand.account.rest()
      return stand
    }
    var stand = await signedIn()
    var account = stand.account
    // One list. Where there is an account, its switch is the only way in, not the older link too.
    let prefs = Preferences.forTest(defaults: .forTest(), vault: TestVault())
    for (place, link) in [(AccountPlace?.none, true), (.local, false), (.live, false)] {
      let page = SettingsView(
        setup: Setup(), settings: prefs, releaseEmails: true, account: stand.make(place))
      try require(page.releaseEmails == link)
    }
    // Off until somebody turns it on, and only then with the words they agreed to.
    try require(account.owner?.news == false)
    account.setNews(false)
    await account.rest()
    try require(stand.server.calls("PATCH /me").isEmpty)
    account.setNews(true)
    await account.rest()
    let yes = stand.server.calls("PATCH /me")[0].fields
    try require(yes.count == 3 && yes["release_emails"] as? Bool == true)
    try require(yes["language"] as? String == "fi")
    try require(yes["consent"] as? String == "saga-release-emails-v1")
    try require(account.owner?.news == true && stand.vault.record?.owner.news == true)
    account.setNews(false)
    await account.rest()
    try require(stand.server.calls("PATCH /me")[1].fields.count == 1 && account.owner?.news == false)
    stand.server.instead = { _ in throw ChatGPTFailure.offline }
    account.setNews(true)
    await account.rest()
    try require(account.owner?.news == false && account.line == "I can’t get through right now. Try that again in a bit.")
    // The choice arrived, and only the answer got lost.
    stand.server.instead = { call in
      guard call.route == "PATCH /me" else { return nil }
      stand.server.me["release_emails"] = true
      throw ChatGPTFailure.slow
    }
    account.setNews(true)
    await account.rest()
    try require(account.owner?.news == true && account.line == nil)
    stand.server.instead = { _ in nil }
    account.setNews(false)
    await account.rest()
    try require(account.owner?.news == false)
    // They stopped it from an email, and then looked at this page again.
    account.setNews(true)
    await account.rest()
    try require(account.owner?.news == true)
    stand.server.me["release_emails"] = false
    account.arrive()
    await account.rest()
    try require(account.owner?.news == false && stand.vault.record?.owner.news == false)
    // The keychain is locked. The choice that counts is the one the server has.
    stand.server.instead = { _ in nil }
    stand.vault.locked = true
    account.setNews(true)
    await account.rest()
    try require(account.owner?.news == true)
    // A key that still works is never left behind unseen.
    stand.server.instead = { _ in throw ChatGPTFailure.offline }
    account.signOut()
    await account.rest()
    try require(account.step == .signedIn && account.owner != nil)
    try require(account.line == AccountFailure.keychain.line)
    stand.vault.locked = false
    // Signing out works without the internet too.
    account.signOut()
    await account.rest()
    try require(account.step == .out && stand.vault.record == nil && account.line == nil)
    try require(stand.server.calls("DELETE /session").count == 2)
    // The server ended it, so a locked keychain doesn't keep anybody signed in, here or after deleting.
    for deleting in [false, true] {
      stand = await signedIn()
      account = stand.account
      stand.vault.locked = true
      if deleting {
        account.askToDelete()
        account.delete()
      } else {
        account.signOut()
      }
      await account.rest()
      try require(account.step == (deleting ? .gone("ada@saga.example") : .out) && account.owner == nil)
    }

    // Nothing is deleted without the question.
    stand = await signedIn()
    account = stand.account
    account.delete()
    try require(stand.server.calls("DELETE /me").isEmpty)
    account.askToDelete()
    try require(account.card == .delete)
    account.dismissCard()
    account.delete()
    try require(account.card == nil && stand.server.calls("DELETE /me").isEmpty)
    // It didn't get through. Nothing is claimed, and the session stays to try again.
    stand.server.instead = { _ in throw ChatGPTFailure.slow }
    account.askToDelete()
    account.delete()
    await account.rest()
    try require(account.card == .notDeleted && account.step == .signedIn && stand.vault.record != nil)
    account.dismissCard()
    stand.server.instead = { _ in nil }
    account.askToDelete()
    account.delete()
    await account.rest()
    try require(account.step == .gone("ada@saga.example") && account.card == nil)
    try require(stand.vault.record == nil && account.owner == nil)
    account.done()
    try require(account.step == .out)
    // The session ended somewhere else first.
    stand = await signedIn()
    stand.server.instead = { _ in (401, ["error": "signed_out"]) }
    stand.account.askToDelete()
    stand.account.delete()
    await stand.account.rest()
    try require(stand.account.step == .out && stand.account.card == nil && stand.account.line != nil)

    // Every call goes to the one written-down address, and says nothing about this Mac.
    for call in stand.server.calls {
      try require(call.address.hasPrefix("https://id.heysaga.app/"))
      try require(Set(call.headers.keys).isSubset(of: ["Accept", "Authorization", "Content-Type"]))
    }
    try require(SagaAccount.request(.local, "GET", "/me").url?.absoluteString == "http://127.0.0.1:8787/me")
  }

  @MainActor private static func accountWords() throws {
    // Typing, pasting, and pasting over what is there.
    try require(CodeBoxes.digits("482 913", after: "") == "482913")
    try require(CodeBoxes.digits("48482913", after: "48") == "482913")
    try require(CodeBoxes.digits("4829135", after: "482913") == "482913")
    try require(CodeBoxes.digits("000000482913", after: "000000") == "482913")
    try require(CodeBoxes.digits("4a", after: "4") == "4" && CodeBoxes.digits("４", after: "") == "")
    try require(EmailAddress.likely("ada@gmail.com") == nil && EmailAddress.likely("ada@GMIAL.com") == "ada@gmail.com")
    // Left out of every build until somebody asks for it, and a release can't use this Mac's server.
    let build = try String(contentsOfFile: "Scripts/build-mac.sh", encoding: .utf8)
    try require(build.contains("${SAGA_ACCOUNTS:-off}") && build.contains("A release can't use the sign-in server"))
    let info = NSDictionary(contentsOfFile: "Resources/Info.plist")!
    try require(info["SagaAccounts"] == nil)
    // A copy may leave the logos out.
    let logo = NSImage(contentsOfFile: "Resources/logos/google.webp")
    try require(logo != nil || !FileManager.default.fileExists(atPath: "Resources/logos"))
  }

  // MARK: With the real server, on this Mac

  /// Needs the account server on this Mac, with its pretend Google, and the file its codes go to.
  @MainActor static func accountsLive(codes file: String) async throws {
    let vault = FakeAccountVault()
    var person = "gmail"
    var ended: String?
    let account = SagaAccount(
      .local,
      .init(
        open: { page in
          let who = person
          Task.detached {
            // A browser of its own, cookies and all.
            let session = URLSession(configuration: .ephemeral)
            let (choices, _) = try await session.data(from: page)
            let html = String(decoding: choices, as: UTF8.self)
            let link = html.firstMatch(of: try Regex("/choose\\?who=\(who)[^\"]*"))!
            let path = String(html[link.range]).replacing("&amp;", with: "&")
            let (last, _) = try await session.data(from: URL(string: "http://127.0.0.1:8788" + path)!)
            let said = String(decoding: last, as: UTF8.self)
            await MainActor.run { ended = said }
          }
          return true
        }, back: {}, vault: vault))
    func newest(_ address: String) async throws -> String {
      for _ in 0..<100 {
        let log = try String(contentsOfFile: file, encoding: .utf8)
        if let line = log.components(separatedBy: "\n").last(where: { $0.contains("Code for \(address): ") }) {
          return String(line.suffix(6))
        }
        try await Task.sleep(for: .milliseconds(50))
      }
      throw Stop.timeout
    }
    account.arrive()
    await account.rest()
    account.google()
    await account.rest()
    await settle { ended != nil }
    try require(account.step == .signedIn && account.owner?.email == "saga-test@gmail.com")
    try require(ended?.contains("You’re in") == true)
    account.setNews(true)
    await account.rest()
    try require(account.owner?.news == true)
    // Opening Saga again finds the same account.
    let next = SagaAccount(.local, .init(vault: vault))
    next.arrive()
    await next.rest()
    try require(next.step == .signedIn && next.owner?.news == true && next.line == nil)
    account.signOut()
    await account.rest()
    try require(account.step == .out && vault.record == nil)
    // The other copy hears it from the server.
    next.arrive()
    await next.rest()
    try require(next.step == .out && next.line == AccountFailure.signedOut.line)

    // Cancel on Google's page.
    (person, ended) = ("cancel", nil)
    account.google()
    await account.rest()
    await settle { ended != nil }
    try require(account.step == .notThrough && ended?.contains("Go back to Saga") == true)
    // An address Google can't promise: wrong code first, then the right one.
    (person, ended) = ("other", nil)
    account.google()
    await account.rest()
    try require(account.step == .code && account.toBeSure && account.address == "robin@elsewhere.example")
    let sure = try await newest("robin@elsewhere.example")
    account.check(sure == "000000" ? "000001" : "000000")
    await account.rest()
    try require(account.line == "That code isn’t right. 4 tries left.")
    account.check(sure)
    await account.rest()
    try require(account.step == .signedIn && account.owner?.how == "Signed in with Google")
    account.askToDelete()
    account.delete()
    await account.rest()
    try require(account.step == .gone("robin@elsewhere.example"))
    account.done()

    // The first account again, now with an email code.
    account.email()
    await account.rest()
    account.address = "saga-test@gmail.com"
    account.sendCode()
    await account.rest()
    account.check(try await newest("saga-test@gmail.com"))
    await account.rest()
    try require(account.step == .signedIn && account.owner?.how == "Signed in with Google or an email code")
    try require(account.owner?.news == true)
    account.askToDelete()
    account.delete()
    await account.rest()
    try require(account.step == .gone("saga-test@gmail.com") && vault.record == nil)
    print("Signed in on the real server with Google and with codes, and deleted both accounts again.")
  }
}

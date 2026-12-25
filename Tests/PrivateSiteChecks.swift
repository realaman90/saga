import AppKit

/// A browser that only exists in a check. It passes for one that is installed, and its window is made up.
final class MadeUpBrowser: NSRunningApplication, @unchecked Sendable {
  /// Nothing runs under this number.
  static let number: pid_t = 899_999
  private let target: BrowserTarget
  init(_ target: BrowserTarget) {
    self.target = target
    super.init()
  }
  override var bundleIdentifier: String? { target.id }
  override var bundleURL: URL? { target.url }
  override var localizedName: String? { target.name }
  override var processIdentifier: pid_t { Self.number }
  override var activationPolicy: NSApplication.ActivationPolicy { .regular }
  override var isActive: Bool { true }
  override var isHidden: Bool { false }
  override var isTerminated: Bool { false }
  override func isEqual(_ object: Any?) -> Bool { object as AnyObject? === self }
  override var hash: Int { Int(Self.number) }
}

// A whole request, from what somebody types to what goes to the company behind the model. The name of
// the website in front goes along, but never from a private window or an app Saga was told to skip.
extension NativeChecks {
  private static let clinic = "riverclinic.org"

  private static func window(
    _ title: String, badge: String? = nil, typing: Bool = false, page: Bool = true, crowd: Int = 0
  ) -> MadeUpWindow {
    let room = CGRect(x: 200, y: 100, width: 800, height: 600)
    let secret = MadeUpWindow.Part(
      "password", kAXTextFieldRole, .zero, [kAXSubroleAttribute: kAXSecureTextFieldSubrole])
    let address = URL(string: "https://www.\(clinic)/appointments")! as NSURL
    let web = MadeUpWindow.Part(
      "page", "AXWebArea", CGRect(x: 200, y: 160, width: 800, height: 540), [kAXURLAttribute: address],
      [secret])
    let bar = MadeUpWindow.Part(
      "toolbar", kAXToolbarRole, CGRect(x: 200, y: 100, width: 800, height: 40), [:],
      ["Back", "Forward", "Reload"].map {
        MadeUpWindow.Part($0, kAXButtonRole, .zero, [kAXDescriptionAttribute: $0])
      } + (0..<crowd).map { MadeUpWindow.Part("bookmark \($0)", kAXButtonRole) }
        + (badge.map { [MadeUpWindow.Part("badge", kAXStaticTextRole, .zero, [kAXValueAttribute: $0])] } ?? []))
    // Some browsers name the page on the window and keep the rest to themselves.
    var says: [String: Any] = [kAXTitleAttribute: title, kAXSubroleAttribute: kAXStandardWindowSubrole]
    if !page { says[kAXDocumentAttribute] = address }
    let made = MadeUpWindow(
      MadeUpWindow.Part("window", kAXWindowRole, room, says, page ? [bar, web] : [bar]))
    made.owner = MadeUpBrowser.number
    if typing { made.focus = secret }
    return made
  }

  @MainActor static func privateSiteChecks() async throws {
    guard let target = BrowserTarget.installed.first(where: { !PrivacyFilter.isExcludedBundle($0.id) }),
      let front = class_getInstanceMethod(
        NSWorkspace.self, #selector(getter: NSWorkspace.frontmostApplication))
    else {
      print("LEFT OUT: the website of a private window, because there is no browser.")
      return
    }
    let browser = MadeUpBrowser(target)
    let answer: @convention(block) (NSWorkspace) -> NSRunningApplication? = { _ in browser }
    let real = method_setImplementation(front, imp_implementationWithBlock(answer))
    defer {
      method_setImplementation(front, real)
      madeUpWindow = nil
      secretTyping = false
    }
    let prefs = Preferences.forTest(defaults: UserDefaults.forTest(), vault: TestVault())
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try prefs.use(.openAI, model: "gpt-6.2-sol")

    /// Everything that is sent when somebody asks for something with `made` in front.
    func sent(_ made: MadeUpWindow) async throws -> String {
      let net = FixtureTransport()
      net.replies = [message(#"{"op":"reply","target":"Here you go."}"#)]
      let brain = try Brain(preferences: prefs, transport: net, bundle: policy)
      madeUpWindow = made
      defer { madeUpWindow = nil }
      _ = try await Operator().operate(
        text: "Draw a box here", previous: nil, typed: true,
        in: CGRect(x: 0, y: 0, width: 1512, height: 982), sharing: .map, ink: Annotation(),
        overlaysEnabled: false, using: brain)
      let all = net.calls.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) }.joined()
      try require(all.contains("Draw a box here"))
      return all
    }

    for made in [
      window("Appointments"), window("Appointments", page: false), window("Appointments", crowd: 200),
    ] {
      let all = try await sent(made)
      guard all.contains(clinic) else { fatalError("The website in front didn’t go along: \(all)") }
    }
    let slow = window("Appointments", badge: "Private")
    slow.slow = ("badge", kAXValueAttribute)
    for (what, made) in [
      ("a private title", window("Appointments - Google Chrome (Incognito)")),
      ("a private title, by its document", window("Appointments — Private Browsing", page: false)),
      ("a private sign", window("Appointments", badge: "Private")),
      ("a private sign, by its document", window("Appointments", badge: "InPrivate", page: false)),
      ("a slow private sign", slow),
      ("a private sign behind many bookmarks", window("Appointments", badge: "Private", crowd: 150)),
      ("a toolbar without an end", window("Appointments", badge: "Private", crowd: 600)),
      ("a password being typed", window("Appointments", typing: true)),
    ] {
      guard try await !sent(made).contains("riverclinic") else { fatalError("Sent the website of \(what)") }
      try require(!made.asked.contains { $0.what == kAXURLAttribute })
    }

    let mine = Preferences.shared.customExcludedBundleIDs.filter { $0 != target.id }
    Preferences.shared.setCustomExcludedBundleIDs(mine + [target.id])
    let skipped = [window("Appointments"), window("Appointments", page: false)]
    var leaks = [String]()
    do { for made in skipped { leaks.append(try await sent(made)) } } catch { leaks = ["\(error)"] }
    // First the list goes back. A check that stops the run would leave it behind for the next one.
    Preferences.shared.setCustomExcludedBundleIDs(mine)
    try require(leaks.count == 2)
    guard !leaks.contains(where: { $0.contains("riverclinic") }) else {
      fatalError("Sent the website of a skipped browser")
    }
    print("The website in front: a private window and a skipped browser keep theirs.")
  }
}

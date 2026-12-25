import AppKit
import ApplicationServices

/// A window that only exists in a check. While there is one, the accessibility calls below answer for
/// it and write down every question, so a check can tell what Saga looked at. No real app is asked
/// anything in that time.
var madeUpWindow: MadeUpWindow? {
  get { madeUpLock.withLock { nowMadeUp } }
  set { madeUpLock.withLock { nowMadeUp = newValue } }
}
nonisolated(unsafe) private var nowMadeUp: MadeUpWindow?
/// A longer look at a window goes on beside everything else.
private let madeUpLock = NSRecursiveLock()

final class MadeUpWindow {
  final class Part {
    let element: AXUIElement
    let name: String
    let answers: [String: Any]
    let parts: [Part]
    private nonisolated(unsafe) static var last: pid_t = 900_000

    init(_ name: String, _ role: String, _ box: CGRect = .zero, _ more: [String: Any] = [:], _ parts: [Part] = []) {
      Self.last += 1
      // Only somebody to tell apart from the others. Nothing runs under this number.
      element = AXUIElementCreateApplication(Self.last)
      self.name = name
      self.parts = parts
      var answers = more
      answers[kAXRoleAttribute] = role
      if !parts.isEmpty { answers[kAXChildrenAttribute] = parts.map(\.element) }
      var (origin, size) = (box.origin, box.size)
      if !box.isEmpty, let p = AXValueCreate(.cgPoint, &origin), let s = AXValueCreate(.cgSize, &size) {
        answers[kAXPositionAttribute] = p
        answers[kAXSizeAttribute] = s
      }
      self.answers = answers
    }
    var all: [Part] { [self] + parts.flatMap(\.all) }
  }

  let window: Part
  /// The window a dialog belongs to.
  let main: Part?
  /// Where somebody types.
  var focus: Part?
  /// Every window the app says it has. It says nothing when this is nil.
  var windows: [Part]? { didSet { madeUpLock.withLock { places = nil } } }
  private var questions: [(part: String, what: String)] = []
  private(set) var asked: [(part: String, what: String)] {
    get { madeUpLock.withLock { questions } }
    set { madeUpLock.withLock { questions = newValue } }
  }
  /// The app answers only one question at a time.
  var single = false
  /// What went away, or fails, while it is asked.
  var broken: String? {
    get { madeUpLock.withLock { gone } }
    set { madeUpLock.withLock { gone = newValue } }
  }
  private var gone: String?
  /// What is out of sight.
  var away: String?
  /// Everything in it, to find quickly in a crowded toolbar.
  private var places: [AXUIElement: Part]?
  /// What the window is called from now on.
  var title: String?
  /// The number of the app it belongs to. Finder's, unless a check says otherwise.
  var owner: pid_t?
  /// The one question the app takes too long to answer.
  var slow: (part: String, what: String)?

  init(_ window: Part, main: Part? = nil) {
    self.window = window
    self.main = main
  }

  func part(_ element: AXUIElement) -> Part? {
    madeUpLock.withLock {
      let all = places ?? Dictionary(
        (window.all + (main?.all ?? []) + (windows ?? []).flatMap(\.all)).map { ($0.element, $0) },
        uniquingKeysWith: { first, _ in first })
      places = all
      return all[element]
    }
  }
  func isSlow(_ element: AXUIElement, _ what: String) -> Bool {
    slow.map { $0.what == what && $0.part == part(element)?.name ?? "app" } ?? false
  }

  /// What was read of the things in it that say something.
  func words(of part: String? = nil) -> [String] {
    let telling = [
      kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute,
      kAXIdentifierAttribute,
    ]
    return asked.filter { telling.contains($0.what) && (part == nil || $0.part == part) }
      .map { $0.part + " " + $0.what }
  }

  func forget() { asked = [] }

  /// It belongs to a window from an earlier check.
  func isOver(_ element: AXUIElement) -> Bool {
    var pid: pid_t = 0
    ApplicationServices.AXUIElementGetPid(element, &pid)
    return pid > 900_000 && part(element) == nil
  }

  func answer(_ element: AXUIElement, _ what: String) -> CFTypeRef? {
    guard let part = part(element) else {
      // The app itself, whichever one it is.
      madeUpLock.withLock { questions.append(("app", what)) }
      switch what {
      case kAXFocusedWindowAttribute: return window.element
      case kAXMainWindowAttribute: return (main ?? window).element
      case kAXFocusedUIElementAttribute: return focus?.element
      case kAXWindowsAttribute: return windows?.map(\.element) as CFTypeRef?
      default: return nil
      }
    }
    madeUpLock.withLock { questions.append((part.name, what)) }
    if part === window, what == kAXTitleAttribute, let title { return title as CFTypeRef }
    if what == "AXHidden", part.name == away { return true as CFTypeRef }
    return part.answers[what] as CFTypeRef?
  }
}

func AXIsProcessTrusted() -> Bool {
  madeUpWindow != nil || ApplicationServices.AXIsProcessTrusted()
}

@discardableResult
func AXUIElementCopyAttributeValue(
  _ element: AXUIElement, _ name: CFString, _ value: UnsafeMutablePointer<CFTypeRef?>
) -> AXError {
  guard let made = madeUpWindow else {
    return ApplicationServices.AXUIElementCopyAttributeValue(element, name, value)
  }
  if made.isSlow(element, name as String) { return .cannotComplete }
  if let broken = made.broken, broken == made.part(element)?.name { return .invalidUIElement }
  value.pointee = made.answer(element, name as String)
  return value.pointee == nil ? .noValue : .success
}

@discardableResult
func AXUIElementCopyMultipleAttributeValues(
  _ element: AXUIElement, _ names: CFArray, _ options: AXCopyMultipleAttributeOptions,
  _ values: UnsafeMutablePointer<CFArray?>
) -> AXError {
  guard let made = madeUpWindow else {
    return ApplicationServices.AXUIElementCopyMultipleAttributeValues(element, names, options, values)
  }
  if made.isOver(element) || made.broken.map({ $0 == made.part(element)?.name }) == true {
    return .invalidUIElement
  }
  if made.single { return .notImplemented }
  let names = names as? [String] ?? []
  if names.contains(where: { made.isSlow(element, $0) }) { return .cannotComplete }
  values.pointee = names.map { made.answer(element, $0) ?? kCFNull } as CFArray
  return .success
}

@discardableResult
func AXUIElementGetPid(_ element: AXUIElement, _ pid: UnsafeMutablePointer<pid_t>) -> AXError {
  guard let made = madeUpWindow else { return ApplicationServices.AXUIElementGetPid(element, pid) }
  pid.pointee = made.owner ?? NativeChecks.somebody?.processIdentifier ?? 0
  return .success
}

// A drawing about a button by its name. Saga looks for that name in the window in front, but never in
// a private one or in an app somebody told it to leave alone.
extension NativeChecks {
  /// An app that is always there. It isn't asked anything: the made-up window answers for it.
  static var somebody: NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
  }

  private static let desk = CGRect(x: 0, y: 38, width: 1512, height: 944)
  private static let button = CGRect(x: 700, y: 300, width: 90, height: 28)
  private static let room = CGRect(x: 200, y: 100, width: 800, height: 600)
  /// A tenth of the window from its left, two tenths from its top.
  private static let spot = #"{"x":0.1,"y":0.2,"width":0.1,"height":0.05}"#
  private static let spotted = CGRect(x: 280, y: 220, width: 80, height: 30)

  private static func window(
    _ title: String, badge: String? = nil, typing: Bool = false, over main: MadeUpWindow? = nil
  ) -> MadeUpWindow {
    let secret = MadeUpWindow.Part(
      "password", kAXTextFieldRole, CGRect(x: 400, y: 300, width: 200, height: 24),
      [kAXSubroleAttribute: kAXSecureTextFieldSubrole, kAXValueAttribute: "Buy now"])
    let buy = MadeUpWindow.Part(
      "button", kAXButtonRole, button,
      [kAXTitleAttribute: "Buy now", kAXIdentifierAttribute: "buy", kAXHelpAttribute: "Pays at once"])
    let page = MadeUpWindow.Part("page", kAXGroupRole, room, [kAXDescriptionAttribute: "Shop"], [secret, buy])
    let bar = MadeUpWindow.Part(
      "toolbar", kAXToolbarRole, CGRect(x: 200, y: 100, width: 800, height: 40), [:],
      badge.map { [MadeUpWindow.Part("badge", kAXStaticTextRole, .zero, [kAXValueAttribute: $0])] } ?? [])
    let made = MadeUpWindow(
      MadeUpWindow.Part("window", kAXWindowRole, room, [kAXTitleAttribute: title], [bar, page]),
      main: main?.window)
    if typing { made.focus = secret }
    return made
  }

  @MainActor static func privateControlChecks() async throws {
    guard let app = somebody, let id = app.bundleIdentifier else {
      print("LEFT OUT: buttons in a private window, because Finder isn’t running.")
      return
    }
    defer {
      madeUpWindow = nil
      secretTyping = false
    }
    func anchor(_ place: Bool) throws -> OverlayAnchor {
      .control(
        label: "Buy now", role: nil, identifier: nil,
        fallbackRect: place ? try OverlayRect(x: 0.1, y: 0.2, width: 0.1, height: 0.05) : nil,
        placement: nil)
    }
    let context = AnchorResolutionContext(screenFrame: desk, targetWindowBounds: room, app: app)
    func look(_ made: MadeUpWindow, _ app: NSRunningApplication?) -> CGRect? {
      madeUpWindow = made
      return VisionAnchors.findAXControlRect(app: app, label: "Buy now", role: nil, identifier: nil)
    }

    // An ordinary window, by name, by what the app calls it, and by its kind.
    let plain = window("Shop")
    try require(look(plain, app) == button)
    try require(!plain.words(of: "button").isEmpty && plain.words(of: "password").isEmpty)
    try require(
      VisionAnchors.findAXControlRect(app: app, label: nil, role: "AXButton", identifier: "buy") == button)
    try require(VisionAnchors.findAXControlRect(app: app, label: "Sell", role: nil, identifier: nil) == nil)
    for place in [true, false] {
      let found = await VisionAnchors.resolve(try anchor(place), in: context)
      try require(found?.rect == button && found?.source == .control)
    }

    // Without an app nothing is searched. That is what Saga says when it was refused.
    plain.forget()
    try require(look(plain, nil) == nil && plain.asked.isEmpty)

    // Private windows, by their title or only by a sign in the toolbar, a dialog that belongs to one,
    // and one where somebody types a password. The title and that sign have to be read to know.
    // Nothing in the window is.
    let closed = [
      window("Shop - Google Chrome (Incognito)"), window("Shop — Private Browsing"),
      window("Shop", badge: "Private"), window("Shop", badge: "InPrivate"),
      window("Shop", typing: true), window("Pay", over: window("Shop (Incognito)")),
      window("Pay", over: window("Shop", badge: "Private")),
    ]
    for made in closed {
      let found = look(made, app)
      guard found == nil, made.words().allSatisfy({ $0.hasPrefix("window ") || $0.hasPrefix("badge ") })
      else { fatalError("Looked into a private window: \(made.words()), found \(String(describing: found))") }
      // The drawing goes to its fallback place, or there is none.
      try require(VisionAnchors.resolveSync(try anchor(true), in: context)?.rect == spotted)
      let (placed, unplaced) = (
        await VisionAnchors.resolve(try anchor(true), in: context),
        await VisionAnchors.resolve(try anchor(false), in: context)
      )
      try require(placed?.rect == spotted && unplaced == nil)
      try require(made.words().allSatisfy { $0.hasPrefix("window ") || $0.hasPrefix("badge ") })
    }

    try require(look(window("Pay", over: window("Shop")), app) == button)

    // An app that is too slow with the one answer that shows the window is private. No answer doesn't
    // make it an ordinary one.
    let badge = { window("Shop", badge: "Private") }
    let slow: [(MadeUpWindow, String, String)] = [
      (window("Shop (Incognito)"), "window", kAXTitleAttribute),
      (window("Pay", over: window("Shop (Incognito)")), "app", kAXMainWindowAttribute),
      (window("Shop", typing: true), "app", kAXFocusedUIElementAttribute),
      (window("Shop", typing: true), "password", kAXSubroleAttribute),
      (badge(), "window", kAXChildrenAttribute), (badge(), "toolbar", kAXRoleAttribute),
      (badge(), "toolbar", kAXChildrenAttribute), (badge(), "badge", kAXRoleAttribute),
      (badge(), "badge", kAXValueAttribute),
    ]
    for (made, part, what) in slow {
      made.slow = (part, what)
      guard look(made, app) == nil, made.words().allSatisfy({ $0.hasPrefix("window ") || $0.hasPrefix("badge ") })
      else { fatalError("Too slow about \(part) \(what), and still looked into: \(made.words())") }
    }

    // Somebody goes on to the password in a window that was fine a moment ago.
    let shop = window("Shop")
    try require(look(shop, app) == button)
    shop.focus = shop.window.all.first { $0.name == "password" }
    shop.forget()
    try require(look(shop, app) == nil && shop.words(of: "button").isEmpty)
    shop.focus = nil
    try require(look(shop, app) == button)

    // An app on the person's own list isn't asked a single thing, not even its title. It counts at
    // once, also for a window that was fine a moment ago.
    let mine = Preferences.shared.customExcludedBundleIDs.filter { $0 != id }
    Preferences.shared.setCustomExcludedBundleIDs(mine + [id])
    let answers = [window("Shop"), shop].map { made in
      made.forget()
      return (found: look(made, app), asked: made.asked)
    }
    let place = VisionAnchors.resolveSync(try anchor(true), in: context)?.rect
    // First the list goes back. A check that stops the run would leave it behind for the next one.
    Preferences.shared.setCustomExcludedBundleIDs(mine)
    for (found, asked) in answers {
      guard found == nil, asked.isEmpty else { fatalError("Asked a skipped app: \(asked)") }
    }
    try require(place == spotted)
    try require(look(shop, app) == button)
    // The same window under a private name.
    shop.forget()
    shop.title = "Shop (Incognito)"
    try require(look(shop, app) == nil && shop.words(of: "button").isEmpty)

    // While a password is typed anywhere, nothing is asked either.
    secretTyping = true
    let quiet = window("Shop")
    try require(look(quiet, app) == nil && quiet.asked.isEmpty)
    secretTyping = false

    // All the way through, as Saga draws: a ring and a note about the button.
    func draw(_ made: MadeUpWindow, _ place: Bool) async throws -> OverlayController {
      let target =
        #"{"kind":"control","label":"Buy now"\#(place ? #","fallbackRect":"# + spot : "")}"#
      let drawing = try OverlayScene.decode(
        from: """
          {"version":1,"primitives":[
          {"kind":"highlight","id":"ring","target":\(target),"shape":"circle"},
          {"kind":"callout","id":"note","step":1,"title":"Buy","body":"This pays.","anchor":\(target)}]}
          """)
      let controller = OverlayController(presentOnScreen: false)
      madeUpWindow = made
      await controller.renderResolved(drawing, on: desk, targetWindowBounds: room, app: app)
      madeUpWindow = nil
      return controller
    }
    func ring(_ controller: OverlayController) -> CGPoint? {
      controller.panel(for: "ring").map { CGPoint(x: flip($0.frame).midX, y: flip($0.frame).midY) }
    }
    func near(_ a: CGPoint?, _ b: CGRect) -> Bool {
      a.map { hypot($0.x - b.midX, $0.y - b.midY) < 12 } ?? false
    }
    // Going through the toolbar is the slow part. One drawing does it once, for the ring, the note and
    // the other buttons around them together. The answer only holds for a second.
    func once(_ made: MadeUpWindow, since start: ContinuousClock.Instant) -> Bool {
      made.asked.filter { $0.part == "toolbar" && $0.what == "AXHidden" }.count <= 1
        || .now - start > .milliseconds(900)
    }
    for (made, place) in [(window("Shop"), true), (window("Shop"), false)] {
      let start = ContinuousClock.now
      let controller = try await draw(made, place)
      try require(near(ring(controller), button) && controller.activeIDs.count == 2)
      try require(once(made, since: start))
      controller.clear(wipe: false)
    }
    for (made, place) in [
      (window("Shop (Incognito)"), true), (window("Shop (Incognito)"), false),
      (window("Shop", badge: "Private"), true), (window("Shop", badge: "Private"), false),
    ] {
      let start = ContinuousClock.now
      let controller = try await draw(made, place)
      try require(once(made, since: start))
      // Without a place there is nothing to circle. The note still comes, at the edge of the screen.
      try require(place ? near(ring(controller), spotted) : ring(controller) == nil)
      try require(controller.activeIDs.contains("note"))
      try require(made.words().allSatisfy { $0.hasPrefix("window ") || $0.hasPrefix("badge ") })
      controller.clear(wipe: false)
    }
    print("Buttons by name: private windows and skipped apps are left alone.")
  }
}

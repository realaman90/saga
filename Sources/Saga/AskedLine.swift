import AppKit
import ApplicationServices
import Carbon

// What someone asked Saga for, one line each, kept only when they switch it on: their words, the
// app, what Saga did, when, and how it ended. There is no field for an answer, typed text, a
// button's name, a picture or a file, so none of those can end up here.
struct AskedLine: Equatable, Identifiable, Sendable {
  enum Ending: Equatable, Sendable {
    case done, answered
    case stopped(TaskRecord.Outcome)

    var stored: String {
      switch self {
      case .done: "done"
      case .answered: "answered"
      case .stopped(let why): why.rawValue
      }
    }

    init?(stored: String) {
      switch stored {
      case "done": self = .done
      case "answered": self = .answered
      default:
        guard let why = TaskRecord.Outcome(rawValue: stored), why != .verified else { return nil }
        self = .stopped(why)
      }
    }

    init?(failure: Stop) {
      // A request with the person's own key in it stops here, before it is sent.
      guard failure != .invalidModel, let why = TaskRecord.Outcome(failure: failure) else {
        return nil
      }
      self = .stopped(why)
    }

    var worked: Bool { if case .stopped = self { false } else { true } }
  }

  /// "Do it like yesterday" says nothing by itself, so it points at the line it repeated.
  enum Echo: Equatable, Sendable {
    case none
    /// It says nothing by itself, and it isn't clear what it points at. Never found again.
    case question
    case of(UUID)

    var stored: String {
      switch self {
      case .none: ""
      case .question: "?"
      case .of(let id): id.uuidString
      }
    }

    init(stored: String) {
      self = UUID(uuidString: stored).map(Echo.of) ?? (stored == "?" ? .question : .none)
    }
  }

  let id: UUID
  let at: Int64
  let words: String
  /// The app it happened in, or the one in front when there was nothing to do.
  let app: String
  /// Every app that was in front while it ran.
  let apps: [String]
  let steps: [AskStep]
  let ending: Ending
  var echo = Echo.none

  func dated(_ time: Int64) -> AskedLine {
    AskedLine(
      id: id, at: time, words: words, app: app, apps: apps, steps: steps, ending: ending, echo: echo)
  }

  static let lifetime: Int64 = 90 * 86400
  static let most = 3000

  // The same checks as window notes (PrivacyFilter), and a few more, because people say things
  // they would never write down. Nil means: don't keep this one.
  static func keepable(_ raw: String, recent: [[String: String]] = []) -> String? {
    let text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard Conversation.memorable(text), !MemoryFact.wantsWrite(text),
      !BrowsingMode.isPrivate(text, recent: recent),
      !recent.contains(where: { BrowsingMode.isPrivate($0["request"] ?? "", recent: []) }),
      let clean = PrivacyFilter.sanitizeText(text), !hasSecret(clean)
    else { return nil }
    let line = clean.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard line.count > 300 || line.utf8.count > 1000 else { return line }
    var short = String(line.prefix(299))
    while short.utf8.count > 990 { short.removeLast() }
    if let space = short.lastIndex(of: " "), short.distance(from: space, to: short.endIndex) < 40 {
      short = String(short[..<space])
    }
    return short + "…"
  }

  // One-time codes, phone and card numbers, a PIN or a door code said out loud, and anything that
  // looks like a key. Losing a harmless line now and then is better than keeping a secret.
  private static func hasSecret(_ text: String) -> Bool {
    // "Four eight two one" is a number too.
    let line = normalized(text).split(separator: " ").map { word in
      let bare = word.trimmingCharacters(in: .punctuationCharacters)
      return spoken[bare] ?? String(word)
    }.joined(separator: " ")
    if line.firstMatch(of: secretNumber) != nil { return true }
    if line.firstMatch(of: /\b(?:pin|codes?|passcode|combination)\b/) != nil,
      line.firstMatch(of: /(?:\d[ -]?){3,}/) != nil
    {
      return true
    }
    return text.split(whereSeparator: { !$0.isASCII || !($0.isLetter || $0.isNumber) }).contains { word in
      guard word.count >= 10 else { return false }
      let letters = word.filter(\.isLetter).count
      let jumps = zip(word, word.dropFirst()).filter { $0.isLowercase && $1.isUppercase }.count
      return letters == word.count
        ? jumps >= 4 : letters > 0 && (jumps > 0 || word.count >= 16)
    }
  }
  private static let spoken = [
    "zero": "0", "oh": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
    "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12",
    "thirteen": "13", "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
    "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30", "forty": "40", "fifty": "50",
    "sixty": "60", "seventy": "70", "eighty": "80", "ninety": "90", "hundred": "00", "double": "0",
  ]
  private static let secretNumber =
    /(?:\d[ -]?){6,}|\b(?:my|the|your|card) pin\b|\bpin (?:is|code|number)\b|\b(?:code|combination|passcode) is\b|\b(?:otp|cvv|cvc|iban|ssn|passphrase|pass phrase|social security)\b/

  /// This line's time, app and result, with the words of the request it repeated.
  func repeating(_ first: AskedLine) -> AskedLine {
    AskedLine(
      id: first.id, at: at, words: first.words, app: app, apps: apps,
      steps: steps.isEmpty ? first.steps : steps, ending: ending)
  }
}

/// Something Saga did, as a fixed phrase. Only an app or a site keeps its name.
struct AskStep: Equatable, Sendable {
  enum Kind: String, CaseIterable, Sendable {
    case app, site, search, page, press, type, key, scroll, pointer, drag, draw, sheet, window, zoom,
      volume, brightness,
      picture, mark, more
  }
  let kind: Kind
  let name: String

  init(_ kind: Kind, _ name: String = "") {
    self.kind = kind
    self.name = Self.named(kind, name)
  }

  /// Nil for looking around, which isn't worth a line.
  init?(op: String, target: String) {
    switch op {
    case "focus": self.init(.app, target)
    case "visit": self.init(.site, target)
    case "search": self.init(.search)
    case "article": self.init(.page)
    case "press", "click", "clickAt", "doubleClick", "rightClick": self.init(.press)
    case "type", "append": self.init(.type)
    case "key", "shortcut": self.init(.key)
    case "scrollUp", "scrollDown": self.init(.scroll)
    case "moveMouse": self.init(.pointer)
    case "drag", "dragAt": self.init(.drag)
    case "gesture": self.init(.draw)
    case "sheet": self.init(.sheet)
    case "minimize", "restore", "fullScreen", "exitFullScreen", "tile", "arrange", "left", "right",
      "maximize":
      self.init(.window)
    case "zoomIn", "zoomOut": self.init(.zoom)
    case "level": self.init(target == "brightness" ? .brightness : .volume)
    case "screenshot": self.init(.picture)
    case "arrow", "circle", "star", "underline", "check", "earlier", "later", "highlight", "find",
      "overlayRender":
      self.init(.mark)
    default: return nil
    }
  }

  private static func named(_ kind: Kind, _ raw: String) -> String {
    let name = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let fits =
      switch kind {
      case .app: name.wholeMatch(of: /[\p{L}\p{N}][\p{L}\p{M}\p{N} .+&'’\-]{0,47}/) != nil
      case .site: name.wholeMatch(of: /[a-z0-9\-]+(?:\.[a-z0-9\-]+)+/) != nil && name.count <= 60
      default: false
      }
    return fits && PrivacyFilter.sanitizeText(name) != nil ? name : ""
  }

  var stored: String { name.isEmpty ? kind.rawValue : kind.rawValue + ":" + name }

  init?(stored: Substring) {
    let parts = stored.split(separator: ":", maxSplits: 1)
    guard let first = parts.first, let kind = Kind(rawValue: String(first)) else { return nil }
    self.init(kind, parts.count == 2 ? String(parts[1]) : "")
  }

  static func stored(_ steps: [AskStep]) -> String {
    var steps = steps
    while steps.map(\.stored).joined(separator: ",").utf8.count > 1000 {
      steps.remove(at: steps.count / 2)
    }
    return steps.map(\.stored).joined(separator: ",")
  }

  static func steps(stored: String) -> [AskStep] {
    stored.split(separator: ",").compactMap(AskStep.init(stored:))
  }
}

/// Follows one request from start to finish. If a skipped app, a private window or a password box
/// shows up on the way, even for a moment, nothing about the request is kept.
@MainActor final class AskTrail {
  enum Place: Equatable {
    case clear(id: String, name: String)
    case offLimits
    /// Nothing but Saga is open.
    case unknown
  }

  let id: UUID
  let words: String
  private(set) var steps = [AskStep]()
  private(set) var apps = [String]()
  private(set) var offLimits = false
  private var first = ""
  private var last = ""
  private var trying: AskStep?
  private let sight: Sight
  private var watching: NSObjectProtocol?

  /// How it sees: what is in front, and the app that goes by a name.
  struct Sight {
    let front: () -> Place
    var named: (String, AskStep.Kind) -> Place = { _, _ in .unknown }
  }

  init?(_ text: String, recent: [[String: String]] = [], id: UUID = UUID(), sight: Sight) {
    guard let words = AskedLine.keepable(text, recent: recent) else { return nil }
    self.id = id
    self.words = words
    self.sight = sight
    look()
  }

  func look() {
    guard !offLimits, case .clear(_, let name) = note(sight.front()) else { return }
    if first.isEmpty { first = name }
    last = name
  }

  @discardableResult private func note(_ place: Place) -> Place {
    switch place {
    case .offLimits:
      offLimits = true
      steps.removeAll()
      apps.removeAll()
    case .unknown: break
    case .clear(let id, _):
      let key = id.lowercased()
      if !apps.contains(key) { apps.append(key) }
    }
    return place
  }

  func tries(_ op: String, _ target: String) {
    trying = AskStep(op: op, target: target)
    // A window can be tucked away without its app ever coming to the front.
    guard !offLimits, let kind = trying?.kind, kind == .app || kind == .window, !target.isEmpty else {
      return
    }
    note(sight.named(target, kind))
  }

  /// Also looks when another app comes to the front while Saga is waiting for an answer.
  func watch() {
    guard watching == nil else { return }
    watching = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
  }

  func stop() {
    if let watching { NSWorkspace.shared.notificationCenter.removeObserver(watching) }
    watching = nil
  }

  /// A step counts once the next look at the Mac shows it went through.
  func settle(_ receipt: [String: Any]) {
    let result = receipt["result"] as? String ?? ""
    settle(receipt["recovery"] == nil && result != "missing" && result != "unchanged")
  }

  func settle(_ worked: Bool) {
    if worked, let trying { did(trying) }
    trying = nil
  }

  func did(_ step: AskStep) {
    guard !offLimits, steps.last != step else { return }
    steps.append(step)
    // A long task keeps how it started and how it ended.
    if steps.count > 24 {
      steps.remove(at: 12)
      if steps[11].kind != .more { steps[11] = AskStep(.more) }
    }
  }

  func line(_ ending: AskedLine.Ending, at time: Int64, echo: AskedLine.Echo) -> AskedLine? {
    // Every app has to be on the line, or skipping one later couldn't find it.
    guard !offLimits, apps.joined(separator: ",").utf8.count <= 1000,
      !apps.contains(where: { $0.contains(",") })
    else { return nil }
    var app = PrivacyFilter.sanitizeText(steps.isEmpty ? first : last, maxLength: 80) ?? ""
    if app.utf8.count > 400 { app = "" }
    return AskedLine(
      id: id, at: time, words: words, app: app, apps: apps, steps: steps, ending: ending, echo: echo)
  }
}

/// Where someone was while they spoke. Their words arrive a moment later, and by then another
/// window can be in front.
@MainActor final class SpokenPlace {
  private let sight: AskTrail.Sight
  private let clock: () -> TimeInterval
  private var looks = [(at: TimeInterval, hushed: Bool)]()

  init(
    sight: AskTrail.Sight? = nil,
    clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
  ) {
    self.sight = sight ?? AskPlaces().sight
    self.clock = clock
  }

  /// Called again and again while there is a voice.
  func speaking() {
    let now = clock()
    guard now - (looks.last?.at ?? -.infinity) >= 1 else { return }
    // A speech service can take most of a minute to answer.
    looks.removeAll { now - $0.at > 90 }
    looks.append((now, sight.front() == .offLimits))
  }

  /// One private moment makes the whole sentence private.
  func wasPrivate(during span: SpokenSpan?) -> Bool {
    let recent = looks.filter { clock() - $0.at < 90 }
    guard let span else { return recent.last?.hushed == true }
    let during = recent.filter { $0.at >= span.from - 1.2 && $0.at <= span.to + 1.2 }
    // Too soft to be noticed. The last look before it is the best there is.
    guard !during.isEmpty else { return recent.last { $0.at <= span.to }?.hushed == true }
    return during.contains(where: \.hushed)
  }
}

/// Looks at what is in front, with the same rules as window notes.
@MainActor final class AskPlaces {
  private lazy var browsers = Set(BrowserTarget.installed.map { $0.id.lowercased() })
  private lazy var skipped = Set(
    Preferences.shared.excludedBundleIDs.compactMap {
      NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)
        .map { AppRequest.key($0.deletingPathExtension().lastPathComponent) }
    })
  /// A window that was looked at closely and isn't private.
  private var clear: (window: AXUIElement, at: ContinuousClock.Instant)?

  var sight: AskTrail.Sight { AskTrail.Sight(front: now, named: named) }

  func named(_ name: String, _ kind: AskStep.Kind) -> AskTrail.Place {
    let key = AppRequest.key(name)
    guard !skipped.contains(key) else { return .offLimits }
    let app = NSWorkspace.shared.runningApplications.first { app in
      app.activationPolicy == .regular && app != .current
        && [app.localizedName, app.bundleURL?.deletingPathExtension().lastPathComponent]
          .compactMap { $0 }.contains { AppRequest.key($0) == key }
    }
    guard let app, let id = app.bundleIdentifier else { return .unknown }
    // A browser window moved from behind was never looked at, so it could be a private one.
    if kind == .window, app != Self.front(), browsers.contains(id.lowercased()) { return .offLimits }
    return PrivacyFilter.isExcludedBundle(
      id, customExcluded: Preferences.shared.excludedBundleIDs)
      ? .offLimits : .clear(id: id, name: app.localizedName ?? name)
  }

  func now() -> AskTrail.Place {
    guard !IsSecureEventInputEnabled() else { return .offLimits }
    guard let app = Self.front(), let id = app.bundleIdentifier else { return .unknown }
    let skipped = Preferences.shared.excludedBundleIDs
    guard !PrivacyFilter.isExcludedBundle(id, customExcluded: skipped) else { return .offLimits }
    let name = app.localizedName ?? ""
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.15)
    if let box = child(root, kAXFocusedUIElementAttribute),
      axValueOf(box, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
    {
      return .offLimits
    }
    let browser = browsers.contains(id.lowercased())
    guard let window = child(root, kAXFocusedWindowAttribute) else {
      // A browser that can't be read could be showing a private window.
      return browser ? .offLimits : .clear(id: id, name: name)
    }
    let title = axValueOf(window, kAXTitleAttribute) as? String ?? ""
    guard !PrivacyFilter.isPrivateWindowTitle(title) else { return .offLimits }
    // Looking through a window's buttons takes a moment, and a window doesn't turn private later.
    // A browser gets a second look, in case its buttons weren't there yet.
    if let clear, CFEqual(clear.window, window), !browser || .now - clear.at < .seconds(2) {
      return .clear(id: id, name: name)
    }
    guard
      PrivacyFilter.shouldCaptureForeground(
        app: app, window: window, windowTitle: title, excludedBundleIDs: skipped)
    else { return .offLimits }
    clear = (window, .now)
    return .clear(id: id, name: name)
  }

  /// The app in front, or the one right behind Saga when Saga itself is.
  private static func front() -> NSRunningApplication? {
    if let app = NSWorkspace.shared.frontmostApplication, app != .current { return app }
    let rows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    for row in rows where (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 {
      guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        let app = NSRunningApplication(processIdentifier: pid), app != .current,
        app.activationPolicy == .regular
      else { continue }
      return app
    }
    return nil
  }
}

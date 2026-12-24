import AppKit

// A picture that leaves the Mac never shows a private window or an app Saga was told to skip, not even
// one that only lies somewhere else on the screen.
extension NativeChecks {
  private static let left = CGRect(x: 0, y: 40, width: 700, height: 900)
  private static let right = CGRect(x: 720, y: 40, width: 700, height: 900)

  private static func browserWindow(
    _ title: String, at box: CGRect, badge: String? = nil, crowd: Int = 0
  ) -> MadeUpWindow.Part {
    let bar = MadeUpWindow.Part(
      "toolbar", kAXToolbarRole, CGRect(x: box.minX, y: box.minY, width: box.width, height: 40), [:],
      (0..<crowd).map { MadeUpWindow.Part("bookmark \($0)", kAXButtonRole) }
        + (badge.map { [MadeUpWindow.Part("badge", kAXStaticTextRole, .zero, [kAXValueAttribute: $0])] } ?? []))
    let button = MadeUpWindow.Part(
      "button", kAXButtonRole, CGRect(x: box.minX + 40, y: box.minY + 200, width: 120, height: 30),
      [kAXTitleAttribute: "Book a visit", kAXEnabledAttribute: true])
    return MadeUpWindow.Part(
      "window " + title, kAXWindowRole, box,
      [kAXTitleAttribute: title, kAXSubroleAttribute: kAXStandardWindowSubrole], [bar, button])
  }

  private static func row(_ id: Int, _ pid: pid_t, _ title: String, _ box: CGRect)
    -> UnseenWindows.Row
  {
    UnseenWindows.Row([
      kCGWindowNumber as String: id, kCGWindowOwnerPID as String: pid,
      kCGWindowName as String: title, kCGWindowBounds as String: box.dictionaryRepresentation,
    ])!
  }

  @MainActor static func privatePictureChecks() async throws {
    guard let target = BrowserTarget.installed.first(where: { !PrivacyFilter.isExcludedBundle($0.id) }),
      let finder = somebody
    else {
      print("LEFT OUT: private windows in pictures, because there is no browser.")
      return
    }
    let browser = MadeUpBrowser(target)
    let mine = MadeUpBrowser.number
    defer { madeUpWindow = nil }

    func unseen(
      _ windows: [MadeUpWindow.Part]?, _ rows: [UnseenWindows.Row], front: CGWindowID? = nil,
      excluded: [String] = [], slow: (String, String)? = nil
    ) -> Set<CGWindowID> {
      let made = MadeUpWindow(windows?.first ?? browserWindow("Nothing", at: left))
      made.owner = mine
      made.windows = windows
      made.slow = slow.map { (part: $0.0, what: $0.1) }
      madeUpWindow = made
      defer { madeUpWindow = nil }
      return UnseenWindows.among(rows, besides: front, excluded: excluded) {
        $0 == mine ? browser : $0 == finder.processIdentifier ? finder : nil
      }
    }
    func check(_ what: String, _ found: Set<CGWindowID>, _ wanted: Set<CGWindowID>) {
      guard found == wanted else { fatalError("\(what): left out \(found), not \(wanted)") }
    }

    let news = browserWindow("News", at: left)
    let clinic = browserWindow("Clinic", at: right, badge: "Private")
    let both = [row(1, mine, "News", left), row(2, mine, "Clinic", right)]
    let menu = row(3, mine, "", CGRect(x: 100, y: 80, width: 200, height: 300))
    let other = row(4, finder.processIdentifier, "Documents", left)

    check("ordinary windows", unseen([news], [both[0], menu, other]), [])
    check("a private sign", unseen([news, clinic], both + [other]), [2])
    check("a menu that can be of either", unseen([news, clinic], both + [menu]), [2, 3])
    check(
      "a private title",
      unseen([news, browserWindow("Clinic (Incognito)", at: right)],
        [both[0], row(2, mine, "Clinic (Incognito)", right)]), [2])
    check(
      "a private title in another app",
      unseen([news], [both[0], row(5, finder.processIdentifier, "Notes — Private", right)]), [5])
    check("a browser that says nothing", unseen(nil, both + [other]), [1, 2])
    check(
      "a slow private sign", unseen([news, clinic], both, slow: ("badge", kAXValueAttribute)), [2])
    check(
      "a private sign behind many bookmarks",
      unseen([news, browserWindow("Clinic", at: right, badge: "Private", crowd: 150)], both), [2])
    check(
      "many bookmarks and nothing private",
      unseen([browserWindow("News", at: left, crowd: 200)], [both[0]]), [])
    // In the same place only the name tells which is which.
    let above = browserWindow("Clinic", at: left, badge: "Private")
    check(
      "two in one place", unseen([news, above], [both[0], row(2, mine, "Clinic", left)]), [2])
    let twin = browserWindow("News", at: left, badge: "Private")
    let twins = [row(1, mine, "News", left), row(2, mine, "News", left)]
    check("two with one name", unseen([news, twin], twins), [1, 2])
    check("two with one name, one in front", unseen([news, twin], twins, front: 1), [2])
// The app calls it something else than the system does.
    check(
      "a private name only the system has",
      unseen([news], [row(1, mine, "News (Incognito)", left)], front: 1), [1])
    check("a window the browser doesn’t tell about", unseen([news], both), [2])
    check(
      "a button that opens a private window",
      unseen([browserWindow("News", at: left, badge: "New Private Window")], [both[0]]), [])
    // A page about private browsing isn't a private window.
    let about = "incognito - Google Search - \(target.name)"
    check(
      "a page about private browsing",
      unseen([browserWindow(about, at: left)], [row(1, mine, about, left)]), [])
    check(
      "a page about private browsing, in a private window",
      unseen([browserWindow(about, at: left, badge: "Private")], [row(1, mine, about, left)]), [1])
    for (title, says) in [
      ("Clinic - Google Chrome (Incognito)", true), ("Clinic — Mozilla Firefox Private Browsing", true),
      ("Clinic — Private Browsing", true), ("Clinic - Microsoft Edge (InPrivate)", true),
      ("Clinic — Private", true), ("Clinic (Incognito)", true), ("Clinic [InPrivate]", true),
      ("Private Browsing", true), ("Clinic", false),
      ("How to use Incognito mode - Google Chrome", nil), ("How to use Incognito mode", nil),
    ] as [(String, Bool?)] {
      guard PrivacyFilter.browserSaysPrivate(title, browser: "Safari") == says else {
        fatalError("“\(title)” isn’t told apart")
      }
    }
    check("a skipped browser", unseen([news], both + [other], excluded: [target.id]), [1, 2])
    check("a skipped app", unseen([news], [both[0], other], excluded: ["com.apple.finder"]), [4])

    // A whole task: somebody lets Saga look, and a private window is in front.
    guard
      let method = class_getInstanceMethod(
        NSWorkspace.self, #selector(getter: NSWorkspace.frontmostApplication))
    else { return }
    let answer: @convention(block) (NSWorkspace) -> NSRunningApplication? = { _ in browser }
    let real = method_setImplementation(method, imp_implementationWithBlock(answer))
    defer { method_setImplementation(method, real) }
    let prefs = Preferences.forTest(defaults: UserDefaults.forTest(), vault: TestVault())
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    for (what, window) in [
      ("an ordinary window", browserWindow("News", at: left)),
      ("a page about private browsing", browserWindow("incognito - Google Search - Browser", at: left)),
      ("a private sign", browserWindow("Clinic", at: left, badge: "Private")),
      ("a private title", browserWindow("Clinic (Incognito)", at: left)),
    ] {
      for request in ["What does this page say?", "Book a visit here"] {
        let net = FixtureTransport()
        net.replies = [
          message(#"{"op":"observe"}"#), message(#"{"op":"reply","target":"Here you go."}"#),
        ]
        let brain = try Brain(
          preferences: prefs, transport: net, bundle: policy, sharingOverride: true)
        let made = MadeUpWindow(window)
        made.owner = mine
        made.windows = [window]
        madeUpWindow = made
        defer { madeUpWindow = nil }
        let op = Operator()
        var ended = "answered"
        do {
          _ = try await op.operate(
            text: request, previous: nil, typed: true,
            in: CGRect(x: 0, y: 0, width: 1512, height: 982), sharing: .display, ink: Annotation(),
            overlaysEnabled: false, using: brain)
        } catch { ended = "\(error)" }
        let all = net.calls.map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) }
        print("  \(what), “\(request)”: \(ended), \(all.count) calls, \(op.eyes.count) pictures")
        // An ordinary window gets as far as the picture. What comes after that depends on what is on
        // the real screen, such as a password app or the lock screen.
        if !what.hasPrefix("a private") {
          guard op.eyes.count > 0 || ended != "sensitive" else {
            fatalError("Stopped at an ordinary window")
          }
          continue
        }
        guard op.eyes.count == 0, !all.contains(where: { $0.contains("image/jpeg") }) else {
          fatalError("Took a picture of \(what)")
        }
        guard ended == "sensitive", all.count == 1 else {
          fatalError("Kept trying at \(what): \(ended) after \(all.count) calls")
        }
      }
    }
    try await realPicture()
    print("Pictures: private windows and skipped apps are never in one, in front or behind.")
  }

  private static let paint = CGRect(x: 60, y: 120, width: 160, height: 120)

  /// Another program with a small pink window that calls itself private. It never comes to the front.
  @MainActor static func pinkWindow(_ title: String) async throws {
    NSApplication.shared.setActivationPolicy(.accessory)
    let window = NSWindow(
      contentRect: flip(paint), styleMask: [.titled], backing: .buffered, defer: false)
    window.title = title
    window.backgroundColor = NSColor(red: 1, green: 0, blue: 1, alpha: 1)
    window.level = .floating
    window.orderFrontRegardless()
    let end = Date().addingTimeInterval(20)
    while Date() < end, getppid() != 1 { try await Task.sleep(for: .milliseconds(100)) }
  }

  /// The whole screen as it really is, with and without that window.
  @MainActor private static func realPicture() async throws {
    guard !CallAppCheck.locked() else {
      print("LEFT OUT, because this Mac is locked: a real picture of the screen.")
      return
    }
    guard CGPreflightScreenCaptureAccess() else {
      print("LEFT OUT: a real picture of the screen, because this Mac doesn’t allow one here.")
      return
    }
    func pink(_ frame: Frame) throws -> Int {
      try frame.samples(in: paint.insetBy(dx: 40, dy: 40), pink: true)
    }
    for (title, stays) in [("Clinic (Incognito)", false), ("Clinic", true)] {
      let other = Process()
      other.executableURL = Bundle.main.executableURL
      other.arguments = ["--pink-window", title]
      try other.run()
      defer { other.terminate() }
      var there = false
      for _ in 0..<60 where !there {
        try await Task.sleep(for: .milliseconds(100))
        there = UnseenWindows.rows(on: paint).contains { $0.pid == other.processIdentifier && $0.box.width > 100 }
      }
      try require(there)
      try await Task.sleep(for: .milliseconds(300))
      let eyes = Eyes()
      let kept = try pink(try await eyes.take(containing: paint))
      let sent = try pink(try await eyes.take(containing: paint, sharing: true))
      print("  “\(title)” on the real screen: \(kept)% stays here, \(sent)% would be sent")
      guard kept > 90, stays ? sent > 90 : sent == 0 else {
        fatalError("The picture of the screen is wrong about “\(title)”")
      }
    }
  }
}

extension Frame {
  /// How much of this place is pink, in percent.
  fileprivate func samples(in area: CGRect, pink: Bool) throws -> Int {
    let scale = CGFloat(pixels.width) / bounds.width
    let part = CGRect(
      x: (area.minX - bounds.minX) * scale, y: (area.minY - bounds.minY) * scale,
      width: area.width * scale, height: area.height * scale)
    guard let crop = pixels.cropping(to: part) else { throw Stop.noTarget }
    let side = 20
    var bytes = [UInt8](repeating: 0, count: side * side * 4)
    guard
      let context = CGContext(
        data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Stop.noTarget }
    context.draw(crop, in: CGRect(x: 0, y: 0, width: side, height: side))
    let hits = stride(from: 0, to: bytes.count, by: 4).filter {
      bytes[$0] > 190 && bytes[$0 + 1] < 110 && bytes[$0 + 2] > 190
    }
    return hits.count * 100 / (side * side)
  }
}

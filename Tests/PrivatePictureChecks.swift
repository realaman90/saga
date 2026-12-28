import AppKit

// A picture that leaves the Mac never shows a private window or an app Saga was told to skip, not even
// one that only lies somewhere else on the screen.
extension NativeChecks {
  private static let left = CGRect(x: 0, y: 40, width: 700, height: 900)
  private static let right = CGRect(x: 720, y: 40, width: 700, height: 900)

  private static func browserWindow(
    _ title: String, at box: CGRect, badge: String? = nil, crowd: Int = 0,
    under more: MadeUpWindow.Part? = nil
  ) -> MadeUpWindow.Part {
    let bar = MadeUpWindow.Part(
      "toolbar", kAXToolbarRole, CGRect(x: box.minX, y: box.minY, width: box.width, height: 40), [:],
      ["Back", "Forward", "Reload"].map {
        MadeUpWindow.Part($0, kAXButtonRole, .zero, [kAXDescriptionAttribute: $0])
      } + (0..<crowd).map { MadeUpWindow.Part("bookmark \($0)", kAXButtonRole) }
        + (badge.map { [MadeUpWindow.Part("badge", kAXStaticTextRole, .zero, [kAXValueAttribute: $0])] } ?? []))
    let button = MadeUpWindow.Part(
      "button", kAXButtonRole, CGRect(x: box.minX + 40, y: box.minY + 200, width: 120, height: 30),
      [kAXTitleAttribute: "Book a visit", kAXEnabledAttribute: true])
    return MadeUpWindow.Part(
      "window " + title, kAXWindowRole, box,
      [kAXTitleAttribute: title, kAXSubroleAttribute: kAXStandardWindowSubrole],
      (more.map { [$0] } ?? []) + [bar, button])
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
    // Its sign came after the first look.
    check("a private window in front", unseen([news, clinic], both, front: 2), [2])
    check(
      "a private window in front of an ordinary one in the same place",
      unseen([news, above], [both[0], row(2, mine, "Clinic", left)], front: 2), [2])
    check(
      "a private window in front that got slow",
      unseen([news, clinic], both, front: 2, slow: ("badge", kAXValueAttribute)), [2])
    // Whoever asked for the picture looked at the one in front. Without an answer that stays so.
    let unknown = browserWindow("Clinic", at: right, badge: "Private")
    check(
      "a slow window in front",
      unseen([news, unknown], both, front: 2, slow: ("badge", kAXValueAttribute)), [])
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
    // A browser says it in its own language. These are read from the browsers themselves.
    let chrome = [
      ("Incognito", "Incognito (2)"), ("Inkognito", "Inkognito (2)"), ("Incognito", "2 avointa incognito-ikkunaa"),
      ("Navigation privée", "Navigation privée (2)"), ("गुप्त", "गुप्त (2)"), ("incógnito", "Incógnito (2)"),
      ("anonym", "Inkognito (2)"), ("Modo anônimo", "Anônimas (2)"), ("инкогнито", "2 окна в режиме инкогнито"),
      ("التصفح المتخفي", "3 نوافذ للتصفُّح المتخفي"), ("无痕", "无痕模式（已打开 2 个窗口）"),
    ]
    let ordinary = [
      ("Gast", "Gast"), ("gäst", "Gäst"), ("invité", "Invité"), ("uppdatering tillgänglig", "Uppdatera"),
      ("mise à jour disponible", "Mettre à jour"), ("Update is available", "Update"),
    ]
    for (word, button) in chrome {
      let title = "Clinic - Google Chrome (\(word))"
      check("“\(button)” on a button", unseen([news, browserWindow("Clinic", at: right, badge: button)], both), [2])
      check("“\(title)”", unseen([news, browserWindow(title, at: right)], both), [2])
    }
    for (word, button) in ordinary {
      let title = "Clinic - Google Chrome (\(word))"
      check("“\(title)”", unseen([news, browserWindow(title, at: right, badge: button)], both), [])
    }
    // A small window that a page opened has no buttons at all.
    let small = MadeUpWindow.Part(
      "small", kAXWindowRole, right,
      [kAXTitleAttribute: "Clinic – Google Chrome (Inkognito)", kAXSubroleAttribute: kAXStandardWindowSubrole])
    check("a small private window", unseen([news, small], both), [2])
    // Chrome in Russian puts the name of a profile there, and the button has it as well.
    let profile = "Clinic - Google Chrome (Работа)"
    check("a profile", unseen([news, browserWindow(profile, at: right, badge: "Работа")], both), [])
    // Bookmarks can be called anything.
    for (bar, folder) in [("Bookmarks", "Private"), ("Bokmärken", "Inkognito"), ("Favoris", "Navigation privée"),
      ("Marque-pages", "Navigation privée")] {
      let bookmarks = MadeUpWindow.Part(
        "bookmarks", kAXToolbarRole, .zero, [kAXDescriptionAttribute: bar],
        [MadeUpWindow.Part("folder", kAXPopUpButtonRole, .zero, [kAXTitleAttribute: folder])])
      check("a bookmark called “\(folder)”", unseen([news, browserWindow("Clinic", at: right, under: bookmarks)], both), [])
      check(
        "the same in a private window",
        unseen([news, browserWindow("Clinic", at: right, badge: "Inkognito", under: bookmarks)], both), [2])
    }
    for label in [
      "Privat surfning", "Yksityinen selaus", "Privat browsing", "Navigation privée", "Navegación privada",
      "Privat surfinformation", "smart sökfält i ett privat fönster", "smart søgefelt i et privat vindue",
      "älykäs hakukenttä yksityisessä ikkunassa", "champ de recherche intelligente dans une fenêtre privée",
      "गोपनीय विंडो में स्मार्ट खोज फ़ील्ड", "campo de búsqueda inteligente en una ventana privada",
    ] {
      check("“\(label)”", unseen([news, browserWindow("Clinic", at: right, badge: label)], both), [2])
    }
    for label in [
      "Privat", "Privé", "Open a new private browsing window (⇧⌘P)", "Bagong Private Window",
      "Nytt inkognitofönster", "Nytt privat fönster", "Nouvelle fenêtre de navigation privée",
      "Nouvelle fenêtre privée", "Uusi incognito-ikkuna", "Nuova finestra Incognito", "Nueva ventana de Incógnito", "Öppna länk i nytt privat fönster",
    ] {
      check("“\(label)”", unseen([news, browserWindow("Clinic", at: right, badge: label)], both), [])
    }
    for (title, browser, says) in [
      ("Klinik – Google Chrome (Inkognito)", "Google Chrome", true), ("Klinik - Google Chrome（无痕）", "Google Chrome", true),
      ("„Klinik– „Google Chrome““ (Inkognito)", "Google Chrome", true),
      ("Klinik - Google Chrome (Inkognito) (uppdatering tillgänglig)", "Google Chrome", true),
      ("Klinik - Google Chrome Beta (Inkognito)", "Google Chrome Beta", true),
      ("Klinik - Brave (Privat)", "Brave Browser", true), ("Klinik - Brave (Приватное)", "Brave Browser", true),
      ("Klinik — Privat surfning", "Firefox", true), ("Mozilla Firefox — Navigation privée de Mozilla Firefox", "Firefox", true),
      ("Klinik - Google Chrome (Inkognito) (Update (2))", "Google Chrome", true),
      ("Klinik - 개발자용 Chrome (시크릿 모드)", "Google Chrome Dev", true),
      ("Klinik različica beta Google Chroma (anonimni način)", "Google Chrome Beta", true),
      ("Brabhsadh prìobhaideach – Mozilla Firefox", "Firefox", true),
      ("Klinik, privat surfning", "Safari", true), ("Klinik، التصفح الخاص", "Safari", true),
      ("Klinik、プライベートブラウズ", "Safari", true), ("Privat surfning", "Safari", true), ("Klinik — गोपनीय ब्राउज़िंग", "Safari", true),
      ("Klinik - Google Chrome (uppdatering tillgänglig)", "Google Chrome", false),
      ("Klinik - Google Chrome (gäst)", "Google Chrome", false),
      ("Klinik - Google Chrome – Anna (Privat)", "Google Chrome", false),
      ("Klinik - Google Chrome: Anna (Privat)", "Google Chrome", false),
      ("Vad är inkognito? (Inkognito) - Google Chrome", "Google Chrome", false),
      ("Klinik - Google Chrome – Privat surfning", "Google Chrome", false),
      ("Så fungerar Google Chrome (anonym)", "Google Chrome", false),
      ("Kalender — Privat surfning?", "Google Chrome", false), ("Klinik, privat surfning", "Google Chrome", false),
      ("Vad är privat surfning? - Google Chrome", "Google Chrome", false),
      ("Privat surfning", "Firefox", false), ("Navigation privée – Wikipédia", "Safari", false), ("Privat surfning – Wikipedia", "Firefox", false),
      ("Interview (anonym)", "Safari", false), ("Kalender — Privat", "Safari", false),
    ] as [(String, String, Bool?)] {
      guard PrivacyFilter.browserSaysPrivate(title, browser: browser) == says else {
        fatalError("“\(title)” isn’t told apart")
      }
    }
    for title in ["Interview (anonym)", "Rapport (गुप्त)", "Kalender — Privat", "Inkognito.mov"] {
      guard !PrivacyFilter.isPrivateWindowTitle(title) else { fatalError("“\(title)” in any other app") }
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
      ("a private sign that is slow to come", browserWindow("Clinic", at: left, badge: "Private")),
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
        if what.hasSuffix("slow to come") { made.slow = ("toolbar", kAXChildrenAttribute) }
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
    try await slowBrowsers(browser, mine, finder)
    try await realPicture()
    print("Pictures: private windows and skipped apps are never in one, in front or behind.")
  }

  /// A browser that is too slow to say what its window is gets no picture. An ordinary window isn't
  /// held up by that for long, and other apps aren't at all.
  @MainActor private static func slowBrowsers(
    _ browser: NSRunningApplication, _ mine: pid_t, _ finder: NSRunningApplication
  ) async throws {
    func bar(_ parts: [MadeUpWindow.Part]) -> MadeUpWindow.Part {
      MadeUpWindow.Part(
        "window", kAXWindowRole, left,
        [kAXTitleAttribute: "Clinic", kAXSubroleAttribute: kAXStandardWindowSubrole],
        [MadeUpWindow.Part("toolbar", kAXToolbarRole, left, [:], parts)])
    }
    func buttons(_ count: Int = 3) -> [MadeUpWindow.Part] {
      (0..<count).map { MadeUpWindow.Part("button", kAXButtonRole, .zero, [kAXTitleAttribute: "Button \($0)"]) }
    }
    func badge(_ says: String = kAXValueAttribute) -> MadeUpWindow.Part {
      MadeUpWindow.Part("badge", kAXStaticTextRole, .zero, [says: "Private"])
    }
    func show(_ window: MadeUpWindow.Part, slow: (String, String)? = nil, owner: pid_t? = nil) {
      let made = MadeUpWindow(window)
      made.owner = owner ?? mine
      made.windows = [window]
      made.slow = slow.map { (part: $0.0, what: $0.1) }
      madeUpWindow = made
    }
    func may(_ app: NSRunningApplication? = nil, strictly: Bool = false) -> Bool {
      PrivacyFilter.shouldCaptureForeground(
        app: app ?? browser, window: madeUpWindow!.window.element, windowTitle: "Clinic",
        excludedBundleIDs: [], forTask: true, strictly: strictly)
    }
    func settle(_ app: NSRunningApplication? = nil) async {
      await WindowSide.settle(madeUpWindow!.window.element, of: app ?? browser)
    }
    func check(_ what: String, _ right: Bool) {
      guard right else { fatalError("Slow browsers: \(what)") }
    }
    func askedToolbar() -> Bool { madeUpWindow!.asked.contains { $0.part == "toolbar" } }
    defer { madeUpWindow = nil }
    let private_ = "Something private is in front"

    // Every question about the toolbar can be the slow one.
    for slow in [
      ("window", kAXRoleAttribute), ("window", kAXChildrenAttribute), ("toolbar", kAXRoleAttribute),
      ("toolbar", kAXChildrenAttribute), ("button", kAXTitleAttribute), ("button", "AXHidden"),
    ] {
      show(bar(buttons()), slow: slow)
      check("a picture without knowing, \(slow)", !may() && !may(strictly: true))
      check("no word about it", PrivacyFilter.couldNotTell)
      check("the wrong words", !Stop.sensitive.explanation.hasPrefix(private_))
    }
    // The browser answers again.
    show(bar(buttons()))
    check("an ordinary window", may())
    show(bar(buttons() + [badge()]))
    check("a private window", !may() && !PrivacyFilter.couldNotTell)
    check("the words for something private", Stop.sensitive.explanation.hasPrefix(private_))
    show(bar(buttons() + [badge()]))
    madeUpWindow!.single = true
    check("a private window, one question at a time", !may() && !PrivacyFilter.couldNotTell)
    show(bar(buttons()))
    madeUpWindow!.single = true
    check("an ordinary window, one question at a time", may())
    show(bar(buttons()), slow: ("button", kAXHelpAttribute))
    madeUpWindow!.single = true
    check("a slow window, one question at a time", !may() && PrivacyFilter.couldNotTell)
    show(bar(buttons(1000)))
    // A busy Mac can need more than one short look.
    check("a crowded toolbar", (0..<8).contains { _ in may() })
    show(bar(buttons(1000) + [badge()]))
    check(
      "a crowded toolbar with a private sign",
      (0..<8).contains { _ in !may() && !PrivacyFilter.couldNotTell } && !may())
    // Far too much for the short look. The longer one gets to the end, and then it is known.
    show(bar(buttons(2500)))
    check("a picture before the end of the toolbar", !may() && PrivacyFilter.couldNotTell)
    await settle()
    check("a window that was read to the end", may())
    show(bar(buttons(2500) + [badge()]))
    check("a sign at the end of a long toolbar, too early", !may() && PrivacyFilter.couldNotTell)
    await settle()
    check("a sign at the end of a long toolbar", !may() && !PrivacyFilter.couldNotTell)

    // A button that only looked like a private sign doesn't block a window for good.
    let bank = bar(buttons() + [badge()])
    show(bank)
    check("a window with a button that looks like a private sign", !may())
    madeUpWindow!.away = "badge"
    check("right after that button is gone", !may())
    let since = ContinuousClock.now

    // What was found counts for a moment, and then a slow browser is asked again.
    let plain = bar(buttons())
    show(plain)
    check("a window before its browser gets slow", may())
    show(plain, slow: ("toolbar", kAXChildrenAttribute))
    check("a window right after its browser got slow", may())
    try await Task.sleep(for: .milliseconds(5100))
    check("a slow window after a while", !may() && PrivacyFilter.couldNotTell)
    var start = ContinuousClock.now
    await settle()
    check("a browser that hangs", !may() && .now - start < .milliseconds(4500))
    start = .now
    await settle()
    check("waiting twice for a browser that hangs", .now - start < .milliseconds(600))

    // Every private sign that was seen counts, also when the browser is slow or hides it afterwards.
    let sign = badge()
    let toolbar = MadeUpWindow.Part("toolbar", kAXToolbarRole, left, [:], buttons() + [sign])
    let clinic = MadeUpWindow.Part(
      "window", kAXWindowRole, left, [kAXTitleAttribute: "Clinic"], [toolbar])
    show(clinic)
    check("a private window that answers", !may() && !PrivacyFilter.couldNotTell)
    show(clinic, slow: ("toolbar", kAXChildrenAttribute))
    check("a private window that got slow", !may() && !PrivacyFilter.couldNotTell)
    show(clinic)
    madeUpWindow!.broken = "toolbar"
    check("a private window without its toolbar", !may())
    try await Task.sleep(for: .milliseconds(1100))
    check("a private window without its toolbar, later", !may())

    // The toolbar is crowded and puts the sign away.
    show(clinic)
    madeUpWindow!.away = "badge"
    check("a private window that puts its sign away", !may() && !PrivacyFilter.couldNotTell)
    // A name that told, and then a slow browser.
    let named = bar(buttons())
    show(named)
    check("an ordinary window before its name", may())
    check(
      "a private name",
      !PrivacyFilter.shouldCaptureForeground(
        app: browser, window: named.element, windowTitle: "Clinic (Incognito)", excludedBundleIDs: [],
        forTask: true))
    show(named, slow: ("toolbar", kAXChildrenAttribute))
    check("a window that had a private name", !may() && PrivacyFilter.couldNotTell)
    show(named)
    check("a page that was only called private", may())
    // What Saga remembers by itself never leans on an earlier look.
    let earlier = bar(buttons())
    show(earlier)
    check("an ordinary window before its browser got slow", may())
    show(earlier, slow: ("toolbar", kAXChildrenAttribute))
    check("a slow window for the memory", !may(strictly: true))
    // The label came, the rest of the answer didn't.
    let half = bar(buttons() + [badge(kAXTitleAttribute)])
    show(half, slow: ("badge", kAXHelpAttribute))
    madeUpWindow!.single = true
    check("a private label in half an answer", !may() && !PrivacyFilter.couldNotTell)

    // A new window has next to nothing in its toolbar. It gets a second before that counts.
    show(bar([]))
    check("a window that just opened", !may() && PrivacyFilter.couldNotTell)
    start = .now
    await settle()
    check("a window that stays without buttons", may() && .now - start < .milliseconds(2400))
    // So does one where a part went away while it was asked.
    show(bar(buttons() + [badge()]))
    madeUpWindow!.broken = "badge"
    check("a sign that couldn’t be read", !may() && PrivacyFilter.couldNotTell)
    madeUpWindow!.broken = nil
    await settle()
    check("a sign that can be read again", !may() && !PrivacyFilter.couldNotTell)
    // The sign comes while the longer look goes on.
    let late = bar([badge()])
    show(late)
    madeUpWindow!.broken = "badge"
    let looked = Task { await WindowSide.settle(late.element, of: browser) }
    try await Task.sleep(for: .milliseconds(300))
    madeUpWindow!.broken = nil
    _ = await looked.value
    check("a sign that came late", !may() && !PrivacyFilter.couldNotTell)
    // It closes while Saga waits, and another one can be in its place.
    let leaving = bar([])
    show(leaving)
    let waited = Task { await WindowSide.settle(leaving.element, of: browser) }
    try await Task.sleep(for: .milliseconds(300))
    madeUpWindow!.broken = "window"
    let stayed = await waited.value
    check("a window that closed during the wait", !stayed && !may())
    // A window that closed says nothing about the next one.
    let closing = bar(buttons())
    show(closing)
    check("a window before it closes", may())
    madeUpWindow!.broken = "window"
    check("a window that closed", !may())
    let rest = Duration.milliseconds(10_100) - (.now - since)
    if rest > .zero { try await Task.sleep(for: rest) }
    show(bank)
    madeUpWindow!.away = "badge"
    check("a while after that button is gone", may())

    // Other apps have no private windows.
    show(bar(buttons()), slow: ("toolbar", kAXChildrenAttribute), owner: finder.processIdentifier)
    check("another slow app", may(finder))
    check("another slow app, for the memory", !may(finder, strictly: true) && !PrivacyFilter.couldNotTell)
    print("Slow browsers: no picture until Saga knows, and ordinary windows aren’t held up.")
  }

  /// Not at the left edge: Stage Manager moves windows away from there.
  private static let paint = CGRect(x: 640, y: 160, width: 160, height: 120)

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

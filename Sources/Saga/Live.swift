import AppKit
import ApplicationServices
import Carbon
import os

private let sagaTaskLog = Logger(subsystem: "com.realaman90.saga", category: "task")

// A bar click may make Saga itself frontmost. Keep a short-lived reference
// to the actual verified window, never its title, contents or click positions.
@MainActor struct NavigationWindow {
  let app: NSRunningApplication
  let window: AXUIElement

  init?(_ app: NSRunningApplication?) {
    guard let app, let view = try? Viewport.read(app),
      NSWorkspace.shared.frontmostApplication == app,
      !Sharing.protectedApp(app.bundleIdentifier ?? "")
    else { return nil }
    self.app = app
    window = view.window
  }

  /// `inView`, with time for a slow browser to say what its window is. When something else is in front
  /// or on top by then, it isn't what was meant, and nothing may be typed or closed there.
  static func inViewSettled() async throws -> NavigationWindow? {
    let front = NSWorkspace.shared.frontmostApplication
    let top = VisionAnchors.frontmostNonSagaWindowSnapshot(passingPrivate: false)?.windowID
    if let seen = inView() { return seen }
    guard PrivacyFilter.couldNotTell, let top else { return nil }
    await WindowSide.settleFront(behind: true)
    let seen = inView()
    guard NSWorkspace.shared.frontmostApplication == front,
      VisionAnchors.frontmostNonSagaWindowSnapshot(passingPrivate: false)?.windowID == top
    else { throw Stop.focus }
    return seen
  }

  /// The window the person sees behind Saga, or behind an app that has no window open. Nothing when
  /// the one on top must be left alone, even if there is another behind it.
  static func inView() -> NavigationWindow? {
    guard AXIsProcessTrusted(), !Sharing.secureTyping,
      let top = VisionAnchors.frontmostNonSagaWindowSnapshot(passingPrivate: false),
      let app = NSRunningApplication(processIdentifier: top.ownerPID), !app.isTerminated
    else { return nil }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    // An app can have several windows open. Only the one on top is meant.
    guard let window = child(root, kAXFocusedWindowAttribute), let box = rect(window),
      top.shows(window), ActionGuard.owns(window, app.processIdentifier),
      axValueOf(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
      axValueOf(window, kAXMinimizedAttribute) as? Bool != true,
      (try? Sharing.check(app, Viewport(window: window, box: box))) != nil,
      PrivacyFilter.shouldCaptureForeground(
        app: app, window: window,
        windowTitle: axValueOf(window, kAXTitleAttribute) as? String ?? "",
        excludedBundleIDs: Preferences.shared.excludedBundleIDs, forTask: true)
    else { return nil }
    return NavigationWindow(app: app, window: window)
  }
  private init(app: NSRunningApplication, window: AXUIElement) {
    self.app = app
    self.window = window
  }

  func matches(_ foreground: NSRunningApplication?) -> Bool {
    guard !app.isTerminated, foreground == app || foreground == .current else { return false }
    if foreground == app {
      guard let view = try? Viewport.read(app) else { return false }
      return CFEqual(view.window, window)
    }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    guard let focused = child(root, kAXFocusedWindowAttribute) else { return false }
    return CFEqual(focused, window) && axValueOf(window, kAXMinimizedAttribute) as? Bool != true
  }
  func resume() async throws {
    let space = NSWorkspace.shared
    guard space.frontmostApplication == .current, matches(.current) else { throw Stop.focus }
    try Task.checkCancellation()
    guard app.activate(options: []) else { throw Stop.focus }
    for _ in 0..<12 {
      try await Task.sleep(nanoseconds: 50_000_000)
      guard let front = space.frontmostApplication, front == .current || front == app
      else { throw Stop.focus }
      if front == app, matches(front) { return }
    }
    throw Stop.focus
  }
}

enum LiveOutcome {
  case complete
  /// `canShow`: it is about one place on the screen, so Saga can point at it too.
  case display(String, surface: String, canShow: Bool)
}

// The first pass may inspect the foreground and hand the operator its
// bindings. Only the task model can decide to open a different app or site.
@MainActor private final class FirstLook {
  var buttons: ButtonSession?
  var inputs: InputTargets?
  var canvas: DraftSession?

  func prepare(
    _ op: String, request: String, initial: ForegroundBinding, document: ViewDocument,
    access: DocumentAccess
  ) async throws -> Bool {
    let app = initial.app
    try initial.validate()
    do {
      let view = try await access.controls(
        app, request: request, startingDocument: document)
      try initial.validate(requireField: op == "inspect")
      switch op {
      case "canvas":
        // Pre-bind a drawing editor on the active browser page, including when the
        // user refers to the already-open canvas without repeating its site name.
        guard let page = try WebPage.read(app, in: view), let rawHost = page.url.host else {
          return false
        }
        let bare = rawHost.lowercased().hasPrefix("www.")
          ? String(rawHost.lowercased().dropFirst(4)) : rawHost.lowercased()
        guard let home = try? PublicHomepage(
            host: bare, request: request, recent: [], confirm: false, namedEditor: true,
            currentHost: bare),
          home.containsEditor(page.url),
          !(try DraftTool.available(in: page, app: app, forButtons: true)).isEmpty
        else { return false }
        canvas = try DraftSession(app: app, view: view, page: page)
      case "inspectUI":
        let session = try ButtonSession(app: app, view: view, request: request, turn: 1)
        guard !session.wire.isEmpty else { return false }
        buttons = session
      case "inspect":
        let candidates = try InputTargets(app: app, request: request)
        guard !candidates.options.isEmpty else { return false }
        inputs = candidates
      default: return false
      }
      return true
    } catch let reason as Stop {
      switch reason {
      case .cancelled, .focus, .changed, .sensitive: throw reason
      default: return false
      }
    }
  }
}

@MainActor private final class Scene {
  let app: NSRunningApplication, view: Viewport
  let controls: [String: NavigationControl]
  let page: WebPage?
  let links: [String: ReadingLink]
  init(browse: Bool, request: String, lookup: SiteLookup? = nil, arrivalOnly: Bool = false) throws {
    guard let active = NSWorkspace.shared.frontmostApplication else { throw Stop.focus }
    app = active
    let current = try Viewport.read(active)
    view = current
    try Sharing.check(active, current)
    let web = browse ? try WebPage.read(active, in: current) : nil
    page = web
    if let lookup {
      guard let web, lookup.matches(web.url) else { throw Stop.changed }
    }
    if arrivalOnly || lookup != nil {
      links = lookup == nil ? [:] : web?.links(in: active, lookup: lookup) ?? [:]
      controls = [:]
      return
    }
    links = web?.links(in: active) ?? [:]
    var choices = try current.controls(in: active, request: request)
    if web == nil {
      let tree = try AXDestinationTree(app: active, view: current)
      do {
        for (label, match) in try tree.destinations(request: request) {
          choices[label, default: []].append(match.control)
        }
      } catch Stop.noTarget {
        // A truncated collection cannot contribute a destination. Other
        // controls still need their own complete scan before a press.
      } catch Stop.changed {
        try tree.validate()
      }
    }
    controls = NavigationPolicy.unique(choices, request: request)
  }
  func validate() throws {
    try Task.checkCancellation()
    let fresh = try Viewport.read(app)
    guard CFEqual(fresh.window, view.window), fresh.box == view.box else { throw Stop.changed }
    try Sharing.check(app, fresh)
    try page?.verify(app, fresh)
  }
}

extension Operator {
  private func search(_ query: String, site: SearchSite, request: String, browser: BrowserTarget)
    async throws
    -> SiteLookup?
  {
    let url = try site.url(for: query, request: request)
    let lookup = site == .site ? try SiteLookup(name: query, request: request) : nil
    try tick("searching")
    let before = WebPage.address(
      in: NSWorkspace.shared.runningApplications.first { browser.matches($0) })
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    let app = try await NSWorkspace.shared.open(
      [url], withApplicationAt: browser.url, configuration: config)
    guard browser.matches(app) else { throw Stop.focus }
    // Avoid sampling the previously active tab during browser startup.
    let words = normalized(query).split(separator: " ").filter { $0.count >= 3 }
    var readable = false
    for round in 0..<40 {
      try await Task.sleep(nanoseconds: 150_000_000)
      guard let view = try? Viewport.read(app) else { continue }
      let title = normalized(axValueOf(view.window, kAXTitleAttribute) as? String ?? "")
      let page = (try? WebPage.read(app, in: view)) ?? nil
      readable = readable || page != nil
      let titled = !words.isEmpty && words.prefix(3).allSatisfy { title.contains($0) }
      let there: Bool
      if let page {
        // A search for the same words again leaves the address as it was.
        let same = PublicHomepage.bare(page.url.host ?? "") == PublicHomepage.bare(url.host ?? "")
        there = page.url != before && (same || titled || round >= 14) || same && round >= 9
      } else {
        // Not every browser tells its address or puts the words in its title.
        there = titled || !readable && app.isActive && round >= 14
      }
      guard there else { continue }
      try await Task.sleep(nanoseconds: 500_000_000)
      let fresh = try Viewport.read(app)
      guard CFEqual(fresh.window, view.window) else { continue }
      if let lookup {
        guard let page = try WebPage.read(app, in: fresh), lookup.matches(page.url) else {
          continue
        }
      }
      steps += 1
      return lookup
    }
    throw Stop.siteUnverified
  }

  /// Somebody went to another app while Saga worked. It doesn't look at one they told it to skip, or
  /// at a private window.
  func mayFollow(_ app: NSRunningApplication) -> Bool {
    guard app != .current else { return true }
    let skipped = Preferences.shared.excludedBundleIDs
    guard let id = app.bundleIdentifier, !Sharing.protectedApp(id) else { return false }
    guard !PrivacyFilter.isExcludedBundle(id, customExcluded: skipped) else { return false }
    guard let view = try? Viewport.read(app) else { return true }
    return PrivacyFilter.shouldCaptureForeground(
      app: app, window: view.window,
      windowTitle: axValueOf(view.window, kAXTitleAttribute) as? String ?? "",
      excludedBundleIDs: skipped, forTask: true)
  }

  /// `mayFollow`, with time for a slow browser to say what its window is. Somebody can go to yet
  /// another app during that wait. What they asked for wasn't meant for that one. A browser that never
  /// answers doesn't end the task. It only gets no picture.
  private func follows(_ app: NSRunningApplication) async throws -> Bool {
    if mayFollow(app) { return true }
    guard PrivacyFilter.couldNotTell else { return false }
    await WindowSide.settleFront()
    guard NSWorkspace.shared.frontmostApplication == app else { throw Stop.focus }
    return mayFollow(app) || PrivacyFilter.couldNotTell
  }

  // Bring Saga's bound target window back to the front when focus drifts
  // transiently without user takeover (e.g. non-activating bar, popup dismissal,
  // or macOS focus shift). Never refocuses protected apps (Keychain, Settings, etc.).
  /// `overEmpty`: an app without a window is in front, so nobody loses their place. Never ask the
  /// Mac this firmly otherwise. The person may have switched away on purpose.
  func refocus(app: NSRunningApplication, window: AXUIElement, overEmpty: Bool = false) async -> Bool
  {
    guard !Task.isCancelled, !newerSpeech, !app.isTerminated,
      !Sharing.protectedApp(app.bundleIdentifier ?? "")
    else { return false }
    if NSWorkspace.shared.frontmostApplication == app,
      let current = try? Viewport.read(app), CFEqual(current.window, window)
    {
      return true
    }
    try? tick("restoringFocus")
    _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    if overEmpty {
      // Only the app in front may hand its place over. For anybody else the Mac has to be asked.
      let root = AXUIElementCreateApplication(app.processIdentifier)
      AXUIElementSetMessagingTimeout(root, 0.5)
      _ = AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    }
    _ = app.activate(options: [])
    for _ in 0..<11 {
      do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
      guard !Task.isCancelled, !newerSpeech, !app.isTerminated else { return false }
      if NSWorkspace.shared.frontmostApplication == app,
        let current = try? Viewport.read(app), CFEqual(current.window, window)
      {
        sagaTaskLog.notice("auto-refocused bound window")
        return true
      }
      _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    }
    return NSWorkspace.shared.frontmostApplication == app
  }

  /// Finder after a click on the desktop, for example: in front, with nothing to read.
  private static func windowless(_ app: NSRunningApplication?) -> Bool {
    guard let app, app != .current, !Sharing.protectedApp(app.bundleIdentifier ?? ""),
      !PrivacyFilter.isExcludedBundle(
        app.bundleIdentifier ?? "", customExcluded: Preferences.shared.excludedBundleIDs)
    else { return false }
    return (try? Viewport.read(app)) == nil && VisionAnchors.frontmostWindowSnapshot(for: app) == nil
  }

  func operate(
    text: String, previous: String?, typed: Bool = false, in area: CGRect, sharing: Sharing,
    ink: Annotation, prior: NavigationWindow? = nil,
    bookmark: WindowBookmark? = nil, recentTurns: [[String: String]] = [],
    overlays: OverlayController? = nil, overlaysEnabled: Bool = true,
    allowInstantRules: Bool = false,
    using supplied: Brain? = nil
  )
    async throws -> LiveOutcome
  {
    let brain = try supplied ?? Brain()
    let sight = askSight ?? AskPlaces().sight
    // Looking at what is in front takes a moment. Only do it when something may be kept.
    let keeps = brain.remembers || brain.learnsWords || sharing == .display
    let offLimits = heardPrivately || keeps && sight.front() == .offLimits
    sawOffLimits = offLimits || BrowsingMode.isPrivate(text, recent: recentTurns)
    defer {
      if verifiedPrivateWindow
        || !sawOffLimits && looked && sharing == .display && sight.front() == .offLimits
      {
        sawOffLimits = true
      }
    }
    if brain.remembers || brain.learnsWords, offLimits { brain.keepPrivate() }
    taskTrace = brain.taskMemory && TaskTrace.eligible(text, recent: recentTurns) ? TaskTrace() : nil
    asked =
      brain.keepsAsks
      ? AskTrail(
        text, recent: recentTurns, id: taskTrace?.id ?? UUID(), sight: sight)
      : nil
    asked?.watch()
    let trail = asked
    defer {
      if trail?.offLimits == true { sawOffLimits = true }
      taskTrace = nil
      trail?.stop()
      asked = nil
      memoryReply = brain.memoryReply
      remembered = brain.savedMemory
      lookedBack = brain.lookedBack
      brain.close()
    }
    do {
      let regretted = allowInstantRules ? await brain.heard(text) : false
      if allowInstantRules,
        let fastOutcome = try await tryInstantRule(
          text: text, typed: typed, prior: prior, recentTurns: recentTurns, regretted: regretted, in: area,
          ink: ink, brain: brain)
      {
        try Task.checkCancellation()
        if !newerSpeech && !verifiedPrivateWindow {
          await brain.finishTask(taskTrace, outcome: .verified, text: text, recent: recentTurns)
        }
        await keepAsk(.done, brain)
        return fastOutcome
      }
      let result = try await executeSteps(
        text: text, previous: previous, typed: typed, in: area, sharing: sharing, ink: ink,
        prior: prior, bookmark: bookmark, recentTurns: recentTurns,
        overlays: overlays, overlaysEnabled: overlaysEnabled,
        using: brain)
      try Task.checkCancellation()
      if !newerSpeech && !verifiedPrivateWindow {
        if case .complete = result {
          await brain.finishTask(taskTrace, outcome: .verified, text: text, recent: recentTurns)
        } else if phase == "limited" {
          await brain.finishTask(taskTrace, outcome: .limited, text: text, recent: recentTurns)
        }
      }
      if case .display = result {
        await keepAsk(phase == "limited" ? .stopped(.limited) : .answered, brain)
      } else if rounds > 0 || steps > 0 {
        // Nothing at all happened when the words weren't meant for Saga.
        await keepAsk(.done, brain)
      }
      return result
    } catch {
      let failure = Stop.reason(for: error, phase: phase, steps: steps)
      if !newerSpeech, !verifiedPrivateWindow, !Task.isCancelled,
        let outcome = TaskRecord.Outcome(failure: failure)
      {
        await brain.finishTask(taskTrace, outcome: outcome, text: text, recent: recentTurns)
      }
      asked?.settle(false)
      // Nobody answered yet, so words the microphone picked up may not have been meant for Saga.
      if typed || rounds > 0 || steps > 0 {
        await keepAsk(AskedLine.Ending(failure: failure), brain)
      }
      throw error
    }
  }

  // One line for the day page: what was asked and how it went. AskTrail decides if it may be kept.
  private func keepAsk(_ ending: AskedLine.Ending?, _ brain: Brain) async {
    guard let asked, let ending, !newerSpeech, !verifiedPrivateWindow, !Task.isCancelled else {
      return
    }
    asked.settle(true)
    asked.look()
    await brain.finishAsk(asked, ending) { !self.newerSpeech }
  }

  // Push one privacy-checked isolated window frame to the active Live WebRTC
  // video track right after an action completes so GPT-Live and Gemini Duplex
  // stay visually up to date without waiting for the next background capture tick.
  private func pushLiveFrameIfActive(
    _ brain: Brain, app: NSRunningApplication, view: Viewport
  ) async {
    guard brain.liveTurn?.video == true else { return }
    guard await WindowSide.settle(view.window, of: app) else { return }
    let excluded = Preferences.shared.excludedBundleIDs
    let title = (axValueOf(view.window, kAXTitleAttribute) as? String) ?? ""
    guard !Task.isCancelled, !Sharing.secureTyping,
      app != .current, !Sharing.protectedApp(app.bundleIdentifier ?? ""),
      CGPreflightScreenCaptureAccess(),
      (try? Sharing.check(app, view)) != nil,
      PrivacyFilter.shouldCaptureForeground(
        app: app, window: view.window, windowTitle: title, excludedBundleIDs: excluded, forTask: true)
    else { return }
    guard let frame = try? await eyes.isolated(app, view: view, maxDimension: 1440),
      let jpeg = try? await ScreenCheck.bounded(
        until: ContinuousClock.now.advanced(by: .seconds(3)),
        { try await frame.checkedJPEG(cache: .shared, excludedBundleIDs: excluded) }),
      NSWorkspace.shared.frontmostApplication == app,
      let fresh = try? Viewport.read(app),
      CFEqual(fresh.window, view.window),
      (try? Sharing.check(app, fresh)) != nil,
      PrivacyFilter.shouldCaptureForeground(
        app: app, window: fresh.window,
        windowTitle: (axValueOf(fresh.window, kAXTitleAttribute) as? String) ?? "",
        excludedBundleIDs: Preferences.shared.excludedBundleIDs, forTask: true)
    else { return }
    brain.liveTurn?.shareFrame(jpeg)
  }

  // Without a model: one unambiguous, harmless scroll, shortcut or button, or one app, website or
  // folder to open. InstantRules has the exact English commands, InstantWords every other way to say
  // them.
  // Enforces all OS access, privacy, and local verification checks; falls back
  // cleanly to the planner on anything ambiguous, risky, or unverified.
  private func tryInstantRule(
    text: String, typed: Bool, prior: NavigationWindow?, recentTurns: [[String: String]], regretted: Bool,
    in area: CGRect, ink: Annotation, brain: Brain
  ) async throws -> LiveOutcome? {
    if let (kind, wish) = LevelWords.match(text) {
      let now = try await setLevel(kind, wish)
      asked?.did(AskStep(kind == .volume ? .volume : .brightness))
      rounds += 1
      if let words = now.problem(kind) { return .display(words, surface: "bubble", canShow: false) }
      fastSteps += 1
      try tick("completed")
      return .complete
    }
    guard !BrowsingMode.isPrivate(text, recent: recentTurns),
      !MemoryFact.wantsWrite(text),
      AXIsProcessTrusted(), !Sharing.secureTyping
    else { return nil }
    let saga = NSWorkspace.shared.frontmostApplication == .current
    let clean = normalized(text)
    let wantsApp = clean.firstMatch(of: /\b(?:open|launch|switch to|go to|show|focus)\b/) != nil
    // Opening an app doesn't wait for a slow browser behind Saga.
    var behind = prior
    if saga {
      behind = wantsApp ? NavigationWindow.inView() : nil
      if !wantsApp { behind = try await NavigationWindow.inViewSettled() }
    }
    let prior = behind

    let wantsClick = clean.firstMatch(of: /\b(?:click|press|tap|hit|select)\b/) != nil

    let runningApps: [String] =
      wantsApp
      ? NSWorkspace.shared.runningApplications.compactMap { app -> String? in
        guard app.activationPolicy == .regular, !app.isTerminated, app != .current,
          let bundle = app.bundleIdentifier, !Sharing.protectedApp(bundle),
          let safe = NavigationPolicy.appName(app)
        else { return nil }
        return safe
      }
      : []
    let installedApps: [String] =
      wantsApp
      ? InstalledApplication.files().map { $0.deletingPathExtension().lastPathComponent }
      : []

    var visibleControls = [InstantControl]()
    var liveNavMap = [String: NavigationControl]()
    if wantsClick {
      let candidateApp: NSRunningApplication?
      if let front = NSWorkspace.shared.frontmostApplication, front != .current {
        candidateApp = front
      } else {
        candidateApp = prior?.app
      }
      if let app = candidateApp, app != .current,
        !Sharing.protectedApp(app.bundleIdentifier ?? ""),
        let view = try? Viewport.read(app),
        (try? Sharing.check(app, view)) != nil,
        let rawControls = try? view.controls(in: app, request: text)
      {
        let unique = NavigationPolicy.unique(rawControls, request: text)
        liveNavMap = unique
        visibleControls = unique.keys.sorted().compactMap { label -> InstantControl? in
          guard let nav = unique[label], !InstantRules.isRiskyControl(label) else { return nil }
          return InstantControl(id: label, label: label, role: nav.role.rawValue, box: nav.box)
        }
      }
    }

    var words: InstantAction?
    var match = InstantRules.match(
      request: text,
      runningApps: runningApps,
      installedApps: installedApps,
      visibleControls: visibleControls)
    // The words below know where a tab can be closed, and that "undo" isn't always about a text.
    if case .shortcut(let key) = match, key.dependsOnMore { match = nil }
    var learned = [LearnedWording.ID]()
    let front = saga ? prior?.app : NSWorkspace.shared.frontmostApplication
    if match == nil {
      let known = await brain.wordings()
      guard
        let found = InstantWords.shared.understand(
          text, apps: InstantWords.shared.apps(), asked: InstantWords.asked(recentTurns),
          browser: BrowserTarget.everyID.contains(front?.bundleIdentifier?.lowercased() ?? ""),
          typed: typed,
          // They took back what Saga just did, and no keys do that.
          before: regretted ? "" : InstantWords.before(recentTurns), learned: known)
      else { return nil }
      (words, learned) = found
      try Task.checkCancellation()
      guard !newerSpeech else { return nil }
    }

    let opening: InstantAction? =
      if case .openApp(let name, _) = match { .app(name) } else { words }
    // They may have gone somewhere else while the words were looked up.
    let now = saga ? NavigationWindow.inView()?.app : NSWorkspace.shared.frontmostApplication
    if let opening, inFront(opening, now), InstantWords.shared.again(opening) {
      await brain.doubts(learned)
      return nil
    }

    do {
      let done: LiveOutcome?
      switch (match, words) {
      case (.clickControl(let ctrl), _):
        done = try await instantly(
          click: ctrl, liveNavMap[normalized(ctrl.label)], text: text, prior: prior, ink: ink,
          brain: brain)
      case (.shortcut(let key), _), (nil, .key(let key)):
        done = try await instantly(press: key, in: front, prior: prior, brain: brain)
      case (.openApp(let name, _), _), (nil, .app(let name)):
        done = try await instantly(open: name, text: text)
      case (nil, .site(let host)): done = try await instantly(visit: host, text: text, in: area)
      case (nil, .folder(let name)): done = try await instantly(show: name)
      case (nil, nil): done = nil
      }
      if done != nil {
        await brain.used(learned)
        if let opening { InstantWords.shared.did(opening) }
        fastSteps += 1
        rounds += 1
        try tick("completed")
      }
      return done
    } catch is CancellationError {
      throw Stop.cancelled
    } catch let stop as Stop {
      if [.cancelled, .sensitive, .control, .screen, .blocked, .manual].contains(stop) || steps > 0 {
        throw stop
      }
      return nil
    } catch {
      if steps > 0 { throw error }
      return nil
    }
  }

  private func inFront(_ action: InstantAction, _ front: NSRunningApplication?) -> Bool {
    switch action {
    case .app(let name): return front.flatMap { InstantWords.name(of: $0, among: [name]) } != nil
    case .site(let host):
      guard let page = WebPage.address(in: front) else { return false }
      return (try? PublicHomepage(known: host))?.matches(page) == true
    case .folder, .key: return false
    }
  }

  /// The window the words were meant for. Saga's own bar can be in front of it.
  private func instantTarget(_ prior: NavigationWindow?) async throws -> (
    app: NSRunningApplication, view: Viewport
  )? {
    try MacAccess.current.requireDesktop()
    if NSWorkspace.shared.frontmostApplication == .current, let prior {
      try await prior.resume()
    }
    guard let app = NSWorkspace.shared.frontmostApplication, app != .current,
      !Sharing.protectedApp(app.bundleIdentifier ?? "")
    else { return nil }
    let view = try Viewport.read(app)
    try Sharing.check(app, view)
    return (app, view)
  }

  /// `meant` was in front when the words were understood. Somebody can have gone to another app since then.
  private func instantly(
    press key: InstantShortcut, in meant: NSRunningApplication?, prior: NavigationWindow?,
    brain: Brain
  ) async throws -> LiveOutcome? {
    guard let (app, view) = try await instantTarget(prior),
      app.processIdentifier == meant?.processIdentifier
    else { return nil }
    if key.chord == nil, let dir = key.scrollDirection {
      guard dir == .up || dir == .down else { return nil }
      try tick("scrolling")
      let proof = try await scrollPage(app, view: view, up: dir == .up)
      try proof.validate()
      AXTreeCache.shared.invalidate(pid: app.processIdentifier)
      taskTrace?.record(dir == .up ? .scrollUp : .scrollDown)
      asked?.did(AskStep(.scroll))
      steps += 1
    } else if let chord = key.chord {
      let field = ComputerEvent.typingField(pid: app.processIdentifier)
      switch key {
      // In Xcode this one runs the program.
      case .reload where !BrowserTarget.everyID.contains(app.bundleIdentifier?.lowercased() ?? ""):
        return nil
      // What was copied can be a command.
      case .paste where field.terminal: return nil
      case .back, .forward:
        // In a text box these keys only move the cursor. The model can press the button.
        guard !field.takesText, let page = WebPage.address(in: app) else { return nil }
        try await TandemActions.pressKey(chord, in: app, op: self)
        // Not every page changes its address. Once more would be one page too many.
        try await leaves(page, in: app)
      default: try await TandemActions.pressKey(chord, in: app, op: self)
      }
      asked?.did(AskStep(.key))
    } else {
      return nil
    }
    await pushLiveFrameIfActive(brain, app: app, view: view)
    sagaTaskLog.notice("instant-rule completed: shortcut=\(key.rawValue, privacy: .public)")
    return .complete
  }

  private func leaves(_ page: URL, in app: NSRunningApplication) async throws {
    for _ in 0..<20 {
      if let now = WebPage.address(in: app), now != page { return }
      try await Task.sleep(for: .milliseconds(100))
    }
  }

  private func instantly(open name: String, text: String) async throws -> LiveOutcome? {
    guard !InstantRules.isProtectedAppName(name) else { return nil }
    try MacAccess.current.requireDesktop()
    let proof = try await focusTarget(name, request: text)
    taskTrace?.record(.openApp)
    asked?.did(AskStep(.app, proof.name))
    verifiedSpeechName = proof.name
    sagaTaskLog.notice("instant-rule completed: openApp")
    return .complete
  }

  private func instantly(visit host: String, text: String, in area: CGRect) async throws
    -> LiveOutcome?
  {
    try MacAccess.current.requireDesktop()
    let home = try PublicHomepage(known: host)
    let browser = try BrowserTarget.resolve(nil, request: text)
    _ = try await visitHomepage(home, in: area, using: browser) {
      try Task.checkCancellation()
      guard !self.newerSpeech else { throw Stop.cancelled }
    }
    taskTrace?.record(.openPage)
    navigationSteps.append("homepage")
    asked?.did(AskStep(.site, host))
    verifiedHomepage = host
    verifiedSpeechName = host.split(separator: ".").first.map(String.init)
    sagaTaskLog.notice("instant-rule completed: openSite")
    return .complete
  }

  private func instantly(show folder: String) async throws -> LiveOutcome? {
    guard let place = InstantWords.folder(folder),
      let finder = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder")
    else { return nil }
    try MacAccess.current.requireDesktop()
    try tick("opening")
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    let app = try await NSWorkspace.shared.open(
      [place], withApplicationAt: finder, configuration: config)
    let proof = try await FocusReceipt.wait(for: app)
    try await pointer.arrive(in: proof.app, window: proof.window)
    steps += 1
    taskTrace?.record(.navigate)
    asked?.did(AskStep(.app, proof.name))
    sagaTaskLog.notice("instant-rule completed: openFolder")
    return .complete
  }

  private func instantly(
    click ctrl: InstantControl, _ observed: NavigationControl?, text: String,
    prior: NavigationWindow?, ink: Annotation, brain: Brain
  ) async throws -> LiveOutcome? {
    guard !InstantRules.isRiskyControl(ctrl.label), let observed,
      let (app, view) = try await instantTarget(prior)
    else { return nil }
    try await navigate(app, label: ctrl.label, ink: ink, observed: observed, request: text)
    asked?.did(AskStep(.press))
    await pushLiveFrameIfActive(brain, app: app, view: view)
    sagaTaskLog.notice("instant-rule completed: clickControl")
    return .complete
  }

  private func setLevel(
    _ kind: LevelKind, _ wish: LevelWish, screen: Int? = nil
  ) async throws -> LevelNow {
    try tick("settingLevel")
    let now = await Levels.apply(wish, to: kind, screen: screen)
    try Task.checkCancellation()
    if now.percent != nil, wish != .read {
      taskTrace?.record(kind == .volume ? .volume : .brightness)
      steps += 1
      if kind == .volume { changedLevel = now.sound }
    }
    sagaTaskLog.notice(
      "level: \(kind.rawValue, privacy: .public) set=\(now.percent != nil, privacy: .public) others=\(now.others?.rawValue ?? "none", privacy: .public)")
    return now
  }

  /// A private window, or an app Saga was told to skip, is never in a picture.
  private func mayPicture(_ app: NSRunningApplication, _ view: Viewport) -> Bool {
    PrivacyFilter.shouldCaptureForeground(
      app: app, window: view.window,
      windowTitle: axValueOf(view.window, kAXTitleAttribute) as? String ?? "",
      excludedBundleIDs: Preferences.shared.excludedBundleIDs, forTask: true)
  }

  // A press has already produced a local receipt before this read.
  // Never replay it to refresh a picture. The image is for the next
  // decision only, and the same binding must still hold after OCR.
  private func decisionWindow(
    _ tree: AXDestinationTree, brain: Brain, validate: () throws -> Void
  ) async throws -> String? {
    try tick("isolating")
    func recheck() throws {
      try MacAccess.current.requireDesktop()
      try validate()
    }
    guard await WindowSide.settle(tree.view.window, of: tree.app) else { throw Stop.changed }
    try recheck()
    guard mayPicture(tree.app, tree.view) else {
      try Sharing.check(tree.app, tree.view)
      brain.usedControlsOnly()
      return nil
    }
    let checked = try await ScreenCheck.observation(
      until: .now.advanced(by: .seconds(7)), closeUp: true, observing: true,
      visualQuestion: false, hasControls: true, preparing: ReaderPreparation.shared.preparing,
      display: { throw Stop.sensitive },
      isolate: {
        try tree.validate()
        let frame = try await self.eyes.isolated(tree.app, view: tree.view)
        return { try await frame.checkedJPEG() }
      }, validateControls: recheck)
    guard let checked else {
      brain.usedControlsOnly()
      return nil
    }
    try recheck()
    if brain.liveTurn?.video == true {
      brain.liveTurn?.shareFrame(checked.image)
    }
    return checked.image
  }

  // Extract the active public hostname from a foreground browser window without
  // requiring AXEnhancedUserInterface to be enabled first (Chrome exposes the
  // active URL on kAXDocumentAttribute and its toolbar address field).
  // `telling`: the name goes to the model. Then a private window and a browser Saga leaves alone
  // keep theirs, and the page isn't asked for it.
  private func activeBrowserHost(_ app: NSRunningApplication, telling: Bool) -> String? {
    guard BrowserTarget.installed.contains(where: { $0.matches(app) }),
      let view = try? Viewport.read(app),
      !telling || VisionAnchors.mayLook(into: view.window, of: app)
    else { return nil }
    var rawHost = (try? WebPage.read(app, in: view))?.url.host
    if rawHost == nil, let doc = axValueOf(view.window, kAXDocumentAttribute) {
      let url = (doc as? URL) ?? (doc as? String).flatMap(URL.init(string:))
      rawHost = url?.host
    }
    if rawHost == nil,
      let tree = try? AXDestinationTree(app: app, view: view),
      let toolbar = try? BrowserToolbar(tree, requirePrivate: false),
      let raw = axValueOf(toolbar.address, kAXValueAttribute) as? String
    {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
      rawHost = URL(string: candidate)?.host
    }
    return rawHost.flatMap(PublicHomepage.publicHost)
  }

  private func executeSteps(
    text: String, previous: String?, typed: Bool, in area: CGRect, sharing: Sharing,
    ink: Annotation, prior: NavigationWindow?,
    bookmark: WindowBookmark?, recentTurns: [[String: String]],
    overlays: OverlayController?, overlaysEnabled: Bool,
    using brain: Brain
  ) async throws -> LiveOutcome {
    var request: [String: Any] = [
      "text": text, "sharing": sharing.rawValue, "input": typed ? "typed" : "voice",
      "mode": "live", "quick": brain.quick, "recoverable": true,
    ]
    let privateWindow = BrowsingMode.isPrivate(text, recent: recentTurns)
    let appHint = privateWindow ? nil : AppHint(text, voice: !typed)
    // An explicitly named application starts a self-contained request.
    if appHint?.fact == nil {
      if let previous { request["previous"] = previous }
      if !recentTurns.isEmpty { request["recentTurns"] = recentTurns }
    }
    if let appHint {
      request["macApp"] = appHint.fact
      if appHint.fact == nil && appHint.request.opening && !appHint.ambiguous {
        request["noExactMacApp"] = true
      }
      suggestedRequest = appHint.correction
    }
    let foreground = NSWorkspace.shared.frontmostApplication
    // Saga itself is in front after a click on its bar. The person means the window behind it, and
    // never the one from a moment ago when something else, perhaps private, lies on top now.
    // Somebody who names an app doesn't mean that window, so nobody waits for it then.
    let resume: NavigationWindow?
    if foreground != .current {
      resume = nil
    } else if appHint?.fact != nil {
      resume = NavigationWindow.inView()
    } else {
      resume = try await NavigationWindow.inViewSettled()
    }
    let sameWindow =
      foreground == .current
      ? resume.map { seen in prior.map { CFEqual($0.window, seen.window) } == true } == true
      : prior?.matches(foreground) == true
    let returning = sameWindow ? resume : nil
    if sameWindow { request["sameWindow"] = true }
    let initial = ForegroundBinding(foreground)
    let startingDocument = ViewDocument(window: resume?.window ?? initial?.window)
    let currentPageHost =
      privateWindow ? nil : (resume?.app ?? foreground).flatMap { activeBrowserHost($0, telling: true) }
    var latestAnchorApp: NSRunningApplication?
    var latestAnchorWindowID: CGWindowID?
    var latestAnchorFrame: Frame?
    // Set while the last picture showed a whole screen instead of one window.
    var picturedScreen: CGRect?
    var fallbackAnchorWindow: TrackedWindowState?
    let initialExcluded = Preferences.shared.excludedBundleIDs
    if foreground == .current && returning == nil,
      let snap = VisionAnchors.frontmostNonSagaWindowSnapshot(passingPrivate: false),
      let snapApp = NSRunningApplication(processIdentifier: snap.ownerPID),
      !snapApp.isTerminated,
      !Sharing.protectedApp(snapApp.bundleIdentifier ?? ""),
      !PrivacyFilter.isExcludedBundle(
        snapApp.bundleIdentifier ?? "", customExcluded: initialExcluded)
    {
      fallbackAnchorWindow = snap
      latestAnchorApp = snapApp
      latestAnchorWindowID = snap.windowID
    } else if let active = resume?.app ?? foreground, active != .current,
      !Sharing.protectedApp(active.bundleIdentifier ?? ""),
      !PrivacyFilter.isExcludedBundle(
        active.bundleIdentifier ?? "", customExcluded: initialExcluded)
    {
      latestAnchorApp = active
      let snap = VisionAnchors.frontmostWindowSnapshot(for: active)
      latestAnchorWindowID = snap?.windowID
      if foreground == .current { fallbackAnchorWindow = snap }
    }
    if !privateWindow, overlaysEnabled { request["pet"] = DoodlePet.hint(for: text) }
    if let app = resume?.app ?? foreground {
      request["foreground"] = NavigationPolicy.appName(app)
      if let currentPageHost {
        request["pageHost"] = currentPageHost
      }
    }
    // Which apps are open on which screen, so Saga knows what is there besides the window in front.
    // A yes to a company that talks back is for the window in front, also when it does the task.
    let onlyFront = brain.liveTurn != nil || !Preferences.shared.seesScreen
    let sharesDesk = sharing == .display && !onlyFront && !privateWindow && !MemoryFact.wantsWrite(text)
    if sharesDesk, let desk = Desk.now(front: resume?.app).wire {
      request["desk"] = desk
      sawScreen = true
    }
    // When display sharing is enabled (e.g. Any Model Text-Only Live with Screen ON,
    // or Standard mode with display sharing), attach one checked, strictly window-isolated
    // screenshot right on Turn 1 so the planner sees the current window immediately
    // without burning an extra observe round-trip. Falls back to the frontmost non-Saga
    // window when Saga's own notch is momentarily frontmost.
    if sharing == .display, !privateWindow, appHint?.fact == nil, !MemoryFact.wantsWrite(text),
      brain.liveTurn == nil || brain.liveTurn?.client == true,
      let captureApp = ((resume?.app ?? (foreground != .current ? foreground : nil)) ?? latestAnchorApp),
      captureApp != .current, !captureApp.isTerminated,
      !Sharing.protectedApp(captureApp.bundleIdentifier ?? ""),
      CGPreflightScreenCaptureAccess()
    {
      do {
        let excluded = Preferences.shared.excludedBundleIDs
        let targetView: Viewport
        if NSWorkspace.shared.frontmostApplication == captureApp {
          targetView = try Viewport.read(captureApp)
        } else if let snap = fallbackAnchorWindow, snap.ownerPID == captureApp.processIdentifier,
          AXIsProcessTrusted()
        {
          let root = AXUIElementCreateApplication(captureApp.processIdentifier)
          AXUIElementSetMessagingTimeout(root, 0.3)
          guard let axWin = child(root, kAXFocusedWindowAttribute),
            snap.shows(axWin),
            axValueOf(axWin, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
            axValueOf(axWin, kAXMinimizedAttribute) as? Bool != true
          else { throw Stop.focus }
          targetView = Viewport(window: axWin, box: snap.bounds)
        } else {
          throw Stop.focus
        }
        try Sharing.check(captureApp, targetView)
        guard await WindowSide.settle(targetView.window, of: captureApp) else { throw Stop.focus }
        try Sharing.check(captureApp, targetView)
        let axTitle = (axValueOf(targetView.window, kAXTitleAttribute) as? String) ?? ""
        guard
          PrivacyFilter.shouldCaptureForeground(
            app: captureApp, window: targetView.window, windowTitle: axTitle,
            excludedBundleIDs: excluded, forTask: true)
        else { throw Stop.sensitive }
        let frame = try await eyes.isolated(captureApp, view: targetView, maxDimension: 1440)
        let jpeg = try await ScreenCheck.bounded(
          until: ContinuousClock.now.advanced(by: .seconds(4)))
        {
          try await frame.checkedJPEG(cache: .shared, excludedBundleIDs: excluded)
        }
        try Sharing.check(captureApp, targetView)
        let freshTitle = (axValueOf(targetView.window, kAXTitleAttribute) as? String) ?? ""
        guard
          PrivacyFilter.shouldCaptureForeground(
            app: captureApp, window: targetView.window, windowTitle: freshTitle,
            excludedBundleIDs: Preferences.shared.excludedBundleIDs, forTask: true)
        else { throw Stop.sensitive }
        if !frame.protectedBackground && !frame.isPrivateOrExcluded {
          latestAnchorApp = captureApp
          if frame.windowID != kCGNullWindowID {
            latestAnchorWindowID = frame.windowID
          }
          latestAnchorFrame = frame
        }
        request["image"] = jpeg
        request["isolated"] = true
        sawScreen = true
        if brain.liveTurn?.video == true {
          brain.liveTurn?.shareFrame(jpeg)
        }
      } catch is CancellationError {
        throw Stop.cancelled
      } catch {
        // Non-fatal: fall back cleanly to text/AX Turn 1 if window is protected or changed.
        // The private sign of a new window can come after the first look. Then its website stays here, and
        // nothing about this request is kept.
        if error as? Stop == .sensitive {
          request["pageHost"] = nil
          sawOffLimits = true
          brain.keepPrivate()
        }
      }
    }
    var scene: Scene?
    var arrival: FocusReceipt?
    var selection: DestinationReceipt?
    var inputs: InputTargets?
    let documentAccess = DocumentAccess()
    defer { documentAccess.restore() }
    var buttons: ButtonSession?
    var content: ViewBinding?
    var zoom: ZoomSession?
    var changedZoom = false
    var drawingProgress = DrawingProgress()
    var effect: ActionReceipt?
    var scrollMap: ScrollMap?
    var scrollProof: ScrollReceipt?
    var browser: BrowserTarget?
    var captions: [String]?
    var draft: DraftSession?
    var lookup: SiteLookup?
    var emptyLooks = 0
    var privateVisit = false
    var landed: (lookup: SiteLookup, domain: String)?
    var front = foreground?.processIdentifier
    // The website the last step opened.
    var site: (home: PublicHomepage, turn: Int)?
    // Another window came to the front while the first answer was on its way.
    var moved = false
    // A private window, a site that is still being looked for and a zoomed document keep to exactly
    // what was checked. Everywhere else pages load and windows change, and Saga looks again.
    func strict() -> Bool {
      privateVisit || browser != nil || captions != nil || content != nil || zoom != nil
    }
    // Each operation has its own checks and deadline. As long as the
    // policy has a useful next step, keep the same task and current proofs.
    var turn = 0
    var consecutiveRecoveries = 0
    /// The one thing the first step did, when the Mac saw that it worked.
    var deed: InstantAction?
    task: while true {
      turn += 1
      let stepsBefore = steps
      if request["recovery"] == nil { consecutiveRecoveries = 0 }
      if turn > 1 { asked?.settle(request) }
      if turn > 1, let note = takeSteering() {
        request["steering"] = note
        deed = nil
      }
      try tick(turn == 1 ? "planning" : "reasoning")
      do {
        try arrival?.validate()
        try selection?.validate()
        try inputs?.validate()
        try buttons?.validate()
        try content?.validate()
        try effect?.validate()
        try scrollProof?.validate()
      } catch let stop as Stop where turn > 1 && TandemActions.isRecoverable(stop) {
        arrival = nil
        selection = nil
        inputs = nil
        buttons = nil
        effect = nil
        scrollProof = nil
      }
      let activeApp = draft?.app ?? buttons?.tree.app ?? scene?.app ?? inputs?.tree.app
      let geometry = ControlGeometry(
        application: activeApp.flatMap(NavigationPolicy.appName),
        window: draft?.view.box ?? buttons?.tree.bounds ?? scene?.view.box ?? inputs?.tree.bounds,
        tools: draft?.toolBoxes ?? [:],
        buttons: buttons?.controlBoxes ?? [:],
        navigation: scene?.controls.mapValues(\.box) ?? [:],
        pointerTargets: inputs?.pointerBoxes ?? [:],
        destinations: inputs.map { Set($0.destinations.keys) } ?? [])
      let look = FirstLook()
      let prepare: ((String) async throws -> Bool)?
      if turn == 1, let initial, !privateWindow, AXIsProcessTrusted(),
        CGPreflightScreenCaptureAccess()
      {
        prepare = { op in
          try await look.prepare(
            op, request: text, initial: initial, document: startingDocument, access: documentAccess)
        }
      } else {
        prepare = nil
      }
      // From here on the model goes by this picture, which is of one window.
      if request["isolated"] as? Bool == true { picturedScreen = nil }
      let reply = try await brain.ask(
        request, geometry: geometry, prepare: prepare,
        validateView: {
          guard !self.newerSpeech else { throw Stop.cancelled }
          if let active = NSWorkspace.shared.frontmostApplication,
            Sharing.protectedApp(active.bundleIdentifier ?? "")
          {
            throw Stop.sensitive
          }
          if turn == 1 || self.rounds == 0, let active = NSWorkspace.shared.frontmostApplication,
            active.processIdentifier != front, active != .current
          {
            front = active.processIdentifier
            moved = true
          }
          do {
            try scene?.validate()
            try draft?.validate()
            try buttons?.validate()
            try inputs?.validate()
            try scrollMap?.validate()
            try scrollProof?.validate()
          } catch let stop as Stop where !strict() && TandemActions.isRecoverable(stop) {
            // A page that loads or moves is no reason to stop thinking. The step itself is checked
            // against what is there by then.
          }
        }, maySave: { !self.newerSpeech })
      // Let the next turn resolve a correction made before any action.
      if turn == 1, newerSpeech { throw Stop.cancelled }
      var stepStarted = ContinuousClock.now
      try Task.checkCancellation()
      switch reply["type"] {
      case "complete":
        // Every step was checked as it happened. A page that moves on afterwards, or a person who
        // goes on to something else, takes nothing back.
        if strict() {
          try scene?.validate()
          try draft?.validate()
          try arrival?.validate()
          try selection?.validate()
          try buttons?.validate()
          try content?.validate()
          try inputs?.validate()
          try effect?.validate()
          try scrollProof?.validate()
          guard front == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            throw Stop.focus
          }
        }
        try drawingProgress.verifyCompletion()
        try tick("completed")
        // The model needed one step and no more. Next time these words need no model.
        if turn == 2, !newerSpeech, !privateWindow, !sawOffLimits, asked?.offLimits != true, let deed {
          await brain.learnWords(text, deed, recent: recentTurns)
        }
        if let site, site.turn == turn - 1 {
          verifiedHomepage = site.home.host
          verifiedSpeechName = site.home.host.split(separator: ".").first.map(String.init)
          if turn == 2, !newerSpeech {
            try await brain.learn(
              text, recent: recentTurns, verifiedName: verifiedSpeechName,
              website: true, privateWindow: privateWindow)
          }
          return .complete
        }
        if appHint?.fact != nil || brain.memoryApp != nil { verifiedSpeechName = arrival?.name }
        if turn == 2, !newerSpeech, let verified = arrival?.name {
          try await brain.learn(
            text, recent: recentTurns, verifiedName: verified,
            website: false, privateWindow: privateWindow)
        }
        return .complete
      case "display":
        if turn == 1, suggestedRequest != nil, !brain.memoryReply { throw Stop.appTarget }
        guard let message = reply["text"], !message.isEmpty else { throw Stop.bridge }
        try tick(reply["limited"] == "true" ? "limited" : "answered")
        return .display(
          message, surface: reply["surface"] ?? "bubble", canShow: reply["show"] == "true")
      case "step": break
      case "result":
        if reply["status"] == "missing-target", drawingProgress.awaitingClear {
          throw Stop.drawingControl
        }
        if turn == 1, !typed, reply["status"] == "site-name", let name = reply["suggestion"],
          name.wholeMatch(of: /[a-zA-Z]{5,32}/) != nil, NavigationPolicy.safeName(normalized(name))
        {
          suggestedRequest =
            "Open the website " + name + (privateWindow ? " in a private window" : "")
        }
        throw Stop.policy(reply["status"])
      default: throw Stop.bridge
      }
      guard reply["turn"] == String(turn), let op = reply["op"],
        let target = reply["target"], let other = reply["other"]
      else { throw Stop.bridge }
      asked?.tries(op, target)
      if op == "readSnapshot" {
        rounds += 1
        try tick("reading")
        let snapshotPayload = await brain.readVerbatimSnapshot(id: target)
        request = [
          "turn": turn,
          "result": "observed",
          "controls": [String](),
          "snapshot": snapshotPayload,
        ]
        continue
      }
      if op == "overlayRender" || op == "overlayUpdateBubble" || op == "overlayClear" {
        rounds += 1
        try tick("annotating")
        let outcome = try await applyOverlayAction(
          op: op, target: target, reply: reply, in: area, sharing: sharing,
          overlays: overlays, overlaysEnabled: overlaysEnabled,
          invisibleOnShare: overlays?.hides ?? brain.invisibleOnShare,
          latestAnchorApp: latestAnchorApp,
          latestAnchorWindowID: latestAnchorWindowID,
          latestAnchorFrame: latestAnchorFrame, picturedScreen: picturedScreen)
        if outcome == "changed" {
          steps += 1
          drew = op != "overlayClear"
        }
        request = [
          "turn": turn,
          "result": outcome,
          "controls": [String](),
        ]
        continue
      }
      // Advice and text replies never need Mac control. Every actual step
      // uses a fresh OS check before attempting any action.
      try MacAccess.current.requireDesktop()
      if appHint?.ambiguous == true { throw Stop.appAmbiguous }
      if privateWindow && (op == "search" || op == "visit") { throw Stop.privateWindow }
      let priorFocus = arrival
      let priorSelection = selection
      let priorButtons = buttons
      let priorInputs = inputs
      let available = scrollMap
      buttons = nil
      scrollMap = nil
      scrollProof = nil
      inputs = nil
      effect = nil
      arrival = nil
      selection = nil
      let known = front
      // These take their own fresh look, or don't depend on what was in front.
      let looks = [
        "observe", "inspectUI", "inspect", "visit", "inspectBrowser", "search", "canvas", "focus",
      ].contains(op)
      do {
        if strict() || !looks {
          try scene?.validate()
          try draft?.validate()
          try priorFocus?.validate()
          try priorSelection?.validate()
          try priorButtons?.validate()
          try content?.validate()
          try priorInputs?.validate()
        }
        var switched = false
        if let currentFront = NSWorkspace.shared.frontmostApplication,
          currentFront.processIdentifier != front
        {
          guard !Sharing.protectedApp(currentFront.bundleIdentifier ?? "") else {
            throw Stop.sensitive
          }
          if strict() || currentFront == .current && turn == 1 { throw Stop.focus }
          if !["visit", "search", "focus"].contains(op) {
            guard try await follows(currentFront) else { throw Stop.sensitive }
          }
          switched = true
          front = currentFront.processIdentifier
          moved = moved || turn == 1
        }
        // The step was meant for the window that was in front before.
        if switched || moved && turn == 1, !looks { throw Stop.focus }
      if op == "visit" || op == "inspectBrowser" {
        guard op == "visit" || turn == 1, appHint?.fact == nil, brain.memoryApp == nil,
          other.isEmpty, reply["fast"] == "false",
          reply["deferScreen"] == "true", let confirmation = reply["confirm"],
          ["true", "false"].contains(confirmation)
        else { throw Stop.siteName }
        if op == "inspectBrowser" {
          taskTrace = nil
          asked = nil
          let home = try BrowsingMode.home(
            target, request: text, recent: recentTurns, confirm: confirmation == "true")
          let selected = try BrowserTarget.forWindow(
            reply["browser"], request: text, front: resume?.app ?? foreground)
          rounds += 1
          return try await visitPrivately(home, in: area, using: selected, brain: brain) {
            try Task.checkCancellation()
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == front else {
              throw Stop.focus
            }
            try initial?.validate()
          }
        }
        let home = try PublicHomepage(
          host: target, request: text, recent: recentTurns,
          confirm: confirmation == "true", later: turn > 1)
        let selected = try BrowserTarget.resolve(reply["browser"], request: text)
        rounds += 1
        // A website opens the same whatever is in front.
        let arrived = try await visitHomepage(home, in: area, using: selected) {
          try Task.checkCancellation()
          guard !self.newerSpeech else { throw Stop.cancelled }
        }
        taskTrace?.record(.openPage)
        navigationSteps.append("homepage")
        site = (home, turn)
        InstantWords.shared.did(.site(home.host))
        if turn == 1, brain.learnsWords, arrived.seen, reply["browser"]?.isEmpty != false,
          mayFollow(arrived.app)
        {
          deed = .site(home.host)
        }
        front = arrived.app.processIdentifier
        scene = nil
        draft = nil
        pointer.protectedArea = nil
        consecutiveRecoveries = 0
        request = arrived.payload(turn: turn)
        sagaTaskLog.notice("step turn=\(turn, privacy: .public) op=visit result=opened steps=\(self.steps, privacy: .public)")
        continue
      }
      if turn == 1, suggestedRequest != nil, op == "search" {
        throw Stop.appTarget
      }
      // A nickname needs both a current full-name match and a fresh check
      // that the words did not become the name of a different application.
      if let binding = brain.memoryApp {
        guard turn == 1, op == "focus", other.isEmpty, reply["deferScreen"] == "true",
          binding.recheck(target, request: text)
        else { throw Stop.appTarget }
      } else if op == "focus", let query = appHint?.request, query.opening,
        AppRequest.key(query.heard) != AppRequest.key(target)
      {
        throw Stop.appTarget
      }
      let taskSharing = sharing
      if op == "canvas" {
        if let existing = draft, existing.canvas, !privateWindow, browser == nil, !newerSpeech {
          let existingHost = (existing.page.url.host ?? "").lowercased()
          let bareExisting = existingHost.hasPrefix("www.") ? String(existingHost.dropFirst(4)) : existingHost
          if target.isEmpty || target.lowercased() == bareExisting {
            rounds += 1
            existing.resetPending()
            request = try await drawingObservation(
              existing, turn: turn, result: "observed", sharing: taskSharing, brain: brain)
            sagaTaskLog.notice("step turn=\(turn, privacy: .public) op=canvas result=observed steps=\(self.steps, privacy: .public)")
            continue
          }
        }
        guard draft == nil, !privateWindow, browser == nil, !newerSpeech else { throw Stop.changed }
        rounds += 1
        try tick("inspecting")
        if turn == 1, let resume {
          try await resume.resume()
          front = resume.app.processIdentifier
        }
        let bound: DraftSession
        if !moved, let prepared = look.canvas {
          bound = prepared
        } else {
          // Only compared here, with the site they asked to draw on.
          let liveHost =
            NSWorkspace.shared.frontmostApplication.flatMap { activeBrowserHost($0, telling: false) }
            ?? currentPageHost
          bound = try await drawingCanvas(
            host: target, request: text, recent: recentTurns, currentHost: liveHost, in: area,
            access: documentAccess,
            startingDocument: turn == 1 && !moved ? startingDocument : nil
          ) {
            try Task.checkCancellation()
            guard !self.newerSpeech,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == front
            else { throw Stop.focus }
            if turn == 1 {
              if let resume {
                guard resume.matches(resume.app) else { throw Stop.focus }
              } else if !moved {
                try initial?.validate()
              }
            }
          }
        }
        scene = nil
        draft = bound
        front = bound.app.processIdentifier
        pointer.protectedArea = bound.region
        pointer.willApproach(bound.region)
        taskTrace?.record(.inspectControls)
        request = try await drawingObservation(
          bound, turn: turn, result: "observed", sharing: taskSharing, brain: brain)
        sagaTaskLog.notice("step turn=\(turn, privacy: .public) op=canvas result=observed steps=\(self.steps, privacy: .public)")
        continue
      }
      if draft?.canvas == true,
        ["inspectUI", "inspect", "clickAt", "dragAt", "type", "key", "scrollDown", "scrollUp"].contains(op)
      {
        draft = nil
        pointer.protectedArea = nil
      }
      if let draft, op == "gesture" || op == "observe" {
        rounds += 1
        if NSWorkspace.shared.frontmostApplication != draft.app {
          if await refocus(app: draft.app, window: draft.view.window) {
            front = draft.app.processIdentifier
          }
        }
        if op == "gesture" {
          guard !newerSpeech, let payload = reply["gesture"] else { throw Stop.changed }
          try await draft.apply(tool: target, payload: payload, op: self)
        }
        request = try await drawingObservation(
          draft, turn: turn, result: op == "gesture" ? "changed" : "observed",
          sharing: taskSharing, brain: brain)
        if op == "gesture" {
          steps += 1
          taskTrace?.record(.editDrawing)
          navigationSteps.append("gesture")
        } else {
          taskTrace?.record(.observe)
        }
        sagaTaskLog.notice("step turn=\(turn, privacy: .public) op=\(op, privacy: .public) result=\(op == "gesture" ? "changed" : "observed", privacy: .public) steps=\(self.steps, privacy: .public)")
        continue
      }
      if op == "inspectZoom" || op == "screenshot" || ZoomDirection(rawValue: op) != nil {
        guard browser == nil, captions == nil, other.isEmpty, reply["fast"] == "false",
          reply["deferScreen"] == "true", !newerSpeech, savedDiagram == nil
        else { throw Stop.blocked }
        // The entire exchange stays bound to the same document. No file
        // path, pixel, percentage or document name goes back to the planner.
        taskTrace = nil
        rounds += 1
        if turn == 1 {
          if let resume {
            try await resume.resume()
            front = resume.app.processIdentifier
          } else {
            guard let initial else { throw Stop.focus }
            try initial.validate()
          }
          guard let active = NSWorkspace.shared.frontmostApplication,
            active.processIdentifier == front else { throw Stop.focus }
          try tick("inspecting")
          try await documentAccess.prepare(active, request: text, inspectView: true)
          if let resume {
            guard resume.matches(active) else { throw Stop.focus }
          } else { try initial?.validate() }
          let bound = try ViewBinding(active)
          guard startingDocument == ViewDocument(window: bound.tree.window) else { throw Stop.changed }
          content = bound
        }
        guard let content else { throw Stop.changed }
        try content.validate()
        if op == "inspectZoom" {
          guard turn == 1, target.isEmpty else { throw Stop.blocked }
          let session = try await ZoomSession(content, op: self)
          zoom = session
          request = session.payload()
        } else if let direction = ZoomDirection(rawValue: op) {
          guard turn == 2, let zoom, !changedZoom else { throw Stop.zoomControl }
          request = try await zoom.perform(direction, target: target, op: self)
          changedZoom = true
        } else {
          guard target == "diagram", turn == 1 || (turn == 3 && changedZoom)
          else { throw Stop.diagramTarget }
          let output = try diagramOutput ?? DiagramFile.desktop()
          savedDiagram = try await saveDiagram(in: content, to: output)
          request = [
            "turn": turn, "controls": [String](), "result": "saved",
            "capture": [
              "scope": "diagram", "format": "png", "destination": "desktop", "verified": true,
            ] as Payload,
          ]
        }
        continue
      }
      let windowAction = WindowAction(rawValue: op)
      let inspectedInput =
        priorInputs != nil
        && ["click", "moveMouse", "doubleClick", "rightClick", "drag", "shortcut", "append"]
          .contains(op)
      if op == "inspectUI" || op == "press" {
        guard captions == nil, browser == nil || (landed != nil && !privateVisit),
          other.isEmpty, (op == "press" || reply["fast"] == "false"),
          reply["deferScreen"] == "true" else { throw Stop.blocked }
        rounds += 1
        if op == "inspectUI" {
          guard target.isEmpty else { throw Stop.blocked }
          if turn == 1, let resume {
            try await resume.resume()
            front = resume.app.processIdentifier
          } else if turn == 1, !moved {
            try initial?.validate()
          } else if NSWorkspace.shared.frontmostApplication == .current, let resume {
            if await refocus(app: resume.app, window: resume.window) {
              front = resume.app.processIdentifier
            }
          }
          if let priorButtons, NSWorkspace.shared.frontmostApplication != priorButtons.tree.app {
            if await refocus(app: priorButtons.tree.app, window: priorButtons.tree.window) {
              front = priorButtons.tree.app.processIdentifier
            }
          }
          guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == front
          else { throw Stop.focus }
          try tick("inspecting")
          let session: ButtonSession
          if let prepared = look.buttons, !moved, (try? prepared.validate()) != nil {
            session = prepared
          } else {
            let view = try await documentAccess.controls(
              app, request: text, startingDocument: turn == 1 && !moved ? startingDocument : nil)
            session = try ButtonSession(app: app, view: view, request: text, turn: turn)
          }
          if turn == 1, !moved {
            if let resume {
              guard resume.matches(app) else { throw Stop.focus }
            } else { try initial?.validate() }
          }
          if strict() {
            try priorButtons?.validate()
            try scene?.validate()
          }
          drawingProgress.inspect(hasDrawing: session.hasDrawing, request: text)
          buttons = session
          request = session.payload()
          taskTrace?.record(.inspectControls)
          // Respond to a general UI inspection with applicable mouse
          // targets too. The model still chooses a single offered action.
          if browser == nil, !privateVisit, (try? InputIntent(text))?.click == true,
            let targets = try? InputTargets(app: app, request: text),
            targets.tree.same(targets.tree.window, session.tree.window),
            targets.tree.bounds == session.tree.bounds
          {
            let labels = Set(session.wire.compactMap { $0["label"] as? String }.map(normalized))
            let clicks = targets.clicks(excluding: labels)
            if !clicks.isEmpty {
              if turn == 1, resume == nil, !moved { try initial?.validate(requireField: true) }
              try targets.validate()
              inputs = targets
              request["inputs"] = clicks
              request["foreground"] = NavigationPolicy.appName(app)
            }
          }
        } else {
          guard let priorButtons else { throw Stop.changed }
          let role = priorButtons.wire.first { $0["id"] as? String == target }?["role"] as? String
          request = try await priorButtons.press(target,confirm:reply["confirm"] == "true",turn:turn,op:self)
          if reply["fast"] == "true" { fastSteps += 1 }
          taskTrace?.button(request, role: role)
          drawingProgress.record(request)
          buttons = priorButtons
        }
        if reply["inspectWindow"] == "true", taskSharing == .display, brain.prefersWindow,
          !privateVisit, browser == nil, let session = buttons, !session.wire.isEmpty,
          let image = try await decisionWindow(session.tree, brain: brain, validate: {
            try session.validateOffers()
            try inputs?.validate()
          })
        {
          request["image"] = image
          request["isolated"] = true
        } else if op == "press", !privateVisit, !privateWindow, let session = buttons {
          await pushLiveFrameIfActive(brain, app: session.tree.app, view: session.tree.view)
        }
        scene = nil
        consecutiveRecoveries = 0
        continue
      }
      if windowAction != nil || op == "inspect" || inspectedInput {
        guard captions == nil, browser == nil, reply["fast"] == "false",
          reply["deferScreen"] == "true"
        else { throw windowAction == nil ? Stop.blocked : Stop.windowInstruction }
        if turn == 1 {
          if let resume, op == "inspect" || (target.isEmpty && windowAction != .restore) {
            try await resume.resume()
            front = resume.app.processIdentifier
          } else if !moved {
            try initial?.validate(requireField: op == "inspect")
          }
        }
        scene = nil
        rounds += 1
        if op == "inspect" {
          try tick("inspecting")
          guard let active = NSWorkspace.shared.frontmostApplication,
            active.processIdentifier == front
          else { throw Stop.focus }
          let ready = moved ? nil : look.inputs
          if ready == nil { try await documentAccess.prepare(active, request: text) }
          let view = try ready ?? InputTargets(app: active, request: text)
          try view.validate()
          inputs = view
          request = view.payload(turn: turn)
          if reply["inspectWindow"] == "true", taskSharing == .display, brain.prefersWindow,
            !view.options.isEmpty, view.destinations.isEmpty,
            !view.options.contains(where: { $0.op == "append" }),
            let image = try await decisionWindow(view.tree, brain: brain, validate: view.validate)
          {
            request["image"] = image
            request["isolated"] = true
          }
          taskTrace?.record(.inspectInputs)
        } else {
          let proof: ActionReceipt
          if let windowAction {
            proof = try await changeWindow(
              windowAction, target: target, request: text, bookmark: bookmark)
            // Minimization or restoration may legitimately uncover a
            // different window. Do not construct a Scene for that window.
            // A named Space change can also require the target app to
            // become active. Its receipt independently verifies that PID.
            front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if !windowAction.changesSpace { changedWindowVisibility = true }
          } else if let priorInputs {
            proof = try await priorInputs.perform(
              op: op, target: target, other: other, driver: self)
          } else {
            throw Stop.inputUnavailable
          }
          try proof.validate()
          effect = proof
          if windowAction != .restore { taskTrace?.input(proof.offer) }
          if !privateWindow, let active = NSWorkspace.shared.frontmostApplication,
            let view = try? Viewport.read(active)
          {
            await pushLiveFrameIfActive(brain, app: active, view: view)
          }
          request = proof.payload(turn: turn)
        }
        continue
      }
      // Only a new visual task may spend extra time loading Vision. Do
      // this before any click or capture, never on a stale model receipt.
      let actionView = op == "observe" && reply["visualCheck"] != "true"
        && brain.guided && browser == nil
      if turn == 1 { ReaderPreparation.shared.tryAgainWithRoom() }
      if turn == 1, !actionView, op != "arrange", taskSharing == .display, reply["deferScreen"] != "true",
        ReaderPreparation.shared.preparing
      {
        try tick("preparingReader")
        try await ReaderPreparation.shared.wait(until: stepStarted.advanced(by: .seconds(75)))
        if strict() {
          guard front == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
            throw Stop.changed
          }
        }
        try MacAccess.current.requireDesktop()
        stepStarted = .now
      }
      rounds += 1
      var result = "observed"
      if captions != nil {
        guard taskSharing == .display, reply["fast"] != "true",
          op == "observe" || (op == "article" && lookup != nil)
        else { throw Stop.unsupported }
      }
      // An app that was only seen open isn't started, and gets no new window.
      onlyOpen = op == "focus" && reply["running"] == "true"
      do {
        switch op {
        case "focus" where turn == 1 && reply["deferScreen"] == "true":
          let item = try JSONSerialization.data(withJSONObject: [
            ["op": op, "target": target, "other": other]
          ])
          let goal = try Goal.decode(String(decoding: item, as: UTF8.self))[0]
          let proof = try await focusTarget(goal.target, request: text)
          arrival = proof
          taskTrace?.record(.openApp)
          // Nothing is learned about an app they told Saga to skip.
          if brain.learnsWords, mayFollow(proof.app) {
            deed = InstantWords.name(of: proof.app, among: InstantWords.shared.apps()).map { .app($0) }
          }
          front = proof.app.processIdentifier
          request = [
            "turn": turn, "result": "opened", "foreground": proof.name, "controls": [String](),
          ]
          continue
        case "level":
          guard let kind = LevelKind(rawValue: target), let wish = LevelWish(wire: other)
          else { throw Stop.unsupported }
          let now = try await setLevel(kind, wish, screen: reply["screen"].flatMap(Int.init))
          request = [
            "turn": turn, "controls": [String](), "level": now.wire(kind),
            "result": now.percent == nil ? "unchanged" : wish == .read ? "observed" : "changed",
          ]
          consecutiveRecoveries = 0
          continue
        case "arrange":
          guard target == "all" || reply["windows"] != nil else { throw Stop.unsupported }
          // They mean the window that was there when they asked.
          let meant = steps == 0 ? resume.map { ($0.app, $0.window) }
            ?? initial.flatMap { first in first.window.map { (first.app, $0) } } : nil
          let placed = try await arrange(reply["windows"], meaning: meant)
          taskTrace?.record(.arrange)
          front = NSWorkspace.shared.frontmostApplication?.processIdentifier
          request = [
            "turn": turn, "result": "arranged", "controls": [String](),
            // With the screen off, what else is open and where stays here.
            "placed": placed.map { $0.wire(places: sharesDesk, names: sharesDesk || target != "all") },
          ]
          request["foreground"] = NSWorkspace.shared.frontmostApplication.flatMap(NavigationPolicy.appName)
          if sharesDesk { request["desk"] = Desk.now().wire }
          onArranged?()
          consecutiveRecoveries = 0
          sagaTaskLog.notice(
            "step turn=\(turn, privacy: .public) op=arrange windows=\(placed.count, privacy: .public) stayed=\(placed.filter { $0.state == .stayed }.count, privacy: .public)")
          continue
        case "sheet":
          guard turn == 1, let data = reply["sheet"] else { throw Stop.unsupported }
          _ = try await worksheet(data)
          taskTrace?.record(.openWorkbook)
          result = "opened"
        case "search":
          guard let site = SearchSite(rawValue: other), turn == 1 || site != .site
          else { throw Stop.unsupported }
          privateVisit = site == .site && taskSharing == .map && reply["visitOnly"] == "true"
            && reply["captions"] == nil
          guard site != .site || taskSharing == .display || privateVisit else { throw Stop.needsDisplay }
          let selected = try BrowserTarget.resolve(reply["browser"], request: text)
          if let raw = reply["captions"] {
            guard site == .site, taskSharing == .display else { throw Stop.unsupported }
            captions = try DraftPolicy.labels(raw)
          }
          lookup = try await search(target, site: site, request: text, browser: selected)
          // What was found is a page like any other. Only a site that still has to be picked from
          // the list keeps to this browser.
          if lookup != nil || captions != nil { browser = selected }
          result = "searched"
        case "observe":
          // A text reply, ambient speech and explicit app switches never
          // reactivate another app. Only a request to look at the same UI can.
          var behind = false
          if turn == 1, let resume {
            try await resume.resume()
            front = resume.app.processIdentifier
          } else if steps == 0, browser == nil, lookup == nil, draft == nil, content == nil,
            zoom == nil, !privateVisit, !privateWindow,
            Self.windowless(NSWorkspace.shared.frontmostApplication),
            let seen = try await NavigationWindow.inViewSettled(),
            Self.windowless(NSWorkspace.shared.frontmostApplication),
            await refocus(app: seen.app, window: seen.window, overEmpty: true)
          {
            front = seen.app.processIdentifier
            behind = true
          }
          if turn == 1, resume == nil, !behind, !moved { try initial?.validate() }
          if turn == 1 || behind, browser == nil, reply["visualCheck"] != "true",
            reply["deferScreen"] != "true",
            let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == front,
            BrowserTarget.installed.contains(where: { $0.matches(app) })
          {
            _ = try await documentAccess.controls(
              app, request: text, startingDocument: behind || moved ? nil : startingDocument)
            if behind || moved {
              guard NSWorkspace.shared.frontmostApplication == app else { throw Stop.focus }
            } else if let resume {
              guard resume.matches(app) else { throw Stop.focus }
            } else { try initial?.validate() }
          }
          if reply["deferScreen"] == "true" {
            guard target == "window", let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier == front
            else { throw Stop.focus }
            let view = try Viewport.read(app)
            let map = try await pointer.clearForProbe { try ScrollMap(app: app, view: view) }
            scrollMap = map
            taskTrace?.record(.observe)
            request = [
              "turn": turn, "controls": [String](), "result": "observed", "scrollAreas": map.wire,
            ]
            continue
          }
          if turn > 1 {
            try await Task.sleep(nanoseconds: 550_000_000)
            if strict() {
              guard front == NSWorkspace.shared.frontmostApplication?.processIdentifier else {
                throw Stop.focus
              }
              try priorFocus?.validate()
              try priorSelection?.validate()
              // A tab may have changed while the page was settling. Never
              // substitute a new document for the one the planner inspected.
              if lookup != nil || landed != nil { try scene?.validate() }
            } else {
              front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            }
          }
        case "scrollUp", "scrollDown":
          guard other.isEmpty else { throw Stop.scrollRequest }
          if turn == 1 {
            if let resume {
              try await resume.resume()
              front = resume.app.processIdentifier
            } else {
              guard let initial else { throw Stop.focus }
              try initial.validate()
            }
          }
          try scene?.validate()
          guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == front
          else { throw Stop.focus }
          let view = try Viewport.read(app)
          try tick("scrolling")
          let proof = try await scrollPage(
            app, view: view, up: op == "scrollUp", areas: available, target: target)
          try proof.validate()
          scrollProof = proof
          taskTrace?.record(op == "scrollUp" ? .scrollUp : .scrollDown)
          steps += 1
          if reply["fast"] == "true" { fastSteps += 1 }
          if turn == 1, target.isEmpty { deed = .key(op == "scrollUp" ? .scrollUp : .scrollDown) }
          result = "changed"
          if reply["deferScreen"] == "true" {
            // Pure motion needs no scene, model follow-up or shared frame.
            scene = nil
            consecutiveRecoveries = 0
            if !privateVisit && !privateWindow {
              await pushLiveFrameIfActive(brain, app: app, view: view)
            }
            request = [
              "turn": turn, "controls": [String](), "result": result, "scrolled": proof.wire,
            ]
            continue
          }
        case "type":
          if turn == 1, let resume {
            try await resume.resume()
            front = resume.app.processIdentifier
          }
          guard let app = NSWorkspace.shared.frontmostApplication, app != .current
          else { throw Stop.focus }
          front = app.processIdentifier
          let view = try Viewport.read(app)
          // An address nobody named may only be another page of the site that is open.
          if let site = reply["onSite"] {
            guard let here = WebPage.address(in: app)?.host, PublicHomepage.sameSite(here, site)
            else { throw Stop.siteName }
          }
          try await TandemActions.typeText(
            target, fieldLabel: other, submit: reply["submit"] == "true",
            in: app, view: view, buttons: priorButtons, op: self)
          result = "changed"
        case "key":
          if turn == 1, let resume {
            try await resume.resume()
            front = resume.app.processIdentifier
          }
          guard let app = NSWorkspace.shared.frontmostApplication, app != .current
          else { throw Stop.focus }
          front = app.processIdentifier
          try await TandemActions.pressKey(target, in: app, request: text, op: self)
          result = "changed"
        case "clickAt":
          if turn == 1, let resume {
            try await resume.resume()
            front = resume.app.processIdentifier
          }
          guard let rawPoint = reply["point"],
            let app = NSWorkspace.shared.frontmostApplication, app != .current
          else { throw Stop.focus }
          front = app.processIdentifier
          let view = try Viewport.read(app)
          try await TandemActions.clickAt(
            rawPoint: rawPoint, label: target,
            clicks: Int(reply["clicks"] ?? "1") ?? 1,
            right: reply["button"] == "right",
            confirm: reply["confirm"] == "true",
            in: app, view: view, picture: picturedScreen, op: self)
          result = "changed"
        case "dragAt":
          if turn == 1, let resume {
            try await resume.resume()
            front = resume.app.processIdentifier
          }
          guard let rawStart = reply["point"], let rawEnd = reply["to"],
            let app = NSWorkspace.shared.frontmostApplication, app != .current
          else { throw Stop.focus }
          front = app.processIdentifier
          let view = try Viewport.read(app)
          try await TandemActions.dragAt(
            rawStart: rawStart, rawEnd: rawEnd, label: target,
            in: app, view: view, picture: picturedScreen, op: self)
          result = "changed"
        case "article":
          guard let scene, let page = scene.page else { throw Stop.changed }
          let label: String
          if privateVisit {
            guard lookup != nil, target == "homepage", scene.links.count == 1,
              let verified = scene.links.keys.first else { throw Stop.noTarget }
            label = verified
          } else {
            label = target
          }
          guard let link = scene.links[label] else { throw Stop.changed }
          let opened = try await openArticle(
            label, link: link, on: page, in: scene.app, view: scene.view, lookup: lookup,
            uniqueHomepage: privateVisit,
            newDraft: captions != nil)
          if let captions, let lookup, let browser, browser.separateProfile {
            draft = try DraftSession(
              app: opened, original: scene.app, browser: browser,
              lookup: lookup, domain: target, labels: captions)
          }
          taskTrace?.record(.openPage)
          navigationSteps.append(lookup == nil ? "article" : "homepage")
          landed = lookup.map { ($0, label) }
          lookup = nil
          result = "opened"
        case "click":
          guard let observed = scene, let control = observed.controls[target] else {
            throw Stop.noTarget
          }
          if let match = control.destination {
            guard match.label == target, control.role == .destination else { throw Stop.changed }
            let tree = try AXDestinationTree(app: observed.app, view: observed.view)
            let verified = try await selectDestination(match, in: tree, request: text)
            steps += 1
            navigationSteps.append(control.role.rawValue)
            if reply["fast"] == "true" { fastSteps += 1 }
            selection = DestinationReceipt(tree: tree, match: verified)
            taskTrace?.record(.navigate)
            scene = nil
            // This evidence verifies selection only. Do not collect the
            // contents of the newly selected item to confirm a press.
            request = verified.receipt(
              turn: turn, foreground: NavigationPolicy.appName(observed.app))
            continue
          }
          try await navigate(
            observed.app, label: target, ink: ink, observed: control, request: text)
          taskTrace?.record(control.role == .tab ? .chooseTab : control.role == .menu ? .revealMenu : .chooseControl)
          navigationSteps.append(control.role.rawValue)
          if reply["fast"] == "true" { fastSteps += 1 }
          result = "changed"
        default:
          guard let verb = Goal.Verb(rawValue: op) else { throw Stop.unsupported }
          let data = try JSONSerialization.data(withJSONObject: [
            ["op": op, "target": target, "other": other]
          ])
          let list = try Goal.decode(String(decoding: data, as: UTF8.self))
          try await follow(
            list, in: area, ink: ink, color: reply["color"].flatMap(InkColor.init(rawValue:)),
            request: text)
          switch verb {
          case .focus:
            taskTrace?.record(.openApp)
            result = "opened"
          case .tile, .maximize, .left, .right:
            taskTrace?.record(verb == .maximize ? .maximize : .arrange)
            result = "arranged"
          case .scrollUp, .scrollDown: result = "changed"
          default:
            markedLabel = target.isEmpty ? nil : target
            // An annotation does not change the underlying screen. Send the
            // result without capturing or hiding the newly placed mark.
            request = ["turn": turn, "controls": [String](), "result": "changed"]
            front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            continue
          }
        }
      } catch Stop.noTarget {
        if op == "scrollUp" || op == "scrollDown" { throw Stop.scrollArea }
        guard op != "search", op != "gesture", op != "click", op != "arrange", op != "level" else { throw Stop.noTarget }
        result = "missing"
      }
      try tick("reading")
      let focused = op == "focus" ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil
      if result == "opened" { try await Task.sleep(nanoseconds: 240_000_000) }
      if let focused, focused != NSWorkspace.shared.frontmostApplication?.processIdentifier {
        throw Stop.focus
      }
      try scrollProof?.validate()
      // A page often moves on once more while it is being read. Read it again before asking the
      // model about something that is no longer there.
      var reads = 0
      reading: while true { do {
      let latest = try Scene(
        browse: privateVisit || taskSharing == .display
          && (lookup != nil || landed != nil
            || text.lowercased().firstMatch(of: /\b(?:open|visit|browse|follow|go to|read|click)\b/)
              != nil),
        request: text, lookup: lookup, arrivalOnly: privateVisit || reply["visualCheck"] == "true"
      )
      if let browser, !browser.matches(latest.app) { throw Stop.focus }
      if let landed {
        guard let page = latest.page, landed.lookup.homepage(page.url) == landed.domain else {
          throw Stop.changed
        }
      }
      // The first guess may name an object inside the current app. A miss
      // is evidence for the planner, never permission to press a guess.
      if result == "missing" && front != latest.app.processIdentifier { throw Stop.focus }
      // Somebody went elsewhere while Saga was only looking.
      if op == "observe", latest.app.processIdentifier != known {
        guard try await follows(latest.app) else { throw Stop.sensitive }
      }
      scene = latest
      front = latest.app.processIdentifier
      // Discovery returns only matching public domain labels, never the
      // surrounding search page. Let the model decide whether arrival
      // completes the goal or it needs a fresh view of the destination.
      if lookup != nil
        || (landed != nil && op == "article" && result == "opened")
      {
        try latest.validate()
        // Looked twice and there is no result. What is open now is a page like any other.
        if op == "observe", lookup != nil, latest.links.isEmpty, !privateVisit, captions == nil {
          emptyLooks += 1
          if emptyLooks > 1 {
            lookup = nil
            browser = nil
            throw Stop.siteUnverified
          }
        }
        try tick(lookup == nil ? "arrived" : "foundSite")
        if privateVisit {
          request = [
            "turn": turn, "result": result, "controls": [String](),
            "siteStatus": SiteLookup.status(count: latest.links.count, opened: landed != nil),
          ]
          continue task
        }
        request = [
          "turn": turn, "result": result, "controls": [String](),
          "links": lookup == nil ? [String]() : Array(latest.links.keys.sorted().prefix(24)),
        ]
        request["foreground"] = NavigationPolicy.appName(latest.app)
        if lookup == nil, captions == nil {
          browser = nil
          landed = nil
        }
        continue task
      }
      let names = op == "sheet" ? [String]() : latest.controls.keys.sorted { a, b in
        let first = latest.controls[a]?.role == .destination
        let second = latest.controls[b]?.role == .destination
        return first == second ? a < b : first
      }
      navigationCounts = latest.controls.values.reduce(into: [:]) { counts, control in
        counts[control.role.rawValue, default: 0] += 1
      }
      var receipt: [String: Any] = [
        "turn": turn, "result": result, "controls": names,
      ]
      if !names.isEmpty {
        receipt["navigation"] = names.compactMap { latest.controls[$0]?.description(for: $0) }
      }
      receipt["foreground"] = NavigationPolicy.appName(latest.app)
      if (op == "observe" && reply["visualCheck"] != "true") || scrollProof != nil {
        if let map = try? await pointer.clearForProbe({
          try ScrollMap(app: latest.app, view: latest.view)
        }), !map.panes.isEmpty {
          scrollMap = map
          receipt["scrollAreas"] = map.wire
        }
        try Task.checkCancellation()
      }
      if ["observe", "type", "key", "clickAt", "dragAt"].contains(op), browser == nil,
        (result == "observed" || result == "changed"), reply["visualCheck"] != "true",
        let session = try? ButtonSession(app: latest.app, view: latest.view, request: text, turn: turn),
        !session.wire.isEmpty
      {
        buttons = session
        drawingProgress.inspect(hasDrawing: session.hasDrawing, request: text)
        receipt["buttons"] = session.wire
        if session.hasModal { receipt["modal"] = true }
      }
      receipt["scrolled"] = scrollProof?.wire
      if taskSharing == .display {
        receipt["links"] = Array(latest.links.keys.sorted().prefix(24))
        let observing = op == "observe" && result == "observed" && scrollProof == nil
        let visual = reply["visualCheck"] == "true"
        // Somebody who talks for Saga gets the window in front, and no more than that.
        let everything = op == "observe" && target == "screens" && sharesDesk
        let closeUp = op == "sheet" || op == "clickAt" || op == "dragAt"
          || onlyFront || scrollProof != nil
          || (observing && !everything && (target == "window" || (!visual && brain.prefersWindow)))
        try tick("privacy")
        guard await WindowSide.settle(latest.view.window, of: latest.app) else { throw Stop.changed }
        try latest.validate()
        try scrollProof?.validate()
        let deadline = min(
          stepStarted.advanced(by: .seconds(op == "sheet" ? 33 : everything ? 18 : 13)),
          ContinuousClock.now.advanced(by: .seconds(everything ? 12 : 7)))
        var isolatedWindow: Frame?
        var wholeScreen: CGRect?
        func isolate() async throws -> ScreenCheck.Scan {
          try latest.validate()
          try tick("isolating")
          let window = try await eyes.isolated(latest.app, view: latest.view)
          isolatedWindow = window
          return { try await window.checkedJPEG() }
        }
        // Names alone wouldn't do: the model would ask for the picture again and again. Only while a
        // browser is too slow to say what its window is, they have to.
        let named = buttons?.wire.isEmpty == false || !names.isEmpty
        let may = mayPicture(latest.app, latest.view)
        guard may || PrivacyFilter.couldNotTell && observing && browser == nil && !visual && named
        else { throw Stop.sensitive }
        let checked = try await ScreenCheck.observation(
          until: deadline, closeUp: closeUp, observing: observing && browser == nil,
          visualQuestion: visual, hasControls: named,
          preparing: !may || actionView && !everything && ReaderPreparation.shared.preparing,
          display: {
            let surface = WindowSurface.visible(
              pid: latest.app.processIdentifier, bounds: latest.view.box, window: latest.view.window)
            if everything { return try await self.eyes.desk() }
            let frame = try await self.eyes.take(
              containing: latest.view.box, sharing: true,
              front: surface.map { CGWindowID($0.number) })
            wholeScreen = frame.bounds
            return { try await frame.checkedJPEG() }
          }, isolate: isolate,
          validateControls: {
            guard NSWorkspace.shared.frontmostApplication == latest.app else { throw Stop.focus }
            try MacAccess.current.requireDesktop()
            try latest.validate()
            try buttons?.validateOffers()
          })
        if let checked {
          receipt["image"] = checked.image
          picturedScreen = checked.isolated ? nil : wholeScreen
          if everything, !checked.isolated { receipt["screens"] = true }
          if checked.isolated {
            if let window = isolatedWindow,
              !window.protectedBackground,
              !window.isPrivateOrExcluded
            {
              latestAnchorApp = latest.app
              latestAnchorWindowID =
                window.windowID != kCGNullWindowID
                ? window.windowID
                : (VisionAnchors.frontmostWindowSnapshot(for: latest.app)?.windowID
                  ?? latestAnchorWindowID)
              latestAnchorFrame = window
            }
            receipt["isolated"] = true
            if brain.liveTurn?.video == true {
              brain.liveTurn?.shareFrame(checked.image)
            }
          }
        } else {
          // A failed image contributes no links, evidence or authority.
          // Keep the original bindings for the planner's next choice.
          brain.usedControlsOnly()
          receipt["links"] = nil
          receipt["scrollAreas"] = nil
          scrollMap = nil
        }
      }
      try latest.validate()
      try scrollProof?.validate()
      if op == "observe" && result == "observed" { taskTrace?.record(.observe) }
      consecutiveRecoveries = 0
      // A name can repeat something Saga had saved, and that stays out of later requests.
      if result == "changed", taskSharing == .display, !brain.memoryReply { note(op, target) }
      sagaTaskLog.notice("step turn=\(turn, privacy: .public) op=\(op, privacy: .public) result=\(result, privacy: .public) steps=\(self.steps, privacy: .public)")
      request = receipt
      break reading
      } catch let stop as Stop where (stop == .changed || stop == .focus) && reads < 2
        && scrollProof == nil && !strict() && !newerSpeech && !Task.isCancelled
        && NSWorkspace.shared.frontmostApplication != .current
      {
        reads += 1
        scene = nil
        buttons = nil
        scrollMap = nil
        try await Task.sleep(for: .milliseconds(350))
        if let next = NSWorkspace.shared.frontmostApplication, next.processIdentifier != front,
          next != .current
        {
          guard try await follows(next) else { throw Stop.sensitive }
        }
        front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        stepStarted = .now
      } }
      } catch let stop as Stop where TandemActions.isRecoverable(stop)
        || stop == .siteName && op == "type" || stop == .unsupported && op == "arrange"
      {
        // Recoverable execution or focus snag: refresh screen state and feed
        // structured context back to the planner instead of aborting the task.
        guard !strict(), !Task.isCancelled, !newerSpeech,
          consecutiveRecoveries < 4, recoveries < 10
        else { throw stop }
        consecutiveRecoveries += 1
        recoveries += 1
        brain.liveTurn?.commentary("Re-checking the screen after a transient snag.")
        let activeDraft = draft
        let activeButtons = buttons
        let activeScene = scene
        scene = nil
        buttons = nil
        inputs = nil
        scrollMap = nil
        scrollProof = nil
        arrival = nil
        selection = nil
        effect = nil
        draft = nil
        pointer.protectedArea = nil
        try await Task.sleep(for: .milliseconds(120))
        try Task.checkCancellation()
        if stop == .focus || stop == .changed {
          if let activeDraft {
            if await refocus(app: activeDraft.app, window: activeDraft.view.window) {
              front = activeDraft.app.processIdentifier
            }
          } else if let activeButtons {
            if await refocus(app: activeButtons.tree.app, window: activeButtons.tree.window) {
              front = activeButtons.tree.app.processIdentifier
            }
          } else if let activeScene {
            if await refocus(app: activeScene.app, window: activeScene.view.window) {
              front = activeScene.app.processIdentifier
            }
          } else if let resume, NSWorkspace.shared.frontmostApplication == .current {
            if await refocus(app: resume.app, window: resume.window) {
              front = resume.app.processIdentifier
            }
          } else if NSWorkspace.shared.frontmostApplication == .current,
            let seen = try await NavigationWindow.inViewSettled()
          {
            if await refocus(app: seen.app, window: seen.window) {
              front = seen.app.processIdentifier
            }
          }
        }
        let active = NSWorkspace.shared.frontmostApplication
        if let active, Sharing.protectedApp(active.bundleIdentifier ?? "") {
          throw Stop.sensitive
        }
        if let active, active != .current {
          if active.processIdentifier != front {
            guard try await follows(active) else { throw Stop.sensitive }
          }
          front = active.processIdentifier
        }
        // Looking again won't help when there is nothing to look at. Say so instead.
        let nothingOpen = stop == .focus && (active == .current || Self.windowless(active))
        let rawNote = stop == .drawingTools ? stop.note
          : op == "arrange" && stop == .noTarget
          ? "That app has no open window that can be moved. Open it with focus first, or tell them so."
          : op == "arrange" && stop == .unsupported
          ? "Two windows would lie exactly on top of each other. Give each its own spot."
          : op == "arrange" && stop == .uncertain
          ? "That app didn’t say in time which windows it has. Try once more, or tell them so."
          : nothingOpen
          ? "There is no open window to look at. Use focus with an app they named, or tell them so."
          : steps > stepsBefore
            ? "The Mac did \(op), and then the screen changed. Look at what is there now before you do it again."
            : stop.note
        let safeNote = (!Sharing.sensitive(rawNote) && !rawNote.isEmpty)
          ? String(rawNote.prefix(220))
          : "Previous step did not complete; re-observed the current window."
        // Preserve an active open-canvas draft session when the same browser window
        // and document are still valid, avoiding an unnecessary canvas re-bind round.
        if let activeDraft, activeDraft.canvas {
          activeDraft.resetPending()
          if var recoveredDraft = try? await drawingObservation(
            activeDraft, turn: turn, result: "unchanged", sharing: sharing, brain: brain)
          {
            draft = activeDraft
            pointer.protectedArea = activeDraft.region
            recoveredDraft["recovery"] = ["reason": stop.rawValue, "note": safeNote]
            sagaTaskLog.notice("step recovery turn=\(turn, privacy: .public) op=\(op, privacy: .public) stop=\(stop.rawValue, privacy: .public) preservedDraft=true")
            request = recoveredDraft
            continue
          }
        }
        sagaTaskLog.notice("step recovery turn=\(turn, privacy: .public) op=\(op, privacy: .public) stop=\(stop.rawValue, privacy: .public) preservedDraft=false")
        var recovered: Payload = [
          "turn": turn,
          "result": "unchanged",
          "controls": [String](),
          "recovery": ["reason": stop.rawValue, "note": safeNote],
        ]
        if let active, active != .current {
          if let name = NavigationPolicy.appName(active) {
            recovered["foreground"] = name
          }
          if let view = try? Viewport.read(active),
            let session = try? ButtonSession(app: active, view: view, request: text, turn: turn)
          {
            buttons = session
            recovered["buttons"] = session.wire
            if session.hasModal { recovered["modal"] = true }
          }
        }
        request = recovered
        continue
      }
    }
  }
  private func applyOverlayAction(
    op: String, target: String, reply: [String: String], in area: CGRect, sharing: Sharing,
    overlays: OverlayController?, overlaysEnabled: Bool, invisibleOnShare: Bool,
    latestAnchorApp: NSRunningApplication? = nil,
    latestAnchorWindowID: CGWindowID? = nil,
    latestAnchorFrame: Frame? = nil,
    picturedScreen: CGRect? = nil
  ) async throws -> String {
    guard let overlays, overlaysEnabled, overlays.enabled else { return "unchanged" }
    switch op {
    case "overlayClear":
      if target.isEmpty {
        overlays.clear()
      } else {
        overlays.hide(id: target)
      }
      return "changed"
    case "overlayUpdateBubble":
      guard let raw = reply["bubbleUpdate"],
        let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? Payload,
        let id = obj["id"] as? String
      else { throw Stop.bridge }
      let existing = overlays.bubble(for: id)
      let nextText: String
      if let text = obj["text"] as? String {
        nextText = text
      } else if let appendText = obj["appendText"] as? String, let current = existing {
        nextText = current.text + appendText
      } else if let current = existing {
        nextText = current.text
      } else {
        return "missing"
      }
      let nextSource: String?
      if let source = obj["sourceText"] as? String {
        nextSource = source
      } else if let appendSource = obj["appendSourceText"] as? String {
        nextSource = (existing?.sourceText ?? "") + appendSource
      } else {
        nextSource = existing?.sourceText
      }
      let streaming = obj["streaming"] as? Bool
      let updated = overlays.updateBubble(
        id: id, text: nextText, sourceText: nextSource, streaming: streaming)
      return updated ? "changed" : "missing"
    case "overlayRender":
      guard let raw = reply["overlayScene"],
        let overlayScene = try? OverlayScene.decode(from: raw)
      else { throw Stop.bridge }
      // Pointing reads words off the screen and sends them to the model, like any shared view.
      if sharing != .display, overlayScene.primitives.contains(where: { $0.kind == .point }) {
        throw Stop.needsDisplay
      }
      let excluded = Preferences.shared.excludedBundleIDs
      let frontApp = NSWorkspace.shared.frontmostApplication
      let frontBundle = frontApp?.bundleIdentifier ?? ""
      let frontIsProtectedOrExcluded =
        frontApp != nil && frontApp != .current
        && (Sharing.protectedApp(frontBundle)
          || PrivacyFilter.isExcludedBundle(frontBundle, customExcluded: excluded))
      let frontCandidate =
        frontApp != .current && !frontIsProtectedOrExcluded ? frontApp : nil
      let fallbackCandidate = frontIsProtectedOrExcluded ? nil : latestAnchorApp.flatMap {
        let bundle = $0.bundleIdentifier ?? ""
        return !$0.isTerminated && !Sharing.protectedApp(bundle)
          && !PrivacyFilter.isExcludedBundle(bundle, customExcluded: excluded)
          ? $0 : nil
      }
      let targetApp = frontCandidate ?? fallbackCandidate
      // The window in the picture comes first: an app can have another one on the other screen.
      let pictured: TrackedWindowState? =
        picturedScreen == nil && targetApp != nil
          && latestAnchorApp?.processIdentifier == targetApp?.processIdentifier
        ? latestAnchorFrame.flatMap { VisionAnchors.windowSnapshot(for: $0.windowID) }.flatMap {
          $0.isOnScreen && $0.ownerPID == targetApp?.processIdentifier ? $0 : nil
        } : nil
      let targetSnap =
        frontIsProtectedOrExcluded
        ? nil
        : (pictured ?? VisionAnchors.frontmostWindowSnapshot(for: targetApp)
          ?? (targetApp == nil ? VisionAnchors.frontmostNonSagaWindowSnapshot() : nil))
      let targetWindowID: CGWindowID? =
        targetSnap?.windowID
        ?? (targetApp != nil && latestAnchorApp?.processIdentifier == targetApp?.processIdentifier
          ? latestAnchorWindowID : nil)

      func anchorNeedsVision(_ anchor: OverlayAnchor) -> Bool {
        anchor.kind == .face || anchor.kind == .hand || anchor.kind == .text
      }

      let needsVisionFrame = overlayScene.primitives.contains { primitive in
        switch primitive {
        case let .bubble(b): return anchorNeedsVision(b.anchor)
        case let .spotlight(s): return anchorNeedsVision(s.target)
        case let .callout(c): return anchorNeedsVision(c.anchor)
        case let .arrow(a): return anchorNeedsVision(a.from) || anchorNeedsVision(a.to)
        case let .highlight(h): return anchorNeedsVision(h.target)
        case let .checklist(c): return anchorNeedsVision(c.anchor)
        case let .sticky(st): return st.anchor.map(anchorNeedsVision) ?? false
        case let .sketch(sk): return anchorNeedsVision(sk.anchor)
        case .point: return false
        }
      }

      var anchorFrame: Frame?
      var privacyDenied = frontIsProtectedOrExcluded
      var privacyVerified = false
      if needsVisionFrame, !privacyDenied, sharing == .display, let targetApp,
        CGPreflightScreenCaptureAccess(), !Sharing.secureTyping
      {
        let targetView: Viewport?
        if NSWorkspace.shared.frontmostApplication == targetApp {
          targetView = try? Viewport.read(targetApp)
        } else if let snap = targetSnap, snap.ownerPID == targetApp.processIdentifier,
          AXIsProcessTrusted()
        {
          let root = AXUIElementCreateApplication(targetApp.processIdentifier)
          AXUIElementSetMessagingTimeout(root, 0.25)
          if let axWin = child(root, kAXFocusedWindowAttribute),
            axValueOf(axWin, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
            axValueOf(axWin, kAXMinimizedAttribute) as? Bool != true
          {
            targetView = Viewport(window: axWin, box: snap.bounds)
          } else {
            targetView = nil
          }
        } else {
          targetView = nil
        }
        if let view = targetView, await WindowSide.settle(view.window, of: targetApp) {
          let axTitle = (axValueOf(view.window, kAXTitleAttribute) as? String) ?? ""
          if (try? Sharing.check(targetApp, view)) != nil,
            PrivacyFilter.shouldCaptureForeground(
              app: targetApp, window: view.window, windowTitle: axTitle,
              excludedBundleIDs: excluded, forTask: true)
          {
            privacyVerified = true
            if let fresh = try? await eyes.isolated(targetApp, view: view, maxDimension: 1440) {
              if fresh.protectedBackground || fresh.isPrivateOrExcluded {
                privacyDenied = true
              } else {
                anchorFrame = fresh
              }
            }
          } else {
            privacyDenied = true
          }
        }
      }
      // The picture the model looked at, when it is still of this window and may still be used.
      var seen: Frame?
      if !privacyDenied, sharing == .display, !Sharing.secureTyping,
        let targetApp,
        let cached = latestAnchorFrame,
        !cached.protectedBackground,
        !cached.isPrivateOrExcluded,
        latestAnchorApp?.processIdentifier == targetApp.processIdentifier,
        (targetWindowID == nil || cached.windowID == kCGNullWindowID
          || cached.windowID == targetWindowID),
        !Sharing.protectedApp(cached.bundleID ?? targetApp.bundleIdentifier ?? ""),
        !PrivacyFilter.isExcludedBundle(
          cached.bundleID ?? targetApp.bundleIdentifier ?? "", customExcluded: excluded)
      {
        seen = cached
      }
      if anchorFrame == nil, needsVisionFrame { anchorFrame = seen }
      let cachedBounds: CGRect? =
        (!privacyDenied && targetApp != nil
          && latestAnchorApp?.processIdentifier == targetApp?.processIdentifier
          && latestAnchorFrame?.protectedBackground == false
          && latestAnchorFrame?.isPrivateOrExcluded == false)
        ? latestAnchorFrame?.bounds : nil
      let targetBounds = anchorFrame?.bounds ?? targetSnap?.bounds ?? cachedBounds
      let allowLiveTracking =
        sharing == .display && !privacyDenied && targetApp != nil && !Sharing.secureTyping
        && (!needsVisionFrame || privacyVerified || anchorFrame != nil)
      let screens = VisionAnchors.screens
      let stage = VisionAnchors.stage(
        for: picturedScreen ?? targetBounds, screens: screens, otherwise: area)
      await overlays.renderResolved(
        overlayScene,
        on: stage,
        targetWindowID: targetWindowID,
        targetWindowBounds: targetBounds,
        invisibleOnShare: invisibleOnShare,
        frame: anchorFrame,
        app: privacyDenied ? nil : targetApp,
        picture: picturedScreen ?? (pictured == nil ? nil : targetBounds),
        display: VisionAnchors.display(of: stage, screens: screens),
        // After the window moved, the words in the picture are somewhere else.
        glance: seen.flatMap { targetSnap == nil || $0.bounds == targetSnap?.bounds ? $0 : nil },
        allowLiveTracking: allowLiveTracking)
      return "changed"
    default:
      throw Stop.unsupported
    }
  }
}

extension Writer {
  func didActivate(_ app: NSRunningApplication) {
    if app != .current {
      AXTreeCache.shared.observe(app: app)
      triggerContextPrefetch(query: "", app: app)
    }
    guard let origin = contextWindow, app != .current && app != origin.app else { return }
    // Changing apps revokes the old window reference, not the user's words.
    contextWindow = nil
  }

  private func remember(
    _ text: String, _ outcome: Conversation.Outcome, reply: String? = nil,
    fromScreen: Bool = false, live: Bool = false, spokenName: String? = nil,
    app: NSRunningApplication? = nil, revision: Int
  ) {
    guard revision == Preferences.shared.revision else { return }
    contextWindow = NavigationWindow(app)
    contextAt = ProcessInfo.processInfo.systemUptime
    conversation.add(
      text, outcome, reply: reply, fromScreen: fromScreen, live: live, spokenName: spokenName,
      revision: Preferences.shared.talkRevision)
    keepConversation()
  }

  /// They stopped it halfway. "No, the other one" is about this request, so it still counts.
  func rememberStopped() {
    guard let text = activeRequest, let op = lastOperator, !MemoryFact.wantsWrite(text) else { return }
    let did = op.sawOffLimits || op.asked?.offLimits == true ? nil : Conversation.account(op.did)
    remember(
      text, .stopped, reply: did, fromScreen: did != nil, live: activeLive, app: contextWindow?.app,
      revision: activeRevision)
  }

  /// Something the Live voice answered by itself.
  func rememberTalk(_ said: LiveTalk.Exchange, seen: Bool, revision: Int) {
    guard revision == Preferences.shared.revision else { return }
    conversation.add(
      said.asked, .answered, reply: said.answer, fromScreen: seen, live: true, talk: true,
      revision: Preferences.shared.talkRevision)
    keepConversation()
  }

  private func keepConversation() {
    voice?.updateVocabulary()
    expireConversation?.cancel()
    expireConversation = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(Conversation.lifetime))
      guard !Task.isCancelled else { return }
      self?.conversation.clear()
      self?.voice?.updateVocabulary()
      self?.contextWindow = nil
    }
  }

  /// The person pressed Show me under an answer. These are always the same words, so nothing that
  /// was read from the screen can end up in the request.
  private func showAnswer(typed: Bool) {
    guard run == nil, native == nil else { return }
    hideReply()
    live("Point at that on my screen", followup: true, typed: typed)
  }

  func live(_ text: String, followup: Bool, typed: Bool = false, turn: LiveTurn? = nil) {
    let settings = Preferences.shared
    guard settings.configured else {
      access.show()
      return
    }
    guard let screen = win.screen else { return }
    let revision = settings.revision
    let hushed = !typed && spokePrivately
    spokePrivately = false
    overlayController.rememberPointer()
    moments.leave()
    let sessionSharingOverride: Bool? =
      turn == nil && universalLive
      ? (universalShare && settings.imageSupport != .text)
      : turn == nil && !typed ? spokenShare.map { $0 && settings.imageSupport != .text } : nil
    let sharing: Sharing =
      (turn?.sharesWithTask ?? sessionSharingOverride ?? settings.taskSharing) ? .display : .map
    // A Live service that plans the steps itself gets back only what it heard itself.
    // It also says the answers of a model on this Mac out loud, so that one gets nothing else then.
    let planner = turn.map { !$0.client || settings.isLocalTask } ?? false
    let recent =
      followup
      ? conversation.recent(
        revision: settings.talkRevision, screen: sharing == .display, live: planner) : []
    if recent.isEmpty || !(0..<120).contains(ProcessInfo.processInfo.systemUptime - contextAt)
      || contextWindow?.matches(NSWorkspace.shared.frontmostApplication) == false
    {
      contextWindow = nil
    }
    let prior = contextWindow
    // A private window stays one, so nothing about that request or the next one is put into other words.
    let hidden = BrowsingMode.isPrivate(text, recent: recent) || BrowsingMode.wasPrivate(recent)
    let text = typed || hidden ? text : InstantWords.shared.heard(text)
    activeRequest = text
    activeRevision = revision
    activeLive = turn != nil
    perform(needsScreen: false, onFailure: { reason in
      turn?.finish(error: reason)
    }) { op in
      op.heardPrivately = hushed
      let result: LiveOutcome
      do {
        // Somebody else was chosen in the meantime. What was said before isn't for them.
        guard Preferences.shared.revision == revision else { throw Stop.changed }
        let suppliedBrain: Brain
        if let turn {
          suppliedBrain = try Brain(
            liveTurn: turn, contextPrefetch: self.contextObserver.prefetch)
        } else if let sessionSharingOverride {
          suppliedBrain = try Brain(
            sharingOverride: sessionSharingOverride,
            contextPrefetch: self.contextObserver.prefetch)
        } else {
          suppliedBrain = try Brain(contextPrefetch: self.contextObserver.prefetch)
        }
        result = try await op.operate(
          text: text, previous: nil, typed: typed, in: flip(screen.visibleFrame),
          sharing: sharing, ink: self.annotation,
          prior: prior, bookmark: self.windowBookmark, recentTurns: recent,
          overlays: self.overlayController, overlaysEnabled: self.overlaysEnabled,
          allowInstantRules: turn == nil || turn?.client == true,
          using: suppliedBrain)
        try Task.checkCancellation()
      } catch {
        let reason = Stop.reason(for: error, phase: op.phase, steps: op.steps)
        sagaTaskLog.notice(
          "task stopped: reason=\(reason.rawValue, privacy: .public) phase=\(op.phase, privacy: .public) rounds=\(op.rounds, privacy: .public) steps=\(op.steps, privacy: .public)"
        )
        if !Task.isCancelled && !op.memoryReply
          && ![.unsafeRequest, .unsafeResponse, .sensitive, .manual].contains(reason)
        {
          // Why it ended, so the next try can be another one.
          let did = op.sawOffLimits ? [] : op.did
          self.remember(
            text, op.newerSpeech ? .interrupted : .failed,
            reply: Conversation.account(
              did, stopped: op.newerSpeech ? nil : TaskRecord.Outcome(failure: reason)?.description),
            fromScreen: !did.isEmpty, live: turn != nil, revision: revision)
        }
        if reason == .incompatible, !Task.isCancelled,
          await ModelCheck.cannotLook(Preferences.shared, revision: revision, via: Network())
        {
          Preferences.shared.cannotLook()
          throw Stop.blind
        }
        throw error
      }
      let app = op.rounds > 0 && !op.changedWindowVisibility
        ? NSWorkspace.shared.frontmostApplication : nil
      switch result {
      case .complete:
        turn?.finish(
          verified: op.steps > 0,
          message: op.savedDiagram == nil ? op.changedLevel : "Saved the diagram PNG on the Desktop.")
        if let file = op.savedDiagram {
          let zoom = op.verifiedZoom.map { $0.message + " " } ?? ""
          self.display(zoom + translated("Saved \(file.lastPathComponent) on your Desktop."))
        } else if let zoom = op.verifiedZoom {
          self.display(zoom.message)
        } else if let level = op.changedLevel {
          self.display(level)
        }
        if op.steps > 0 { self.triggerConfirmBling() }
        if op.steps > 0 || op.rounds > 0 {
          let reply = op.verifiedHomepage.map {
            op.verifiedPrivateWindow
              ? "Opened the homepage of " + $0 + " in a private window"
              : "Opened the homepage of " + $0
          } ?? (op.drew ? Conversation.drew + "." : nil)
          let did = op.sawOffLimits ? nil : Conversation.account(op.did)
          self.remember(
            text, .completed, reply: reply ?? did, fromScreen: reply == nil && did != nil,
            live: turn != nil, spokenName: op.verifiedSpeechName, app: app, revision: revision)
        }
      case .display(let message, let surface, let canShow):
        // Control labels and pixels never go into a new task. What Saga said about the screen
        // may, so "open the second one" makes sense: marked as coming from the screen, only while
        // the screen is shared, and never from a place Saga has to leave alone.
        // Keep a saved fact out of automatic conversation replay on later tasks.
        if !op.memoryReply {
          let looked = op.looked
          let keeps = !looked || (sharing == .display && !op.sawOffLimits)
          let said = [message, Conversation.account(op.did)].compactMap { $0 }.joined(separator: " ")
          let words = op.drew ? Conversation.drew + ": " + message : said
          self.remember(
            text, op.phase == "limited" ? .clarified : .answered,
            reply: keeps ? words : op.drew ? Conversation.drew + "." : nil,
            fromScreen: looked && keeps, live: turn != nil, app: app, revision: revision)
        } else if op.lookedBack {
          // Only the person's own words, so "do it the same way" still makes sense next.
          self.remember(text, .answered, live: turn != nil, app: app, revision: revision)
        }
        // A saved hint is scoped to the task provider. Keep associated text local.
        turn?.finish(
          verified: false,
          message: op.memoryReply ? "The answer is in Saga on the Mac." : message)
        if !op.memoryReply
          && CompletionFeedback.isRoutineCompletion(
            message, phase: op.phase, failure: nil, hint: nil, correction: nil, steps: op.steps)
        {
          self.triggerConfirmBling()
        } else {
          let points =
            canShow && !op.drew && !op.memoryReply && !op.sawOffLimits && sharing == .display
            && self.overlaysEnabled && turn == nil && self.native == nil
          self.display(
            message, surface: ReplySurface(rawValue: surface) ?? .bubble,
            showMe: points ? { [weak self] in self?.showAnswer(typed: typed) } : nil)
        }
      }
      return nil
    }
  }
}

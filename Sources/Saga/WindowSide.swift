import AppKit
import os

private let sideLog = Logger(subsystem: "com.realaman90.saga", category: "eyes")

/// Whether a browser window is private, when only its toolbar says so.
///
/// A browser that is too slow to tell gets no picture, and a longer look starts that doesn't hold up
/// the rest of Saga. What it finds counts for the next few seconds. A sign that was seen counts until
/// a full toolbar was without one for a while.
@MainActor enum WindowSide {
  case plain, hidden
  /// Its app is too slow to tell.
  case unsure
  /// Its toolbar has next to nothing in it. That can be a small window, or one that just opened and
  /// gets its sign in a moment.
  case young

  static func isBrowser(_ app: NSRunningApplication) -> Bool {
    BrowserTarget.everyID.contains(app.bundleIdentifier?.lowercased() ?? "")
  }

  /// A short look, for right now.
  /// `strictly`: what was true a few seconds ago doesn't help a browser that is too slow now.
  static func tell(
    _ window: AXUIElement, of app: NSRunningApplication, strictly: Bool = false,
    until end: ContinuousClock.Instant
  ) -> WindowSide {
    let browser = isBrowser(app)
    let started = ContinuousClock.now
    let answer = PrivateSign.look(
      in: window, pid: app.processIdentifier, browser: browser, name: app.localizedName,
      parts: browser ? 1500 : 120, patience: 0.15, until: end)
    if browser { return judge(answer, about: window, of: app, strictly: strictly, started: started) }
    switch answer {
    case .sign: return .hidden
    case .plain: return .plain
    case .unsure, .gone: return .unsure
    }
  }

  /// Its name says that it is private. What its toolbar said a moment ago doesn't count any more.
  static func doubt(_ window: AXUIElement, of app: NSRunningApplication) {
    change(window, of: app) {
      $0.plain = nil
      $0.bare = nil
    }
  }

  /// Gives a browser more time to say what a window is, without holding up the rest of Saga. Ask this
  /// before a picture. For a browser that answers it is over at once, and for other apps too.
  /// False when the window closed or moved meanwhile: another one can be in its place.
  @discardableResult static func settle(_ window: AXUIElement, of app: NSRunningApplication) async
    -> Bool
  {
    guard isBrowser(app) else { return true }
    let place = rect(window)
    if let running = looking.first(where: { CFEqual($0.window, window) }) {
      await running.look.value
      return rect(window) == place
    }
    // One wait for a browser that hangs is enough for a while.
    if let known = known(window, of: app) {
      if let at = known.plain, .now - at < .seconds(1) { return true }
      if let at = known.gaveUp, .now - at < .seconds(4) { return true }
    }
    let held = Held(window: window)
    let pid = app.processIdentifier
    let name = app.localizedName
    let look = Task { @MainActor in
      let start = ContinuousClock.now
      let end = start + .milliseconds(2500)
      var side = WindowSide.unsure
      var tries = 0
      while side == .unsure || side == .young, .now < end {
        if tries > 0 { try? await Task.sleep(for: .milliseconds(120)) }
        tries += 1
        let started = ContinuousClock.now
        let answer = await Task.detached(priority: .userInitiated) {
          PrivateSign.look(
            in: held.window, pid: pid, browser: true, name: name, parts: 6000, patience: 0.8,
            until: end)
        }.value
        side = judge(answer, about: held.window, of: app, started: started)
        if answer == .gone { break }
      }
      // Everybody else who asks this window something waits as briefly as before.
      AXUIElementSetMessagingTimeout(held.window, 0.15)
      let told = side == .plain || side == .hidden
      if !told { change(held.window, of: app) { $0.gaveUp = .now } }
      looking.removeAll { CFEqual($0.window, held.window) }
      // How long it took, and never what the window turned out to be.
      let took = Int((ContinuousClock.now - start) / .milliseconds(1))
      sideLog.notice(
        "window look: told=\(told, privacy: .public) tries=\(tries, privacy: .public) ms=\(took, privacy: .public)")
    }
    looking.append((window, look))
    await look.value
    return rect(window) == place
  }

  /// The same for the window in front, or for the one behind Saga when Saga itself is.
  /// `behind`: the app in front has no window, so somebody sees the one below.
  static func settleFront(behind: Bool = false) async {
    guard AXIsProcessTrusted() else { return }
    var app = NSWorkspace.shared.frontmostApplication
    if app == .current || behind {
      app = VisionAnchors.frontmostNonSagaWindowSnapshot(passingPrivate: false)
        .flatMap { NSRunningApplication(processIdentifier: $0.ownerPID) }
    }
    guard let app, app != .current, isBrowser(app) else { return }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    if let window = child(root, kAXFocusedWindowAttribute) { await settle(window, of: app) }
  }

  private struct Held: @unchecked Sendable { let window: AXUIElement }
  private static var looking = [(window: AXUIElement, look: Task<Void, Never>)]()

  // MARK: What earlier looks found

  private struct Seen {
    let window: AXUIElement
    let started: Date?
    /// The last time the sign was there.
    var sign: ContinuousClock.Instant?
    /// Since when a full toolbar is without the sign it had.
    var signless: ContinuousClock.Instant?
    /// The last time it was an ordinary window.
    var plain: ContinuousClock.Instant?
    /// Since when its toolbar has next to nothing in it.
    var bare: ContinuousClock.Instant?
    var gaveUp: ContinuousClock.Instant?
  }
  private static var seen = [Seen]()

  private static func known(_ window: AXUIElement, of app: NSRunningApplication) -> Seen? {
    seen.first { CFEqual($0.window, window) && $0.started == app.launchDate }
  }

  private static func change(
    _ window: AXUIElement, of app: NSRunningApplication, _ body: (inout Seen) -> Void
  ) {
    var one = known(window, of: app) ?? Seen(window: window, started: app.launchDate)
    body(&one)
    seen.removeAll { CFEqual($0.window, window) }
    if seen.count >= 64 { seen.removeFirst() }
    seen.append(one)
  }

  /// `started`: when the look began. One that began before the sign was seen can't overrule it.
  private static func judge(
    _ answer: PrivateSign.Answer, about window: AXUIElement, of app: NSRunningApplication,
    strictly: Bool = false, started: ContinuousClock.Instant
  ) -> WindowSide {
    let before = known(window, of: app)
    switch answer {
    case .sign:
      change(window, of: app) {
        $0.sign = .now
        $0.signless = nil
        $0.plain = nil
        $0.bare = nil
      }
      return .hidden
    case .gone:
      // Another window can get its place.
      seen.removeAll { CFEqual($0.window, window) }
      return .unsure
    case .plain(full: true):
      if let sign = before?.sign {
        // A toolbar that gets crowded can put its sign away for a moment.
        let since = before?.signless ?? .now
        guard sign < started, .now - since >= .seconds(10) else {
          change(window, of: app) { $0.signless = since }
          return .hidden
        }
      }
      change(window, of: app) {
        $0.sign = nil
        $0.signless = nil
        $0.plain = .now
        $0.bare = nil
      }
      return .plain
    case .plain(full: false):
      // In full screen a toolbar can be out of sight, and its sign with it.
      if before?.sign != nil { return .hidden }
      let since = before?.bare ?? .now
      let old = .now - since >= .seconds(1)
      change(window, of: app) {
        $0.bare = since
        if old { $0.plain = .now }
      }
      return old || isFresh(before) && !strictly ? .plain : .young
    case .unsure:
      if before?.sign != nil { return .hidden }
      if before?.bare != nil { change(window, of: app) { $0.bare = nil } }
      return isFresh(before) && !strictly ? .plain : .unsure
    }
  }

  private static func isFresh(_ one: Seen?) -> Bool {
    one?.plain.map { .now - $0 < .seconds(5) } ?? false
  }
}

/// Looks at a window's name and through its toolbar for the sign of a private window. It never reads
/// the page. A small window that a private page opened has no buttons, only the name.
enum PrivateSign {
  enum Answer: Equatable, Sendable {
    case sign
    /// Read to the end without the sign. `full`: there was a toolbar with buttons in it, and every
    /// part of it answered.
    case plain(full: Bool)
    /// Too slow, or too much to get to the end.
    case unsure
    /// The window isn't there any more.
    case gone
  }

  /// A bookmarks bar can have hundreds of names, so the quick questions come first.
  private static func isSign(_ words: String, browser: Bool) -> Bool {
    if browser, PrivateWords.isLabel(words) { return true }
    let small = words.lowercased()
    guard small.contains("cognito") || small.contains("private") else {
      return !browser && PrivacyFilter.isPrivateWindowTitle(words)
    }
    // A button that opens a private window doesn't make this one private.
    return BrowsingMode.indicator(words)
      || PrivacyFilter.isPrivateWindowTitle(words) && !BrowsingMode.privateCommand(words)
        && !PrivateWords.opens(words)
  }

  static func look(
    in window: AXUIElement, pid: pid_t, browser: Bool, name: String?, parts: Int, patience: Float,
    until end: ContinuousClock.Instant
  ) -> Answer {
    var left = parts
    var named = 0
    var slow = false
    var gone = false
    // A part that went away or failed while it was asked. The sign can have been in it.
    var holes = false

    func note(_ error: AXError) {
      switch error {
      case .success, .noValue, .attributeUnsupported: break
      case .cannotComplete: slow = true
      default: holes = true
      }
    }

    // For an app that doesn't take several questions at once. What it did answer still counts.
    func askEach(_ node: AXUIElement, _ names: [String]) -> [AnyObject]? {
      var answers = [AnyObject]()
      for name in names {
        if .now >= end, browser { slow = true }
        var value: CFTypeRef?
        if !slow, .now < end { note(AXUIElementCopyAttributeValue(node, name as CFString, &value)) }
        answers.append(value ?? kCFNull)
      }
      return answers
    }

    // Everything about one part in one question. A crowded toolbar takes far too long otherwise.
    func ask(_ node: AXUIElement, _ names: [String]) -> [AnyObject]? {
      // One question that isn't answered in time settles it.
      guard !slow else { return nil }
      let rest = Float((end - .now) / .milliseconds(1)) / 1000
      AXUIElementSetMessagingTimeout(node, min(patience, max(0.05, rest)))
      var values: CFArray?
      let error = AXUIElementCopyMultipleAttributeValues(node, names as CFArray, [], &values)
      switch error {
      case .cannotComplete:
        slow = true
        return nil
      case .invalidUIElement:
        if CFEqual(node, window) { gone = true } else { holes = true }
        return nil
      default: break
      }
      guard error == .success, let list = values as? [AnyObject], list.count == names.count
      else { return askEach(node, names) }
      for item in list where CFGetTypeID(item) == AXValueGetTypeID() {
        var reason = AXError.success
        if AXValueGetValue(item as! AXValue, .axError, &reason) { note(reason) }
      }
      return list
    }

    func walk(_ node: AXUIElement, depth: Int, inToolbar: Bool) -> Bool {
      guard depth < (browser ? 60 : 10), left > 0, .now < end else {
        // Stopped before the end of a browser's toolbar: the sign can still be there.
        if browser { slow = true }
        return false
      }
      left -= 1
      var owner: pid_t = 0
      guard AXUIElementGetPid(node, &owner) == .success, owner == pid else {
        if depth == 0 { gone = true } else if owner == 0 { holes = true }
        return false
      }
      let labels = [
        kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXPlaceholderValueAttribute,
      ]
      guard
        let found = ask(
          node,
          [kAXRoleAttribute, "AXHidden", "AXVisible"]
            + (inToolbar ? labels : browser && depth == 0 ? [kAXTitleAttribute] : []))
      else { return false }
      guard let role = found[0] as? String else {
        if slow { return false }
        // A browser window that doesn't even say what it is.
        if browser, depth == 0 { slow = true }
        holes = true
        return false
      }
      if role == "AXWebArea" || role == "AXTabGroup" || role == "AXLink"
        || found[1] as? Bool == true || found[2] as? Bool == false
      {
        return false
      }
      if browser, depth == 0, let title = found[3] as? String,
        PrivacyFilter.browserSaysPrivate(title, browser: name) == true
      {
        return true
      }
      if browser, role == kAXToolbarRole,
        let names = ask(node, [kAXTitleAttribute, kAXDescriptionAttribute]),
        names.contains(where: { ($0 as? String).map(PrivateWords.isBookmarks) ?? false })
      {
        return false
      }
      if inToolbar {
        var words = found.dropFirst(3).compactMap { $0 as? String }
        if role == kAXStaticTextRole, let value = ask(node, [kAXValueAttribute])?[0] as? String {
          words.append(value)
        }
        if words.contains(where: { isSign($0, browser: browser) }) { return true }
        if words.contains(where: { !$0.isEmpty }) { named += 1 }
      }
      guard
        role == kAXWindowRole || role == kAXGroupRole || role == kAXToolbarRole
          || role == kAXSplitGroupRole || role == "AXLayoutArea" || role == "AXLayoutItem"
      else { return false }
      guard let children = ask(node, [kAXChildrenAttribute])?[0] as? [AXUIElement] else { return false }
      let nextToolbar = inToolbar || role == kAXToolbarRole
      for part in browser ? children[...] : children.prefix(32) {
        if walk(part, depth: depth + 1, inToolbar: nextToolbar) { return true }
        if slow || gone { return false }
      }
      return false
    }
    if walk(window, depth: 0, inToolbar: false) { return .sign }
    return gone ? .gone : slow ? .unsure : .plain(full: named >= 3 && !holes)
  }
}

import AppKit

/// A picture of a whole screen shows more than the window somebody is working in. These windows stay
/// out of it before it leaves the Mac: private ones, and every window of an app Saga was told to skip.
@MainActor enum UnseenWindows {
  struct Row: Hashable {
    let id: CGWindowID
    let pid: pid_t
    let title: String
    let box: CGRect

    init?(_ row: [String: Any]) {
      guard let id = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
        let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        let raw = row[kCGWindowBounds as String] as? [String: Any],
        let box = CGRect(dictionaryRepresentation: raw as CFDictionary)
      else { return nil }
      self.id = id
      self.pid = pid
      self.box = box
      title = (row[kCGWindowName as String] as? String ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func isAt(_ other: CGRect) -> Bool {
      abs(box.minX - other.minX) <= 2 && abs(box.minY - other.minY) <= 2
        && abs(box.width - other.width) <= 2 && abs(box.height - other.height) <= 2
    }
  }

  /// Everything that shows on this screen.
  static func rows(on screen: CGRect) -> [Row] {
    (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []).compactMap(Row.init).filter { $0.box.intersects(screen) }
  }

  /// `front` was looked at already, and may be in the picture unless its name says it is private.
  /// `names`: the bundle IDs as the system's own list of windows has them.
  /// `strictly`: what a browser doesn't tell about stays out, also when it has no name.
  static func among(
    _ rows: [Row], besides front: CGWindowID? = nil,
    strictly: Bool = false, excluded: [String]? = nil, names: [pid_t: String] = [:],
    app: (pid_t) -> NSRunningApplication? = { NSRunningApplication(processIdentifier: $0) }
  ) -> Set<CGWindowID> {
    let excluded = excluded ?? Preferences.shared.excludedBundleIDs
    let browsers = BrowserTarget.everyID
    var unseen = Set<CGWindowID>()
    var never = Set<CGWindowID>()
    var signed = Set<CGWindowID>()
    // Browsers that don't answer may not hold up everything else.
    let end = ContinuousClock.now + .milliseconds(600)
    for (pid, windows) in Dictionary(grouping: rows, by: \.pid)
    where pid != ProcessInfo.processInfo.processIdentifier {
      let owner = app(pid)
      let id = (owner?.bundleIdentifier ?? names[pid] ?? "").lowercased()
      if !id.isEmpty, PrivacyFilter.isExcludedBundle(id, customExcluded: excluded) {
        unseen.formUnion(windows.map(\.id))
        continue
      }
      let browser = browsers.contains(id)
      let named = windows.filter {
        browser
          ? PrivacyFilter.browserSaysPrivate($0.title, browser: owner?.localizedName) == true
          : PrivacyFilter.isPrivateWindowTitle($0.title)
      }.map(\.id)
      never.formUnion(named)
      guard browser else { continue }
      guard let owner else {
        unseen.formUnion(windows.map(\.id))
        continue
      }
      let found = hidden(windows, named: Set(named), of: owner, strictly: strictly, until: end)
      unseen.formUnion(found.out)
      signed.formUnion(found.signed)
    }
    // A sign that came after the first look still counts.
    if let front, !signed.contains(front) { unseen.remove(front) }
    return unseen.union(never)
  }

  /// Some browsers show only in the toolbar that a window is private. Once a browser has one, a
  /// window or a menu of it that can't be placed stays out as well.
  /// `signed`: the ones that have the sign themselves, without a doubt.
  private static func hidden(
    _ windows: [Row], named: Set<CGWindowID>, of app: NSRunningApplication, strictly: Bool,
    until end: ContinuousClock.Instant
  ) -> (out: Set<CGWindowID>, signed: Set<CGWindowID>) {
    let everything = Set(windows.map(\.id))
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.25)
    guard .now < end, AXIsProcessTrusted(), let known = axValueOf(root, kAXWindowsAttribute) as? [AXUIElement]
    else { return (everything, []) }
    var open = [(title: String, box: CGRect)]()
    var closed = [(title: String, box: CGRect)]()
    var signs = [(title: String, box: CGRect)]()
    var doubts = [(title: String, box: CGRect)]()
    // Two windows in one place are told apart by their names. `all`: every window was looked at.
    func signed(all: Bool = true) -> Set<CGWindowID> {
      Set(
        windows.filter { row in
          let here = signs.filter { row.isAt($0.box) }
          let others = (doubts + open).filter { row.isAt($0.box) }
          return !here.isEmpty && others.isEmpty && all
            || !row.title.isEmpty && here.contains { $0.title == row.title }
              && !others.contains { $0.title == row.title }
        }.map(\.id))
    }
    for window in known {
      guard .now < end else { return (everything, signed(all: false)) }
      AXUIElementSetMessagingTimeout(window, 0.25)
      if axValueOf(window, kAXMinimizedAttribute) as? Bool == true { continue }
      // Only what is on screen can be in the picture. Going through a toolbar takes a moment.
      guard let box = rect(window), windows.contains(where: { $0.isAt(box) }) else { continue }
      let title = (axValueOf(window, kAXTitleAttribute) as? String ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let side = PrivacyFilter.side(of: window, in: app, title: title, until: end)
      if side == .plain {
        open.append((title, box))
      } else {
        closed.append((title, box))
        if side == .hidden { signs.append((title, box)) } else { doubts.append((title, box)) }
      }
    }
    if named.isEmpty && closed.isEmpty {
      if open.isEmpty { return (everything, []) }
      // A menu has no name. A window that has one, and that the browser doesn't tell about, could be
      // a private one.
      let out = windows.filter { row in
        strictly
          ? !isKnown(row, among: windows, open: open)
          : !row.title.isEmpty && !open.contains { row.isAt($0.box) }
      }
      return (Set(out.map(\.id)), [])
    }
    let out = everything.subtracting(
      windows.filter { row in
        let here = open.filter { row.isAt($0.box) }
        guard !named.contains(row.id), !here.isEmpty else { return false }
        if strictly, !isKnown(row, among: windows, open: open) { return false }
        // Two windows of the same size in the same place are told apart by their names.
        let rivals = closed.filter { row.isAt($0.box) }
        return rivals.isEmpty
          || !row.title.isEmpty && here.contains { $0.title == row.title }
            && !rivals.contains { $0.title == row.title }
      }.map(\.id))
    return (out, signed())
  }

  /// Whether the browser told about exactly this window. One it told about can't speak for another
  /// one that lies in the same place.
  static func isKnown(_ row: Row, among rows: [Row], open: [(title: String, box: CGRect)]) -> Bool {
    let here = open.filter { row.isAt($0.box) }
    let same = rows.filter { $0.isAt(row.box) }
    if same.count <= here.count { return true }
    return !row.title.isEmpty
      && same.filter { $0.title == row.title }.count <= here.filter { $0.title == row.title }.count
  }
}

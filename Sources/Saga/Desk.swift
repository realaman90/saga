import AppKit
import ApplicationServices

/// The screens, and which apps are open on them. Only names, and only of apps Saga may look at.
struct Desk {
  struct Screen: Equatable {
    let id: Int
    /// Both count from the top left, as windows do.
    let frame: CGRect
    let usable: CGRect
    let builtIn: Bool
  }
  enum State: String { case front, visible, covered }
  struct Window: Equatable {
    let app: String
    let pid: pid_t
    let screen: Int
    let box: CGRect
    let state: State
  }
  let screens: [Screen]
  let windows: [Window]

  /// `front`: the app they work in, when Saga itself lies on top of it.
  @MainActor static func now(front: NSRunningApplication? = nil) -> Desk {
    let screens = NSScreen.screens.enumerated().map { index, screen in
      let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      return Screen(
        id: index + 1, frame: flip(screen.frame), usable: flip(screen.visibleFrame),
        builtIn: number.map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false)
    }
    let rows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    let skipped = Preferences.shared.excludedBundleIDs
    var names = [pid_t: String?]()
    return Desk(
      screens: Array(screens.prefix(8)), rows: rows,
      front: (front ?? NSWorkspace.shared.frontmostApplication)?.processIdentifier
    ) { pid, title in
      // A window that says it is private isn't there, for Saga.
      if isPrivate(title, of: NSRunningApplication(processIdentifier: pid)) { return nil }
      if let known = names[pid] { return known }
      let app = NSRunningApplication(processIdentifier: pid)
      let name = app.flatMap { app -> String? in
        guard app != .current, app.activationPolicy == .regular,
          !PrivacyFilter.isExcludedBundle(app.bundleIdentifier ?? "", customExcluded: skipped)
        else { return nil }
        return NavigationPolicy.appName(app)
      }
      names[pid] = .some(name)
      return name
    }
  }

  @MainActor static func isPrivate(_ title: String, of app: NSRunningApplication?) -> Bool {
    guard PrivacyFilter.isPrivateWindowTitle(title) else { return false }
    // In a browser it can also be a page about private windows.
    return !BrowserTarget.everyID.contains(app?.bundleIdentifier?.lowercased() ?? "")
      || PrivacyFilter.browserSaysPrivate(title, browser: app?.localizedName) == true
  }

  /// `rows` go from front to back. Every window hides what is behind it, also one that isn't named.
  init(
    screens: [Screen], rows: [[String: Any]], front: pid_t?, name: (pid_t, String) -> String?
  ) {
    self.screens = screens
    var above = [CGRect]()
    var found = [Window]()
    var frontFound = false
    for row in rows {
      guard (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
        (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
        let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        let raw = row[kCGWindowBounds as String] as? [String: Any],
        let box = CGRect(dictionaryRepresentation: raw as CFDictionary),
        box.width >= 120, box.height >= 80,
        let index = BarPosition.display(for: box, in: screens.map(\.frame))
      else { continue }
      let seen = Self.shown(box, on: screens[index].frame, under: above)
      above.append(box)
      guard found.count < 60, let app = name(pid, row[kCGWindowName as String] as? String ?? "")
      else { continue }
      let first = pid == front && !frontFound
      if first { frontFound = true }
      found.append(
        Window(
          app: app, pid: pid, screen: screens[index].id, box: box,
          state: first ? .front : seen >= 0.2 ? .visible : .covered))
    }
    windows = found
  }

  /// How much of a window shows, measured at a grid of places.
  private static func shown(_ box: CGRect, on screen: CGRect, under above: [CGRect]) -> Double {
    let area = box.intersection(screen)
    guard !area.isNull, !area.isEmpty else { return 0 }
    var open = 0
    for x in 0..<10 {
      for y in 0..<8 {
        let point = CGPoint(
          x: area.minX + (CGFloat(x) + 0.5) * area.width / 10,
          y: area.minY + (CGFloat(y) + 0.5) * area.height / 8)
        if !above.contains(where: { $0.contains(point) }) { open += 1 }
      }
    }
    return Double(open) / 80
  }

  static func place(of screen: CGRect, beside main: CGRect) -> String {
    if screen == main { return "main" }
    let across = min(screen.maxX, main.maxX) - max(screen.minX, main.minX)
    if across > 0, screen.maxY <= main.minY + 1 { return "above" }
    if across > 0, screen.minY >= main.maxY - 1 { return "below" }
    return screen.midX < main.midX ? "left" : "right"
  }

  /// What the model gets. Nil when there is nothing more than the window in front.
  var wire: [String: Any]? {
    guard let main = screens.first, screens.count > 1 || windows.count > 1 else { return nil }
    let current = windows.first { $0.state == .front }?.screen
    return [
      "screens": screens.map { screen -> [String: Any] in
        var item: [String: Any] = [
          "id": screen.id, "kind": screen.builtIn ? "built-in" : "external",
          "place": Self.place(of: screen.frame, beside: main.frame),
        ]
        if screen.id == current { item["current"] = true }
        return item
      },
      "windows": windows.prefix(16).map { ["app": $0.app, "screen": $0.screen, "state": $0.state.rawValue] },
    ]
  }
}

extension Eyes {
  /// Every screen, each looked over by itself before anything of it is used. No window is taken for
  /// granted here, also not the one in front: a browser that doesn't answer stays out.
  func desk() async throws -> @Sendable () async throws -> String {
    var frames = [(bounds: CGRect, frame: Frame?)]()
    for screen in Desk.now().screens {
      var frame: Frame?
      for attempt in 0..<2 where frame == nil {
        do {
          frame = try await take(containing: screen.frame, sharing: true, strictly: true)
        } catch let reason as Stop where reason == .screen {
          throw reason
        } catch is CancellationError {
          throw CancellationError()
        } catch {
          // A window opened just then, or this screen can't be read. The others still can.
          if attempt == 0 { try await Task.sleep(for: .milliseconds(120)) }
        }
      }
      frames.append((screen.frame, frame))
    }
    let shots = frames
    return {
      let images = try await withThrowingTaskGroup(of: (Int, CGImage?).self) { group in
        for (index, shot) in shots.enumerated() {
          group.addTask {
            do { return (index, try await shot.frame?.covered()) } catch let reason as Stop
              where reason == .sensitive || reason == .unreadable
            { return (index, nil) }
          }
        }
        var images = [CGImage?](repeating: nil, count: shots.count)
        for try await (index, image) in group { images[index] = image }
        return images
      }
      return try SharedPicture.jpeg(
        SharedPicture.desk(zip(shots, images).map { ($0.bounds, $1) }))
    }
  }
}

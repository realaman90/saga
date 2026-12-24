import AppKit
import ApplicationServices

// Top centre in AppKit coordinates, relative to the usable part of a display.
// Preserve the anchor when the pill changes size or a monitor is unplugged.
struct BarPosition {
  static let notchAnchorMigrationKey = "notchAnchorMigratedV2"

  // One-time migration clearing stale pre-notch bottom anchors while preserving
  // any future user drags once migrated.
  static func migrateLegacyAnchorIfNeeded(defaults: UserDefaults = .standard) {
    guard !defaults.bool(forKey: notchAnchorMigrationKey) else { return }
    defaults.removeObject(forKey: "barAnchor")
    defaults.set(true, forKey: notchAnchorMigrationKey)
  }

  var anchor: CGPoint?
  /// They dragged it away from the notch itself. A place from another screen doesn't count there.
  var leftNotch = false
  // A transient obstruction, in AppKit coordinates. Never save a task's
  // detour as the user's preferred position.
  var obstacle: CGRect?
  func frame(size: CGSize, in area: CGRect) -> CGRect {
    let x = area.minX + area.width * (anchor?.x ?? 0.5) - size.width / 2
    let y = area.maxY - (anchor.map { $0.y * area.height } ?? 22) - size.height
    let preferred = CGRect(
      x: max(area.minX, min(round(x), area.maxX - size.width)),
      y: max(area.minY, min(round(y), area.maxY - size.height)),
      width: size.width, height: size.height)
    guard let avoid = obstacle?.insetBy(dx: -12, dy: -12), preferred.intersects(avoid)
    else { return preferred }
    let pad: CGFloat = 12
    let alternatives = [
      preferred.offsetBy(dx: 0, dy: floor(avoid.minY - preferred.maxY)),
      preferred.offsetBy(dx: 0, dy: ceil(avoid.maxY - preferred.minY)),
      preferred.offsetBy(dx: floor(avoid.minX - preferred.maxX), dy: 0),
      preferred.offsetBy(dx: ceil(avoid.maxX - preferred.minX), dy: 0),
      // Screen-edge safe parks so large canvas/drag obstacles never force the bar
      // back to preferred (center of the canvas).
      CGRect(x: area.midX - size.width / 2, y: area.maxY - size.height - pad, width: size.width, height: size.height),
      CGRect(x: area.maxX - size.width - pad, y: area.maxY - size.height - pad, width: size.width, height: size.height),
      CGRect(x: area.minX + pad, y: area.maxY - size.height - pad, width: size.width, height: size.height),
      CGRect(x: area.maxX - size.width - pad, y: area.minY + pad, width: size.width, height: size.height),
      CGRect(x: area.minX + pad, y: area.minY + pad, width: size.width, height: size.height),
    ]
    func distance(_ box: CGRect) -> CGFloat {
      abs(box.minX - preferred.minX) + abs(box.minY - preferred.minY)
    }
    if let clear = alternatives.filter({ area.contains($0) && !$0.intersects(avoid) })
      .min(by: { distance($0) < distance($1) })
    {
      return clear
    }
    // If the obstacle spans most of the display, pick the in-bounds candidate
    // with minimum overlap area rather than sitting dead-center on the target.
    return alternatives.filter { area.contains($0) }.min { lhs, rhs in
      let a = lhs.intersection(avoid)
      let b = rhs.intersection(avoid)
      let areaA = a.isNull ? 0 : a.width * a.height
      let areaB = b.isNull ? 0 : b.width * b.height
      return areaA == areaB ? distance(lhs) < distance(rhs) : areaA < areaB
    } ?? preferred
  }
  /// The same without a place that doesn't count on this screen.
  private func on(_ geometry: NotchGeometry) -> BarPosition {
    var here = self
    if geometry.hasHardwareNotch, !leftNotch { here.anchor = nil }
    return here
  }
  func notchFrame(size: CGSize, geometry: NotchGeometry, expanded: Bool) -> CGRect {
    on(geometry).placed(size: size, geometry: geometry, expanded: expanded)
  }
  private func placed(size: CGSize, geometry: NotchGeometry, expanded: Bool) -> CGRect {
    if anchor != nil {
      return frame(size: size, in: geometry.visibleFrame)
    }
    let preferred = expanded ? geometry.expandedFrame(size: size) : geometry.restedFrame(size: size)
    // Joined to the notch or clear of it. Halfway, words would end up behind the camera.
    if geometry.hasHardwareNotch {
      return isDockedToHardwareNotch(geometry: geometry)
        ? preferred : frame(size: size, in: geometry.visibleFrame)
    }
    guard let avoid = obstacle?.insetBy(dx: -12, dy: -12), preferred.intersects(avoid) else {
      return preferred
    }
    return frame(size: size, in: geometry.visibleFrame)
  }
  func isDockedToHardwareNotch(geometry: NotchGeometry) -> Bool {
    guard anchor == nil || !leftNotch, let notch = geometry.hardwareNotchRect else { return false }
    guard let avoid = obstacle?.insetBy(dx: -12, dy: -12) else { return true }
    // Only something under the open notch sends the bar away. Work further off leaves it alone.
    let open = CGSize(width: max(330, ceil(notch.width) + 48), height: ceil(notch.height) + 54)
    return !geometry.expandedFrame(size: open).intersects(avoid)
  }
  func isDockedToHardwareNotch(on screen: NSScreen) -> Bool {
    isDockedToHardwareNotch(geometry: NotchGeometry(screen: screen))
  }
  mutating func save(_ frame: CGRect, in area: CGRect) {
    guard !area.isEmpty else { return }
    anchor = CGPoint(
      x: min(1, max(0, (frame.midX - area.minX) / area.width)),
      y: min(1, max(0, (area.maxY - frame.maxY) / area.height)))
  }
  /// Where it waits: the screen they put it on, else the one with the notch, else the main one.
  static func home(notches: [Bool], chosen: Int?) -> Int {
    if let chosen, notches.indices.contains(chosen) { return chosen }
    return notches.firstIndex(of: true) ?? 0
  }
  /// Whoever typed last looks at that window. Otherwise they look where the mouse is.
  static func looksAtWindow(typed: TimeInterval?, mouse: TimeInterval) -> Bool {
    typed.map { $0 < mouse } ?? false
  }
  /// The window of this app that lies in front, in the coordinates of the system's list.
  static func frontWindow(of pid: pid_t) -> CGRect? {
    let rows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    for row in rows where (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid {
      guard (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
        let raw = row[kCGWindowBounds as String] as? [String: Any],
        let box = CGRect(dictionaryRepresentation: raw as CFDictionary), box.width >= 120, box.height >= 80
      else { continue }
      return box
    }
    return nil
  }
  static func display(for window: CGRect, in frames: [CGRect]) -> Int? {
    var winner: Int?
    var most: CGFloat = 0
    for (index, frame) in frames.enumerated() {
      let overlap = frame.intersection(window)
      if !overlap.isEmpty, overlap.width * overlap.height > most {
        winner = index
        most = overlap.width * overlap.height
      }
    }
    return winner
  }
}

// The empty field, background, compact caption and badge are drag surfaces.
// Text selection, mic, mute, close and Stop keep their own mouse sequences.
final class BarDrag: NSView {
  weak var owner: Writer?
  private var down: CGPoint?
  private var start = CGRect.zero
  private var moved = false
  var tracking: Bool { down != nil }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let owner, frame.contains(point) else { return nil }
    for button in [owner.mic, owner.moreButton, owner.closeButton, owner.stop]
    where !button.isHidden && button.frame.contains(point) { return nil }
    let field = owner.command
    if !field.isHidden, field.frame.contains(point),
      field.currentEditor() != nil || !field.stringValue.isEmpty
    {
      return nil
    }
    return self
  }
  var showsMoveHandle: Bool {
    guard let owner else { return false }
    return !owner.command.isHidden && !owner.dockedToHardwareNotch
  }
  override func resetCursorRects() {
    guard let owner else { return }
    if owner.isNotchTucked {
      addCursorRect(bounds, cursor: .pointingHand)
      return
    }
    if owner.dockedToHardwareNotch { return }
    let band = owner.contentBandRect
    guard !band.isEmpty else {
      addCursorRect(NSRect(x: 12, y: 7, width: 22, height: max(20, bounds.height - 14)), cursor: .openHand)
      return
    }
    addCursorRect(
      NSRect(x: band.minX + 2, y: band.minY, width: 24, height: max(20, band.height)),
      cursor: .openHand)
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let owner, showsMoveHandle else { return }
    NSColor.white.withAlphaComponent(0.45).setFill()
    let band = owner.contentBandRect
    let midY = band.isEmpty ? owner.glass.frame.midY : owner.contentRowCenterY
    let firstX = band.isEmpty ? 20.0 : band.minX + 10.0
    for x in [firstX, firstX + 4.0] {
      for dy in [-4.0, 0.0, 4.0] {
        NSBezierPath(ovalIn: NSRect(x: x, y: midY + dy - 1, width: 2, height: 2)).fill()
      }
    }
  }
  override func mouseDown(with event: NSEvent) {
    guard let owner else { return }
    owner.followTask?.cancel()
    owner.collapse?.invalidate()
    start = owner.win.frame
    down = owner.win.convertPoint(toScreen: event.locationInWindow)
    moved = false
  }
  override func mouseDragged(with event: NSEvent) {
    guard let owner, let down else { return }
    let now = owner.win.convertPoint(toScreen: event.locationInWindow)
    let dx = now.x - down.x
    let dy = now.y - down.y
    guard moved || hypot(dx, dy) >= 3 else { return }
    if !moved {
      NSCursor.closedHand.push()
      if owner.run != nil { owner.reset() }
    }
    moved = true
    owner.win.setFrameOrigin(CGPoint(x: start.minX + dx, y: start.minY + dy))
    owner.barPlace = owner.win.frame
    owner.followBar()
  }
  override func mouseUp(with event: NSEvent) {
    guard let owner, down != nil else { return }
    down = nil
    if moved {
      NSCursor.pop()
      let point = owner.win.convertPoint(toScreen: event.locationInWindow)
      if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) })
        ?? owner.win.screen
      {
        let geo = NotchGeometry(screen: screen)
        let home = geo.expandedFrame(size: owner.win.frame.size)
        // Dropped in the row of the notch, it belongs in the notch. The menus are beside it.
        let row = geo.hasHardwareNotch && owner.win.frame.maxY > screen.visibleFrame.maxY + 2
        if row || hypot(owner.win.frame.midX - home.midX, owner.win.frame.maxY - home.maxY) <= 24 {
          owner.barPosition.anchor = nil
        } else {
          owner.barPosition.save(owner.win.frame, in: screen.visibleFrame)
        }
        owner.barPosition.leftNotch = geo.hasHardwareNotch && owner.barPosition.anchor != nil
        owner.keepPlace(on: screen)
        owner.placeBar(on: screen)
      }
    } else if owner.isNotchTucked {
      owner.expandNotchForInput()
      return
    } else if owner.compact {
      owner.expandBar()
    } else if !owner.command.isHidden {
      owner.win.makeKey()
      owner.win.makeFirstResponder(owner.command)
    }
    owner.showBar()
    owner.collapseLater()
  }
}

extension Writer {
  func installPositioning() {
    let store = UserDefaults.standard
    BarPosition.migrateLegacyAnchorIfNeeded()
    if let values = store.array(forKey: "barAnchor") as? [Double],
      values.count == 2, values.allSatisfy({ (0...1).contains($0) })
    {
      // Earlier versions kept a place beside the notch, right over the menus.
      let known = store.object(forKey: "barLeftNotch") != nil
      if known || values[1] > 0 { barPosition.anchor = CGPoint(x: values[0], y: values[1]) }
      barPosition.leftNotch = store.bool(forKey: "barLeftNotch")
    }
    positioned = true
    if let home = homeScreen { placeBar(on: home) }
    let center = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
    ] {
      center.addObserver(self, selector: #selector(focusChanged(_:)), name: name, object: nil)
    }
  }
  /// The place they gave it, and the screen when it isn't the usual one.
  func keepPlace(on screen: NSScreen?) {
    let store = UserDefaults.standard
    if let anchor = barPosition.anchor {
      store.set([Double(anchor.x), Double(anchor.y)], forKey: "barAnchor")
    } else {
      store.removeObject(forKey: "barAnchor")
    }
    store.set(barPosition.leftNotch, forKey: "barLeftNotch")
    let screens = NSScreen.screens
    let usual = BarPosition.home(
      notches: screens.map { NotchGeometry(screen: $0).hasHardwareNotch }, chosen: nil)
    if let screen, let mark = screen.mark, screens.indices.contains(usual), screens[usual] != screen {
      store.set(mark, forKey: "barScreen")
    } else {
      store.removeObject(forKey: "barScreen")
    }
  }
  /// Where it waits when there is nothing to do.
  var homeScreen: NSScreen? {
    let screens = NSScreen.screens
    guard !screens.isEmpty else { return nil }
    let mark = UserDefaults.standard.string(forKey: "barScreen")
    return screens[
      BarPosition.home(
        notches: screens.map { NotchGeometry(screen: $0).hasHardwareNotch },
        chosen: mark.flatMap { mark in screens.firstIndex { $0.mark == mark } })]
  }
  /// The screen it is on, or on its way to.
  var barScreen: NSScreen? {
    let place = barPlace ?? win.frame
    let index = BarPosition.display(for: place, in: NSScreen.screens.map(\.frame))
    return index.map { NSScreen.screens[$0] } ?? win.screen
  }
  private var movesAlong: Bool {
    positioned && followsDisplay && testGeometryOverride == nil && !barDrag.tracking
      && NSScreen.screens.count > 1
  }
  /// It is working or listening, so it goes where that happens.
  private var isAtWork: Bool { sessionActive || captionsOn || held != nil }
  /// Somebody is reading an answer here, typing, or has the mouse on it.
  private var isInUse: Bool {
    typing || hovering || !command.stringValue.isEmpty || morePopover != nil || liveLauncher != nil
      || confirmingMotion || question != nil || aside != nil || replies.contains { $0.pane.isVisible }
  }
  private var isWanted: Bool { isAtWork || isInUse }
  /// While it only listens, it doesn't take an answer or a half-written request away from somebody.
  private var goesAlong: Bool { isAtWork && (run != nil || held != nil || !isInUse) }
  /// They start talking or typing: it comes to the screen they are using.
  func comeOver() {
    guard movesAlong else { return }
    let screens = NSScreen.screens
    let mouse = [CGEventType.mouseMoved, .leftMouseDown, .leftMouseDragged, .scrollWheel].map {
      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
    }.min() ?? 0
    let typed = typedAt.map { ProcessInfo.processInfo.systemUptime - $0 }
    var screen = screens.first { $0.frame.contains(NSEvent.mouseLocation) }
    if BarPosition.looksAtWindow(typed: typed, mouse: mouse),
      let app = NSWorkspace.shared.frontmostApplication, app != .current,
      let box = BarPosition.frontWindow(of: app.processIdentifier),
      let index = BarPosition.display(for: flip(box), in: screens.map(\.frame))
    {
      screen = screens[index]
    }
    if let screen, screen != barScreen { placeBar(on: screen) }
  }
  /// Nothing left to do, say or read: it goes back to its place.
  func goHomeLater() {
    guard homeTask == nil, movesAlong, barScreen != homeScreen else { return }
    homeTask = Task { @MainActor [weak self] in
      defer { self?.homeTask = nil }
      var calm = 0, busy = 0
      while calm < 4 {
        // A half-written request can lie there for hours.
        do { try await Task.sleep(for: .milliseconds(busy > 40 ? 3000 : 400)) } catch { return }
        guard let self, self.movesAlong, self.barScreen != self.homeScreen else { return }
        calm = self.isWanted ? 0 : calm + 1
        busy = calm > 0 ? 0 : busy + 1
        // The next change of window or in the bar starts this again.
        if busy > 300 { return }
      }
      if let self, let home = self.homeScreen { self.placeBar(on: home) }
    }
  }
  /// The click is done, so the bar doesn't have to make room any more.
  func comeBack() {
    guard barPosition.obstacle != nil else { return }
    barPosition.obstacle = nil
    if positioned, let screen = barScreen { placeBar(on: screen) }
  }
  func placeBar(on screen: NSScreen) {
    guard !barDrag.tracking else { return }
    let geo = NotchGeometry(screen: screen)
    showBar(geometry: geo, forcePosition: true)
  }
  func applicationDidChangeScreenParameters(_ note: Notification) {
    protectReplies()
    barPlace = nil
    if let screen = isWanted ? win.screen ?? homeScreen : homeScreen { placeBar(on: screen) }
    scheduleFollow()
  }
  var followsDisplay: Bool {
    !UserDefaults.standard.bool(forKey: "pinSagaDisplay")
  }
  // While it works, focus changes, clicks and window moves trigger a geometry check.
  // Never poll the desktop or read window contents to position the bar.
  @objc func focusChanged(_ note: Notification) {
    if note.name == NSWorkspace.didActivateApplicationNotification,
      let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    {
      didActivate(app)
      if app != .current { protectReplies() }
    } else {
      protectReplies()
    }
    scheduleFollow()
  }
  func scheduleFollow() {
    followTask?.cancel()
    guard movesAlong else { return }
    guard isAtWork else { return goHomeLater() }
    guard goesAlong else { return }
    followTask = Task { @MainActor [weak self] in
      // A window that is just opening isn't there yet.
      for wait in [120, 300, 700] {
        do { try await Task.sleep(for: .milliseconds(wait)) } catch { return }
        guard let self, self.movesAlong, self.goesAlong else { return }
        if self.joinWindow() { return }
      }
    }
  }
  /// The windows are where they belong, so there is nothing to wait for.
  func followNow() {
    guard movesAlong, goesAlong else { return }
    followTask?.cancel()
    _ = joinWindow()
  }
  /// To the screen of the window in front. False when that one isn't there yet.
  private func joinWindow() -> Bool {
    guard let app = NSWorkspace.shared.frontmostApplication, app != .current else { return true }
    let screens = NSScreen.screens
    guard let box = BarPosition.frontWindow(of: app.processIdentifier),
      let index = BarPosition.display(for: flip(box), in: screens.map(\.frame))
    else { return false }
    if screens[index] != barScreen { placeBar(on: screens[index]) }
    return true
  }
}

extension NSScreen {
  /// Stays the same when screens are plugged in and out.
  var mark: String? {
    guard
      let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
      let id = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
    else { return nil }
    return CFUUIDCreateString(nil, id) as String
  }
}

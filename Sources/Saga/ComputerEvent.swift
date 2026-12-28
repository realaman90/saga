import AppKit
import Carbon

// Use only window-server identity and geometry. No titles or pixels are
// needed to tell an on-screen window from one that just left the Dock.
struct WindowSurface: Equatable {
  let number: Int64
  let bounds: CGRect

  static func visible(
    pid: pid_t, bounds: CGRect, title: String? = nil, preferFrontmost: Bool = false,
    in rows: [[String: Any]]? = nil
  ) -> WindowSurface? {
    guard !bounds.isEmpty else { return nil }
    let list =
      rows ?? CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements],
        kCGNullWindowID) as? [[String: Any]] ?? []
    let candidates = list.compactMap { row -> (id: Int64, name: String, alpha: Double)? in
      guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
        row[kCGWindowLayer as String] as? Int == 0,
        let raw = row[kCGWindowBounds as String] as? [String: Any],
        CGRect(dictionaryRepresentation: raw as CFDictionary) == bounds,
        let id = (row[kCGWindowNumber as String] as? NSNumber)?.int64Value
      else { return nil }
      let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
      let name =
        (row[kCGWindowName as String] as? String)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      return (id, name, alpha)
    }
    if candidates.count == 1, let only = candidates.first {
      return WindowSurface(number: only.id, bounds: bounds)
    }
    guard candidates.count > 1 else { return nil }
    let shown = candidates.filter { $0.alpha > 0 }
    var pool = shown.isEmpty ? candidates : shown
    if pool.count == 1, let only = pool.first {
      return WindowSurface(number: only.id, bounds: bounds)
    }
    let cleanTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !cleanTitle.isEmpty {
      let byTitle = pool.filter { $0.name == cleanTitle }
      if byTitle.count == 1, let only = byTitle.first {
        return WindowSurface(number: only.id, bounds: bounds)
      }
      if byTitle.count > 1 { pool = byTitle }
    }
    // CGWindowListCopyWindowInfo returns on-screen windows in front-to-back order.
    // Only when the caller already verified this AX window is frontmost/focused may
    // we pick the topmost stacked window sharing the same bounds.
    if preferFrontmost, let front = pool.first {
      return WindowSurface(number: front.id, bounds: bounds)
    }
    return nil
  }

  static func visible(
    pid: pid_t, bounds: CGRect, window: AXUIElement, preferFrontmost: Bool = true
  ) -> WindowSurface? {
    let title = axValueOf(window, kAXTitleAttribute) as? String
    return visible(pid: pid, bounds: bounds, title: title, preferFrontmost: preferFrontmost)
  }
}

/// Keys go to the key window. Saga's bar can be that while another app is in front, because it takes
/// typing without coming to the front itself.
@MainActor enum OwnKeyboard {
  private static var window: NSWindow? { NSApp?.windows.first { $0.isKeyWindow } }
  private static var handedBackAt: TimeInterval = -10
  /// When the bar last got the keyboard.
  static var openedAt: TimeInterval = -100
  /// Someone who just opened the bar is about to type, even while the field is still empty.
  static let aboutToType: TimeInterval = 8
  /// How long the system may need to point the keyboard at the other app.
  private static let settling: TimeInterval = 0.05

  /// The app in front gets the keyboard back. Saga's window stays where it is.
  static func handBack() {
    guard let window, window.styleMask.contains(.nonactivatingPanel) else { return }
    // Only a window that leaves the screen really gives it up; resignKey() doesn't.
    window.orderOut(nil)
    window.orderFrontRegardless()
    handedBackAt = ProcessInfo.processInfo.systemUptime
  }

  /// Before Saga presses a key in another app, so it never presses one in itself. It can wait a
  /// moment, so look at which app is in front after this, not before.
  static func clear() throws {
    if let window {
      if let field = window.firstResponder as? NSText {
        // Someone is typing to Saga, or about to. A field left open long ago doesn't count.
        guard field.string.isEmpty,
          ProcessInfo.processInfo.systemUptime - openedAt > aboutToType
        else { throw Stop.focus }
        window.makeFirstResponder(nil)
      }
      handBack()
      guard self.window == nil else { throw Stop.focus }
    }
    let left = handedBackAt + settling - ProcessInfo.processInfo.systemUptime
    if left > 0 { Thread.sleep(forTimeInterval: min(left, settling)) }
  }
}

// Coordinates and key codes are produced locally from a checked window and
// one bound control or shortcut. They are never decoded from model output.
@MainActor struct ComputerEvent {
  private nonisolated static let tag = Int64.random(in: 1...Int64.max)
  private nonisolated static let modifierBits: CGEventFlags = [
    .maskCommand, .maskShift, .maskAlternate, .maskControl,
  ]
  private nonisolated static let echoTTL: TimeInterval = 0.35

  private struct SyntheticEcho {
    let type: CGEventType
    let keyCode: Int64?
    let flags: CGEventFlags
    let expiresAt: TimeInterval
  }

  private nonisolated static let echoLock = NSLock()
  private nonisolated(unsafe) static var pendingEchoes = [SyntheticEcho]()

  private nonisolated static func normalizedModifiers(_ flags: CGEventFlags) -> CGEventFlags {
    flags.intersection(modifierBits)
  }

  nonisolated static func recordSyntheticEcho(
    type: CGEventType, keyCode: CGKeyCode? = nil, flags: CGEventFlags = [],
    now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) {
    echoLock.lock()
    defer { echoLock.unlock() }
    pendingEchoes.removeAll { $0.expiresAt <= now }
    if pendingEchoes.count >= 64 { pendingEchoes.removeFirst(pendingEchoes.count - 63) }
    pendingEchoes.append(
      SyntheticEcho(
        type: type, keyCode: keyCode.map(Int64.init), flags: normalizedModifiers(flags),
        expiresAt: now + echoTTL))
  }

  private nonisolated static func consumeSyntheticEcho(
    type: CGEventType, keyCode: Int64, flags: CGEventFlags, keep: Bool = false,
    now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) -> Bool {
    let mods = normalizedModifiers(flags)
    echoLock.lock()
    defer { echoLock.unlock() }
    pendingEchoes.removeAll { $0.expiresAt <= now }
    if let index = pendingEchoes.firstIndex(where: { entry in
      guard entry.type == type else { return false }
      if let expectedCode = entry.keyCode {
        return expectedCode == keyCode && entry.flags == mods
      }
      // Unicode synthetic events are posted with virtualKey 0 and no modifiers.
      return keyCode == 0 && mods.isEmpty
    }) {
      if !keep { pendingEchoes.remove(at: index) }
      return true
    }
    return false
  }

  nonisolated static func clearSyntheticEchoesForTesting() {
    echoLock.lock()
    defer { echoLock.unlock() }
    pendingEchoes.removeAll()
  }

  private static func makeSource() -> CGEventSource? {
    let source = CGEventSource(stateID: .privateState)
    source?.userData = tag
    return source
  }

  /// Two watchers see each key. Only the one that stops tasks uses up the note about it, else the
  /// other one would make Saga's own key look like somebody's.
  nonisolated static func isOwn(_ event: CGEvent?, keep: Bool = false) -> Bool {
    guard let event,
      [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .leftMouseDragged, .mouseMoved, .scrollWheel, .keyDown, .keyUp, .flagsChanged,
      ].contains(event.type)
    else { return false }
    let ownPID = Int64(ProcessInfo.processInfo.processIdentifier)
    let userData = event.getIntegerValueField(.eventSourceUserData)
    let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
    let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
    if userData == tag && (sourcePID == ownPID || sourcePID == 0) {
      if event.type == .keyDown || event.type == .keyUp {
        _ = consumeSyntheticEcho(
          type: event.type, keyCode: keyCode, flags: event.flags, keep: keep)
      }
      return true
    }
    if userData == 0 && sourcePID == 0 && (event.type == .keyDown || event.type == .keyUp) {
      return consumeSyntheticEcho(
        type: event.type, keyCode: keyCode, flags: event.flags, keep: keep)
    }
    return false
  }

  private static func mark(_ event: CGEvent) {
    event.setIntegerValueField(.eventSourceUserData, value: tag)
    event.setIntegerValueField(
      .eventSourceUnixProcessID, value: Int64(ProcessInfo.processInfo.processIdentifier))
  }

  // Build isolated synthetic shortcut events whose keyUp clears modifiers and
  // appends a zero-flags .flagsChanged reset when modifiers were used so
  // WindowServer never latches Command/Shift/Option/Control across steps.
  static func buildShortcutEvents(code: CGKeyCode, flags: CGEventFlags) throws -> [CGEvent] {
    let source = makeSource()
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
      let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
    else { throw Stop.unsupported }
    mark(down)
    down.flags = flags
    down.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
    mark(up)
    // A page may act on either half of Return, so both have to say that a second key is held.
    up.flags = Int(code) == kVK_Return ? flags : []
    up.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
    var events = [down, up]
    if !flags.intersection(modifierBits).isEmpty,
      let reset = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
    {
      reset.type = .flagsChanged
      mark(reset)
      reset.flags = []
      events.append(reset)
    }
    return events
  }

  static func shortcut(_ code: CGKeyCode, flags: CGEventFlags, pid: pid_t) throws {
    try OwnKeyboard.clear()
    try ActionGuard.inputReady()
    guard CGPreflightPostEventAccess() else { throw Stop.control }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
      throw Stop.focus
    }
    let events = try buildShortcutEvents(code: code, flags: flags)
    try Task.checkCancellation()
    recordSyntheticEcho(type: .keyDown, keyCode: code, flags: flags)
    for event in events {
      event.post(tap: .cghidEventTap)
    }
    AXTreeCache.shared.invalidate(pid: pid)
  }

  /// How a new line starts at the cursor. Return alone sends a chat message or submits a form,
  /// so it is never used for this.
  enum LineBreak: Equatable {
    case web, native, space
    var flags: CGEventFlags? {
      switch self {
      case .web: return .maskShift
      case .native: return .maskAlternate
      case .space: return nil
      }
    }
  }

  /// The field that has the cursor, as far as the app tells.
  struct TypingField {
    var role: String? = nil
    var bundle = ""
    var label = ""
    var classes = [String]()
    /// Nil when the app didn’t answer. Then nothing is taken for granted.
    var web: Bool? = nil
    fileprivate(set) var element: AXUIElement? = nil

    var manyLines: Bool { role == kAXTextAreaRole as String }
    var takesText: Bool {
      [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role ?? "")
    }
    /// In a terminal Return runs the command, whatever else is held.
    var terminal: Bool {
      let apps = [
        "terminal", "iterm", "warp", "ghostty", "kitty", "alacritty", "wezterm", "co.zeit.hyper",
        "tabby",
      ]
      return apps.contains { bundle.lowercased().contains($0) }
        || label.lowercased().contains("terminal")
        || classes.contains { $0.lowercased().contains("xterm") }
    }
    private var chat: Bool {
      let apps = [
        "mobilesms", "ichat", "slack", "discord", "whatsapp", "telegram", "teams", "messenger",
        "signal", "wechat", "xinwechat", "viber", "line.mac",
      ]
      return apps.contains { bundle.lowercased().contains($0) }
    }
    private var search: Bool {
      let words = label.lowercased().trimmingCharacters(in: .whitespaces)
      return ["search", "find", "sök"].contains { words.hasPrefix($0) }
    }

    /// Only a field that holds several lines gets a new one. Anywhere else the words stay on one line.
    var lineBreak: LineBreak {
      guard manyLines, !terminal, let web else { return .space }
      return web ? .web : .native
    }
    static let kept: [String.LocalizationValue] = ["Run", "Send"]
    /// What Return would do for good, in a word a person can answer yes or no to. Nil when it only
    /// starts a line, searches or goes to the next field.
    var returnActs: String? {
      if terminal { return "Run" }
      // A chat app that doesn’t say what the field is still gets the question.
      if chat, role == nil { return "Send" }
      guard manyLines, !search else { return nil }
      return web != false || chat ? "Send" : nil
    }
  }

  static func typingField(pid: pid_t) -> TypingField {
    var found = TypingField(
      bundle: NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.3)
    guard let field = child(root, kAXFocusedUIElementAttribute) else { return found }
    found.element = field
    found.role = axValueOf(field, kAXRoleAttribute) as? String
    found.label = [kAXTitleAttribute, kAXDescriptionAttribute]
      .compactMap { axValueOf(field, $0) as? String }.joined(separator: " ")
    var names: CFArray?
    if AXUIElementCopyAttributeNames(field, &names) == .success, let names = names as? [String] {
      // Browsers, and apps that are built like one, say which part of the page a field is.
      found.web = names.contains {
        ["AXDOMIdentifier", "AXDOMClassList", "ChromeAXNodeId"].contains($0)
      }
    }
    found.classes = axValueOf(field, "AXDOMClassList") as? [String] ?? []
    return found
  }

  /// The words of each line. The Mac, Windows and the web each have their own mark for a new one.
  /// Without what isn't text. In a terminal the character U+0003 is Control-C.
  nonisolated static func lines(_ text: String) -> [String] {
    text.replacingOccurrences(of: "\r\n", with: "\n")
      .split(omittingEmptySubsequences: false) { "\n\r\u{2028}\u{2029}".contains($0) }
      .map { line in
        var clean = String.UnicodeScalarView()
        clean.append(
          contentsOf: line.unicodeScalars.filter { $0 == "\t" || $0.properties.generalCategory != .control })
        return String(clean)
      }
  }

  static func unicode(_ text: String, pid: pid_t) async throws {
    guard !text.isEmpty, text.utf16.count <= 1000, !Sharing.sensitive(text) else {
      throw Stop.blocked
    }
    let lines = lines(text)
    // Asked again for every new line, because a page can move the cursor by itself.
    for (at, line) in lines.enumerated() {
      if !line.isEmpty { try await words(line, pid: pid) }
      guard at + 1 < lines.count else { break }
      if let flags = typingField(pid: pid).lineBreak.flags {
        try shortcut(CGKeyCode(kVK_Return), flags: flags, pid: pid)
        try await Task.sleep(for: .milliseconds(12))
      } else if !line.isEmpty {
        try await words(" ", pid: pid)
      }
    }
  }

  private static func words(_ text: String, pid: pid_t) async throws {
    try ActionGuard.inputReady()
    guard CGPreflightPostEventAccess() else { throw Stop.control }
    guard !text.isEmpty, text.utf16.count <= 1000, !Sharing.sensitive(text) else {
      throw Stop.blocked
    }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
      throw Stop.focus
    }
    let source = makeSource()
    // Post one Unicode scalar at a time with the payload only on keyDown so web
    // editors (e.g. Excalidraw / React) never duplicate multi-character bursts or keyUp strings.
    let scalars = Array(text.unicodeScalars)
    defer { AXTreeCache.shared.invalidate(pid: pid) }
    for (idx, scalar) in scalars.enumerated() {
      try OwnKeyboard.clear()
      try Task.checkCancellation()
      try ActionGuard.inputReady()
      guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
        throw Stop.focus
      }
      var slice = Array(String(scalar).utf16)
      guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
        let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
      else { throw Stop.unsupported }
      for event in [down, up] {
        mark(event)
        event.flags = []
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
      }
      down.keyboardSetUnicodeString(stringLength: slice.count, unicodeString: &slice)
      recordSyntheticEcho(type: .keyDown, keyCode: nil, flags: [])
      down.post(tap: .cghidEventTap)
      up.post(tap: .cghidEventTap)
      if idx + 1 < scalars.count {
        try await Task.sleep(for: .milliseconds(6))
      }
    }
  }

  // Bind mouse events to one unique on-screen window. The click-through
  // Saga animation may cover a point. Every other overlay blocks the action.
  let pid: pid_t
  let bounds: CGRect
  let number: Int64
  init(_ tree: AXDestinationTree) throws {
    let owner = tree.app.processIdentifier
    guard
      let surface = WindowSurface.visible(
        pid: owner, bounds: tree.bounds, window: tree.window)
    else {
      throw Stop.changed
    }
    number = surface.number
    pid = owner
    bounds = tree.bounds
  }

  func check(_ point: CGPoint, overlay: Int, draggingLeft: Bool = false) throws {
    try ActionGuard.inputReady(draggingLeft: draggingLeft)
    guard CGPreflightPostEventAccess() else { throw Stop.control }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
      bounds.contains(point), let primary = NSScreen.screens.first
    else { throw Stop.focus }
    let screen = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
    let top = NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0)
    let hit =
      top == overlay ? NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: top) : top
    guard hit == Int(number) else { throw Stop.coveredTarget }
  }

  // A restored window can cover the keyboard recipient without changing
  // either the frontmost process or AXFocusedUIElement. Check the actual
  // window stack over the field before sending any key.
  func checkFocus(_ field: AXUIElement?, in tree: AXDestinationTree, overlay: Int) throws {
    let area: CGRect
    if let field, !tree.same(field, tree.window) {
      guard ActionGuard.owns(field, pid), let window = child(field, kAXWindowAttribute),
        tree.same(window, tree.window), let box = rect(field),
        axValueOf(field, "AXHidden") as? Bool != true,
        axValueOf(field, "AXVisible") as? Bool != false
      else { throw Stop.focus }
      area = box.intersection(bounds)
    } else {
      area = bounds
    }
    guard !area.isEmpty else { throw Stop.coveredTarget }
    try check(CGPoint(x: area.midX, y: area.midY), overlay: overlay)
  }

  static func eventPoint(_ point: CGPoint, in bounds: CGRect, primaryTop: CGFloat) throws -> CGPoint
  {
    guard primaryTop.isFinite, bounds.contains(point) else { throw Stop.coveredTarget }
    return CGPoint(x: point.x - bounds.minX, y: primaryTop - (point.y - bounds.minY))
  }

  private func mouse(_ type: CGEventType, _ at: CGPoint, count: Int64) throws -> CGEvent {
    // Build a screen-space HID-level mouse event tagged as Saga's own so WindowServer
    // delivers real focus, hover, click and drag events to Chrome, Electron and native apps.
    let button: CGMouseButton = (type == .rightMouseDown || type == .rightMouseUp) ? .right : .left
    let source = Self.makeSource()
    guard bounds.contains(at),
      let event = CGEvent(
        mouseEventSource: source, mouseType: type, mouseCursorPosition: at, mouseButton: button)
    else { throw Stop.unsupported }
    Self.mark(event)
    event.flags = []
    event.setIntegerValueField(.mouseEventClickState, value: count)
    event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: number)
    event.setIntegerValueField(
      .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: number)
    return event
  }

  // A standalone wheel event with an under-pointer hint can still arrive
  // with no NSEvent.window. Keep the window address and local position of
  // an unsent AppKit event, and copy just the vertical wheel payload.
  static func verticalWheel(_ event: CGEvent, pixels: Int32) throws {
    guard event.type == .mouseMoved, pixels != 0, (-640...640).contains(pixels),
      let wheel = CGEvent(
        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
        wheel1: pixels, wheel2: 0, wheel3: 0)
    else { throw Stop.unsupported }
    event.type = .scrollWheel
    for field: CGEventField in [
      .scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1,
      .scrollWheelEventPointDeltaAxis1, .scrollWheelEventIsContinuous,
      .scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2,
      .scrollWheelEventPointDeltaAxis2, .scrollWheelEventDeltaAxis3,
      .scrollWheelEventFixedPtDeltaAxis3, .scrollWheelEventPointDeltaAxis3,
      .scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase,
    ] {
      event.setIntegerValueField(field, value: wheel.getIntegerValueField(field))
    }
    mark(event)
    event.flags = []
    guard event.type == .scrollWheel,
      event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == Int64(pixels)
    else { throw Stop.unsupported }
  }

  func wheel(at point: CGPoint, pixels: Int32, overlay: Int) throws {
    let event = try mouse(.mouseMoved, point, count: 0)
    try Self.verticalWheel(event, pixels: pixels)
    event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: number)
    event.setIntegerValueField(
      .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: number)
    try check(point, overlay: overlay)
    try Task.checkCancellation()
    CGWarpMouseCursorPosition(point)
    event.post(tap: .cghidEventTap)
    AXTreeCache.shared.invalidate(pid: pid)
  }

  func point(_ position: CGPoint, overlay: Int) throws {
    let event = try mouse(.mouseMoved, position, count: 0)
    try check(position, overlay: overlay)
    guard CGWarpMouseCursorPosition(position) == .success else { throw Stop.uncertain }
    event.post(tap: .cghidEventTap)
  }

  func press(
    _ start: CGPoint, dragTo end: CGPoint? = nil, pointer: Pointer,
    secondary: Bool = false, double: Bool = false, checkBinding: (CGPoint) throws -> Void
  ) async throws {
    try ActionGuard.inputReady()
    guard !secondary || (!double && end == nil), !double || end == nil else { throw Stop.blocked }
    if let end { try check(end, overlay: pointer.overlayNumber) }
    for index in 1...(double ? 2 : 1) {
      let down = try mouse(secondary ? .rightMouseDown : .leftMouseDown, start, count: Int64(index))
      let up = try mouse(secondary ? .rightMouseUp : .leftMouseUp, start, count: Int64(index))
      try checkBinding(start)
      try check(start, overlay: pointer.overlayNumber)
      var last = start
      CGWarpMouseCursorPosition(start)
      down.post(tap: .cghidEventTap)
      defer {
        // Keep the release balanced at the last cursor position even if focus
        // changes, an event fails, or the user interrupts a drag halfway through.
        if last == start {
          up.post(tap: .cghidEventTap)
        } else {
          ((try? mouse(.leftMouseUp, last, count: 1)) ?? up).post(tap: .cghidEventTap)
        }
      }
      if let end {
        for step in 1...14 {
          try await Task.sleep(for: .milliseconds(16))
          let fraction = CGFloat(step) / 14
          let p = CGPoint(
            x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction)
          try checkBinding(p)
          try check(p, overlay: pointer.overlayNumber, draggingLeft: true)
          let event = try mouse(.leftMouseDragged, p, count: 1)
          event.setIntegerValueField(.mouseEventDeltaX, value: Int64((p.x - last.x).rounded()))
          event.setIntegerValueField(.mouseEventDeltaY, value: Int64((p.y - last.y).rounded()))
          CGWarpMouseCursorPosition(p)
          event.post(tap: .cghidEventTap)
          last = p
        }
      } else {
        try await Task.sleep(for: .milliseconds(24))
      }
    }
    try Task.checkCancellation()
    AXTreeCache.shared.invalidate(pid: pid)
    // The operator shows the pointer again after verifying the effect.
  }
}

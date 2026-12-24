import AppKit

// A single visible left-button gesture inside the new foreground draft.
// Check the actual receiving window, not only the active application.
struct DraftStroke {
  private static let tag = Int64.random(in: 1...Int64.max)
  private let pid: pid_t
  private let window: Int64
  private let bounds: CGRect
  init(app: NSRunningApplication, box: CGRect, window axWindow: AXUIElement? = nil) throws {
    pid = app.processIdentifier
    bounds = box
    let isFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    let title: String?
    if let axWindow {
      title = axValueOf(axWindow, kAXTitleAttribute) as? String
    } else if isFront {
      let root = AXUIElementCreateApplication(pid)
      AXUIElementSetMessagingTimeout(root, 0.3)
      title = child(root, kAXFocusedWindowAttribute).flatMap {
        axValueOf($0, kAXTitleAttribute) as? String
      }
    } else {
      title = nil
    }
    guard
      let surface = WindowSurface.visible(
        pid: pid, bounds: box, title: title, preferFrontmost: isFront)
    else { throw Stop.focus }
    window = surface.number
  }
  static func isOwn(_ event: CGEvent?) -> Bool {
    guard let event, [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(event.type) else {
      return false
    }
    let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
    let ownPID = Int64(ProcessInfo.processInfo.processIdentifier)
    return event.getIntegerValueField(.eventSourceUserData) == tag
      && (sourcePID == ownPID || sourcePID == 0)
  }
  @MainActor func owns(_ point: CGPoint, overlay: Int) -> Bool {
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
      bounds.contains(point), let primary = NSScreen.screens.first
    else { return false }
    let screen = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
    let top = NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: 0)
    if top == overlay {
      return NSWindow.windowNumber(at: screen, belowWindowWithWindowNumber: top) == Int(window)
    }
    return top == Int(window)
  }

  private func mouse(_ type: CGEventType, _ at: CGPoint) throws -> CGEvent {
    let source = CGEventSource(stateID: .privateState)
    source?.userData = Self.tag
    guard bounds.contains(at),
      let event = CGEvent(
        mouseEventSource: source, mouseType: type,
        mouseCursorPosition: at, mouseButton: .left)
    else { throw Stop.unsupported }
    event.flags = []
    event.setIntegerValueField(.eventSourceUserData, value: Self.tag)
    event.setIntegerValueField(
      .eventSourceUnixProcessID, value: Int64(ProcessInfo.processInfo.processIdentifier))
    event.setIntegerValueField(.mouseEventClickState, value: 1)
    event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: window)
    event.setIntegerValueField(
      .mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: window)
    return event
  }

  @MainActor func apply(_ a: CGPoint, _ b: CGPoint?, pointer: Pointer, check: () throws -> Void)
    async throws
  {
    let down = try mouse(.leftMouseDown, a)
    let up = try mouse(.leftMouseUp, a)
    try check()
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
      throw Stop.focus
    }
    guard owns(a, overlay: pointer.overlayNumber),
      b.map({ owns($0, overlay: pointer.overlayNumber) }) ?? true
    else { throw Stop.coveredTarget }
    guard !CGEventSource.buttonState(.hidSystemState, button: .left) else {
      throw Stop.cancelled
    }
    var last = a
    do {
      try Task.checkCancellation()
      CGWarpMouseCursorPosition(a)
      down.post(tap: .cghidEventTap)
      defer {
        // A release balances the pending press even on cancellation.
        let release = (try? mouse(.leftMouseUp, last)) ?? up
        release.location = last
        CGWarpMouseCursorPosition(last)
        release.post(tap: .cghidEventTap)
      }
      if let b {
        try await pointer.move(to: CGRect(origin: b, size: .zero)) { point in
          guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            throw Stop.focus
          }
          guard owns(point, overlay: pointer.overlayNumber) else {
            throw Stop.coveredTarget
          }
          let event = try mouse(.leftMouseDragged, point)
          event.setIntegerValueField(.mouseEventDeltaX, value: Int64((point.x - last.x).rounded()))
          event.setIntegerValueField(.mouseEventDeltaY, value: Int64((point.y - last.y).rounded()))
          CGWarpMouseCursorPosition(point)
          event.post(tap: .cghidEventTap)
          last = point
        }
      } else {
        try await Task.sleep(for: .milliseconds(36))
      }
    }
    try Task.checkCancellation()
    AXTreeCache.shared.invalidate(pid: pid)
    try await pointer.clicked()
  }
}

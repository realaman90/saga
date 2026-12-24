import AppKit
import ApplicationServices

struct Viewport {
  let window: AXUIElement, box: CGRect
  static func read(_ app: NSRunningApplication) throws -> Viewport {
    guard app.isActive, app.activationPolicy == .regular,
      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
      app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
      app.bundleIdentifier != nil, app.bundleURL != nil,
      AXIsProcessTrusted()
    else { throw Stop.focus }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    var owner: pid_t = 0
    guard let window = child(root, kAXFocusedWindowAttribute), let b = rect(window),
      AXUIElementGetPid(window, &owner) == .success, owner == app.processIdentifier,
      axValueOf(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
      axValueOf(window, kAXMinimizedAttribute) as? Bool != true
    else { throw Stop.focus }
    return Viewport(window: window, box: b)
  }
}

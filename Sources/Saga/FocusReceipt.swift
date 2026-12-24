import AppKit
import ApplicationServices

// A launch may leave the original app in front briefly. A third process,
// or a return to the original app after activation, interrupts the handoff.
struct FocusTransition {
  let origin: pid_t?
  let expected: pid_t
  private(set) var arrived = false

  mutating func check(_ front: pid_t?) throws -> Bool {
    if front == expected {
      arrived = true
      return true
    }
    guard !arrived && (front == nil || front == origin) else { throw Stop.focus }
    return false
  }
}

// A launch can precede both the AX window and its controls. An app-only
// receipt needs the right process and a stable visible window, never its
// buttons, document contents, or an uploaded frame.
struct FocusStability<Window> {
  let expected: pid_t
  private var previous: Window?
  init(expected: pid_t) { self.expected = expected }
  mutating func confirm(
    front: pid_t?, window: Window?, same: (Window, Window) -> Bool
  ) throws -> Bool {
    if let front, front != expected { throw Stop.focus }
    guard front == expected, let window else {
      previous = nil
      return false
    }
    defer { previous = window }
    return previous.map { same($0, window) } ?? false
  }
}

@MainActor struct FocusReceipt {
  let app: NSRunningApplication
  let window: AXUIElement
  let name: String
  private let surface: WindowSurface?

  private struct Sample {
    let window: AXUIElement
    let surface: WindowSurface?
    static func same(_ a: Self, _ b: Self) -> Bool {
      CFEqual(a.window, b.window) && a.surface == b.surface
    }
  }

  static func requiresReopen(_ minimized: [Bool?]?) -> Bool {
    guard let minimized else { return false }
    return minimized.isEmpty || minimized == [true]
  }

  static func needsReopen(_ app: NSRunningApplication) -> Bool {
    guard AXIsProcessTrusted(), !app.isTerminated, app.isFinishedLaunching else { return false }
    let pid = app.processIdentifier
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.25)
    guard let windows = axValueOf(root, kAXWindowsAttribute) as? [AXUIElement],
      windows.count <= 1,
      windows.allSatisfy({
        ActionGuard.owns($0, pid) && axValueOf($0, kAXModalAttribute) as? Bool == false
      })
    else { return false }
    return requiresReopen(windows.map { axValueOf($0, kAXMinimizedAttribute) as? Bool })
  }

  private static func focused(_ app: NSRunningApplication) throws -> AXUIElement? {
    guard !app.isTerminated else { throw Stop.focus }
    guard AXIsProcessTrusted() else { throw Stop.control }
    guard app.activationPolicy == .regular, app.isActive, !app.isHidden,
      app.isFinishedLaunching
    else { return nil }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.18)
    var owner: pid_t = 0
    guard let window = child(root, kAXFocusedWindowAttribute),
      AXUIElementGetPid(window, &owner) == .success, owner == app.processIdentifier,
      axValueOf(window, kAXRoleAttribute) as? String == kAXWindowRole,
      axValueOf(window, kAXMinimizedAttribute) as? Bool != true,
      let box = rect(window), NSScreen.screens.contains(where: { flip($0.frame).intersects(box) })
    else { return nil }
    // A nonstandard focused window can verify an app launch but cannot
    // authorize any click. Every further operation still requires Viewport.read.
    try Sharing.check(app, Viewport(window: window, box: box))
    return window
  }

  static func wait(
    for app: NSRunningApplication, matching exact: AXUIElement? = nil, onScreen: Bool = false
  )
    async throws -> FocusReceipt
  {
    guard let name = NavigationPolicy.appName(app) else { throw Stop.sensitive }
    let until = ContinuousClock.now.advanced(by: .seconds(3))
    var stability = FocusStability<Sample>(expected: app.processIdentifier)
    repeat {
      try Task.checkCancellation()
      let window = try focused(app)
      if let exact, let window, !CFEqual(window, exact) { throw Stop.focus }
      let sample = window.flatMap { element -> Sample? in
        guard onScreen else { return Sample(window: element, surface: nil) }
        guard let frame = rect(element),
          let visible = WindowSurface.visible(
            pid: app.processIdentifier, bounds: frame, window: element,
            preferFrontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier
              == app.processIdentifier)
        else { return nil }
        return Sample(window: element, surface: visible)
      }
      let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
      if try stability.confirm(front: front, window: sample, same: Sample.same),
        let sample
      {
        let receipt = FocusReceipt(
          app: app, window: sample.window, name: name, surface: sample.surface)
        try receipt.validate()
        return receipt
      }
      try await Task.sleep(for: .milliseconds(90))
    } while ContinuousClock.now < until
    throw Stop.windowNotReady
  }

  func validate() throws {
    try Task.checkCancellation()
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
      let current = try Self.focused(app), CFEqual(current, window),
      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    else { throw Stop.focus }
    if let surface {
      guard let frame = rect(current), frame == surface.bounds,
        WindowSurface.visible(pid: app.processIdentifier, bounds: frame, window: current) == surface
      else { throw Stop.changed }
    }
  }
}

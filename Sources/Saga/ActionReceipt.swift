import AppKit
import ApplicationServices
import Carbon

// The wire contains only the user's target and a fixed postcondition. The
// window, control, caret, menu, coordinates and draft stay on this Mac.
struct ActionOffer: Equatable {
  enum Effect: String {
    case pointer, focus, selection, menu, expanded, collapsed, checked, unchecked, value, appended
    case minimized, restored, windowed
    case fullScreen = "full-screen"
  }
  let op: String
  let target: String
  let effect: Effect

  var wire: [String: String] {
    ["op": op, "target": target, "effect": effect.rawValue]
  }
}

@MainActor struct ActionReceipt {
  // Keep the exact local result through the next planning turn. Two
  // different focused fields or two different text ranges do not form
  // stable evidence even when each looks plausible on its own.
  enum Evidence: Equatable {
    case state
    case windowFrame(CGRect)
    case control(AXUIElement)
    case selection(TextSelection)
    case slider(SliderRange)

    static func == (left: Self, right: Self) -> Bool {
      switch (left, right) {
      case (.state, .state): return true
      case (.windowFrame(let a), .windowFrame(let b)): return a == b
      case (.control(let a), .control(let b)): return CFEqual(a, b)
      case (.selection(let a), .selection(let b)): return a == b
      case (.slider(let a), .slider(let b)): return a == b
      default: return false
      }
    }
  }

  let offer: ActionOffer
  let other: String
  let validate: @MainActor () throws -> Void

  func payload(turn: Int) -> Payload {
    var verified = offer.wire
    if !other.isEmpty { verified["other"] = other }
    return [
      "turn": turn, "result": "changed", "controls": [String](), "verified": verified,
    ]
  }

  // Issue one action only. Sample as often as needed, never repeat input on
  // a timeout, a refused event, or a stale result. A transient change is not
  // sufficient and a receipt is checked again after model latency.
  static func perform(
    _ offer: ActionOffer, other: String = "", attempts: Int = 20,
    interval: Duration = .milliseconds(80),
    prepare: () throws -> Void,
    issue: () async throws -> Void,
    confirmed: @escaping @MainActor () throws -> Bool
  ) async throws -> ActionReceipt {
    try await perform(
      offer, other: other, attempts: attempts, interval: interval,
      prepare: prepare, issue: issue, evidence: { try confirmed() ? .state : nil })
  }

  static func perform(
    _ offer: ActionOffer, other: String = "", attempts: Int = 20,
    interval: Duration = .milliseconds(80),
    prepare: () throws -> Void,
    issue: () async throws -> Void,
    evidence: @escaping @MainActor () throws -> Evidence?
  ) async throws -> ActionReceipt {
    try Task.checkCancellation()
    try prepare()
    try Task.checkCancellation()
    try await issue()
    var previous: Evidence?
    for _ in 0..<attempts {
      try await Task.sleep(for: interval)
      try Task.checkCancellation()
      let sample = try evidence()
      if let sample, sample == previous {
        return ActionReceipt(offer: offer, other: other) {
          try Task.checkCancellation()
          guard try evidence() == sample else { throw Stop.changed }
        }
      }
      previous = sample
    }
    throw Stop.unconfirmed
  }
}

// Capture the original foreground identity BEFORE a planner or inspection
// round trip. A same-process switch to a different document also invalidates it.
@MainActor struct ForegroundBinding {
  let app: NSRunningApplication
  let window: AXUIElement?
  let field: AXUIElement?

  init?(_ app: NSRunningApplication?) {
    guard let app, !app.isTerminated, app != .current, AXIsProcessTrusted(),
      app.activationPolicy == .regular, !Sharing.protectedApp(app.bundleIdentifier ?? "")
    else { return nil }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.25)
    self.app = app
    window = child(root, kAXFocusedWindowAttribute)
    field = child(root, kAXFocusedUIElementAttribute)
  }

  func validate(requireField: Bool = false) throws {
    try Task.checkCancellation()
    guard NSWorkspace.shared.frontmostApplication == app, !app.isTerminated,
      !app.isHidden, let current = ForegroundBinding(app),
      Self.same(current.window, window),
      !requireField || Self.same(current.field, field)
    else { throw Stop.focus }
  }

  static func same(_ a: AXUIElement?, _ b: AXUIElement?) -> Bool {
    switch (a, b) {
    case (.none, .none): return true
    case (.some(let a), .some(let b)): return CFEqual(a, b)
    default: return false
    }
  }
}

enum ActionGuard {
  static func owns(_ element: AXUIElement, _ pid: pid_t) -> Bool {
    var owner: pid_t = -1
    return AXUIElementGetPid(element, &owner) == .success && owner == pid
  }

  static func settable(_ element: AXUIElement, _ name: String) -> Bool {
    var writable = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element, name as CFString, &writable) == .success
      && writable.boolValue
  }

  static func noModal(_ window: AXUIElement) throws {
    guard axValueOf(window, kAXModalAttribute) as? Bool != true,
      let children = axValueOf(window, kAXChildrenAttribute) as? [AXUIElement],
      !children.contains(where: {
        axValueOf($0, kAXRoleAttribute) as? String == kAXSheetRole
          || axValueOf($0, kAXModalAttribute) as? Bool == true
      })
    else { throw Stop.focus }
  }

  static func inputReady(draggingLeft: Bool = false) throws {
    try Task.checkCancellation()
    guard AXIsProcessTrusted() else { throw Stop.control }
    guard !Sharing.secureTyping,
      let session = CGSessionCopyCurrentDictionary() as? [String: Any],
      session[kCGSessionOnConsoleKey as String] as? Bool == true,
      session[kCGSessionLoginDoneKey as String] as? Bool == true,
      session["CGSSessionScreenIsLocked"] as? Bool != true
    else { throw Stop.sensitive }
    // Read physical HID state rather than .combinedSessionState so Saga's own
    // .privateState synthetic shortcuts (e.g. Command+A before Backspace) never
    // self-cancel the next step while physical human input still cancels immediately.
    let flags = CGEventSource.flagsState(.hidSystemState)
    guard flags.intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand]).isEmpty,
      (draggingLeft || !CGEventSource.buttonState(.hidSystemState, button: .left)),
      !CGEventSource.buttonState(.hidSystemState, button: .right),
      !CGEventSource.buttonState(.hidSystemState, button: .center)
    else { throw Stop.cancelled }
  }
}

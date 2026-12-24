import AppKit

// Only ask macOS about the running process. A missing window, a failed
// capture or a model's request for an image cannot revoke a grant.
struct MacAccess: Equatable {
  let control: Bool
  let screen: Bool

  static var current: Self {
    Self(control: AXIsProcessTrusted(), screen: CGPreflightScreenCaptureAccess())
  }

  /// What Saga may listen to in other apps. Keys come with Accessibility. Listening for them before
  /// that makes macOS ask for Input Monitoring, which Saga doesn't need.
  static func heard(
    _ kinds: NSEvent.EventTypeMask, trusted: Bool = AXIsProcessTrusted()
  ) -> NSEvent.EventTypeMask {
    trusted ? kinds : kinds.subtracting([.keyDown, .keyUp, .flagsChanged])
  }

  /// Whether the guide opens by itself: the first time, and once when macOS took back what it had
  /// allowed. Somebody who closed it before saying yes isn't asked at every start.
  static func opensGuide(seen: Bool, had: Bool, step: AccessStep) -> Bool {
    step != .done && (!seen || had)
  }

  func requireDesktop() throws {
    guard control else { throw Stop.control }
    guard screen else { throw Stop.screen }
  }
}

import Foundation

// A drag may be accepted before authorization, refused because the app is
// already listed, or cancelled. None of those events is proof of a grant.
struct PermissionFlow {
  enum Effect: Equatable { case unchanged, present, withdraw, complete, stop }
  private(set) var active = false
  private(set) var presented: AccessStep?
  private var dropped: AccessStep?
  private var waitingSince: TimeInterval?
  private var openedAt: TimeInterval = 0

  mutating func begin(_ step: AccessStep, at time: TimeInterval) -> Effect {
    self = Self()
    active = true
    openedAt = time
    return update(step, at: time)
  }

  mutating func droppedInSettings(at time: TimeInterval) -> Effect {
    guard active, let step = presented, step.pane != nil else { return .unchanged }
    dropped = step
    waitingSince = time
    presented = nil
    return .withdraw
  }

  mutating func update(_ step: AccessStep, at time: TimeInterval, leftSettings: Bool = false)
    -> Effect
  {
    guard active else { return .unchanged }
    if step == .done {
      self = Self()
      return .complete
    }
    if leftSettings && time - openedAt > 2.5 {
      self = Self()
      return .stop
    }
    if step == dropped {
      // The switch might be waiting for Touch ID. Never put the same
      // draggable row over a system confirmation, even for an old grant.
      if let start = waitingSince, time - start > 45 {
        self = Self()
        return .stop
      }
      return .unchanged
    }
    guard step != presented else { return .unchanged }
    presented = step
    dropped = nil
    waitingSince = nil
    openedAt = time
    return .present
  }
  mutating func cancel() { self = Self() }
}

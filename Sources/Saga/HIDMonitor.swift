import AppKit
import IOKit
import IOKit.hid

// Pure state machine for hardware HID takeover rules:
// - Significant physical mouse movement or any physical click yields control while Saga points,
//   presses or types ("your mouse wins"), without being triggered by its own synthetic events.
// - Pressing Escape once stops the task at any moment.
// - Pressing Escape twice within 650ms stops the active session ("Esc twice stops").
struct HIDTakeoverPolicy {
  enum Signal: Equatable {
    case none
    case mouseTakeover
    case takeover
    case escape
    case doubleEscape
  }

  static let escapeUsage: UInt32 = 0x29  // kHIDUsage_KeyboardEscape
  static let moveThreshold = 120
  private var moveAccumulated = 0
  private var lastMoveAt: TimeInterval = -10
  private var lastEscapeAt: TimeInterval = -10

  mutating func mouseMove(dx: Int, dy: Int, at now: TimeInterval) -> Signal {
    if now - lastMoveAt > 0.25 { moveAccumulated = 0 }
    lastMoveAt = now
    moveAccumulated += abs(dx) + abs(dy)
    if moveAccumulated >= Self.moveThreshold {
      moveAccumulated = 0
      return .mouseTakeover
    }
    return .none
  }

  mutating func mouseButton(pressed: Bool) -> Signal {
    pressed ? .takeover : .none
  }

  mutating func key(usage: UInt32, pressed: Bool, at now: TimeInterval) -> Signal {
    guard pressed else { return .none }
    if usage == Self.escapeUsage {
      if now - lastEscapeAt <= 0.65 {
        lastEscapeAt = -10
        return .doubleEscape
      }
      lastEscapeAt = now
      return .escape
    }
    // Ignore bare modifier keys (Left/Right Ctrl, Shift, Option, Command: 0xE0..0xE7)
    if (0xE0...0xE7).contains(usage) { return .none }
    return .takeover
  }
}

// Reads physical hardware HID devices via IOKit (IOHIDManager).
// Because synthetic CGEvent posts do not originate from hardware HID devices,
// physical mouse moves and key presses are cleanly separated from Saga's own automation.
// It only listens when macOS allows that already. Opening it without makes macOS ask for Input
// Monitoring, which Saga does without: NSEvent monitoring takes over.
@MainActor final class HIDMonitor {
  private var manager: IOHIDManager?
  private var policy = HIDTakeoverPolicy()
  private(set) var active = false
  var onSignal: (HIDTakeoverPolicy.Signal) -> Void = { _ in }
  /// Looking doesn't make macOS ask.
  var allowed: () -> Bool = {
    IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
  }

  func start() {
    guard manager == nil, allowed() else { return }
    let hid = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    let matching: [[String: Int]] = [
      [
        kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
        kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse,
      ],
      [
        kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
        kIOHIDDeviceUsageKey: kHIDUsage_GD_Keyboard,
      ],
    ]
    IOHIDManagerSetDeviceMatchingMultiple(hid, matching as CFArray)
    let context = Unmanaged.passUnretained(self).toOpaque()
    IOHIDManagerRegisterInputValueCallback(
      hid,
      { context, _, _, value in
        guard let context else { return }
        let monitor = Unmanaged<HIDMonitor>.fromOpaque(context).takeUnretainedValue()
        let element = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        let integer = IOHIDValueGetIntegerValue(value)
        let isRelative = IOHIDElementIsRelative(element)
        MainActor.assumeIsolated {
          monitor.handle(page: page, usage: usage, value: integer, isRelative: isRelative)
        }
      },
      context)
    IOHIDManagerScheduleWithRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    let status = IOHIDManagerOpen(hid, IOOptionBits(kIOHIDOptionsTypeNone))
    if status == kIOReturnSuccess {
      manager = hid
      active = true
    } else {
      IOHIDManagerUnscheduleFromRunLoop(
        hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
      active = false
    }
  }

  func stop() {
    guard let hid = manager else { return }
    manager = nil
    active = false
    IOHIDManagerRegisterInputValueCallback(hid, nil, nil)
    IOHIDManagerUnscheduleFromRunLoop(hid, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    IOHIDManagerClose(hid, IOOptionBits(kIOHIDOptionsTypeNone))
  }

  private func handle(page: UInt32, usage: UInt32, value: CFIndex, isRelative: Bool) {
    let now = ProcessInfo.processInfo.systemUptime
    let signal: HIDTakeoverPolicy.Signal
    switch Int(page) {
    case kHIDPage_GenericDesktop:
      guard isRelative else { return }
      if usage == UInt32(kHIDUsage_GD_X) {
        signal = policy.mouseMove(dx: Int(value), dy: 0, at: now)
      } else if usage == UInt32(kHIDUsage_GD_Y) {
        signal = policy.mouseMove(dx: 0, dy: Int(value), at: now)
      } else {
        return
      }
    case kHIDPage_Button:
      signal = policy.mouseButton(pressed: value != 0)
    case kHIDPage_KeyboardOrKeypad:
      guard usage >= 0x04 && usage <= 0xE7 else { return }
      signal = policy.key(usage: usage, pressed: value != 0, at: now)
    default:
      return
    }
    if signal != .none { onSignal(signal) }
  }
}

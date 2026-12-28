import AppKit
import ServiceManagement

/// Saga among the programs that start with the Mac, so it is there without anybody opening it. macOS keeps that list
/// and shows it in System Settings. Whoever takes Saga out of it there has decided, and Saga doesn't put itself back.
@MainActor final class StartsWithMac: ObservableObject {
  static let shared = StartsWithMac()
  static let chosen = "startsWithMac"

  enum State { case on, off, refused }
  /// The list of macOS. A test has its own.
  struct List {
    var state: () -> State
    var add: () throws -> Void
    var remove: () throws -> Void
    var open: () -> Void

    @MainActor static let mac = List(
      state: {
        switch SMAppService.mainApp.status {
        case .enabled: .on
        case .requiresApproval: .refused
        default: .off
        }
      },
      add: { try SMAppService.mainApp.register() },
      remove: { try SMAppService.mainApp.unregister() },
      open: { SMAppService.openSystemSettingsLoginItems() })
  }

  /// Only the Saga among the other apps. A copy that lies somewhere else can be gone tomorrow.
  let offered: Bool
  @Published private(set) var state = State.off
  private var tried = false
  private let list: List
  private let defaults: UserDefaults

  init(
    app: URL = Bundle.main.bundleURL, list: List = .mac, defaults: UserDefaults = .standard,
    homes: [String] = ["/Applications", NSHomeDirectory() + "/Applications"]
  ) {
    offered = app.pathExtension == "app" && homes.contains(app.deletingLastPathComponent().path)
    self.list = list
    self.defaults = defaults
    refresh()
  }

  /// Somebody can have changed it in System Settings. What is already decided when Saga first looks stays decided.
  func refresh() {
    guard offered else { return }
    let now = list.state()
    if state != now { state = now }
    if now != .off, defaults.object(forKey: Self.chosen) == nil { defaults.set(now == .on, forKey: Self.chosen) }
  }

  /// Saga's own idea, once, when everything it needs is set up. After that only the switch counts.
  func begin(when ready: @autoclosure () -> Bool = true) {
    guard offered, !tried, defaults.object(forKey: Self.chosen) == nil, ready() else { return }
    tried = true
    refresh()
    guard state == .off else { return }
    // A Mac that can't do it now is asked again at the next start.
    try? list.add()
    refresh()
  }

  func set(_ on: Bool) {
    guard offered else { return }
    defaults.set(on, forKey: Self.chosen)
    refresh()
    if on {
      if state == .off { try? list.add() }
      refresh()
      // macOS leaves this one to the person.
      if state == .refused { list.open() }
    } else {
      try? list.remove()
      refresh()
    }
  }

  /// Whether macOS has just opened Saga with everything else, and nobody asked for it. Only known while it starts.
  static var openedSaga: Bool { NSAppleEventManager.shared().currentAppleEvent.map(isLogin) ?? false }
  static func isLogin(_ event: NSAppleEventDescriptor) -> Bool {
    event.eventID == kAEOpenApplication
      && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
  }
}

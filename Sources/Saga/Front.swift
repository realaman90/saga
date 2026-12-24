import AppKit

/// Puts Saga in front again after somebody was elsewhere for it, such as in the browser to sign in.
@MainActor enum Front {
  /// macOS doesn't listen to an app that asks to be in front while another one is. It does listen
  /// when an app is opened, also when it is open already.
  static var open: @MainActor (URL) -> Void = { app in
    let way = NSWorkspace.OpenConfiguration()
    way.activates = true
    way.addsToRecentItems = false
    NSWorkspace.shared.openApplication(at: app, configuration: way)
  }
  private static var asked: Date?

  static func come() {
    guard !NSApplication.shared.isActive else { return }
    asked = Date()
    open(Bundle.main.bundleURL)
  }

  /// Being opened looks the same as a click on the icon in the Dock, and that shows Settings. True once,
  /// when it was Saga itself.
  static func openedItself(now: Date = Date()) -> Bool {
    defer { asked = nil }
    return asked.map { now.timeIntervalSince($0) < 5 } ?? false
  }
}

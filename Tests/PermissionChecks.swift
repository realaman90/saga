import AppKit
import SwiftUI

extension NativeChecks {
  @MainActor static func settingsReopen() throws {
    let defaults = UserDefaults.forTest()
    let prefs = Preferences.forTest(defaults: defaults, vault: TestVault())
    let setup = Setup()
    let placeholder = setup.window.contentView
    print("New Mac window has a default content view:", placeholder != nil)
    setup.window.contentView = NSView(frame: NSRect(origin: .zero, size: SettingsView.size))
    setup.installSettingsContent(prefs)
    guard let first = setup.window.contentView as? NSHostingView<SettingsView> else {
      throw Stop.model
    }
    precondition(setup.section == .brain && first.fittingSize.width == SettingsView.size.width)
    setup.section = .talk
    setup.installSettingsContent(prefs)
    precondition(setup.window.contentView === first && setup.section == .talk)
    setup.hide()
    try prefs.save(
      .openRouter, credential: Credential("fixture-" + UUID().uuidString, for: .openRouter))
    try prefs.use(.openRouter, model: "sample/future-model")
    let fresh = Setup()
    fresh.installSettingsContent(prefs)
    precondition(
      fresh.section == .brain && fresh.window.contentView is NSHostingView<SettingsView>)
    fresh.hide()
    fresh.installSettingsContent(prefs)
    precondition(fresh.window.contentView is NSHostingView<SettingsView>)
    fresh.hide()
    print(
      "Settings after fresh launch, permission restart, repeated open, close and reopen passed.")
  }

  static func flowTransitions() {
    var flow = PermissionFlow()
    precondition(flow.begin(.control, at: 0) == .present && flow.presented == .control)
    precondition(flow.droppedInSettings(at: 1) == .withdraw && flow.presented == nil)
    precondition(flow.update(.control, at: 7) == .unchanged && flow.presented == nil)
    precondition(flow.update(.recording, at: 8) == .present && flow.presented == .recording)
    precondition(flow.droppedInSettings(at: 9) == .withdraw && flow.presented == nil)
    precondition(flow.update(.done, at: 11) == .complete && !flow.active)
    precondition(flow.update(.control, at: 12) == .unchanged)
    precondition(flow.begin(.control, at: 0) == .present)
    precondition(flow.update(.recording, at: 1) == .present)
    precondition(flow.update(.done, at: 3) == .complete && !flow.active)
    precondition(flow.begin(.control, at: 0) == .present)
    precondition(flow.droppedInSettings(at: 2) == .withdraw)
    precondition(flow.update(.control, at: 48) == .stop && !flow.active)
    precondition(flow.begin(.control, at: 0) == .present)
    precondition(flow.update(.control, at: 4, leftSettings: true) == .stop && !flow.active)
    precondition(flow.begin(.control, at: 0) == .present)
    flow.cancel()
    precondition(flow.update(.recording, at: 1) == .unchanged && !flow.active)
    precondition(flow.begin(.done, at: 0) == .complete && !flow.active)
    print(
      "Immediate strip dismissal, delayed authorization, next pane, duplicate drop, close and timeout passed."
    )
  }

  /// Saga never makes macOS ask for Input Monitoring.
  @MainActor private static func noKeysBeforeAccess() {
    let kinds: NSEvent.EventTypeMask = [.keyDown, .flagsChanged, .leftMouseDown, .scrollWheel]
    precondition(MacAccess.heard(kinds, trusted: false) == [.leftMouseDown, .scrollWheel])
    precondition(MacAccess.heard(kinds, trusted: true) == kinds)
    let hid = HIDMonitor()
    hid.allowed = { false }
    hid.start()
    precondition(!hid.active)
    for (seen, had, step, opens) in [
      (false, false, AccessStep.control, true), (false, false, .done, false),
      (true, false, .control, false), (true, true, .control, true), (true, true, .recording, true),
      (true, true, .done, false),
    ] {
      precondition(MacAccess.opensGuide(seen: seen, had: had, step: step) == opens)
    }
    print("Keys wait for Accessibility, and the guide comes back when macOS takes access away.")
  }

  @MainActor static func permissionGuide() throws {
    flowTransitions()
    noKeysBeforeAccess()
    precondition(AccessStep(.init(control: false, screen: true)) == .control)
    precondition(AccessStep(.init(control: false, screen: false)).pane == "Privacy_Accessibility")
    precondition(AccessStep(.init(control: true, screen: false)).pane == "Privacy_ScreenCapture")
    precondition(AccessStep(.init(control: true, screen: true)) == .done)
    let file = URL(fileURLWithPath: "/Applications/Fixture Tool.app", isDirectory: true)
    let writer = SagaDropTile.writer(file)
    precondition(writer as URL? == file)
    precondition(SagaDropTile.writer(URL(string: "https://example.org/a.app")!) == nil)
    precondition(SagaDropTile.writer(file.appendingPathComponent("Contents")) == nil)
    precondition(
      AccessStep.control.instruction(file.lastPathComponent, sees: true).contains("Fixture Tool.app"))
    for display in [
      CGRect(x: 0, y: 0, width: 1280, height: 720),
      CGRect(x: -1470, y: -345, width: 1470, height: 940),
      CGRect(x: 1900, y: 1250, width: 900, height: 1500),
      CGRect(x: 0, y: 0, width: 672, height: 520),
    ] {
      for frame in [
        nil, CGRect(x: display.minX - 200, y: display.minY + 30, width: 650, height: 600),
        CGRect(x: display.maxX - 200, y: display.maxY - 200, width: 800, height: 390),
      ] {
        for size in [AccessPanelFrame.size, AccessPanelFrame.talking] {
          let point = AccessPanelFrame.origin(in: display, settings: frame, size: size)
          precondition(display.contains(CGRect(origin: point, size: size)))
        }
      }
    }
    let area = CGRect(x: 0, y: 0, width: 1400, height: 1000)
    let settings = CGRect(x: 300, y: 180, width: 800, height: 600)
    let pos = AccessPanelFrame.origin(in: area, settings: settings)
    precondition(
      pos.x + AccessPanelFrame.size.width / 2 == settings.midX && pos.y == settings.maxY - 28)
    print(
      "Both permission transitions, application drag URL and cross-display guide geometry passed.")
  }
}

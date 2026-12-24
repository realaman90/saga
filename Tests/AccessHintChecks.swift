import AppKit

extension NativeChecks {
  @MainActor static func accessHints(preview: Bool) async throws {
    func select(
      _ reason: Stop, _ hasControl: Bool = true, _ screen: Bool = true,
      _ shared: Bool = false, _ capabilities: ImageSupport = .unknown
    ) -> AccessHint? {
      AccessHint.forStop(
        reason, grants: MacAccess(control: hasControl, screen: screen),
        sharing: shared, support: capabilities)
    }
    precondition(select(.control, false) == .device && select(.control) == nil)
    precondition(select(.screen, true, false) == .screen)
    precondition(select(.control, true, false) == nil)
    precondition(select(.screen) == nil)
    precondition(select(.needsDisplay, false, false) == .device)
    precondition(select(.needsDisplay, true, false) == .screen)
    precondition(select(.needsDisplay, true, true, false, .text) == .vision)
    precondition(select(.needsDisplay) == .sharing)
    precondition(select(.needsDisplay, true, true, true) == nil)
    precondition(
      AccessHint.forStop(
        .needsDisplay, grants: MacAccess(control: true, screen: true), sharing: false,
        support: .images, native: true) == .live)
    for reason: Stop in [
      .sensitive, .unreadable, .model, .timeout, .network, .focus, .noTarget, .cancelled,
      .unsupported,
    ] {
      precondition(select(reason, false, false) == nil)
    }
    let area = CGRect(x: 24, y: 24, width: 1130, height: 624)
    let hud = CGRect(x: 450, y: 80, width: 250, height: 84)
    let normal = ReplyPanel()
    normal.layout(
      "Hi", surface: .notice, visible: area, map: nil, hud: hud, avoid: [],
      previous: nil, solid: false)
    precondition(normal.pane.ignoresMouseEvents && normal.accessButton == nil)
    for hint in AccessHint.allCases {
      var taps = 0
      let panel = ReplyPanel()
      panel.offer(hint) { taps += 1 }
      panel.layout(
        hint.message, surface: .notice, visible: area, map: nil, hud: hud, avoid: [],
        previous: nil, solid: false)
      guard let button = panel.accessButton, let view = panel.pane.contentView else {
        throw Stop.model
      }
      precondition(taps == 0 && !panel.sampled && panel.backing.isCard)
      precondition(
        view.bounds.contains(button.frame) && !button.frame.intersects(panel.sheet.frame))
      precondition(
        !panel.pane.ignoresMouseEvents && !panel.pane.isVisible && button.title == hint.button)
      if preview {
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
          throw Stop.screen
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = bitmap.representation(using: .png, properties: [:])!
        try png.write(to: root.appendingPathComponent("access-\(hint).png"))
      }
      button.performClick(nil)
      button.performClick(nil)
      precondition(taps == 1)
    }
    print(
      "Device, screen, sharing and vision notices, privacy and single-click review passed.")
  }
}

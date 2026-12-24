import AppKit

// Only local checks can select an action. No model-supplied label, URL, or
// permission change can pass through this notice.
enum AccessHint: CaseIterable {
  case device, screen, sharing, vision, live

  static func forStop(
    _ reason: Stop, grants: MacAccess, sharing: Bool, support: ImageSupport, native: Bool = false
  ) -> AccessHint? {
    guard reason == .control || reason == .screen || reason == .needsDisplay else { return nil }
    if !grants.control { return .device }
    if reason == .control { return nil }
    if !grants.screen { return .screen }
    guard reason == .needsDisplay else { return nil }
    if native { return .live }
    guard !sharing else { return nil }
    return support == .text ? .vision : .sharing
  }

  var message: String {
    switch self {
    case .device: return translated("macOS hasn’t enabled Accessibility for this copy of Saga.")
    case .screen: return translated("macOS hasn’t enabled Screen Recording for this copy of Saga.")
    case .live:
      return translated(
        "Start Native Live from the microphone and choose to share the front window. For a custom task model, choose one that accepts images."
      )
    case .sharing:
      return translated(
        "This task needs a screen image. Turn on “\(translated("Let Saga see the screen"))” in Settings, then try again."
      )
    case .vision:
      return translated(
        "This task needs a screen image. Choose a task model that accepts images, then review display sharing."
      )
    }
  }

  var button: String {
    switch self {
    case .device, .screen: return translated("Open permission guide")
    case .sharing, .live: return translated("Review sharing")
    case .vision: return translated("Review task model")
    }
  }
}

extension Setup {
  func hint(for reason: Stop) -> AccessHint? {
    guard reason == .control || reason == .screen || reason == .needsDisplay else { return nil }
    checkAccess()
    let settings = Preferences.shared
    // Saga listens itself there, and has one switch for talking and typing.
    let own = settings.isUniversalLive
    return AccessHint.forStop(
      reason, grants: grants, sharing: own ? settings.askSees : settings.sharing,
      support: settings.imageSupport, native: settings.mode == .native && !own)
  }

  func review(_ hint: AccessHint) {
    guard let owner, owner.run == nil else { return }
    checkAccess()
    if (hint == .device || hint == .screen) && accessStep.pane != nil {
      showGuide()
    } else {
      show()
      section = hint == .vision ? .brain : .talk
    }
  }
}

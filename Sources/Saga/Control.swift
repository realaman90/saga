import AppKit
import ApplicationServices

func axValueOf(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
  var out: CFTypeRef?
  guard AXUIElementCopyAttributeValue(element, name as CFString, &out) == .success else {
    return nil
  }
  return out
}
func child(_ element: AXUIElement, _ key: String) -> AXUIElement? {
  guard let o = axValueOf(element, key), CFGetTypeID(o) == AXUIElementGetTypeID() else {
    return nil
  }
  return (o as! AXUIElement)
}
func rect(_ element: AXUIElement) -> CGRect? { elementBox(element, allowCaret: false) }
func elementBox(_ element: AXUIElement, allowCaret: Bool) -> CGRect? {
  var p = CGPoint.zero
  var s = CGSize.zero
  guard let a = axValueOf(element, kAXPositionAttribute),
    let b = axValueOf(element, kAXSizeAttribute),
    CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID(),
    AXValueGetValue(a as! AXValue, .cgPoint, &p), AXValueGetValue(b as! AXValue, .cgSize, &s),
    p.x.isFinite, p.y.isFinite, s.width > (allowCaret ? 0 : 1), s.height > 1, s.width < 16000,
    s.height < 16000
  else { return nil }
  return CGRect(origin: p, size: s)
}
@MainActor
final class Operator {
  let eyes = Eyes()
  let pointer = Pointer()
  let diagramOutput: DiagramFile?
  var savedDiagram: URL?
  var verifiedZoom: ZoomReceipt?
  /// How loud it is now, when that was changed. The new brightness can be seen.
  var changedLevel: String?
  init(diagramOutput: DiagramFile? = nil) {
    self.diagramOutput = diagramOutput
  }
  var activeBox: CGRect?
  var steps = 0
  var scrolls = StepCounts()
  var buttonPresses = StepCounts()
  var review: ActionReview?
  var voiceReview = false
  var onAskMessage: ((String) -> Void)?
  var onAskCleared: (() -> Void)?
  var onArranged: (() -> Void)?
  var onlyOpen = false
  var newerSpeech = false
  var verifiedHomepage: String?
  var verifiedPrivateWindow = false
  var verifiedSpeechName: String?
  var memoryReply = false
  /// Saga saved something the person asked it to remember.
  var remembered = false
  /// The last things Saga clicked or moved in a picture of the screen, by the names it gave them.
  private(set) var did = [String]()
  func note(_ op: String, _ name: String) {
    let verbs = ["clickAt": "clicked", "dragAt": "moved"]
    guard let verb = verbs[op], !name.isEmpty else { return }
    did.append("\(verb) “\(name.prefix(80))”")
    if did.count > 4 { did.removeFirst() }
  }
  /// A press that visibly did something, and where.
  var didPress: ((_ label: String, _ box: CGRect) -> Void)?
  var taskTrace: TaskTrace?
  /// The line about this request, while it runs. Nil when it isn't to be kept.
  var asked: AskTrail?
  var lookedBack = false
  /// Tests say what is in front. The app looks for itself.
  var askSight: AskTrail.Sight?
  /// The person was in a private window while they said it.
  var heardPrivately = false
  /// A private window or an app Saga leaves alone was in front, so nothing said about it is kept.
  var sawOffLimits = false
  /// The first picture goes along with the request, before any step.
  var sawScreen = false
  var looked: Bool { sawScreen || rounds > 0 || steps > 0 }
  var fastSteps = 0, rounds = 0
  var navigationCounts: [String: Int] = [:]
  var navigationSteps: [String] = [] {
    didSet {
      if navigationSteps.count > 8 { navigationSteps.removeFirst(navigationSteps.count - 8) }
    }
  }
  /// Saga typed something in this task. A Return after that may send it.
  var typed = false
  var changedWindowVisibility = false
  /// Saga left something drawn on the screen.
  var drew = false
  var phase = "idle"
  var markedLabel: String?
  // A local, unsubmitted suggestion for a single voice task.
  var suggestedRequest: String?
  private(set) var pendingSteering: String?
  var onSteeringConsumed: () -> Void = {}
  var recoveries = 0
  var didProgress: () -> Void = {}

  func steer(_ note: String) {
    let trimmed = PublicHomepage.withoutKeys(note).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf16.count <= 300, !Sharing.sensitive(trimmed) else { return }
    if let existing = pendingSteering {
      let combined = existing + " " + trimmed
      pendingSteering = String(combined.prefix(300))
    } else {
      pendingSteering = trimmed
    }
  }

  func takeSteering() -> String? {
    guard let note = pendingSteering else { return nil }
    pendingSteering = nil
    onSteeringConsumed()
    return note
  }
  // While Saga only thinks, looks or waits for a page, a click or a moved mouse is the person getting
  // on with things. It stops Saga only while Saga itself points, presses or types.
  static let quiet: Set<String> = [
    "idle", "planning", "reasoning", "reading", "readingSchedules", "comparing", "isolating",
    "privacy", "inspecting", "looking", "preparingReader", "opening", "openingSheet", "searching",
    "verifying", "checkingPixels", "confirmingFocus", "restoringFocus", "annotating", "completed",
    "answered", "limited", "arrived", "foundSite",
  ]
  var acting: Bool { !Self.quiet.contains(phase) }

  func tick(_ state: String) throws {
    try Task.checkCancellation()
    phase = state
    asked?.look()
    didProgress()
  }
  func open(_ target: URL, id: String, existing: NSRunningApplication? = nil) async throws
    -> NSRunningApplication
  {
    guard Bundle(url: target)?.bundleIdentifier == id else { throw Stop.noTarget }
    try tick("opening")
    let cfg = NSWorkspace.OpenConfiguration()
    cfg.createsNewApplicationInstance = false
    cfg.activates = true
    let origin = NSWorkspace.shared.frontmostApplication?.processIdentifier
    try Task.checkCancellation()
    if let existing {
      guard !existing.isTerminated, existing.bundleIdentifier == id, existing.bundleURL == target
      else {
        throw Stop.focus
      }
    }
    let app = try await NSWorkspace.shared.openApplication(at: target, configuration: cfg)
    if let existing {
      guard !existing.isTerminated, existing == app else { throw Stop.focus }
    }
    var transition = FocusTransition(origin: origin, expected: app.processIdentifier)
    let expected = target.resolvingSymlinksInPath().standardizedFileURL
    for _ in 0..<45 {
      try await Task.sleep(nanoseconds: 80_000_000)
      guard !app.isTerminated else { throw Stop.focus }
      if try transition.check(NSWorkspace.shared.frontmostApplication?.processIdentifier),
        app.isActive, app.bundleIdentifier == id,
        app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == expected.path
      {
        steps += 1
        return app
      }
    }
    throw Stop.focus
  }
}

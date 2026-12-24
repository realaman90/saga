import AppKit
import IOKit.pwr_mgt

// The moments at which a character comes without being asked: while Saga is busy for long, before a
// step that can't be undone, and when something just happened. The app decides this by itself. No AI
// takes part in it and nothing leaves the Mac.

/// What goes on around the person right now. Tests make it up.
@MainActor
struct DoodleRoom {
  /// Saga shows characters at all, and may bring one by itself.
  var welcome: () -> Bool = { false }
  /// Something the person asked for is drawn on the screen already.
  var drawn: () -> Bool = { false }
  /// The notes that are on the screen, from the top left. A character never comes over one.
  var notes: () -> [CGRect] = { [] }
  var typing: () -> Bool = {
    CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) < 1.5
  }
  var inCall: () -> Bool = DoodleRoom.othersListen
  var watching: () -> Bool = DoodleRoom.showing
  var front: () -> CGRect? = {
    VisionAnchors.frontmostNonSagaWindowSnapshot()?.bounds
  }
  var hidden: () -> Bool = { Preferences.shared.invisibleOnShare }
  var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

  /// Another program uses the microphone: a call, or a recording. macOS itself listens for "Hey
  /// Siri" all day, so its own programs don't count, except the one behind FaceTime.
  static func othersListen() -> Bool {
    let own = ProcessInfo.processInfo.processIdentifier
    return CallRoomPrograms.listening().contains { pid in
      guard pid != own else { return false }
      var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
      guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return true }
      return isApp(String(cString: path))
    }
  }

  nonisolated static func isApp(_ path: String) -> Bool {
    path.hasSuffix("/avconferenced")
      || !["/usr/libexec/", "/usr/sbin/", "/System/Library/"].contains(where: path.hasPrefix)
  }

  /// A film or a presentation: one window fills the screen and keeps it awake.
  static func showing() -> Bool {
    guard let window = VisionAnchors.frontmostNonSagaWindowSnapshot()?.bounds,
      let screen = NSScreen.screens.first(where: { flip($0.frame).intersects(window) }),
      window.width >= screen.frame.width - 1,
      window.height >= screen.frame.height - screen.safeAreaInsets.top - 1
    else { return false }
    var status: Unmanaged<CFDictionary>?
    guard IOPMCopyAssertionsStatus(&status) == kIOReturnSuccess,
      let held = status?.takeRetainedValue() as? [String: Int]
    else { return false }
    return held[kIOPMAssertionTypePreventUserIdleDisplaySleep as String] ?? 0 > 0
      || held[kIOPMAssertionTypeNoDisplaySleep as String] ?? 0 > 0
  }
}

@MainActor
final class DoodleMoments {
  enum Moment: String, CaseIterable {
    case busy, waiting, careful, sent, finished, remembered, quiet, praise

    var name: DoodleName {
      switch self {
      case .busy: return .octopus
      case .waiting: return .snail
      case .careful: return .hedgehog
      case .sent: return .bird
      case .finished: return .frog
      case .remembered: return .elephant
      case .quiet: return .fox
      case .praise: return .hand
      }
    }
    /// It stays for as long as the moment itself.
    var lasts: Bool { self == .busy || self == .waiting || self == .careful }
    /// The person is looking at it already, so it comes in any case.
    var belongs: Bool { self == .careful || self == .praise }
  }

  /// A job that takes this long gets company, and is worth a little cheer at the end.
  static let long: TimeInterval = 10
  static let stays: TimeInterval = 6
  /// What just happened is only worth a character now and then.
  static let rest: TimeInterval = 600

  let overlays: OverlayController
  var room = DoodleRoom()
  private(set) var showing: Moment?
  private var last: [Moment: TimeInterval] = [:]
  private var watch: Task<Void, Never>?
  private var wait: Task<Void, Never>?

  init(presentOnScreen: Bool = true) {
    overlays = OverlayController(presentOnScreen: presentOnScreen)
  }

  /// Nobody is disturbed by it now.
  func suits(_ moment: Moment) -> Bool {
    guard room.welcome(), !room.inCall() else { return false }
    if moment.belongs { return true }
    return !room.drawn() && !room.typing() && !room.watching()
  }

  /// Brings one character, next to `thing` or in the corner of the window in front.
  @discardableResult
  func come(_ moment: Moment, beside thing: CGRect? = nil, until over: (() -> Bool)? = nil) -> Bool {
    let now = room.now()
    if !moment.lasts, moment != .praise, let before = last[moment], now - before < Self.rest { return false }
    guard suits(moment) else { return false }
    let front = thing == nil ? room.front() : nil
    let screens = VisionAnchors.screens
    guard let main = screens.first else { return false }
    let area = VisionAnchors.stage(for: thing ?? front, screens: screens, otherwise: main.usable)
    let anchor: OverlayAnchor
    if let thing {
      guard
        let rect = try? OverlayRect(
          x: thing.minX, y: thing.minY, width: thing.width, height: thing.height, units: .absolute)
      else { return false }
      anchor = .screen(rect: rect, point: nil, placement: nil)
    } else if front != nil {
      anchor = .window(windowId: nil, rect: nil, point: nil, placement: nil)
    } else {
      anchor = .screen(rect: nil, point: nil, placement: .bottomRight)
    }
    let guest = OverlayPrimitive.sketch(
      SketchOverlay(id: "moment", anchor: anchor, width: 110, height: 110, name: moment.name))
    let context = AnchorResolutionContext(screenFrame: area, targetWindowBounds: front)
    let place = VisionAnchors.resolveSync(anchor, in: context)?.rect ?? front ?? area
    if let body = OverlayController.character(guest, around: place, within: area) {
      // The list it cheers for is a note too, and that one it may touch.
      let others = room.notes().filter { !(thing?.insetBy(dx: -4, dy: -4).contains($0) ?? false) }
      guard !others.contains(where: { OverlaySeats.covers($0, body) }) else { return false }
    }
    leaveLater()
    showing = nil
    overlays.render(
      OverlayScene(primitives: [guest]), context: context, invisibleOnShare: room.hidden())
    guard !overlays.activeIDs.isEmpty else { return false }
    last[moment] = now
    showing = moment
    watch = Task { [weak self] in
      var looks = 0
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
        guard let self, self.showing == moment else { return }
        looks += 1
        // Asking macOS about calls and films takes longer, so that is done less often.
        if self.isOver(moment, since: now, over, closely: looks % 5 == 0) { return self.leave() }
      }
    }
    return true
  }

  func isOver(
    _ moment: Moment, since start: TimeInterval, _ over: (() -> Bool)?, closely: Bool = true
  ) -> Bool {
    if let over, over() { return true }
    if !moment.lasts, room.now() - start >= Self.stays { return true }
    if !moment.belongs, room.typing() || room.drawn() { return true }
    return closely && !suits(moment)
  }

  /// Keeps someone company who has to wait, once it has taken long enough.
  func keepCompany(_ moment: @escaping () -> Moment, until over: @escaping () -> Bool) {
    wait?.cancel()
    wait = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(Self.long)) } catch { return }
      // Not now can be a good moment a little later.
      while !Task.isCancelled, !over() {
        guard let self else { return }
        if self.showing == nil, self.come(moment(), until: over) { return }
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
      }
    }
  }

  /// Waits a moment for the thing it goes next to.
  func come(_ moment: Moment, besideWhen find: @escaping () -> CGRect?, until over: @escaping () -> Bool) {
    Task { [weak self] in
      for _ in 0..<20 where !over() {
        if let thing = find() {
          self?.come(moment, beside: thing, until: over)
          return
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
    }
  }

  func leave() {
    leaveLater()
    guard showing != nil else { return }
    showing = nil
    overlays.clear()
  }

  private func leaveLater() {
    watch?.cancel()
    watch = nil
  }

  /// "Send" in the languages Saga is used in. Not "Send code" or "Send feedback".
  nonisolated static func sends(_ label: String) -> Bool {
    normalized(label).wholeMatch(
      of: /(?:send|skicka|senden|absenden|envoyer|enviar|invia|verzenden|भेजें)(?: (?:now|message|mail|email|e-mail|reply|chat))?/
    ) != nil
  }
}

// MARK: - When the app calls them

extension Writer {
  func bindMoments() {
    moments.overlays.flight = eyeFlight
    eyeFlight.makeRoom = { [weak self] in self?.moments.leave() }
    moments.room.welcome = { [weak self] in
      self?.overlaysEnabled == true && Preferences.shared.charactersCome
    }
    moments.room.drawn = { [weak self] in self?.overlayController.activeIDs.isEmpty == false }
    moments.room.notes = { [weak self] in
      (self?.overlayController.paper ?? []) + (self?.callsMade?.taken.all ?? [])
    }
    overlayController.onChecklistToggle = { [weak self] id, _, done in
      guard let self, done, let panel = self.overlayController.panel(for: id),
        self.overlayController.checklistState(overlayID: id)?.allSatisfy(\.done) == true
      else { return }
      self.moments.come(.praise, beside: flip(panel.frame))
    }
  }

  /// A job begins. Someone comes when it takes long, and goes when it ends.
  func momentBegins(_ op: Operator, _ job: Int) {
    moments.leave()
    let over = { [weak self, weak op] in
      guard let self, let op, self.sequence == job, self.run != nil else { return true }
      return op.review != nil
    }
    moments.keepCompany({ [weak op] in (op?.steps ?? 0) > 1 ? .busy : .waiting }) { [weak self, weak op] in
      // It never stands where Saga is about to press.
      let near = op?.activeBox.map { box in
        self?.moments.overlays.activePanels.contains { flip($0.frame).intersects(box) } == true
      }
      return over() || near == true
    }
    op.didPress = { [weak self] label, box in
      guard let self, self.sequence == job, DoodleMoments.sends(label) else { return }
      self.moments.come(.sent, beside: box)
    }
  }

  /// Saga asks before a step that can't be taken back. The hedgehog stays until there is an answer.
  func momentAsks(_ op: Operator) {
    guard moments.showing != .careful else { return }
    moments.come(
      .careful,
      besideWhen: { [weak self, weak op] in
        guard let review = op?.review else { return nil }
        if review.panel.isVisible { return flip(review.panel.frame) }
        return self?.question.flatMap { $0.pane.isVisible ? flip($0.pane.frame) : nil }
      }, until: { [weak self, weak op] in op == nil || self?.run == nil || op?.phase != "reviewAction" })
  }

  func momentEnds(_ op: Operator, done: Bool) {
    let took = ProcessInfo.processInfo.systemUptime - runStarted
    if moments.showing?.lasts == true { moments.leave() }
    if op.remembered {
      moments.come(.remembered)
    } else if done, op.steps > 0, took >= DoodleMoments.long, moments.showing == nil {
      moments.come(.finished)
    }
  }
}

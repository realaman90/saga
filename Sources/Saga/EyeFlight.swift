import AppKit
import QuartzCore

/// Saga has one pair of eyes. When a character comes, they hop out of the notch and it draws itself
/// around them. When it leaves, they hop home. This is that hop, and it knows where the eyes are.
@MainActor
final class EyeFlight {
  /// Both eyes on the screen, in AppKit's own coordinates.
  struct Spot: Equatable {
    var at: [CGPoint]
    /// Points for one unit of Resources/saga_face.json.
    var scale: CGFloat
  }

  /// The face in the notch, when there is one.
  var face: () -> NotchFaceView? = { nil }
  /// Yellow eyes: Saga can see the screen.
  var amber = false { didSet { guest?.amber = amber } }
  /// The eyes in the air are left out of screen sharing when everything else is.
  func setInvisibleOnShare(_ hidden: Bool) { panel?.sharingType = hidden ? .none : .readOnly }

  /// Tests say this themselves.
  var still: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  /// Someone who came by itself makes room for the one the person asked for.
  var makeRoom: () -> Void = {}

  /// The character that has the eyes right now.
  private(set) weak var guest: DoodleView?
  private var panel: NSPanel?
  private var flying: [CALayer] = []
  private var landing: Task<Void, Never>?
  /// Where a character that made room for the next one had them.
  private var left: (spot: Spot, time: TimeInterval)?

  static let glance: CFTimeInterval = 0.12
  static let gap: CFTimeInterval = 0.05

  /// Sends the eyes to a character. Says how long they need, or 0 when it has eyes of its own.
  func leave(for view: DoodleView, in frame: CGRect, on screen: CGRect, hidden: Bool) -> CFTimeInterval {
    if guest != nil { makeRoom() }
    guard guest == nil, !still(), let face = face(), let end = Self.spot(of: view, in: frame) else {
      return 0
    }
    let start = here(face, screen) ?? Self.above(screen, end.scale)
    left = nil
    guest = view
    view.amber = amber
    face.eyesAway = true
    return fly(from: start, to: end, hidden: hidden, book: face.book) {}
  }

  /// The character goes. Its eyes hop home, or just are there again.
  func back(from view: DoodleView, in frame: CGRect, hop: Bool, hidden: Bool) {
    guard guest === view else { return }
    guest = nil
    let start = Self.spot(of: view, in: frame)
    guard hop, !still(), let start, let face = face() else {
      left = start.map { ($0, ProcessInfo.processInfo.systemUptime) }
      return land()
    }
    view.letEyesGo()
    let screen = NSScreen.screens.first { $0.frame.contains(start.at[0]) }?.frame ?? frame
    let home = face.eyesOnScreen().flatMap { screen.contains($0.at[0]) ? $0 : nil }
    _ = fly(
      from: start, to: home ?? Self.above(screen, start.scale), hidden: hidden, book: face.book
    ) { [weak self] in self?.land() }
  }

  /// Where the eyes are at this moment: in the air, where they just were, or in the notch.
  private func here(_ face: NotchFaceView, _ screen: CGRect) -> Spot? {
    if let panel, flying.count == 2 {
      let now = flying.map { $0.presentation() ?? $0 }
      let spot = Spot(
        at: now.map { CGPoint(x: $0.position.x + panel.frame.minX, y: $0.position.y + panel.frame.minY) },
        scale: now[0].transform.m11)
      return screen.contains(spot.at[0]) ? spot : nil
    }
    if let left, ProcessInfo.processInfo.systemUptime - left.time < 0.2 {
      return screen.contains(left.spot.at[0]) ? left.spot : nil
    }
    return face.eyesOnScreen().flatMap { screen.contains($0.at[0]) ? $0 : nil }
  }

  /// On a screen without Saga's face, they come in from the top.
  private static func above(_ screen: CGRect, _ scale: CGFloat) -> Spot {
    Spot(
      at: [-23, 23].map { CGPoint(x: screen.midX + $0 * scale, y: screen.maxY + 34 * scale) },
      scale: scale)
  }

  private static func spot(of view: DoodleView, in frame: CGRect) -> Spot? {
    view.eyes.map { eyes in
      Spot(
        at: eyes.at.map { CGPoint(x: frame.minX + $0.x, y: frame.maxY - $0.y) }, scale: eyes.scale)
    }
  }

  private func land() {
    landing?.cancel()
    landing = nil
    panel?.orderOut(nil)
    panel = nil
    flying = []
    guard guest == nil else { return }
    face()?.eyesAway = false
  }

  /// A look at where they are going, and then one hop, one eye a little after the other.
  private func fly(
    from start: Spot, to end: Spot, hidden: Bool, book: FaceBook, then done: @escaping () -> Void
  ) -> CFTimeInterval {
    landing?.cancel()
    panel?.orderOut(nil)
    let far = hypot(end.at[0].x - start.at[0].x, end.at[0].y - start.at[0].y)
    let hop = min(0.62, 0.36 + Double(far) / 5_000)
    let cut = FaceArt.cut(.left, book).size
    let most = max(start.scale, end.scale)
    let high = max(start.at[0].y, end.at[0].y)
    let points = start.at + end.at
    let xs = points.map(\.x), ys = points.map(\.y)
    let room = CGRect(
      x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!
    ).insetBy(dx: -40 * most - 4, dy: -40 * most - 44).integral

    let panel = NSPanel(
      contentRect: room, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.ignoresMouseEvents = true
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.sharingType = hidden ? .none : .readOnly
    let view = NSView(frame: CGRect(origin: .zero, size: room.size))
    view.wantsLayer = true
    panel.contentView = view

    let way = CGPoint(x: end.at[0].x - start.at[0].x, y: start.at[0].y - end.at[0].y)
    let gaze = CGPoint(x: way.x / max(1, far) * 0.9, y: way.y / max(1, far) * 0.9)
    let picture = NotchFaceView.picture(
      .left, FaceLook(pose: book.rest, amber: amber ? 1 : 0, gaze: gaze), book, scale: most * 2.5)
    let now = CACurrentMediaTime() + Self.glance
    flying = zip(start.at, end.at).enumerated().map { i, pair in
      let a = CGPoint(x: pair.0.x - room.minX, y: pair.0.y - room.minY)
      let b = CGPoint(x: pair.1.x - room.minX, y: pair.1.y - room.minY)
      let eye = CALayer()
      eye.bounds.size = cut
      eye.contents = picture
      eye.position = b
      eye.transform = CATransform3DMakeScale(end.scale, end.scale, 1)
      view.layer?.addSublayer(eye)
      // Sideways first and then down, or up first and then sideways. Never straight through the words.
      let path = CGMutablePath()
      path.move(to: a)
      let top = high - room.minY + (abs(way.y) < 60 ? 40 : 6)
      path.addQuadCurve(to: b, control: CGPoint(x: a.y > b.y ? b.x : a.x, y: top))
      let move = CAKeyframeAnimation(keyPath: "position")
      move.path = path
      move.calculationMode = .paced
      let grow = CABasicAnimation(keyPath: "transform")
      grow.fromValue = NSValue(caTransform3D: CATransform3DMakeScale(start.scale, start.scale, 1))
      for go in [move, grow] as [CAPropertyAnimation] {
        go.duration = hop
        go.beginTime = now + Double(i) * Self.gap
        go.fillMode = .backwards
        go.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.3, 1)
        eye.add(go, forKey: go.keyPath)
      }
      return eye
    }
    self.panel = panel
    panel.orderFrontRegardless()

    let whole = Self.glance + hop + Self.gap
    landing = Task { [weak self, weak panel] in
      // A frame longer, so there is never a moment without eyes.
      do { try await Task.sleep(for: .seconds(whole + 0.04)) } catch { return }
      guard let self, !Task.isCancelled, let panel, self.panel === panel else { return }
      panel.orderOut(nil)
      self.panel = nil
      self.flying = []
      done()
    }
    return whole
  }
}

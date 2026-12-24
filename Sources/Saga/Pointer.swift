import AppKit

// The tip follows the target in Quartz points. The tail uses a short sample
// of the same path, so a dropped frame never leaves marks behind the panel.
struct PointerMotion {
  static let trailLimit: CGFloat = 110
  static let lifetime: TimeInterval = 0.095
  let start: CGPoint
  let end: CGPoint
  let duration: TimeInterval

  init(from start: CGPoint, to end: CGPoint, reduced: Bool) {
    self.start = start
    self.end = end
    let distance = hypot(end.x - start.x, end.y - start.y)
    duration = reduced || distance < 1 ? 0 : min(0.18, 0.07 + Double(distance) / 14000)
  }

  func sample(_ elapsed: TimeInterval) -> (tip: CGPoint, tail: CGVector) {
    guard duration > 0 else { return (end, .zero) }
    func position(_ time: TimeInterval) -> CGPoint {
      if time <= 0 { return start }
      if time >= duration { return end }
      let t = CGFloat(time / duration)
      let u = t * t * (3 - 2 * t)
      return CGPoint(x: start.x + (end.x - start.x) * u, y: start.y + (end.y - start.y) * u)
    }
    let tip = position(elapsed)
    let back = position(elapsed - Self.lifetime)
    // The view draws in AppKit, whose Y axis runs up.
    let x = back.x - tip.x
    let y = tip.y - back.y
    let scale = min(1, Self.trailLimit / max(1, hypot(x, y)))
    return (tip, CGVector(dx: x * scale, dy: y * scale))
  }
}

// One visible, click-through pointer for Saga. It cannot deliver mouse
// events. Native AXPress is bound to the identity of the checked target.
@MainActor
final class Pointer {
  static let glyphScale: CGFloat = 0.94
  private static let inset = PointerMotion.trailLimit + 6
  private let window = NSPanel(
    contentRect: CGRect(x: 0, y: 0, width: 2 * Pointer.inset, height: 2 * Pointer.inset),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private let glyph = Glyph()
  private var motionID = 0
  private var last: CGPoint?
  var visible: Bool { window.isVisible && window.alphaValue > 0 }
  private(set) var appeared = false
  var willApproach: (CGRect) -> Void = { _ in }
  var protectedArea: CGRect?
  var overlayNumber: Int { window.windowNumber }
  private func show() {
    window.orderFrontRegardless()
    window.displayIfNeeded()
    appeared = appeared || visible
  }
  private var dismissal: Task<Void, Never>?
  init() {
    window.isOpaque = false
    window.backgroundColor = .clear
    window.ignoresMouseEvents = true
    window.hasShadow = false
    window.hidesOnDeactivate = false
    window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    glyph.frame = CGRect(origin: .zero, size: window.frame.size)
    window.contentView = glyph
    window.setAccessibilityElement(false)
  }
  func begin(below bar: CGRect) {
    guard last == nil, let main = NSScreen.screens.first else { return }
    let start = CGPoint(x: bar.midX + 16, y: bar.maxY + 10)
    place(at: start, top: main.frame.maxY, tail: .zero)
    window.alphaValue = 1
    show()
  }
  private func place(at point: CGPoint, top: CGFloat, tail: CGVector) {
    last = point
    window.setFrameOrigin(.init(x: point.x - Self.inset, y: top - point.y - Self.inset))
    glyph.tail = tail
    glyph.displayIfNeeded()
  }
  // Reappear at the verified destination after hit testing with the
  // overlay withdrawn. This never changes the hardware pointer.
  func showVerified(at box: CGRect) {
    guard !Task.isCancelled, let main = NSScreen.screens.first else { return }
    dismissal?.cancel()
    place(at: CGPoint(x: box.midX, y: box.midY), top: main.frame.maxY, tail: .zero)
    window.alphaValue = 1
    show()
  }

  // Arrival is a visual cue only. A window on another Space or behind a
  // different window must not look like the place Saga is working.
  func arrive(in app: NSRunningApplication, window: AXUIElement, at box: CGRect? = nil)
    async throws
  {
    guard app.isActive, NSWorkspace.shared.frontmostApplication == app,
      let bounds = rect(window), let surface = WindowSurface.visible(
        pid: app.processIdentifier, bounds: bounds, window: window), let main = NSScreen.screens.first
    else { return }
    let area = box ?? CGRect(x: bounds.midX - 6, y: bounds.minY + 10, width: 12, height: 12)
    guard !area.isEmpty, bounds.contains(area) else { return }
    let p = CGPoint(x: area.midX, y: main.frame.maxY - area.midY)
    let top = NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0)
    let hit = top == overlayNumber ? NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: top) : top
    guard hit == Int(surface.number) else { return }
    try await move(to: area)
  }

  func finish() {
    guard window.isVisible else { return }
    dismissal?.cancel()
    dismissal = Task { @MainActor [weak self] in
      do {
        try await Task.sleep(nanoseconds: 1_450_000_000)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
          for i in 1...12 {
            try await Task.sleep(nanoseconds: 16_000_000)
            self?.window.alphaValue = 1 - CGFloat(i) / 12
          }
        }
        self?.window.orderOut(nil)
      } catch {}
    }
  }
  func hide() {
    motionID &+= 1
    dismissal?.cancel()
    window.orderOut(nil)
    glyph.tail = .zero
    glyph.pulse = 0
    last = nil
    protectedArea = nil
  }
  func move(to box: CGRect, travelling: ((CGPoint) throws -> Void)? = nil) async throws {
    try Task.checkCancellation()
    guard let main = NSScreen.screens.first else { throw Stop.screen }
    if travelling == nil { willApproach(protectedArea.map { $0.union(box) } ?? box) }
    dismissal?.cancel()
    motionID &+= 1
    let id = motionID
    let finish = CGPoint(x: box.midX, y: box.midY)
    let path = PointerMotion(
      from: last ?? CGEvent(source: nil)?.location ?? finish, to: finish,
      reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    window.alphaValue = 1
    glyph.pulse = 0
    place(at: path.sample(0).tip, top: main.frame.maxY, tail: .zero)
    show()
    guard path.duration > 0 else {
      try travelling?(finish)
      return
    }
    // Let the tail catch up during the old pre-click pause. The pointer is
    // stationary and unobstructed when the native target is rechecked.
    let start = ProcessInfo.processInfo.systemUptime
    defer { if id == motionID { glyph.tail = .zero } }
    while true {
      try await Task.sleep(for: .milliseconds(16))
      try Task.checkCancellation()
      guard id == motionID else { throw CancellationError() }
      let elapsed = ProcessInfo.processInfo.systemUptime - start
      let sample = path.sample(elapsed)
      try travelling?(sample.tip)
      place(at: sample.tip, top: main.frame.maxY, tail: sample.tail)
      if elapsed >= path.duration + PointerMotion.lifetime { break }
    }
  }
  // Temporarily withdraw only our click-through animation if macOS reports
  // this process as the hit. Cancellation must never bring the panel back.
  func clearForProbe<T>(_ check: () throws -> T) async throws -> T {
    let id = motionID
    let visibleBefore = visible
    if visibleBefore { window.orderOut(nil) }
    try await Task.sleep(for: .milliseconds(32))
    try Task.checkCancellation()
    guard motionID == id else { throw CancellationError() }
    defer { if visibleBefore && !Task.isCancelled && motionID == id { show() } }
    return try check()
  }
  func clicked() async throws {
    try Task.checkCancellation()
    let id = motionID
    defer { if id == motionID { glyph.pulse = 0 } }
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      glyph.pulse = 0.35
      try await Task.sleep(for: .milliseconds(110))
      return
    }
    for i in 1...10 {
      try Task.checkCancellation()
      guard id == motionID else { throw CancellationError() }
      glyph.pulse = CGFloat(i) / 10
      try await Task.sleep(for: .milliseconds(16))
    }
  }

  private final class Glyph: NSView {
    var pulse: CGFloat = 0 { didSet { needsDisplay = true } }
    var tail: CGVector = .zero { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
      NSColor.clear.setFill()
      dirtyRect.fill(using: .copy)
      Pointer.paint(at: CGPoint(x: bounds.midX, y: bounds.midY), pulse: pulse, tail: tail)
    }
  }

  private static func streak(_ tail: CGVector) {
    let length = hypot(tail.dx, tail.dy)
    guard length > 3 else { return }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let turn = NSAffineTransform()
    turn.rotate(byRadians: atan2(tail.dy, tail.dx))
    turn.concat()
    let alpha = min(1, length / 36)
    // The white rim holds on dark code, the blue centre on light documents.
    func taper(_ width: CGFloat, _ color: NSColor) {
      let wedge = NSBezierPath()
      wedge.move(to: .init(x: 0, y: width))
      wedge.line(to: .init(x: length, y: 0))
      wedge.line(to: .init(x: 0, y: -width))
      wedge.close()
      NSGradient(
        starting: color.withAlphaComponent(alpha * color.alphaComponent),
        ending: color.withAlphaComponent(0))?.draw(in: wedge, angle: 0)
    }
    taper(4.5, NSColor.white.withAlphaComponent(0.8))
    taper(3, NSColor(srgbRed: 0.14, green: 0.55, blue: 1, alpha: 0.96))
  }

  static func paint(at point: CGPoint, pulse: CGFloat, tail: CGVector = .zero) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let origin = NSAffineTransform()
    origin.translateX(by: point.x, yBy: point.y)
    origin.concat()
    streak(tail)
    let scale = NSAffineTransform()
    scale.scale(by: glyphScale)
    scale.concat()
    let blue = NSColor(srgbRed: 0.19, green: 0.33, blue: 0.96, alpha: 1)
    if pulse > 0 {
      let r = 5 + 15 * pulse
      let ring = NSBezierPath(ovalIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
      blue.withAlphaComponent(0.13 * (1 - pulse)).setFill()
      ring.fill()
      NSColor.white.withAlphaComponent(0.94 * (1 - pulse)).setStroke()
      ring.lineWidth = 3.5
      ring.stroke()
      blue.withAlphaComponent(1 - pulse).setStroke()
      ring.lineWidth = 1.8
      ring.stroke()
    }
    let path = NSBezierPath()
    path.move(to: .init(x: 0, y: 0))
    path.curve(
      to: .init(x: 2.4, y: -20.5), controlPoint1: .init(x: 0.4, y: -6),
      controlPoint2: .init(x: 1.4, y: -16))
    path.curve(
      to: .init(x: 5.3, y: -21), controlPoint1: .init(x: 2.8, y: -22.4),
      controlPoint2: .init(x: 4.4, y: -22.6))
    path.line(to: .init(x: 9.5, y: -14))
    path.curve(
      to: .init(x: 12.1, y: -12.3), controlPoint1: .init(x: 10.1, y: -13.1),
      controlPoint2: .init(x: 10.7, y: -12.5))
    path.line(to: .init(x: 19.5, y: -11.1))
    path.curve(
      to: .init(x: 20, y: -8.3), controlPoint1: .init(x: 21.3, y: -10.8),
      controlPoint2: .init(x: 21.9, y: -9.1))
    path.line(to: .init(x: 0, y: 0))
    path.close()
    path.lineJoinStyle = .round
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.48)
    shadow.shadowBlurRadius = 3
    shadow.shadowOffset = .init(width: 0, height: -1)
    shadow.set()
    NSColor.white.setStroke()
    path.lineWidth = 3
    path.stroke()
    NSShadow().set()
    NSGradient(starting: NSColor(srgbRed: 0.17, green: 0.86, blue: 1, alpha: 1), ending: blue)?
      .draw(in: path, angle: -76)
  }
}

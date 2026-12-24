import AppKit
import QuartzCore

// Saga draws on the screen with one coral marker and writes on white paper.
// This file is that marker and that paper. OverlayScene.swift decides what to draw.

// MARK: - The marker

enum Pen {
  static let coral = NSColor(srgbRed: 1, green: 90 / 255, blue: 54 / 255, alpha: 1)
  static let sun = NSColor(srgbRed: 1, green: 185 / 255, blue: 31 / 255, alpha: 1)
  static let navy = NSColor(srgbRed: 10 / 255, green: 26 / 255, blue: 51 / 255, alpha: 1)
  static let wipe: CFTimeInterval = 0.26

  /// Coral, unless someone asked for a colour.
  static func ink(_ accent: OverlayAccent?) -> NSColor { accent?.nsColor ?? coral }

  /// One line of ink. It gets thinner where a hand would lift the pen.
  struct Stroke {
    var points: [CGPoint]
    var width: CGFloat = 5
    var color: NSColor = Pen.coral
    /// White around the ink, so it reads on any background. 0 on paper.
    var edge: CGFloat = 2.6
    var edgeColor: NSColor = .white
    var opacity: Float = 1
    var from: CGFloat = 0.55
    var to: CGFloat = 0.4
    /// How much the line swells and thins on the way.
    var sway: CGFloat = 0.1
    var duration: CFTimeInterval = 0.42
    var delay: CFTimeInterval = 0

    var spine: CGPath {
      let path = CGMutablePath()
      guard let first = points.first else { return path }
      path.move(to: first)
      points.dropFirst().forEach { path.addLine(to: $0) }
      return path
    }

    var reach: CGFloat { width + edge * 2 + 5 }

    var bounds: CGRect {
      points.isEmpty ? .null : spine.boundingBoxOfPath.insetBy(dx: -reach / 2, dy: -reach / 2)
    }

    /// The outline of the line, both sides of the spine, as one filled shape.
    var ribbon: CGPath {
      let path = CGMutablePath()
      guard points.count > 1 else { return path }
      var left: [CGPoint] = []
      var right: [CGPoint] = []
      let last = CGFloat(points.count - 1)
      for (i, p) in points.enumerated() {
        let u = CGFloat(i) / last
        let a = points[max(0, i - 1)]
        let b = points[min(points.count - 1, i + 1)]
        let length = max(0.001, hypot(b.x - a.x, b.y - a.y))
        let pressure = min(1, from + u * 3, to + (1 - u) * 2.4) * (1 + sway * sin(u * 13 + width))
        let half = width / 2 * pressure
        let nx = -(b.y - a.y) / length * half
        let ny = (b.x - a.x) / length * half
        left.append(CGPoint(x: p.x + nx, y: p.y + ny))
        right.append(CGPoint(x: p.x - nx, y: p.y - ny))
      }
      path.addLines(between: left + right.reversed())
      path.closeSubpath()
      return path
    }
  }

  /// A smooth line through every point.
  static func curve(_ p: [CGPoint], steps: Int = 12) -> [CGPoint] {
    guard p.count > 1 else { return p }
    var out: [CGPoint] = []
    for i in 0..<(p.count - 1) {
      let a = i > 0 ? p[i - 1] : p[i]
      let b = p[i]
      let c = p[i + 1]
      let d = i + 2 < p.count ? p[i + 2] : c
      func at(_ t: CGFloat, _ k: KeyPath<CGPoint, CGFloat>) -> CGFloat {
        let (a, b, c, d) = (a[keyPath: k], b[keyPath: k], c[keyPath: k], d[keyPath: k])
        return 0.5
          * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t
            + (3 * b - a - 3 * c + d) * t * t * t)
      }
      for j in 0..<steps {
        let t = CGFloat(j) / CGFloat(steps)
        out.append(CGPoint(x: at(t, \.x), y: at(t, \.y)))
      }
    }
    out.append(p[p.count - 1])
    return out
  }

  /// A circle drawn by hand around `rect`: a little more than once around, and it does not
  /// quite meet itself. It is only as boxy as it has to be to keep clear of the corners.
  static func loop(
    around rect: CGRect, room: CGSize = CGSize(width: 13, height: 8), within bounds: CGRect? = nil,
    edge: CGSize = CGSize(width: 11, height: 11)
  ) -> [CGPoint] {
    let more = min(10, min(rect.width, rect.height) * 0.08)
    var rx = rect.width / 2 + room.width + more
    var ry = rect.height / 2 + room.height + more
    var center = CGPoint(x: rect.midX, y: rect.midY)
    var drift: CGFloat = 4
    // Letters don't fill their box to the top, so a squeezed loop can stay round.
    var most: CGFloat = .infinity
    if let bounds {
      // At an edge it comes closer on that side only. Moved over as a whole, it would run through
      // the words it goes around.
      let room = bounds.insetBy(dx: edge.width, dy: edge.height)
      let fit = CGRect(x: center.x - rx, y: center.y - ry, width: rx * 2, height: ry * 2)
        .intersection(room)
      if !fit.isNull, fit.width > 16, fit.height > 8 {
        if fit.width < rx * 2 - 1 || fit.height < ry * 2 - 1 {
          // Hardly any room, so the hand is careful.
          (most, drift) = (0.93, 1)
        }
        (rx, ry) = (fit.width / 2, fit.height / 2)
        center = CGPoint(x: fit.midX, y: fit.midY)
      }
    }
    let cx = min(most, max(rect.maxX - center.x, center.x - rect.minX) / max(1, rx - drift))
    let cy = min(most, max(rect.maxY - center.y, center.y - rect.minY) / max(1, ry - drift))
    var flat: CGFloat = 2
    while flat < 12, pow(cx, flat) + pow(cy, flat) > 0.98 { flat += 0.2 }
    let turns: CGFloat = 7
    let count = 28
    let raw = (0..<count).map { i -> CGPoint in
      let t = CGFloat(i) / CGFloat(count - 1)
      let angle = -2.3 + t * turns
      let off = drift * (1.5 * (t - 0.45) + 0.35 * sin(t * 11))
      let (c, s) = (cos(angle), sin(angle))
      func bend(_ v: CGFloat) -> CGFloat { (v < 0 ? -1 : 1) * pow(abs(v), 2 / flat) }
      return CGPoint(x: center.x + bend(c) * (rx + off), y: center.y + bend(s) * (ry + off))
    }
    return curve(raw, steps: 6)
  }

  /// A box drawn by hand, four sides in one go.
  static func box(around rect: CGRect, within bounds: CGRect? = nil, edge: CGFloat = 7) -> [CGPoint] {
    var r = rect
    var slip: CGFloat = 1
    if let bounds {
      let room = bounds.insetBy(dx: edge, dy: edge)
      let fit = r.intersection(room)
      if !fit.isNull, fit.width > 12, fit.height > 12 {
        // Hardly any room at the edge, so the hand is careful there.
        if !room.insetBy(dx: 3, dy: 3).contains(r) { slip = 0.4 }
        r = fit
      }
    }
    let c = min(14, min(r.width, r.height) / 3)
    let raw = [
      CGPoint(x: r.minX + c * 0.8, y: r.minY + 2.4 * slip),
      CGPoint(x: r.midX, y: r.minY - 0.6 * slip),
      CGPoint(x: r.maxX - c, y: r.minY + 0.6 * slip),
      CGPoint(x: r.maxX, y: r.minY + c),
      CGPoint(x: r.maxX + 1.2 * slip, y: r.midY),
      CGPoint(x: r.maxX - 0.4 * slip, y: r.maxY - c),
      CGPoint(x: r.maxX - c, y: r.maxY),
      CGPoint(x: r.midX, y: r.maxY + 1.4 * slip),
      CGPoint(x: r.minX + c, y: r.maxY - 0.4 * slip),
      CGPoint(x: r.minX, y: r.maxY - c),
      CGPoint(x: r.minX - 1.2 * slip, y: r.midY),
      CGPoint(x: r.minX + 0.4 * slip, y: r.minY + c * 0.85),
      CGPoint(x: r.minX + c * 0.85, y: r.minY - 1.6 * slip),
      CGPoint(x: r.minX + c * 2, y: r.minY - 3.4 * slip),
    ]
    return curve(raw, steps: 8)
  }

  /// A small box to tick, with real corners.
  static func square(in r: CGRect) -> [CGPoint] {
    let a = CGPoint(x: r.minX + 0.6, y: r.minY + 0.4)
    let b = CGPoint(x: r.maxX, y: r.minY - 0.4)
    let c = CGPoint(x: r.maxX + 0.3, y: r.maxY)
    let d = CGPoint(x: r.minX - 0.3, y: r.maxY + 0.3)
    return curve(
      [
        a, CGPoint(x: r.midX, y: r.minY - 0.5), b, b, CGPoint(x: r.maxX + 0.7, y: r.midY), c, c,
        CGPoint(x: r.midX, y: r.maxY + 0.7), d, d, CGPoint(x: r.minX - 0.5, y: r.midY),
        CGPoint(x: r.minX + 0.2, y: r.minY - 1.6),
      ], steps: 6)
  }

  /// Highlighter swipes that cover `rect`, one for every line of text it seems to hold.
  static func swipes(over rect: CGRect) -> [Stroke] {
    let lines = max(1, min(12, Int((rect.height / 30).rounded())))
    let each = rect.height / CGFloat(lines)
    return (0..<lines).map { i in
      let y = rect.minY + each * (CGFloat(i) + 0.5)
      let tilt = min(1.6, each * 0.06)
      let points = curve([
        CGPoint(x: rect.minX, y: y + tilt), CGPoint(x: rect.minX + rect.width * 0.33, y: y - tilt),
        CGPoint(x: rect.minX + rect.width * 0.66, y: y + tilt * 0.7),
        CGPoint(x: rect.maxX, y: y - tilt),
      ])
      return Stroke(
        points: points, width: max(6, each * 0.98), color: sun, edge: 0, opacity: 0.42, from: 0.86,
        to: 0.84, duration: 0.36, delay: Double(i) * 0.12)
    }
  }

  static func head(at tip: CGPoint, angle: CGFloat, length: CGFloat) -> [CGPoint] {
    curve(
      [
        CGPoint(x: tip.x - cos(angle - 0.55) * length, y: tip.y - sin(angle - 0.55) * length), tip,
        CGPoint(x: tip.x - cos(angle + 0.5) * length, y: tip.y - sin(angle + 0.5) * length),
      ], steps: 10)
  }

  static func tick(in rect: CGRect) -> [CGPoint] {
    let (x, y, w, h) = (rect.minX, rect.minY, rect.width, rect.height)
    return curve([
      CGPoint(x: x + w * 0.16, y: y + h * 0.52), CGPoint(x: x + w * 0.42, y: y + h * 0.80),
      CGPoint(x: x + w * 1.02, y: y + h * 0.02),
    ])
  }

  /// Where a line from `start` should stop: just before it touches `rect`.
  static func stop(before rect: CGRect, from start: CGPoint, aiming aim: CGPoint, gap: CGFloat = 9)
    -> CGPoint
  {
    let outer = rect.insetBy(dx: -gap, dy: -gap)
    let dx = aim.x - start.x
    let dy = aim.y - start.y
    let length = hypot(dx, dy)
    guard length > 1 else { return aim }
    if outer.contains(start) {
      let back = min(gap, length * 0.4)
      return CGPoint(x: aim.x - dx / length * back, y: aim.y - dy / length * back)
    }
    var near: CGFloat = 0
    var far: CGFloat = 1
    for _ in 0..<24 {
      let mid = (near + far) / 2
      if outer.contains(CGPoint(x: start.x + dx * mid, y: start.y + dy * mid)) {
        far = mid
      } else {
        near = mid
      }
    }
    return CGPoint(x: start.x + dx * near, y: start.y + dy * near)
  }

  static func font(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    guard let round = base.fontDescriptor.withDesign(.rounded) else { return base }
    return NSFont(descriptor: round, size: size) ?? base
  }
}

// MARK: - Ink on screen

/// A see-through view that holds strokes. On a visible window Core Animation draws them on and
/// wipes them off again. Anywhere else (tests, pictures) `draw` paints the finished ink.
class MarkerView: NSView {
  private(set) var strokes: [Pen.Stroke] = []
  private var masks: [CAShapeLayer] = []
  let inkLayer = CALayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.masksToBounds = false
    inkLayer.frame = bounds
    layer?.addSublayer(inkLayer)
  }

  required init?(coder: NSCoder) { nil }
  override var isFlipped: Bool { true }

  var inkAnimationCount: Int { countLayerAnimations(layer) }

  func lay(_ new: [Pen.Stroke], animate: Bool) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    inkLayer.frame = bounds
    let now = inkLayer.convertTime(CACurrentMediaTime(), from: nil)
    for stroke in new where stroke.points.count > 1 {
      strokes.append(stroke)
      let ribbon = stroke.ribbon
      let group = CALayer()
      group.frame = bounds
      group.opacity = stroke.opacity
      if stroke.edge > 0 {
        group.addSublayer(
          Self.shape(
            ribbon, in: bounds, fill: stroke.edgeColor, line: stroke.edgeColor,
            width: stroke.edge * 2))
      }
      group.addSublayer(
        Self.shape(ribbon, in: bounds, fill: stroke.color, line: stroke.color, width: 1.2))
      let mask = CAShapeLayer()
      mask.frame = bounds
      mask.contentsScale = 2
      mask.path = stroke.spine
      mask.fillColor = nil
      mask.strokeColor = NSColor.black.cgColor
      mask.lineWidth = stroke.reach
      mask.lineCap = .round
      mask.lineJoin = .round
      group.mask = mask
      inkLayer.addSublayer(group)
      masks.append(mask)
      if animate {
        let trace = CABasicAnimation(keyPath: "strokeEnd")
        trace.fromValue = 0
        trace.toValue = 1
        trace.duration = stroke.duration
        trace.beginTime = now + stroke.delay
        trace.fillMode = .backwards
        trace.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0.05, 0.3, 1)
        mask.add(trace, forKey: "draw")
      }
    }
    CATransaction.commit()
    needsDisplay = true
  }

  func lift() {
    strokes.removeAll()
    masks.removeAll()
    inkLayer.sublayers?.forEach { $0.removeFromSuperlayer() }
    needsDisplay = true
  }

  /// The ink follows its own path off the screen.
  @discardableResult
  func wipeInk() -> CFTimeInterval {
    for mask in masks {
      let wipe = CABasicAnimation(keyPath: "strokeStart")
      wipe.fromValue = 0
      wipe.toValue = 1
      wipe.duration = Pen.wipe
      wipe.fillMode = .forwards
      wipe.isRemovedOnCompletion = false
      wipe.timingFunction = CAMediaTimingFunction(name: .easeIn)
      mask.add(wipe, forKey: "wipe")
    }
    return masks.isEmpty ? 0 : Pen.wipe
  }

  override func draw(_ dirtyRect: NSRect) {
    guard window?.isVisible != true, let ctx = NSGraphicsContext.current?.cgContext else { return }
    paintInk(in: ctx)
  }

  func paintInk(in ctx: CGContext) {
    ctx.setLineJoin(.round)
    for stroke in strokes {
      ctx.saveGState()
      ctx.setAlpha(CGFloat(stroke.opacity))
      ctx.beginTransparencyLayer(auxiliaryInfo: nil)
      let ribbon = stroke.ribbon
      if stroke.edge > 0 {
        ctx.setFillColor(stroke.edgeColor.cgColor)
        ctx.setStrokeColor(stroke.edgeColor.cgColor)
        ctx.setLineWidth(stroke.edge * 2)
        ctx.addPath(ribbon)
        ctx.drawPath(using: .fillStroke)
      }
      ctx.setFillColor(stroke.color.cgColor)
      ctx.setStrokeColor(stroke.color.cgColor)
      ctx.setLineWidth(1.2)
      ctx.addPath(ribbon)
      ctx.drawPath(using: .fillStroke)
      ctx.endTransparencyLayer()
      ctx.restoreGState()
    }
  }

  static func shape(
    _ path: CGPath, in bounds: CGRect, fill: NSColor?, line: NSColor?, width: CGFloat
  ) -> CAShapeLayer {
    let shape = CAShapeLayer()
    shape.frame = bounds
    shape.contentsScale = 2
    shape.path = path
    shape.fillColor = fill?.cgColor
    shape.strokeColor = line?.cgColor
    shape.lineWidth = width
    shape.lineCap = .round
    shape.lineJoin = .round
    return shape
  }
}

func countLayerAnimations(_ root: CALayer?) -> Int {
  guard let root else { return 0 }
  var total = root.animationKeys()?.count ?? 0
  if let mask = root.mask { total += countLayerAnimations(mask) }
  for sub in root.sublayers ?? [] { total += countLayerAnimations(sub) }
  return total
}

// MARK: - Paper

/// The little point on a card that shows whose words it is about.
struct PaperTail: Equatable {
  enum Side { case top, bottom, left, right }
  static let depth: CGFloat = 10
  let side: Side
  /// Distance along that side, from the card's top left corner.
  let at: CGFloat

  /// Nil when the card is not beside what it is about: over it, too far away, or in a corner
  /// of the screen on its own.
  init?(card: CGRect, about target: CGRect, reach: CGFloat = 40) {
    guard target.width > 0 || target.height > 0, !card.intersects(target) else { return nil }
    let corner: CGFloat = 24
    func along(_ v: CGFloat, _ length: CGFloat) -> CGFloat {
      min(max(v, min(corner, length / 2)), max(length - corner, length / 2))
    }
    let gaps: [(Side, CGFloat)] = [
      (.bottom, target.minY - card.maxY), (.top, card.minY - target.maxY),
      (.right, target.minX - card.maxX), (.left, card.minX - target.maxX),
    ]
    guard let near = gaps.filter({ $0.1 >= 0 }).max(by: { $0.1 < $1.1 }), near.1 <= reach else {
      return nil
    }
    side = near.0
    switch near.0 {
    case .top, .bottom:
      guard target.maxX > card.minX, target.minX < card.maxX else { return nil }
      at = along(min(max(target.midX, card.minX), card.maxX) - card.minX, card.width)
    case .left, .right:
      guard target.maxY > card.minY, target.minY < card.maxY, card.height >= 40 else { return nil }
      at = along(min(max(target.midY, card.minY), card.maxY) - card.minY, card.height)
    }
  }

  init(side: Side, at: CGFloat) {
    self.side = side
    self.at = at
  }

  /// Room the tail needs on each side of the card: (left, top, right, bottom).
  var room: NSEdgeInsets {
    NSEdgeInsets(
      top: side == .top ? Self.depth : 0, left: side == .left ? Self.depth : 0,
      bottom: side == .bottom ? Self.depth : 0, right: side == .right ? Self.depth : 0)
  }

  /// The part of the screen it covers, beside its card.
  func box(on card: CGRect) -> CGRect {
    let (half, d) = (CGFloat(11), Self.depth)
    switch side {
    case .top: return CGRect(x: card.minX + at - half, y: card.minY - d, width: half * 2, height: d)
    case .bottom: return CGRect(x: card.minX + at - half, y: card.maxY, width: half * 2, height: d)
    case .left: return CGRect(x: card.minX - d, y: card.minY + at - half, width: d, height: half * 2)
    case .right: return CGRect(x: card.maxX, y: card.minY + at - half, width: d, height: half * 2)
    }
  }
}

/// White paper with a hairline edge. Text goes on top as subviews, laid out from the top.
class PaperView: NSView {
  var radius: CGFloat = 16 { didSet { needsDisplay = true } }
  var tail: PaperTail? { didSet { if tail != oldValue { needsDisplay = true } } }
  /// The card itself, without its tail.
  var card: CGRect {
    guard let room = tail?.room else { return bounds }
    return CGRect(
      x: bounds.minX + room.left, y: bounds.minY + room.top,
      width: bounds.width - room.left - room.right, height: bounds.height - room.top - room.bottom)
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .onSetNeedsDisplay
  }

  required init?(coder: NSCoder) { nil }
  override var isFlipped: Bool { true }

  override func setFrameSize(_ size: NSSize) {
    super.setFrameSize(size)
    needsDisplay = true
  }

  var outline: CGPath {
    let r = card.insetBy(dx: 0.5, dy: 0.5)
    let body = CGPath(
      roundedRect: r, cornerWidth: min(radius, r.height / 2), cornerHeight: min(radius, r.height / 2),
      transform: nil)
    guard let tail else { return body }
    // Drawn pointing up at the origin, then turned to face the right way. The lean makes it
    // look drawn rather than stamped.
    let p = CGMutablePath()
    let d = PaperTail.depth
    p.move(to: CGPoint(x: -11, y: d + 2))
    p.addQuadCurve(to: CGPoint(x: -3, y: 0.6), control: CGPoint(x: -3, y: d * 0.55))
    p.addQuadCurve(to: CGPoint(x: 11, y: d + 2), control: CGPoint(x: 4, y: d * 0.45))
    p.closeSubpath()
    var turn: CGAffineTransform
    switch tail.side {
    case .top: turn = CGAffineTransform(translationX: card.minX + tail.at, y: card.minY - d)
    case .bottom:
      turn = CGAffineTransform(translationX: card.minX + tail.at, y: card.maxY + d)
        .scaledBy(x: 1, y: -1)
    case .left:
      turn = CGAffineTransform(translationX: card.minX - d, y: card.minY + tail.at)
        .rotated(by: -.pi / 2)
    case .right:
      turn = CGAffineTransform(translationX: card.maxX + d, y: card.minY + tail.at)
        .rotated(by: .pi / 2)
    }
    guard let turned = p.copy(using: &turn) else { return body }
    return body.union(turned)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let shape = outline
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.addPath(shape)
    ctx.fillPath()
    ctx.setStrokeColor(Pen.navy.withAlphaComponent(0.12).cgColor)
    ctx.setLineWidth(1)
    ctx.addPath(shape)
    ctx.strokePath()
  }

  /// For paper inside a bigger see-through panel, where the window cannot cast the shadow.
  func castShadow() {
    let shade = NSShadow()
    shade.shadowColor = Pen.navy.withAlphaComponent(0.3)
    shade.shadowBlurRadius = 12
    // These views are flipped, so down is positive.
    shade.shadowOffset = NSSize(width: 0, height: 5)
    shadow = shade
  }
}

/// A few words on a scrap of paper, next to the ink they belong to.
final class PaperTag: PaperView {
  static let maxWidth: CGFloat = 260
  let label = NSTextField(wrappingLabelWithString: "")

  init(_ text: String) {
    super.init(frame: .zero)
    radius = 12
    label.stringValue = text
    Paper.style(label, Pen.font(13, .heavy))
    let size = Paper.fit(label, maxWidth: Self.maxWidth - 22)
    addSubview(label)
    frame.size = CGSize(width: size.width + 22, height: size.height + 13)
    label.frame = CGRect(x: 11, y: 6.5, width: size.width, height: size.height)
    castShadow()
  }

  required init?(coder: NSCoder) { nil }

  func center(at point: CGPoint, in bounds: CGRect, inset: CGFloat = 6) {
    let x = min(
      max(bounds.minX + inset, point.x - frame.width / 2), bounds.maxX - frame.width - inset)
    let y = min(
      max(bounds.minY + inset, point.y - frame.height / 2), bounds.maxY - frame.height - inset)
    setFrameOrigin(CGPoint(x: x.rounded(), y: y.rounded()))
  }

  static func size(of text: String) -> CGSize { PaperTag(text).frame.size }

  /// Space a tag's shadow needs around it.
  static let shade: CGFloat = 26
}

enum Paper {
  static func style(_ label: NSTextField, _ font: NSFont, _ alpha: CGFloat = 1) {
    label.font = font
    label.textColor = Pen.navy.withAlphaComponent(alpha)
    label.isSelectable = false
    label.isEditable = false
    label.drawsBackground = false
    label.isBordered = false
    label.lineBreakMode = .byWordWrapping
    label.maximumNumberOfLines = 0
  }

  /// The room a label really needs. Measuring the bare text misses the label's own side padding,
  /// which pushed the last word onto a line nobody could see.
  /// Text taller than `maxHeight` ends in "…" instead of running off the screen.
  static func fit(
    _ label: NSTextField, maxWidth: CGFloat, maxHeight: CGFloat = .greatestFiniteMagnitude
  ) -> CGSize {
    guard !label.isHidden, !label.stringValue.isEmpty, let cell = label.cell else { return .zero }
    let room = NSRect(x: 0, y: 0, width: maxWidth, height: CGFloat.greatestFiniteMagnitude)
    label.maximumNumberOfLines = 0
    var size = cell.cellSize(forBounds: room)
    if size.height > maxHeight, let font = label.font {
      let line = NSLayoutManager().defaultLineHeight(for: font)
      label.maximumNumberOfLines = max(1, Int(maxHeight / line))
      cell.truncatesLastVisibleLine = true
      size = cell.cellSize(forBounds: room)
      size.height = min(size.height, maxHeight)
    }
    return CGSize(width: min(maxWidth, ceil(size.width) + 1), height: ceil(size.height))
  }
}

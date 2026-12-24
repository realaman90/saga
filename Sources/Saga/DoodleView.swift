import AppKit
import QuartzCore

// One ready-made character on the screen. It draws itself around Saga's eyes, makes its one small
// move and then stands still. Doodles.swift has the drawings, EyeFlight.swift brings the eyes.

/// How one character is to be drawn.
struct DoodleStyle {
  var paint = DoodlePaint()
  var mirrored = false
  var caption: String?
  var side: OverlayPlacement = .center
  var hat: DoodleDrawing?
  /// The thing it gives eyes, arms and legs, and the room above that thing.
  var wraps: (size: CGSize, above: CGFloat)?
}

final class DoodleView: NSView {
  static let padding: CGFloat = 12
  static let edge: CGFloat = 3

  private struct Shape {
    let body: CGPath?
    let fill: NSColor?
    let line: Pen.Stroke?
  }
  /// Two of Saga's eyes, from left to right, in this view.
  struct Eyes {
    let at: [CGPoint]
    /// Points for one unit of Resources/saga_face.json.
    let scale: CGFloat
    let gaze: CGPoint
    let mood: DoodleDrawing.Eyes.Mood?
    let line: CGFloat
  }
  private struct Group {
    let shapes: [Shape]
    let move: DoodleDrawing.Move?
    let pivot: CGPoint
    let eyes: Eyes?
    /// What is lower than this is hidden.
    let floor: CGFloat?
  }

  private let groups: [Group]
  private let drawing: CGRect
  private let unit: CGFloat
  private let mirrored: Bool
  /// It sits around the thing, not next to it.
  let wraps: Bool
  private let face: FaceBook
  private let reduceMotion: Bool
  private let stage = CALayer()
  private let edges = CALayer()
  private var masks: [CAShapeLayer] = []
  private var open: [CALayer] = []
  private var closed: [CALayer] = []
  /// Yellow eyes: Saga can see the screen. The eyes in the notch are away, so these say it.
  var amber = false { didSet { if amber != oldValue { tint() } } }

  var activeAnimationCount: Int { countLayerAnimations(layer) }
  /// Where the eyes that hopped out of the notch end up.
  var eyes: Eyes? { groups.lazy.compactMap(\.eyes).first }

  /// The drawing and its words. The words go where they don't come between it and the thing.
  static func room(size: CGFloat, tag: CGSize?, side: OverlayPlacement) -> CGSize {
    let drawn = size + padding * 2
    guard let tag else { return CGSize(width: ceil(drawn), height: ceil(drawn)) }
    let words = tag.height + 14
    // Next to something or on it, it keeps the same space above, so it still meets the middle.
    let twice = side == .left || side == .right || side == .center
    return CGSize(
      width: ceil(max(drawn, tag.width + 40)), height: ceil(drawn + words * (twice ? 2 : 1)))
  }

  /// The thing in the middle, with the same room on every side for arms, legs and words.
  static func room(around thing: CGSize, size: CGFloat, tag: CGSize?) -> CGSize {
    let reach = (Self.unit(size, on: thing) * 30 + padding) * 2
    return CGSize(
      width: ceil(max(thing.width + reach, (tag?.width ?? 0) + 40)),
      height: ceil(thing.height + reach + (tag.map { ($0.height + 6) * 2 } ?? 0)))
  }

  /// Small things get small eyes, and big pictures get eyes you can see.
  private static func unit(_ size: CGFloat, on thing: CGSize) -> CGFloat {
    let usual = size / 100
    let small = min(thing.width / 34, thing.height / 20)
    let big = min(usual * 2, min(thing.width, thing.height) / 160)
    return max(0.5, min(small, max(usual, big)))
  }

  init(
    _ doodle: DoodleDrawing, size: CGFloat, style: DoodleStyle = DoodleStyle(), face: FaceBook,
    reduceMotion: Bool
  ) {
    self.reduceMotion = reduceMotion
    self.face = face
    let mirrored = style.mirrored
    self.mirrored = mirrored
    wraps = style.wraps != nil
    let unit = style.wraps.map { Self.unit(size, on: $0.size) } ?? size / 100
    self.unit = unit
    let tag = style.caption.flatMap { $0.isEmpty ? nil : PaperTag($0) }
    let side = style.side
    let room: CGSize
    let drawing: CGRect
    if let wraps = style.wraps {
      room = Self.room(around: wraps.size, size: size, tag: tag?.frame.size)
      drawing = CGRect(
        x: (room.width - wraps.size.width) / 2, y: (room.height - wraps.size.height) / 2,
        width: wraps.size.width, height: wraps.size.height)
    } else {
      room = Self.room(size: size, tag: tag?.frame.size, side: side)
      let drawn = size + Self.padding * 2
      let words = tag.map { $0.frame.height + 14 } ?? 0
      let left: CGFloat
      switch side {
      case .left: left = room.width - drawn
      case .right: left = 0
      default: left = (room.width - drawn) / 2
      }
      let top = side == .bottom ? 0 : words
      drawing = CGRect(x: left, y: top, width: drawn, height: drawn)
        .insetBy(dx: Self.padding, dy: Self.padding)
    }
    self.drawing = drawing
    // Small ones keep a line you can see, big ones don't turn into a brush.
    let weight = unit * max(0.8, min(1.35, 1.2 / max(0.1, unit)))

    groups = doodle.parts.map { part in
      let pin = part.pin.map { style.wraps == nil ? $0 : Self.pin($0, part, style.wraps!, unit) }
      func place(_ p: CGPoint) -> CGPoint {
        guard let pin else {
          return CGPoint(
            x: drawing.minX + (mirrored ? 100 - p.x : p.x) * unit, y: drawing.minY + p.y * unit)
        }
        return CGPoint(
          x: drawing.minX + pin.x * drawing.width + p.x * unit,
          y: drawing.minY + pin.y * drawing.height + p.y * unit)
      }
      func shape(_ line: DoodleDrawing.Line, _ points: [CGPoint]) -> Shape {
        let body = CGMutablePath()
        body.addLines(between: points)
        body.closeSubpath()
        let stroke = line.ink.color(style.paint).map { color -> Pen.Stroke in
          let length = zip(points, points.dropFirst()).reduce(0) {
            $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y)
          }
          return Pen.Stroke(
            points: line.closed && !line.cornered ? Self.around(points, slip: unit * 0.7) : points,
            width: line.width * weight, color: color, edge: 0, from: line.closed ? 0.7 : 0.62,
            to: line.closed ? 0.6 : 0.5,
            // A short line is over before a hand can press harder or let go.
            sway: min(0.2, length / unit / 100 * 0.2))
        }
        return Shape(
          body: line.fill == .none ? nil : body, fill: line.fill.color(style.paint), line: stroke)
      }
      var shapes = part.lines.map { shape($0, $0.points.map(place)) }
      if let spot = part.hat, spot.count == 4, let hat = style.hat {
        let turn = spot[3] * .pi / 180
        for line in hat.parts.flatMap(\.lines) {
          shapes.append(
            shape(
              line,
              line.points.map { p in
                place(
                  CGPoint(
                    x: spot[0] + (p.x * cos(turn) - p.y * sin(turn)) * spot[2],
                    y: spot[1] + (p.x * sin(turn) + p.y * cos(turn)) * spot[2]))
              }))
        }
      }
      let eyes = part.eyes.map { eyes in
        Eyes(
          at: eyes.at.map(place).sorted { $0.x < $1.x }, scale: eyes.wide * unit / face.eye.width,
          gaze: CGPoint(x: mirrored ? -eyes.look.x : eyes.look.x, y: eyes.look.y), mood: eyes.mood,
          line: 1.7 * weight)
      }
      let pivot =
        part.move?.pivot.map { CGPoint(x: $0[0], y: $0[1]) }
        ?? (pin == nil ? CGPoint(x: 50, y: 50) : .zero)
      return Group(
        shapes: shapes, move: part.move, pivot: place(pivot), eyes: eyes,
        floor: part.behind == true ? drawing.minY + doodle.feet * unit : nil)
    }
    super.init(frame: CGRect(origin: .zero, size: room))
    wantsLayer = true
    layer?.masksToBounds = false
    guard let tag else { return }
    let half = tag.frame.height / 2
    let y: CGFloat
    if style.wraps != nil {
      y = drawing.maxY + unit * 20 + 8 + half
    } else {
      let below = side == .left || side == .right || side == .bottom || side == .center
      y = below ? drawing.maxY + Self.padding - 4 + half : 8 + half
    }
    tag.center(at: CGPoint(x: drawing.midX, y: y), in: bounds)
    addSubview(tag)
  }

  /// The eyes sit on top of the thing. At the top of the screen they look out of a big thing, and
  /// hang under a small one.
  private static func pin(
    _ pin: CGPoint, _ part: DoodleDrawing.Part, _ wraps: (size: CGSize, above: CGFloat),
    _ unit: CGFloat
  ) -> CGPoint {
    guard part.eyes != nil, wraps.above < 19 * unit else { return pin }
    let down = wraps.size.height > 60 * unit ? 20 * unit : wraps.size.height + 18 * unit
    return CGPoint(x: pin.x, y: down / max(1, wraps.size.height))
  }

  /// The whole head. The Mac finds a face from the forehead to the chin and leaves out the hair,
  /// the ears and a beard, so a character beside that sat on them.
  static func head(around face: CGRect) -> CGRect {
    CGRect(
      x: face.minX - face.width * 0.4, y: face.minY - face.height * 0.4, width: face.width * 1.8,
      height: face.height * 2)
  }

  /// Where it goes. Notes ask this too, so that they keep clear of it.
  static func place(
    _ doodle: DoodleDrawing, _ sketch: SketchOverlay, around target: CGRect, within screen: CGRect
  ) -> (target: CGRect, spot: DoodleSpot) {
    // Of something bigger than the screen, only what can be seen gets eyes.
    let seen = target.intersection(screen)
    var target = doodle.seat == .wrap && seen.width > 1 && seen.height > 1 ? seen : target
    if sketch.anchor.kind == .face, doodle.seat != .wrap { target = head(around: target) }
    let tag = sketch.caption.flatMap { $0.isEmpty ? nil : PaperTag.size(of: $0) }
    return (
      target,
      DoodleSpot(
        doodle, size: CGFloat(min(sketch.width, sketch.height)), tag: tag, anchor: sketch.anchor,
        around: target, within: screen)
    )
  }

  /// The drawing a sketch names, next to what it is about.
  static func seat(
    _ doodle: DoodleDrawing, _ sketch: SketchOverlay, book: DoodleBook, around target: CGRect,
    within screen: CGRect, reduceMotion: Bool
  ) -> (DoodleView, DoodleSpot) {
    let size = CGFloat(min(sketch.width, sketch.height))
    let (target, spot) = place(doodle, sketch, around: target, within: screen)
    let pen = Pen.ink(sketch.accent)
    let paint = sketch.name == .pet ? (sketch.pet ?? DoodlePet.saved)?.paint(pen) : nil
    let style = DoodleStyle(
      paint: paint ?? DoodlePaint(pen: pen), mirrored: spot.mirrored, caption: sketch.caption,
      side: spot.placement, hat: book.hat(on: DoodleBook.today()),
      wraps: doodle.seat == .wrap ? (target.size, target.minY - screen.minY) : nil)
    let view = DoodleView(doodle, size: size, style: style, face: book.face, reduceMotion: reduceMotion)
    return (view, spot)
  }

  required init?(coder: NSCoder) { nil }
  override var isFlipped: Bool { true }

  /// Once around and a little further, not quite on its own start. That is how a hand does it.
  private static func around(_ points: [CGPoint], slip: CGFloat) -> [CGPoint] {
    let more = points.dropFirst().prefix(7)
    return points
      + more.enumerated().map { i, p in
        let off = slip * CGFloat(i + 1) / CGFloat(more.count)
        return CGPoint(x: p.x + off * 0.6, y: p.y - off)
      }
  }

  // MARK: Drawing itself

  /// Draws itself around the eyes. `wait` is how long the eyes need to get here.
  func arrive(after wait: CFTimeInterval = 0) {
    guard let root = layer, stage.superlayer == nil else { return }
    stage.frame = bounds
    edges.frame = bounds
    edges.shadowColor = Pen.navy.cgColor
    edges.shadowOpacity = 0.28
    edges.shadowRadius = 3
    edges.shadowOffset = CGSize(width: 0, height: 1.5)
    stage.addSublayer(edges)
    root.insertSublayer(stage, at: 0)
    // Its words come with it.
    if wait > 0, !reduceMotion {
      for words in subviews { show(words.layer, "opacity", from: 0, at: CACurrentMediaTime() + wait) }
    }

    let now = CACurrentMediaTime() + (reduceMotion ? 0 : wait)
    let stagger = 0.03
    let trace: CFTimeInterval = 0.26
    var index = 0
    let count = groups.reduce(0) { $0 + $1.shapes.count }
    let landed = Double(max(0, count - 1)) * stagger + trace

    for group in groups {
      let back = CALayer()
      let front = CALayer()
      for (home, layer) in [(edges, back), (stage, front)] {
        layer.bounds = bounds
        layer.anchorPoint = CGPoint(x: group.pivot.x / bounds.width, y: group.pivot.y / bounds.height)
        layer.position = group.pivot
        if let floor = group.floor {
          let window = CALayer()
          window.frame = CGRect(x: 0, y: 0, width: bounds.width, height: floor)
          window.masksToBounds = true
          window.addSublayer(layer)
          home.addSublayer(window)
        } else {
          home.addSublayer(layer)
        }
        if let move = group.move, !reduceMotion { play(move, on: layer, at: now + landed) }
      }
      for shape in group.shapes {
        let start = now + Double(index) * stagger
        index += 1
        if let body = shape.body, let fill = shape.fill {
          let edge = MarkerView.shape(
            body, in: bounds, fill: .white, line: .white, width: Self.edge * 2)
          let paint = MarkerView.shape(body, in: bounds, fill: fill, line: nil, width: 0)
          back.addSublayer(edge)
          front.addSublayer(paint)
          show(edge, "opacity", from: 0, at: start, over: trace)
          show(paint, "opacity", from: 0, at: start, over: trace)
        }
        if let line = shape.line {
          for (home, color, extra) in [(back, NSColor.white, Self.edge), (front, line.color, 0)] {
            let ribbon = MarkerView.shape(
              line.ribbon, in: bounds, fill: color, line: color, width: 1 + extra * 2)
            let mask = MarkerView.shape(
              line.spine, in: bounds, fill: nil, line: .black, width: line.reach + extra * 2)
            ribbon.mask = mask
            masks.append(mask)
            home.addSublayer(ribbon)
            show(mask, "strokeEnd", from: 0, at: start, over: trace)
          }
        }
      }
      if let eyes = group.eyes { mount(eyes, back: back, front: front, at: now, landed: landed) }
    }
    tint()
  }

  private func show(
    _ layer: CALayer?, _ key: String, from: Double, at start: CFTimeInterval,
    over seconds: CFTimeInterval = 0.12
  ) {
    guard !reduceMotion, let layer else { return }
    let go = CABasicAnimation(keyPath: key)
    go.fromValue = from
    go.toValue = 1 - from
    go.duration = seconds
    go.beginTime = start
    go.fillMode = .backwards
    go.timingFunction = CAMediaTimingFunction(name: .easeOut)
    layer.add(go, forKey: key + (from == 0 ? "" : ".out"))
  }

  private func mount(_ eyes: Eyes, back: CALayer, front: CALayer, at start: CFTimeInterval, landed: Double) {
    let cut = FaceArt.cut(.left, face).size
    for at in eyes.at {
      let oval = Self.oval(eyes, at, face)
      let edge = MarkerView.shape(oval, in: bounds, fill: .white, line: .white, width: Self.edge * 2)
      let eye = CALayer()
      eye.bounds.size = CGSize(width: cut.width * eyes.scale, height: cut.height * eyes.scale)
      eye.position = at
      eye.contentsScale = 2
      eye.name = "eye"
      let line = MarkerView.shape(oval, in: bounds, fill: nil, line: Pen.coral, width: eyes.line)
      let arc = MarkerView.shape(
        Self.arc(eyes, at, face), in: bounds, fill: nil, line: Pen.navy, width: 8.5 * eyes.scale)
      back.addSublayer(edge)
      [eye, line, arc].forEach(front.addSublayer)
      // The eyes are here first, wide open. Everything else comes to them.
      [edge, eye].forEach { show($0, "opacity", from: 0, at: start, over: 0.02) }
      show(line, "opacity", from: 0, at: start, over: 0.2)
      open += [edge, eye, line]
      closed.append(arc)
      guard eyes.mood != nil, !amber else { continue }
      [edge, eye, line].forEach { show($0, "opacity", from: 1, at: start + landed, over: 0.08) }
      show(arc, "opacity", from: 0, at: start + landed, over: 0.08)
    }
  }

  /// Which eyes show, and their colour. While Saga sees the screen they stay open and yellow.
  private func tint() {
    guard let eyes else { return }
    let shut = eyes.mood != nil && !amber
    let look = FaceLook(pose: face.rest, amber: amber ? 1 : 0, gaze: eyes.gaze)
    let picture = NotchFaceView.picture(.left, look, face, scale: eyes.scale * 2.5)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for layer in open {
      if layer.name == "eye" { layer.contents = picture }
      layer.opacity = shut ? 0 : 1
    }
    closed.forEach { $0.opacity = shut ? 1 : 0 }
    CATransaction.commit()
    needsDisplay = true
  }

  /// The eyes are on their way home. Only the drawing is left.
  func letEyesGo() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for layer in open + closed {
      layer.removeAllAnimations()
      layer.opacity = 0
    }
    CATransaction.commit()
  }

  private static func oval(_ eyes: Eyes, _ at: CGPoint, _ face: FaceBook) -> CGPath {
    let size = CGSize(width: face.eye.width * eyes.scale, height: face.eye.height * eyes.scale)
    return CGPath(
      ellipseIn: CGRect(
        x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height),
      transform: nil)
  }

  /// Laughing eyes are the ones the notch has. Closed ones are the same, the other way up.
  private static func arc(_ eyes: Eyes, _ at: CGPoint, _ face: FaceBook) -> CGPath {
    var turn = CGAffineTransform(translationX: at.x, y: at.y)
      .scaledBy(x: eyes.scale, y: eyes.mood == .shut ? -eyes.scale : eyes.scale)
    return face.joy.copy(using: &turn) ?? face.joy
  }

  private func play(_ move: DoodleDrawing.Move, on layer: CALayer, at start: CFTimeInterval) {
    let side: Double = mirrored ? -1 : 1
    let scale = Double(unit)
    let tracks: [(String, [Double]?, Double)] = [
      ("transform.rotation.z", move.turn, .pi / 180 * side),
      ("transform.translation.x", move.x, scale * side),
      ("transform.translation.y", move.y, scale),
      ("transform.scale.x", move.wide, 1), ("transform.scale.y", move.tall, 1),
      ("opacity", move.seen, 1),
    ]
    for (key, values, factor) in tracks {
      guard let values, values.count > 1 else { continue }
      let go = CAKeyframeAnimation(keyPath: key)
      go.values = values.map { $0 * factor }
      go.duration = move.seconds
      go.beginTime = start + (move.wait ?? 0)
      go.fillMode = .backwards
      go.timingFunctions = values.dropFirst().map { _ in
        CAMediaTimingFunction(name: .easeInEaseOut)
      }
      if move.loop == true { go.repeatCount = .infinity }
      layer.add(go, forKey: key)
    }
  }

  /// The ink runs off along its own lines. The colour goes with the panel's fade.
  @discardableResult
  func wipeInk() -> CFTimeInterval {
    for mask in masks {
      let wipe = CABasicAnimation(keyPath: "strokeStart")
      wipe.fromValue = 0
      wipe.toValue = 1
      wipe.duration = Pen.wipe
      wipe.fillMode = .forwards
      wipe.isRemovedOnCompletion = false
      mask.add(wipe, forKey: "wipe")
    }
    return Pen.wipe
  }

  // MARK: Pictures

  /// Pictures and tests have no visible window, so the finished drawing is painted here.
  override func draw(_ dirtyRect: NSRect) {
    guard window?.isVisible != true, let ctx = NSGraphicsContext.current?.cgContext else { return }
    paint(in: ctx)
  }

  /// `moment` is the time since the drawing landed. Nil is the drawing at rest.
  func paint(in ctx: CGContext, moment: Double? = nil) {
    ctx.saveGState()
    defer { ctx.restoreGState() }
    ctx.setLineJoin(.round)
    ctx.setLineCap(.round)
    let shut = eyes?.mood != nil && !amber
    func each(_ body: (Shape) -> Void, _ look: (Eyes) -> Void) {
      for group in groups {
        ctx.saveGState()
        if let floor = group.floor {
          ctx.clip(to: CGRect(x: 0, y: 0, width: bounds.width, height: floor))
        }
        if let moment, let move = group.move { pose(move, at: moment, about: group.pivot, in: ctx) }
        group.shapes.forEach(body)
        group.eyes.map(look)
        ctx.restoreGState()
      }
    }
    ctx.saveGState()
    ctx.setShadow(
      offset: CGSize(width: 0, height: -1.5), blur: 6, color: Pen.navy.withAlphaComponent(0.28).cgColor)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setFillColor(.white)
    ctx.setStrokeColor(.white)
    each { shape in
      if let body = shape.body {
        ctx.setLineWidth(Self.edge * 2)
        ctx.addPath(body)
        ctx.drawPath(using: .fillStroke)
      }
      if let line = shape.line {
        ctx.setLineWidth(1 + Self.edge * 2)
        ctx.addPath(line.ribbon)
        ctx.drawPath(using: .fillStroke)
      }
    } _: { eyes in
      guard !shut else { return }
      ctx.setLineWidth(Self.edge * 2)
      for at in eyes.at {
        ctx.addPath(Self.oval(eyes, at, face))
        ctx.drawPath(using: .fillStroke)
      }
    }
    ctx.endTransparencyLayer()
    ctx.restoreGState()
    each { shape in
      if let body = shape.body, let fill = shape.fill {
        ctx.setFillColor(fill.cgColor)
        ctx.addPath(body)
        ctx.fillPath()
      }
      if let line = shape.line {
        ctx.setFillColor(line.color.cgColor)
        ctx.setStrokeColor(line.color.cgColor)
        ctx.setLineWidth(1)
        ctx.addPath(line.ribbon)
        ctx.drawPath(using: .fillStroke)
      }
    } _: { eyes in
      for at in eyes.at {
        if shut {
          ctx.setStrokeColor(Pen.navy.cgColor)
          ctx.setLineWidth(8.5 * eyes.scale)
          ctx.addPath(Self.arc(eyes, at, face))
          ctx.strokePath()
          continue
        }
        ctx.saveGState()
        ctx.translateBy(x: at.x, y: at.y)
        ctx.scaleBy(x: eyes.scale, y: eyes.scale)
        ctx.translateBy(x: -face.eyes[0].x, y: -face.eyes[0].y)
        FaceArt.draw(
          .left, FaceLook(pose: face.rest, amber: amber ? 1 : 0, gaze: eyes.gaze), face, in: ctx)
        ctx.restoreGState()
        ctx.setStrokeColor(Pen.coral.cgColor)
        ctx.setLineWidth(eyes.line)
        ctx.addPath(Self.oval(eyes, at, face))
        ctx.strokePath()
      }
    }
  }

  private func pose(_ move: DoodleDrawing.Move, at moment: Double, about pivot: CGPoint, in ctx: CGContext) {
    let side: Double = mirrored ? -1 : 1
    var t = (moment - (move.wait ?? 0)) / move.seconds
    t = move.loop == true && t > 0 ? t.truncatingRemainder(dividingBy: 1) : min(1, max(0, t))
    func now(_ values: [Double]?, _ rest: Double) -> CGFloat {
      guard let values, values.count > 1 else { return CGFloat(rest) }
      let at = t * Double(values.count - 1)
      let i = min(values.count - 2, Int(at))
      let u = at - Double(i)
      let eased = u * u * (3 - 2 * u)
      return CGFloat(values[i] + (values[i + 1] - values[i]) * eased)
    }
    ctx.translateBy(
      x: pivot.x + now(move.x, 0) * unit * CGFloat(side), y: pivot.y + now(move.y, 0) * unit)
    ctx.rotate(by: now(move.turn, 0) * .pi / 180 * CGFloat(side))
    ctx.scaleBy(x: now(move.wide, 1), y: now(move.tall, 1))
    ctx.translateBy(x: -pivot.x, y: -pivot.y)
    ctx.setAlpha(now(move.seen, 1))
  }
}

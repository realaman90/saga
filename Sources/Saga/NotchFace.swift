import AppKit
import QuartzCore

/// Where Saga's face sits in the Mac's notch. To try another one, quit Saga and run
/// `defaults write com.realaman90.saga notchFace beside`. `off` brings back the logo.
enum NotchFaceStyle: String, CaseIterable {
  /// One eye in each ear. The camera is the nose.
  case around
  /// A small whole face in the right ear.
  case beside
  case off

  static var chosen: Self {
    UserDefaults.standard.string(forKey: "notchFace").flatMap(Self.init) ?? .around
  }
}

/// The places of both eyes and the mouth, in points from the top left of the notch.
struct FaceSpot: Equatable {
  var scale: CGFloat
  var left: CGPoint
  var right: CGPoint
  var mouth: CGPoint
  var showsMouth = true
  /// A whole face tilts and hops as one. Eyes apart only move up and down.
  var together = true
  /// Little stars round the face when something is done. They need room that the ears don't have.
  var starry = true

  static func whole(at center: CGPoint, scale k: CGFloat) -> Self {
    Self(
      scale: k,
      left: CGPoint(x: center.x - 23 * k, y: center.y - 14 * k),
      right: CGPoint(x: center.x + 23 * k, y: center.y - 14 * k),
      mouth: CGPoint(x: center.x, y: center.y + 28 * k))
  }

  /// Nothing may sit behind the camera, so the mouth shows only below it.
  /// Listening eyes lift a little, and the red ring needs room round its eye.
  static func around(
    width: CGFloat, notchHeight: CGFloat, ear: CGFloat, showsMouth: Bool, ringed: Bool = false
  ) -> Self {
    let eyes = notchHeight / 2 + (showsMouth ? 1.5 : 0)
    return Self(
      scale: ringed ? min(0.5, (notchHeight - 3) / 66) : 0.5, left: CGPoint(x: ear / 2, y: eyes),
      right: CGPoint(x: width - ear / 2, y: eyes),
      mouth: CGPoint(x: width / 2, y: notchHeight + 11), showsMouth: showsMouth, together: false,
      starry: false)
  }
}

/// The face as the website's drawing script wrote it: shapes, resting values and how each mood moves.
/// The website's Rive file comes from the same place, so both stay one character.
final class FaceBook {
  struct Key: Decodable {
    let frame: CGFloat
    let value: CGFloat
    let ease: String
    init(from decoder: Decoder) throws {
      var row = try decoder.unkeyedContainer()
      frame = try row.decode(CGFloat.self)
      value = try row.decode(CGFloat.self)
      ease = try row.decode(String.self)
    }
  }
  private struct Mood: Decodable {
    let frames: CGFloat
    let loop: Bool
    let tracks: [String: [Key]]
  }
  private struct Spark: Decodable {
    let turn: CGFloat
    let colour: String
  }
  private struct Page: Decodable {
    let pivot: [CGFloat], eyes: [[CGFloat]], eye: [CGFloat], hollow: [CGFloat], pupil: [CGFloat]
    let glint: [CGFloat], joy: [[CGFloat]], ring: [[CGFloat]], ink: String, points: Int
    let sparks: [Spark], ease: [String: [CGFloat]], rest: [String: CGFloat]
    let moods: [String: Mood], colours: [String: [String: String]]
  }
  struct Timeline {
    let frames: CGFloat
    let loop: Bool
    let tracks: [(slot: Int, keys: [Key])]
  }

  let pivot: CGPoint
  let eyes: [CGPoint]
  let eye: CGSize, hollow: CGSize, pupil: CGSize
  let glint: CGRect
  let joy: CGPath, ring: CGPath
  let ringLength: CGFloat
  let ink: CGColor
  let points: Int
  let sparks: [(turn: CGFloat, colour: CGColor)]
  let rest: [CGFloat]
  let blue: [SIMD4<Double>], amber: [SIMD4<Double>]
  private let slots: [String: Int]
  private let moods: [String: Timeline]
  private let ease: [String: [CGFloat]]

  /// The five colours that change when Saga can see the screen.
  static let tints = ["eyeTopL", "eyeEndL", "ribA", "ribB", "ribC"]

  @MainActor static let bundled: FaceBook? = Bundle.main.url(
    forResource: "saga_face", withExtension: "json"
  ).flatMap { try? Data(contentsOf: $0) }.flatMap(FaceBook.init)

  /// Nil for anything incomplete, so a damaged file shows the logo and never half a face.
  init?(_ data: Data) {
    guard let page = try? JSONDecoder().decode(Page.self, from: data),
      page.pivot.count == 2, page.eyes.count == 2, page.eyes.allSatisfy({ $0.count == 2 }),
      page.eye.count == 2, page.hollow.count == 2, page.pupil.count == 2, page.glint.count == 3,
      page.points > 1, page.joy.count > 1, page.ring.count > 1,
      (page.joy + page.ring).allSatisfy({ $0.count == 4 }),
      page.ease.values.allSatisfy({ $0.count == 4 })
    else { return nil }
    let names = page.rest.keys.sorted()
    let slots = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0) })
    var needed = ["face.x", "face.y", "face.turn", "face.wide", "face.tall", "ring.seen"]
    needed.append("ringTrim.drawn")
    for side in ["L", "R"] {
      needed += ["pup\(side).x", "pup\(side).y", "pup\(side).wide", "pup\(side).tall"]
      needed += ["white\(side).seen", "joy\(side).seen", "eye\(side).wide", "eye\(side).tall"]
    }
    for i in 0..<page.points { needed += ["x", "y", "turn", "reach"].map { "v\(i).\($0)" } }
    for i in page.sparks.indices { needed += ["x", "y", "wide", "seen"].map { "sp\(i).\($0)" } }
    guard needed.allSatisfy({ slots[$0] != nil }) else { return nil }
    var moods = [String: Timeline]()
    for (name, mood) in page.moods {
      var tracks = [(slot: Int, keys: [Key])]()
      for (part, keys) in mood.tracks {
        guard let slot = slots[part], !keys.isEmpty,
          zip(keys, keys.dropFirst()).allSatisfy({ $0.frame <= $1.frame }),
          keys.allSatisfy({ ["lin", "hold"].contains($0.ease) || page.ease[$0.ease] != nil })
        else { return nil }
        tracks.append((slot, keys))
      }
      guard mood.frames > 0 else { return nil }
      moods[name] = Timeline(frames: mood.frames, loop: mood.loop, tracks: tracks)
    }
    guard
      ["idle", "quiet", "loud", "thinking", "pointing", "confirm"].allSatisfy({ moods[$0] != nil })
    else { return nil }
    func tints(_ name: String) -> [SIMD4<Double>]? {
      let found = Self.tints.compactMap { page.colours[name]?[$0].flatMap(Self.colour) }
      return found.count == Self.tints.count ? found : nil
    }
    let sparks = page.sparks.compactMap { spark in
      Self.colour(spark.colour).map { (turn: spark.turn, colour: Self.cg($0)) }
    }
    guard let blue = tints("blue"), let amber = tints("amber"), let ink = Self.colour(page.ink),
      sparks.count == page.sparks.count
    else { return nil }
    pivot = CGPoint(x: page.pivot[0], y: page.pivot[1])
    eyes = page.eyes.map { CGPoint(x: $0[0], y: $0[1]) }
    eye = CGSize(width: page.eye[0], height: page.eye[1])
    hollow = CGSize(width: page.hollow[0], height: page.hollow[1])
    pupil = CGSize(width: page.pupil[0], height: page.pupil[1])
    let g = page.glint[0]
    glint = CGRect(x: page.glint[1] - g / 2, y: page.glint[2] - g / 2, width: g, height: g)
    joy = Self.curve(page.joy.map { ($0[0], $0[1], $0[2], $0[3]) })
    let ring = Self.curve(page.ring.map { ($0[0], $0[1], $0[2], $0[3]) })
    self.ring = ring
    ringLength = Self.length(ring)
    self.ink = Self.cg(ink)
    points = page.points
    self.sparks = sparks
    rest = names.map { page.rest[$0]! }
    self.blue = blue
    self.amber = amber
    self.slots = slots
    self.moods = moods
    ease = page.ease
  }

  func slot(_ name: String) -> Int { slots[name]! }
  func timeline(_ name: String) -> Timeline { moods[name]! }

  /// Every value of a mood at one frame. Whatever the mood leaves out stays at rest.
  func pose(_ mood: String, at frame: CGFloat) -> [CGFloat] {
    let line = moods[mood]!
    let f =
      line.loop ? frame.truncatingRemainder(dividingBy: line.frames) : min(frame, line.frames)
    var out = rest
    for (slot, keys) in line.tracks { out[slot] = value(of: keys, at: max(0, f)) }
    return out
  }

  private func value(of keys: [Key], at f: CGFloat) -> CGFloat {
    guard let next = keys.firstIndex(where: { $0.frame > f }) else { return keys[keys.count - 1].value }
    guard next > 0 else { return keys[0].value }
    let a = keys[next - 1]
    let b = keys[next]
    if a.ease == "hold" { return a.value }
    let t = (f - a.frame) / (b.frame - a.frame)
    return a.value + (b.value - a.value) * (ease[a.ease].map { Self.bend(t, $0) } ?? t)
  }

  /// A CSS-style cubic curve: how far along the value is after `t` of the time.
  static func bend(_ t: CGFloat, _ c: [CGFloat]) -> CGFloat {
    func along(_ u: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
      let v = 1 - u
      return 3 * v * v * u * a + 3 * v * u * u * b + u * u * u
    }
    var low: CGFloat = 0
    var high: CGFloat = 1
    for _ in 0..<18 {
      let mid = (low + high) / 2
      if along(mid, c[0], c[2]) < t { low = mid } else { high = mid }
    }
    return along((low + high) / 2, c[1], c[3])
  }

  /// A smooth line through points that each carry one straight handle.
  static func curve(_ p: [(x: CGFloat, y: CGFloat, turn: CGFloat, reach: CGFloat)]) -> CGPath {
    let path = CGMutablePath()
    func handle(_ i: Int, _ way: CGFloat) -> CGPoint {
      CGPoint(x: p[i].x + way * p[i].reach * cos(p[i].turn), y: p[i].y + way * p[i].reach * sin(p[i].turn))
    }
    path.move(to: CGPoint(x: p[0].x, y: p[0].y))
    for i in 1..<p.count {
      path.addCurve(
        to: CGPoint(x: p[i].x, y: p[i].y), control1: handle(i - 1, 1), control2: handle(i, -1))
    }
    return path
  }

  private static func length(_ path: CGPath) -> CGFloat {
    var total: CGFloat = 0
    var last = CGPoint.zero
    path.applyWithBlock { item in
      let e = item.pointee
      switch e.type {
      case .moveToPoint: last = e.points[0]
      case .addCurveToPoint:
        let (a, b, c, d) = (last, e.points[0], e.points[1], e.points[2])
        var here = a
        for i in 1...24 {
          let t = CGFloat(i) / 24
          let v = 1 - t
          let x = v * v * v * a.x + 3 * v * v * t * b.x + 3 * v * t * t * c.x + t * t * t * d.x
          let y = v * v * v * a.y + 3 * v * v * t * b.y + 3 * v * t * t * c.y + t * t * t * d.y
          total += hypot(x - here.x, y - here.y)
          here = CGPoint(x: x, y: y)
        }
        last = d
      default: break
      }
    }
    return total
  }

  private static func colour(_ hex: String) -> SIMD4<Double>? {
    guard hex.count == 8, let n = UInt32(hex, radix: 16) else { return nil }
    return SIMD4(
      Double(n >> 16 & 255) / 255, Double(n >> 8 & 255) / 255, Double(n & 255) / 255,
      Double(n >> 24 & 255) / 255)
  }
  static func cg(_ c: SIMD4<Double>) -> CGColor {
    CGColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: c.w)
  }
}

/// What the face shows at one moment.
struct FaceLook: Equatable {
  var pose: [CGFloat]
  /// 0 is blue, 1 is yellow: Saga can see the screen.
  var amber: CGFloat = 0
  /// 1 is hidden from screen sharing.
  var hidden: CGFloat = 0
  var gaze = CGPoint(x: 0, y: 0.25)
}

/// Turns moods into looks over time. It has no clock of its own, so tests can play it by hand.
struct FaceMotion {
  let book: FaceBook
  private(set) var mood = NotchMotionState.idle
  var level: CGFloat = 0
  /// The mouth keeps showing the voice while the eyes do something else.
  var voiced = false
  var amber = false
  var hidden = false
  var gaze = CGPoint(x: 0, y: 0.25)
  private(set) var look: FaceLook
  /// False once the next frame would look the same as this one.
  private(set) var moving = false
  private var loudness: CGFloat = 0
  private var began: TimeInterval = 0
  private var last: TimeInterval?
  private var from: [CGFloat]?

  init(_ book: FaceBook) {
    self.book = book
    look = FaceLook(pose: book.rest)
  }

  mutating func show(_ mood: NotchMotionState, at now: TimeInterval) {
    guard mood != self.mood else { return }
    self.mood = mood
    from = look.pose
    began = now
    moving = true
  }

  private func pose(at frame: CGFloat) -> [CGFloat] {
    func voice() -> [CGFloat] {
      let quiet = book.pose("quiet", at: frame)
      let loud = book.pose("loud", at: frame)
      return zip(quiet, loud).map { $0 + ($1 - $0) * loudness }
    }
    switch mood {
    case .listening: return voice()
    case .idle, .thinking, .confirm, .pointing:
      var pose = book.pose(mood.rawValue, at: frame)
      guard voiced, mood != .confirm else { return pose }
      let mouth = voice()
      for i in 0..<book.points {
        for key in ["x", "y", "turn", "reach"] {
          let slot = book.slot("v\(i).\(key)")
          pose[slot] = mouth[slot]
        }
      }
      return pose
    }
  }

  mutating func advance(to now: TimeInterval, still: Bool) {
    let line = book.timeline(mood == .listening ? "quiet" : mood.rawValue)
    if still {
      // Less motion: the end of a movement that ends, and one fixed moment of one that repeats.
      loudness = 0.45
      look = FaceLook(
        pose: pose(at: line.loop ? line.frames / 4 : line.frames), amber: amber ? 1 : 0, hidden: hidden ? 1 : 0,
        gaze: gaze)
      from = nil
      last = nil
      moving = false
      return
    }
    let step = min(0.1, max(0, now - (last ?? now)))
    last = now
    let frame = max(0, now - began) * 60
    loudness += (level - loudness) * min(1, step * 18)
    var pose = pose(at: frame)
    let mix = min(1, max(0, now - began) / (mood == .confirm ? 0.11 : 0.24))
    if let from {
      if mix < 1 {
        for i in pose.indices { pose[i] = from[i] + (pose[i] - from[i]) * mix }
      } else {
        self.from = nil
      }
    }
    func slide(_ value: CGFloat, to end: CGFloat, over seconds: Double) -> CGFloat {
      let by = step / seconds
      return abs(end - value) <= by ? end : value + (end > value ? by : -by)
    }
    var next = look
    next.pose = pose
    next.amber = slide(look.amber, to: amber ? 1 : 0, over: 0.3)
    next.hidden = slide(look.hidden, to: hidden ? 1 : 0, over: 0.26)
    let ease = 1 - pow(0.85, step * 60)
    next.gaze.x += (gaze.x - look.gaze.x) * ease
    next.gaze.y += (gaze.y - look.gaze.y) * ease
    if hypot(gaze.x - next.gaze.x, gaze.y - next.gaze.y) < 0.01 { next.gaze = gaze }
    look = next
    moving =
      from != nil || line.loop || voiced || frame < line.frames && mood != .idle
      || look.amber != (amber ? 1 : 0) || look.hidden != (hidden ? 1 : 0) || look.gaze != gaze
    if !moving { last = nil }
  }

  /// Something other than the mood changed.
  mutating func wake() { moving = true }
}

/// Draws one part of the face. Shapes are measured from the top left of a 140 by 100 card.
enum FaceArt {
  enum Part: Int, CaseIterable { case left, right, mouth, sparks }

  /// The piece of the card a part may use.
  static func cut(_ part: Part, _ book: FaceBook) -> CGRect {
    switch part {
    case .left: return CGRect(x: book.eyes[0].x - 26, y: book.eyes[0].y - 30, width: 52, height: 60)
    case .right: return CGRect(x: book.eyes[1].x - 34, y: book.eyes[1].y - 38, width: 68, height: 76)
    case .mouth: return CGRect(x: book.pivot.x - 42, y: 82 - 24, width: 84, height: 48)
    case .sparks: return CGRect(x: book.pivot.x - 84, y: book.pivot.y - 70, width: 168, height: 124)
    }
  }

  static func draw(_ part: Part, _ look: FaceLook, _ book: FaceBook, in ctx: CGContext) {
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    func v(_ name: String) -> CGFloat { look.pose[book.slot(name)] }
    func tint(_ i: Int) -> CGColor {
      let a = Double(look.amber)
      return FaceBook.cg(book.blue[i] + (book.amber[i] - book.blue[i]) * a)
    }
    func fade(_ alpha: CGFloat, _ body: () -> Void) {
      guard alpha > 0.004 else { return }
      ctx.saveGState()
      ctx.setAlpha(min(1, alpha))
      body()
      ctx.restoreGState()
    }
    func oval(_ size: CGSize) -> CGRect {
      CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
    }
    switch part {
    case .left, .right:
      let side = part == .left ? "L" : "R"
      let middle = book.eyes[part.rawValue]
      ctx.saveGState()
      defer { ctx.restoreGState() }
      ctx.translateBy(x: middle.x, y: middle.y)
      ctx.scaleBy(x: v("eye\(side).wide"), y: v("eye\(side).tall"))
      if v("white\(side).seen") > 0.5 {
        fade(1 - look.hidden) {
          ctx.addEllipse(in: oval(book.eye))
          ctx.clip()
          shade(ctx, [tint(0), tint(1)], from: CGPoint(x: 0, y: -8), to: CGPoint(x: 0, y: 23))
        }
        fade(look.hidden) {
          // Hidden from sharing and seeing the screen at once: dashed and yellow.
          let white = SIMD4<Double>(repeating: 1)
          ctx.setStrokeColor(
            FaceBook.cg(white + (book.amber[1] - white) * Double(look.amber)))
          ctx.setLineWidth(4)
          ctx.setLineDash(phase: 0, lengths: [8, 9])
          ctx.strokeEllipse(in: oval(book.hollow))
        }
        ctx.saveGState()
        if look.hidden < 0.5 {
          ctx.addEllipse(in: oval(book.eye))
          ctx.clip()
        }
        ctx.translateBy(
          x: look.gaze.x * 6 + v("pup\(side).x"), y: 0.5 + look.gaze.y * 6.5 + v("pup\(side).y"))
        ctx.scaleBy(x: v("pup\(side).wide"), y: v("pup\(side).tall"))
        let dark = SIMD4(0.02, 0.031, 0.059, 1.0)
        ctx.setFillColor(FaceBook.cg(dark + (SIMD4(repeating: 1) - dark) * Double(look.hidden)))
        ctx.fillEllipse(in: oval(book.pupil))
        ctx.setFillColor(.white)
        ctx.fillEllipse(in: book.glint)
        ctx.restoreGState()
      }
      fade(v("joy\(side).seen")) {
        ctx.addPath(book.joy)
        // Still yellow while Saga sees the screen.
        let white = SIMD4<Double>(repeating: 1)
        ctx.setStrokeColor(FaceBook.cg(white + (book.amber[1] - white) * Double(look.amber)))
        ctx.setLineWidth(9)
        ctx.strokePath()
      }
      if part == .right, v("ringTrim.drawn") > 0.01 {
        fade(v("ring.seen")) {
          ctx.addPath(book.ring)
          ctx.setStrokeColor(book.ink)
          ctx.setLineWidth(6)
          if v("ringTrim.drawn") < 1 {
            ctx.setLineDash(
              phase: 0, lengths: [book.ringLength * v("ringTrim.drawn"), book.ringLength * 2])
          }
          ctx.strokePath()
        }
      }
    case .mouth:
      fade(1 - 0.55 * look.hidden) {
        ctx.translateBy(x: book.pivot.x, y: book.pivot.y)
        ctx.addPath(
          FaceBook.curve(
            (0..<book.points).map { i in
              (v("v\(i).x"), v("v\(i).y"), v("v\(i).turn"), v("v\(i).reach"))
            }))
        ctx.setLineWidth(8)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        shade(
          ctx, [tint(2), tint(3), tint(4)], from: CGPoint(x: -28, y: 0), to: CGPoint(x: 28, y: 0))
      }
    case .sparks:
      for (i, spark) in book.sparks.enumerated() {
        fade(v("sp\(i).seen")) {
          ctx.translateBy(x: v("sp\(i).x"), y: v("sp\(i).y"))
          ctx.scaleBy(x: v("sp\(i).wide"), y: v("sp\(i).wide"))
          ctx.rotate(by: spark.turn)
          for n in 0..<8 {
            let far: CGFloat = n % 2 == 0 ? 7.5 : 3.15
            let turn = CGFloat(n) * .pi / 4 - .pi / 2
            let p = CGPoint(x: far * cos(turn), y: far * sin(turn))
            if n == 0 { ctx.move(to: p) } else { ctx.addLine(to: p) }
          }
          ctx.closePath()
          ctx.setFillColor(spark.colour)
          ctx.fillPath()
        }
      }
    }
  }

  private static func shade(_ ctx: CGContext, _ colours: [CGColor], from: CGPoint, to: CGPoint) {
    guard
      let fill = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours as CFArray,
        locations: nil)
    else { return }
    ctx.drawLinearGradient(
      fill, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  }

  /// How the whole face leans, hops and squashes, as seen from the middle of one part.
  static func lean(_ part: Part, _ look: FaceLook, _ book: FaceBook, together: Bool)
    -> CGAffineTransform
  {
    func v(_ name: String) -> CGFloat { look.pose[book.slot(name)] }
    let shift = CGPoint(x: v("face.x") - book.pivot.x, y: v("face.y") - book.pivot.y)
    guard together, part != .sparks else {
      let still = part == .sparks
      return CGAffineTransform(translationX: still ? 0 : shift.x, y: still ? 0 : shift.y)
        .scaledBy(x: still ? 1 : v("face.wide"), y: still ? 1 : v("face.tall"))
    }
    let cut = cut(part, book)
    let away = CGPoint(x: cut.midX - book.pivot.x, y: cut.midY - book.pivot.y)
    return CGAffineTransform(translationX: shift.x - away.x, y: shift.y - away.y)
      .rotated(by: v("face.turn"))
      .scaledBy(x: v("face.wide"), y: v("face.tall"))
      .translatedBy(x: away.x, y: away.y)
  }
}

/// The face itself: two eyes, a mouth and a few stars, each on its own small layer.
@MainActor final class NotchFaceView: NSView {
  let book: FaceBook
  private(set) var motion: FaceMotion
  private(set) var spot: FaceSpot?
  var reduceMotionOverride: Bool? {
    didSet { redraw() }
  }
  /// A character on the screen has the eyes, so the notch is empty until they come home.
  var eyesAway = false {
    didSet { if eyesAway != oldValue { showEyes() } }
  }
  /// How many times the face was drawn. It must stand still while Saga rests.
  private(set) var frames = 0
  private var slots = [CALayer]()
  private var art = [CALayer]()
  private var drawn: FaceLook?
  private var link: CADisplayLink?
  private var placedIn = CGSize.zero
  private var tidy: Task<Void, Never>?

  private var still: Bool {
    reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }
  var isMoving: Bool { motion.moving && !still }

  init(_ book: FaceBook, frame: NSRect = .zero) {
    self.book = book
    motion = FaceMotion(book)
    super.init(frame: frame)
    wantsLayer = true
    layer?.masksToBounds = true
    for part in FaceArt.Part.allCases {
      let slot = CALayer()
      let piece = CALayer()
      piece.bounds.size = FaceArt.cut(part, book).size
      slot.addSublayer(piece)
      slot.opacity = 0
      layer?.addSublayer(slot)
      slots.append(slot)
      art.append(piece)
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
    setAccessibilityLabel("Saga")
  }
  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(
    _ mood: NotchMotionState, level: CGFloat, voiced: Bool, amber: Bool, hidden: Bool, gaze: CGPoint
  ) {
    let same =
      mood == motion.mood && voiced == motion.voiced && amber == motion.amber
      && hidden == motion.hidden && gaze == motion.gaze
    motion.level = level
    guard !same || drawn == nil else { return }
    motion.voiced = voiced
    motion.amber = amber
    motion.hidden = hidden
    motion.gaze = gaze
    motion.wake()
    motion.show(mood, at: CACurrentMediaTime())
    let doing =
      switch mood == .idle && voiced ? "listening" : mood.rawValue {
      case "listening":
        amber ? translated("Saga, listening, sees your screen") : translated("Saga, listening")
      case "thinking": amber ? translated("Saga, working, sees your screen") : translated("Saga, working")
      case "pointing":
        amber ? translated("Saga, pointing, sees your screen") : translated("Saga, pointing")
      default: amber ? translated("Saga, sees your screen") : "Saga"
      }
    setAccessibilityLabel(doing)
    redraw()
  }

  func place(_ next: FaceSpot, animated: Bool) {
    let glide = animated && !still && spot != nil && window != nil
    guard next != spot || placedIn != bounds.size else { return }
    let first = spot
    spot = next
    placedIn = bounds.size
    let sharp = first?.scale != next.scale
    let middle = CGPoint(
      x: (next.left.x + next.right.x) / 2,
      y: next.left.y + (book.pivot.y - book.eyes[0].y) * next.scale)
    let cut = FaceArt.cut(.sparks, book)
    let stars = CGPoint(
      x: middle.x + (cut.midX - book.pivot.x) * next.scale,
      y: middle.y + (cut.midY - book.pivot.y) * next.scale)
    for (i, at) in [next.left, next.right, next.mouth, stars].enumerated() {
      let slot = slots[i]
      let seen = seen(i, next)
      let position = CGPoint(x: at.x, y: bounds.height - at.y)
      let size = CATransform3DMakeScale(next.scale, next.scale, 1)
      if glide {
        let now = slot.presentation() ?? slot
        for (path, old, new): (String, Any, Any) in [
          ("position", NSValue(point: now.position), NSValue(point: position)),
          ("transform", NSValue(caTransform3D: now.transform), NSValue(caTransform3D: size)),
        ] {
          let spring = GlassNotch.makeSpringAnimation(
            keyPath: path, from: old, to: new, damping: 28, stiffness: 300, mass: 1)
          slot.add(spring, forKey: path)
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = now.opacity
        fade.toValue = seen
        fade.duration = 0.18
        slot.add(fade, forKey: "opacity")
      } else {
        slot.removeAllAnimations()
      }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      slot.position = position
      slot.transform = size
      slot.opacity = seen
      CATransaction.commit()
    }
    if glide {
      // Finished springs can stay on their layers. At rest there should be nothing left at all.
      tidy?.cancel()
      tidy = Task { [weak self] in
        do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
        guard !Task.isCancelled else { return }
        self?.slots.forEach { $0.removeAllAnimations() }
      }
    }
    if sharp { drawn = nil }
    redraw()
  }

  /// Which parts show there. A small face in one place leaves as a whole.
  private func seen(_ i: Int, _ spot: FaceSpot) -> Float {
    if eyesAway, i < 2 || spot.together { return 0 }
    return i == 2 && !spot.showsMouth || i == 3 && !spot.starry ? 0 : 1
  }

  private func showEyes() {
    guard let spot else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for (i, slot) in slots.enumerated() {
      slot.removeAnimation(forKey: "opacity")
      slot.opacity = seen(i, spot)
    }
    CATransaction.commit()
    guard !eyesAway, !still, window != nil else { return }
    // They land, and blink once.
    for slot in slots.prefix(2) {
      let blink = CAKeyframeAnimation(keyPath: "transform.scale.y")
      blink.values = [spot.scale, spot.scale * 0.35, spot.scale * 1.08, spot.scale]
      blink.duration = 0.26
      slot.add(blink, forKey: "blink")
    }
  }

  /// Both eyes on the screen, in AppKit's own coordinates. Nil while the notch can't be seen.
  func eyesOnScreen() -> EyeFlight.Spot? {
    guard let spot, let window, window.isVisible, window.alphaValue > 0.5, !isHiddenOrHasHiddenAncestor
    else { return nil }
    return EyeFlight.Spot(
      at: [spot.left, spot.right].map {
        window.convertPoint(toScreen: convert(CGPoint(x: $0.x, y: bounds.height - $0.y), to: nil))
      }, scale: spot.scale)
  }

  override func layout() {
    super.layout()
    if let spot, placedIn != bounds.size { place(spot, animated: false) }
  }
  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    drawn = nil
    redraw()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    link?.invalidate()
    link = nil
    redraw()
  }

  /// "Less motion" was switched on or off while the face was moving.
  func motionSettingChanged() {
    if still { slots.forEach { $0.removeAllAnimations() } }
    motion.wake()
    redraw()
  }

  private func redraw() {
    step(at: CACurrentMediaTime())
    guard isMoving, window != nil else { return stop() }
    guard link == nil else { return }
    let link = displayLink(target: self, selector: #selector(tick))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
    link.add(to: .main, forMode: .common)
    self.link = link
  }
  private func stop() {
    link?.invalidate()
    link = nil
  }
  @objc private func tick(_ link: CADisplayLink) {
    // A voice can stay on for minutes. Half the frames are enough for a wave this small.
    let calm = motion.mood == .listening || motion.voiced && motion.mood == .idle
    let rate: Float = calm ? 30 : 60
    if link.preferredFrameRateRange.preferred != rate {
      link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: rate, preferred: rate)
    }
    step(at: link.timestamp)
    if !isMoving { stop() }
  }

  /// One moment of the face. Tests call this with their own time.
  func step(at now: TimeInterval) {
    motion.advance(to: now, still: still)
    guard spot != nil, motion.look != drawn else { return }
    drawn = motion.look
    frames += 1
    let scale = (window?.backingScaleFactor ?? 2) * (spot?.scale ?? 0.5)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for part in FaceArt.Part.allCases {
      let piece = art[part.rawValue]
      if part == .sparks, motion.mood != .confirm || spot?.starry != true {
        piece.contents = nil
        continue
      }
      let lean = FaceArt.lean(part, motion.look, book, together: spot?.together ?? true)
      piece.setAffineTransform(
        CGAffineTransform(
          a: lean.a, b: -lean.b, c: -lean.c, d: lean.d, tx: lean.tx, ty: -lean.ty))
      piece.contentsScale = scale
      piece.contents = Self.picture(part, motion.look, book, scale: scale)
    }
    CATransaction.commit()
  }

  static func picture(_ part: FaceArt.Part, _ look: FaceLook, _ book: FaceBook, scale: CGFloat)
    -> CGImage?
  {
    let cut = FaceArt.cut(part, book)
    guard
      let ctx = CGContext(
        data: nil, width: Int(ceil(cut.width * scale)), height: Int(ceil(cut.height * scale)),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
    else { return nil }
    ctx.translateBy(x: 0, y: CGFloat(ctx.height))
    ctx.scaleBy(x: scale, y: -scale)
    ctx.translateBy(x: -cut.minX, y: -cut.minY)
    FaceArt.draw(part, look, book, in: ctx)
    return ctx.makeImage()
  }

  func activeAnimationCount() -> Int {
    (slots + art).compactMap { $0.animationKeys()?.count }.reduce(0, +) + (link == nil ? 0 : 1)
  }
}

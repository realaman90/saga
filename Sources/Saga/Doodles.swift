import AppKit
import QuartzCore

// The ready-made characters Saga can draw. The model only names one. The drawings are in
// Resources/saga_doodles.json, in a box of 0..100 from the top left, and OverlayPen.swift is
// the marker. The names are the same as `DOODLES` in Engine/overlay.ts. This file reads them and
// finds them a seat, DoodleView.swift draws them.

enum DoodleName: String, Codable, Equatable, Sendable, CaseIterable {
  case mouse, cat, dog, owl, octopus, snail, bird, frog, elephant, hedgehog, cup, fox
  case hand, peek, eyes, pet
}

struct DoodleDrawing: Decodable {
  enum Ink: String, Decodable {
    case coral, sun, white, navy, none
    /// What a person's own pet has in its own colours.
    case coat, marks, line, nose, collar

    func color(_ paint: DoodlePaint) -> NSColor? {
      switch self {
      case .coral: return paint.pen
      case .sun: return Pen.sun
      case .white: return .white
      case .navy: return Pen.navy
      case .none: return nil
      case .coat: return paint.coat
      case .marks: return paint.marks
      case .line: return paint.line ?? paint.pen
      case .nose: return paint.nose
      case .collar: return paint.collar
      }
    }
  }

  /// Where it goes when nobody says: on top of the thing, next to it, in a quiet corner, or on the
  /// thing itself.
  enum Seat: String, Decodable { case top, side, corner, wrap }

  /// One line of the marker, or one patch of colour.
  struct Line: Decodable {
    let points: [CGPoint]
    let closed: Bool
    let ink: Ink
    let fill: Ink
    let width: CGFloat
    /// Starts at a corner, so it needs no overlap to close.
    let cornered: Bool

    private enum CodingKeys: String, CodingKey { case path, oval, closed, ink, fill, width }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      width = try c.decodeIfPresent(CGFloat.self, forKey: .width) ?? 2.3
      fill = try c.decodeIfPresent(Ink.self, forKey: .fill) ?? .none
      if let oval = try c.decodeIfPresent([CGFloat].self, forKey: .oval) {
        guard oval.count == 4 || oval.count == 5 else {
          throw DecodingError.dataCorruptedError(forKey: .oval, in: c, debugDescription: "oval")
        }
        points = Self.oval(oval)
        closed = true
        cornered = false
        ink = try c.decodeIfPresent(Ink.self, forKey: .ink) ?? .none
        return
      }
      closed = try c.decodeIfPresent(Bool.self, forKey: .closed) ?? false
      ink = try c.decodeIfPresent(Ink.self, forKey: .ink) ?? .coral
      let path = try c.decode(String.self, forKey: .path)
      cornered = path.contains("!")
      guard let points = Self.read(path, closed: closed) else {
        throw DecodingError.dataCorruptedError(forKey: .path, in: c, debugDescription: "path")
      }
      self.points = points
    }

    private static func oval(_ o: [CGFloat]) -> [CGPoint] {
      let turn = (o.count == 5 ? o[4] : 0) * .pi / 180
      return (0...40).map { i in
        let a = CGFloat(i) / 40 * 2 * .pi
        let (x, y) = (cos(a) * o[2], sin(a) * o[3])
        return CGPoint(
          x: o[0] + x * cos(turn) - y * sin(turn), y: o[1] + x * sin(turn) + y * cos(turn))
      }
    }

    /// "10,20 30,40! 50,60" is a smooth line through three points with a corner at the second.
    private static func read(_ text: String, closed: Bool) -> [CGPoint]? {
      var points: [(CGPoint, corner: Bool)] = []
      for word in text.split(separator: " ") {
        let corner = word.hasSuffix("!")
        let pair = word.dropLast(corner ? 1 : 0).split(separator: ",").compactMap { Double($0) }
        guard pair.count == 2 else { return nil }
        points.append((CGPoint(x: pair[0], y: pair[1]), corner))
      }
      guard points.count > 1 else { return nil }
      let steps = 10
      if closed, !points.contains(where: \.corner) {
        // Round and round: borrow points from the other end, so the join is as smooth as the rest.
        let p = points.map(\.0)
        let around = Pen.curve([p[p.count - 1]] + p + [p[0], p[1]], steps: steps)
        return Array(around[steps...(steps * (p.count + 1))])
      }
      if closed, let first = points.firstIndex(where: \.corner) {
        points = Array(points[first...] + points[...first])
      }
      var out: [CGPoint] = []
      var run: [CGPoint] = []
      for (i, point) in points.enumerated() {
        run.append(point.0)
        guard run.count > 1, point.corner || i == points.count - 1 else { continue }
        out += Pen.curve(run, steps: steps).dropFirst(out.isEmpty ? 0 : 1)
        run = [point.0]
      }
      return out
    }
  }

  /// One small move, made once after the drawing has landed. It always ends where it is drawn.
  struct Move: Decodable {
    let pivot: [CGFloat]?
    let seconds: Double
    let wait: Double?
    /// Only for the one that shows Saga is still waiting.
    let loop: Bool?
    let turn, x, y, wide, tall, seen: [Double]?
  }

  /// Saga's own eyes, from Resources/saga_face.json. They open first and change at the end.
  struct Eyes: Decodable {
    enum Mood: String, Decodable { case joy, shut }
    let at: [CGPoint]
    let wide: CGFloat
    /// Where they look: -1...1 from left to right and from top to bottom.
    let look: CGPoint
    let mood: Mood?
  }

  /// Lines that move together, in the order they are drawn.
  struct Part: Decodable {
    let lines: [Line]
    let move: Move?
    let eyes: Eyes?
    /// Hidden below the feet, because it looks over an edge.
    let behind: Bool?
    /// The place on the thing itself that 0,0 means: 0,0 is its left top and 1,1 its right bottom.
    let pin: CGPoint?
    /// Where a hat sits: x, y, size and turn.
    let hat: [CGFloat]?
    /// Only for a pet that has this.
    let only: String?
  }

  let seat: Seat
  /// How far down its feet are. They rest on the edge of what it sits on.
  let feet: CGFloat
  /// It looks to the right, and is turned round when the thing is on its left.
  let turns: Bool?
  let parts: [Part]

  var hasEyes: Bool { parts.contains { $0.eyes != nil } }
  var peeks: Bool { parts.contains { $0.behind == true } }

  /// The parts that belong to one pet.
  func only(_ traits: Set<String>) -> DoodleDrawing {
    DoodleDrawing(
      seat: seat, feet: feet, turns: turns,
      parts: parts.filter { $0.only.map(traits.contains) ?? true })
  }
}

/// The colours of one drawing.
struct DoodlePaint {
  var pen: NSColor = Pen.coral
  var coat: NSColor = .white
  var marks: NSColor = .white
  /// Lines on the coat. Nil is the pen.
  var line: NSColor?
  var nose: NSColor = Pen.navy
  var collar: NSColor = Pen.sun
}

struct DoodleBook {
  static var shared: DoodleBook? = bundled
  /// Tests say which day it is.
  static var today: () -> Date = { Date() }

  let names: [DoodleName: DoodleDrawing]
  let petCat, petDog, paw, santa, party: DoodleDrawing
  /// Saga's own face, for its eyes.
  let face: FaceBook

  private static let bundled: DoodleBook? = {
    func file(_ name: String) -> Data? {
      Bundle.main.url(forResource: name, withExtension: "json").flatMap { try? Data(contentsOf: $0) }
    }
    guard let drawings = file("saga_doodles"), let face = file("saga_face") else { return nil }
    return DoodleBook(drawings, face: face)
  }()

  private struct Page: Decodable { let names, extras: [String: DoodleDrawing] }

  /// Nil for anything incomplete, so a damaged file never shows half a cat.
  init?(_ data: Data, face: Data) {
    guard let page = try? JSONDecoder().decode(Page.self, from: data), let face = FaceBook(face)
    else { return nil }
    let named = page.names.compactMap { key, value in DoodleName(rawValue: key).map { ($0, value) } }
    guard named.count == DoodleName.allCases.count - 1, page.names["pet"] == nil,
      let petCat = page.extras["petCat"], let petDog = page.extras["petDog"],
      let paw = page.extras["paw"], let santa = page.extras["santa"], let party = page.extras["party"]
    else { return nil }
    names = Dictionary(uniqueKeysWithValues: named)
    (self.petCat, self.petDog, self.paw, self.santa, self.party) = (petCat, petDog, paw, santa, party)
    self.face = face
  }

  /// The drawing for a name. A pet that Saga hasn't met has none.
  func drawing(_ name: DoodleName, pet: DoodlePet?) -> DoodleDrawing? {
    guard name == .pet else { return names[name] }
    return pet.map { ($0.kind == .cat ? petCat : petDog).only($0.traits) }
  }

  /// A Santa hat in December until the day after Christmas, a party hat around New Year.
  func hat(on day: Date, calendar: Calendar = .current) -> DoodleDrawing? {
    let date = calendar.dateComponents([.month, .day], from: day)
    switch (date.month ?? 0, date.day ?? 0) {
    case (12, 1...26): return santa
    case (12, 31), (1, 1): return party
    default: return nil
    }
  }
}

// MARK: - Someone's own pet

/// A cat or dog as the model saw it in a photo. Saga keeps these few words, never the photo.
struct DoodlePet: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Sendable, CaseIterable { case cat, dog }
  enum Coat: String, Codable, Sendable, CaseIterable {
    case white, golden, ginger, black

    var color: NSColor {
      switch self {
      case .white: return .white
      case .golden: return Pen.sun
      case .ginger: return Pen.coral
      case .black: return Pen.navy
      }
    }
  }
  enum Pattern: String, Codable, Sendable, CaseIterable { case plain, patches, stripes }
  enum Ears: String, Codable, Sendable, CaseIterable { case up, down }

  let kind: Kind
  let coat: Coat
  let marks: Coat
  let pattern: Pattern
  let ears: Ears
  let called: String?

  init(
    kind: Kind, coat: Coat, marks: Coat? = nil, pattern: Pattern = .plain, ears: Ears? = nil,
    called: String? = nil
  ) {
    self.kind = kind
    self.coat = coat
    self.marks = marks ?? coat
    self.pattern = pattern
    self.ears = ears ?? (kind == .cat ? .up : .down)
    self.called = called
  }

  private enum CodingKeys: String, CodingKey, CaseIterable { case kind, coat, marks, pattern, ears, called }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder, allowed: Set(CodingKeys.allCases.map(\.rawValue)))
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.init(
      kind: try c.decode(Kind.self, forKey: .kind), coat: try c.decode(Coat.self, forKey: .coat),
      marks: try c.decodeIfPresent(Coat.self, forKey: .marks),
      pattern: try c.decodeIfPresent(Pattern.self, forKey: .pattern) ?? .plain,
      ears: try c.decodeIfPresent(Ears.self, forKey: .ears),
      called: try c.decodeIfPresent(String.self, forKey: .called).map {
        try OverlayValidation.validateText($0, maxLength: 40, allowNewlines: false)
      })
  }

  var traits: Set<String> { [pattern.rawValue, ears.rawValue] }

  /// Its own colours, and lines that can still be seen on them.
  func paint(_ pen: NSColor) -> DoodlePaint {
    let dark = coat == .ginger || coat == .black
    // Stripes in the colour of the coat would be no stripes.
    let second = pattern != .plain && marks == coat ? (coat == .ginger ? .white : .ginger) : marks
    return DoodlePaint(
      pen: pen, coat: coat.color, marks: second.color, line: dark ? .white : nil,
      nose: kind == .cat ? (coat == .ginger ? .white : Pen.coral) : (coat == .black ? Pen.coral : Pen.navy),
      collar: kind == .cat ? (coat == .golden ? Pen.navy : Pen.sun) : (coat == .black ? Pen.sun : Pen.navy))
  }

  // MARK: Remembered

  static var store = UserDefaults.standard
  private static let key = "doodle.pet"
  static var saved: DoodlePet? {
    get { store.data(forKey: key).flatMap { try? JSONDecoder().decode(DoodlePet.self, from: $0) } }
    set { store.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }
  }

  /// What the model gets to know: "a dog". Its name only goes along when the person says it.
  static func hint(for text: String) -> String? {
    saved.map { pet in
      let named = pet.called.map { !$0.isEmpty && text.localizedCaseInsensitiveContains($0) } ?? false
      return (named ? "\(pet.called!), " : "") + "a \(pet.kind.rawValue)"
    }
  }
}

// MARK: - Where it goes

extension OverlayAnchor {
  fileprivate var asked: OverlayPlacement? {
    switch self {
    case let .screen(_, _, placement), let .window(_, _, _, placement), let .face(_, _, placement),
      let .text(_, _, _, placement), let .control(_, _, _, _, placement),
      let .hand(_, _, _, placement):
      return placement
    }
  }

  /// A whole screen or window, not one thing on it.
  fileprivate var isArea: Bool {
    switch self {
    case let .screen(rect, point, _), let .window(_, rect, point, _): return rect == nil && point == nil
    default: return false
    }
  }
}

/// The side a doodle takes, and how close it comes, so that its feet touch what it sits on.
struct DoodleSpot: Equatable {
  let placement: OverlayPlacement
  let inset: CGFloat
  let gap: CGFloat
  let frame: CGRect
  /// Turned round to face the thing.
  let mirrored: Bool

  /// The first side with room for all of it. Otherwise it would be pushed back over the words.
  init(
    _ doodle: DoodleDrawing, size: CGFloat, tag: CGSize?, anchor: OverlayAnchor, around target: CGRect,
    within screen: CGRect
  ) {
    guard doodle.seat != .wrap else {
      // On the thing itself, also when that is at the edge of the screen.
      (placement, inset, gap, mirrored) = (.center, -200, 0, false)
      let room = DoodleView.room(around: target.size, size: size, tag: tag)
      frame = CGRect(
        x: target.midX - room.width / 2, y: target.midY - room.height / 2, width: room.width,
        height: room.height)
      return
    }
    // On a palm at the edge of the screen it comes as close to the edge as the hand does.
    let inset: CGFloat = anchor.kind == .hand && anchor.asked == .center ? -DoodleView.padding : 8
    self.inset = inset
    let corners: Set<OverlayPlacement> = [.center, .topLeft, .topRight, .bottomLeft, .bottomRight]
    var sides: [OverlayPlacement]
    switch (anchor.kind, doodle.seat) {
    case (.screen, _) where anchor.isArea: sides = [.bottomRight]
    case (.window, .top) where anchor.isArea: sides = [.top, .bottomRight]
    case (.window, _) where anchor.isArea: sides = [.bottomRight]
    // Beside somebody. On the head only when that was asked for.
    case (.face, _): sides = [.left, .right, .top]
    case (.hand, _), (_, .top), (_, .corner): sides = [.top, .left, .right, .bottom]
    case (_, .side), (_, .wrap): sides = [.left, .right, .top, .bottom]
    }
    switch anchor.asked {
    // Next to it stays next to it, on the other side when this one is full.
    case .left: sides = [.left, .right] + sides
    case .right: sides = [.right, .left] + sides
    // Under a face is a beard or a collar, and in the middle is the face itself.
    case let asked? where anchor.kind != .face || asked == .top:
      sides = [asked] + (corners.contains(asked) ? [] : sides)
    default: break
    }

    func spot(_ side: OverlayPlacement, _ bounds: CGRect) -> (gap: CGFloat, frame: CGRect) {
      let gap: CGFloat
      switch side {
      case .top: gap = 1 - DoodleView.padding - (100 - doodle.feet) / 100 * size
      case .left, .right: gap = 6 - DoodleView.padding
      default: gap = 8 - DoodleView.padding
      }
      return (
        gap,
        VisionAnchors.anchoredFrame(
          size: DoodleView.room(size: size, tag: tag, side: side), placement: side,
          relativeTo: target, within: bounds, inset: inset, gap: gap)
      )
    }
    let open = target.insetBy(dx: -9_000, dy: -9_000)
    // Next to a face, a little higher or lower is still next to it.
    let besides = anchor.kind == .face || anchor.asked == .left || anchor.asked == .right
    func fits(_ side: OverlayPlacement) -> Bool {
      if corners.contains(side) { return true }
      let (here, free) = (spot(side, screen).frame, spot(side, open).frame)
      return here == free || besides && (side == .left || side == .right) && here.minX == free.minX
    }
    // A big face in a close-up leaves little room. Over some hair is still beside it, and under it
    // is not.
    func squeezes(_ side: OverlayPlacement) -> Bool {
      abs(spot(side, screen).frame.minX - spot(side, open).frame.minX) <= target.width * 0.2
    }
    let asks = anchor.asked == .left || anchor.asked == .right
    let good = anchor.kind == .face ? (asks ? Array(sides.prefix(2)) : sides.filter { $0 != .bottom }) : sides
    let side =
      good.first(where: fits)
      ?? (anchor.kind == .face
        ? good.first { ($0 == .left || $0 == .right) && squeezes($0) } ?? sides.first(where: fits) : nil)
      ?? sides[0]
    if doodle.peeks, anchor.isArea, side != .top, anchor.asked == nil {
      // Nothing fits above the window, so it comes up from behind the lower edge.
      let room = DoodleView.room(size: size, tag: tag, side: .top)
      let edge = min(target.maxY, screen.maxY)
      (placement, gap, mirrored) = (.top, 0, false)
      frame = CGRect(
        x: target.minX + target.width * 0.72 - room.width / 2,
        y: edge - room.height + DoodleView.padding + (100 - doodle.feet) / 100 * size,
        width: room.width, height: room.height)
      return
    }
    placement = side
    (gap, frame) = spot(side, screen)
    mirrored =
      doodle.turns == true && (side == .right || (corners.contains(side) && frame.midX > target.midX))
  }
}

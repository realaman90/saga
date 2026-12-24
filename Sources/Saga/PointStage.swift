import AppKit
import QuartzCore

/// Draws pointing: a coral circle around the word, a card with the answer beside it, and a dot at
/// the fingertip. One see-through view covers the screen, so everything can glide inside it.
final class PointStage: NSView {
  /// The screen this view covers, in Quartz points.
  private(set) var area: CGRect
  /// The part of it that notes may use: not the menu bar and not the Dock.
  private var free: CGRect
  /// Notes, characters, and Saga's own bar and answers. The card goes around all of them.
  var taken: () -> OverlaySeats.Taken = { .init() }
  /// Where the card is, or is gliding to, in Quartz points and without its tail. Nil when there is
  /// no card, or no room for it anywhere.
  var paper: CGRect? {
    guard let card, !card.isHidden else { return nil }
    return card.card.offsetBy(dx: card.frame.minX + area.minX, dy: card.frame.minY + area.minY)
  }
  private(set) var ring: MarkerView?
  private(set) var card: FloatingBubbleView?
  private(set) var isWaiting = false
  /// Where the pointing hand is, so the card can keep clear of it.
  var hand: CGRect?

  private let ink: OverlayAccent?
  private let still: Bool
  private var target: CGRect?
  private var side: PaperTail.Side?
  /// What the card passes over while it glides.
  private var way = CGRect.null
  private let dot = NSView(frame: CGRect(x: 0, y: 0, width: 14, height: 14))

  var isCircling: Bool { ring != nil }
  var isShowing: Bool { ring != nil || card != nil }

  init(area: CGRect, free: CGRect? = nil, accent: OverlayAccent? = nil, still: Bool) {
    self.area = area
    self.free = free ?? area
    self.ink = accent
    self.still = still
    super.init(frame: CGRect(origin: .zero, size: area.size))
    wantsLayer = true
    dot.wantsLayer = true
    dot.layer?.cornerRadius = 7
    dot.layer?.backgroundColor = Pen.ink(accent).cgColor
    dot.layer?.borderColor = NSColor.white.cgColor
    dot.layer?.borderWidth = 2
    dot.alphaValue = 0
    addSubview(dot)
  }

  required init?(coder: NSCoder) { nil }
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  private var room: CGRect { free.insetBy(dx: 10, dy: 10) }
  private func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -area.minX, dy: -area.minY) }

  /// The screen with this point on it, and the part of it that notes may use.
  static func screen(at p: CGPoint) -> (area: CGRect, free: CGRect)? {
    VisionAnchors.screens.first { $0.frame.contains(p) }.map { ($0.frame, $0.usable) }
  }

  /// Moves to the screen being pointed at.
  private func enter(_ p: CGPoint) {
    guard let window, !area.contains(p), let screen = Self.screen(at: p) else { return }
    wipe()
    (area, free) = screen
    window.setFrame(flip(area), display: true)
    frame = CGRect(origin: .zero, size: area.size)
  }

  // MARK: The circle

  /// Room around a word inside the circle, and around that for the pen itself.
  static func ringRect(_ box: CGRect) -> CGRect { box.insetBy(dx: -18, dy: -13) }

  /// Circles `box`, or nothing when there is only something to say.
  func circle(_ box: CGRect?, near spot: CGRect) {
    enter(CGPoint(x: spot.midX, y: spot.midY))
    liftRing()
    target = box.map(Self.ringRect) ?? spot
    guard let box else { return }
    let around = Self.ringRect(box).insetBy(dx: -20, dy: -20)
    let view = MarkerView(frame: local(around))
    let word = box.offsetBy(dx: -around.minX, dy: -around.minY)
    // On a line of small text the circle stays small enough to leave its neighbours readable.
    let room = CGSize(width: min(13, 5 + box.height * 0.25), height: min(8, 4 + box.height * 0.2))
    view.lay(
      [
        Pen.Stroke(
          points: Pen.loop(around: word, room: room), width: min(6, max(4, box.height * 0.2)),
          color: Pen.ink(ink), duration: 0.34)
      ], animate: !still)
    addSubview(view, positioned: .below, relativeTo: card ?? dot)
    ring = view
  }

  private func liftRing() {
    guard let old = ring else { return }
    ring = nil
    guard !still, window?.isVisible == true else { return old.removeFromSuperview() }
    old.wipeInk()
    DispatchQueue.main.asyncAfter(deadline: .now() + Pen.wipe) { old.removeFromSuperview() }
  }

  /// The same word somewhere else, after a scroll.
  func slide(to box: CGRect) {
    guard let old = target else { return }
    let new = Self.ringRect(box)
    let (dx, dy) = (new.midX - old.midX, new.midY - old.midY)
    target = new
    if ring != nil, abs(new.width - old.width) > 4 || abs(new.height - old.height) > 4 {
      // Zoomed in or out. The old circle no longer fits the word.
      circle(box, near: box)
    } else if let ring {
      ring.setFrameOrigin(CGPoint(x: ring.frame.minX + dx, y: ring.frame.minY + dy))
    }
    follow(dx, dy)
  }

  /// The card goes along with its word.
  private func follow(_ dx: CGFloat, _ dy: CGFloat) {
    guard let card, let target else { return }
    let (others, moved) = (taken(), paper?.offsetBy(dx: dx, dy: dy))
    if let moved, stays(moved, as: card, about: target, around: others) {
      put(card, at: corner(of: card, at: moved), around: others)
    } else if let end = settle(card, about: target, around: others, near: moved) {
      put(card, at: end, around: others)
    }
  }

  /// A card that had to go further off, or out of sight, comes back once there is room again.
  func comeBack() {
    if card?.tail == nil { follow(0, 0) }
  }

  /// Going along with its word, the card keeps its place beside it until something is in the way. One
  /// that had to go further off, where its tail doesn't reach, comes back as soon as it can.
  private func stays(
    _ moved: CGRect, as view: FloatingBubbleView, about target: CGRect,
    around others: OverlaySeats.Taken
  ) -> Bool {
    guard room.insetBy(dx: -0.5, dy: -0.5).contains(moved),
      OverlaySeats.fits(moved, tail: view.tail?.box(on: moved), among: others)
    else { return false }
    return view.tail != nil
      || !Self.opens(
        Self.place(moved.size, about: target, avoiding: hand, within: room, around: others),
        about: target, among: others)
  }

  /// Something new came. When it is where the card is, the card goes around it. When it is only on the
  /// way there, the card doesn't glide on over it.
  func stepAside(for box: CGRect? = nil) {
    guard let card, let target, let paper else { return }
    var others = taken()
    others.cards += [box].compactMap { $0 }
    let (from, tail) = (card.frame, card.tail?.box(on: paper))
    if OverlaySeats.fits(paper, tail: tail, among: others, room: 0) {
      put(card, at: from.origin, around: others)
    } else if let end = settle(card, about: target, around: others) {
      glide(card, from: from, to: end, around: others)
    }
  }

  // MARK: The card

  /// Shows what Saga read straight away, with a beating dot until the answer is here.
  func wait(about words: String) {
    isWaiting = true
    show(words, above: nil, busy: true)
  }

  func say(_ text: String, about words: String?) {
    isWaiting = false
    show(text, above: words, busy: false)
  }

  private func show(_ text: String, above: String?, busy: Bool) {
    guard let target else { return }
    let view =
      card
      ?? FloatingBubbleView(
        BubbleOverlay(id: "point", text: text, anchor: .screen(placement: .center), accent: ink))
    let from = paper == nil ? nil : view.frame
    let others = taken()
    view.point(nil)
    view.update(text: text, sourceText: above ?? "", streaming: busy)
    view.beat(busy && !still)
    let end = settle(view, about: target, around: others)
    if card == nil {
      view.castShadow()
      addSubview(view)
      card = view
    }
    if let end { glide(view, from: from, to: end, around: others) }
  }

  /// A new card comes up from a little lower. One that is there already keeps its middle where it was,
  /// then glides over. It never glides across another note.
  private func glide(
    _ view: FloatingBubbleView, from old: CGRect?, to end: CGPoint, around others: OverlaySeats.Taken
  ) {
    view.alphaValue = 1
    guard !still, window?.isVisible == true else { return view.setFrameOrigin(end) }
    let size = view.frame.size
    let start =
      old.map { CGPoint(x: $0.midX - size.width / 2, y: $0.midY - size.height / 2) }
      ?? CGPoint(x: end.x, y: end.y + 8)
    if view.layer?.animation(forKey: "position") == nil { way = .null }
    for corner in [start, old?.origin ?? start] { way = way.union(CGRect(origin: corner, size: size)) }
    let glides = put(view, at: end, around: others)
    if old == nil { view.alphaValue = 0 }
    if glides { view.setFrameOrigin(start) }
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.3
      ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
      view.animator().alphaValue = 1
      if glides { view.animator().setFrameOrigin(end) }
    }
  }

  /// A glide that is still going on ends in the new place. When another note is on the way, it stops
  /// and the card is there at once.
  @discardableResult
  private func put(_ view: NSView, at end: CGPoint, around others: OverlaySeats.Taken) -> Bool {
    way = way.union(CGRect(origin: end, size: view.frame.size))
    let open = !others.all.contains { OverlaySeats.covers(way, local($0)) }
    if !open { view.layer?.removeAnimation(forKey: "position") }
    view.setFrameOrigin(end)
    return open
  }

  /// Turns the card's tail to the word, and says where the card goes. Nil when no place on the
  /// screen is free: then it stays out of sight, like every other note. With no room beside the word
  /// it goes as little as possible from where it was, so it doesn't jump from one side to the other.
  private func settle(
    _ view: FloatingBubbleView, about target: CGRect, around others: OverlaySeats.Taken,
    near old: CGRect? = nil
  ) -> CGPoint? {
    view.point(nil)
    let beside = Self.place(
      view.frame.size, about: target, avoiding: hand, within: room, keeping: side, around: others)
    let edge = OverlaySeats.edge
    let spot =
      Self.opens(beside, about: target, among: others)
      ? beside
      : OverlaySeats.seat(
        old.map { Self.keep($0, in: room) } ?? beside, about: target, taken: others.cards,
        tails: others.tails, tailed: true, aside: true, clear: [hand].compactMap { $0 },
        within: room.insetBy(dx: -edge, dy: -edge))
    view.isHidden = spot == nil
    guard let spot else { return nil }
    let tail = OverlaySeats.tail(spot, about: target, taken: others, within: free)
    side = tail?.side
    view.point(tail)
    return corner(of: view, at: spot)
  }

  /// The corner of the view when its card is at `spot`, with room for the tail.
  private func corner(of view: FloatingBubbleView, at spot: CGRect) -> CGPoint {
    let room = view.tail?.room ?? NSEdgeInsets()
    return local(spot.offsetBy(dx: -room.left, dy: -room.top)).origin
  }

  /// Beside the word, not on it, not under the hand, and all of it on the screen. Above is best:
  /// a hand comes from below. The side it is on now wins a tie, so it does not hop about. With a note
  /// in the way there, another side that is free. The place it says is only taken when none is.
  static func place(
    _ size: CGSize, about target: CGRect, avoiding hand: CGRect?, within room: CGRect,
    keeping side: PaperTail.Side? = nil, around others: OverlaySeats.Taken = .init()
  ) -> CGRect {
    let gap = PaperTail.depth + 3
    // `side` is the side of the card its tail is on, so a tail at the bottom is a card above.
    let order: [PaperTail.Side] = [.bottom, .top, .left, .right]
    func spot(_ side: PaperTail.Side) -> CGRect {
      var p: CGPoint
      switch side {
      case .bottom: p = CGPoint(x: target.midX - size.width / 2, y: target.minY - gap - size.height)
      case .top: p = CGPoint(x: target.midX - size.width / 2, y: target.maxY + gap)
      case .left: p = CGPoint(x: target.maxX + gap, y: target.midY - size.height / 2)
      case .right: p = CGPoint(x: target.minX - gap - size.width, y: target.midY - size.height / 2)
      }
      p = keep(CGRect(origin: p, size: size), in: room).origin
      return CGRect(x: p.x.rounded(), y: p.y.rounded(), width: size.width, height: size.height)
    }
    func covered(_ r: CGRect) -> CGFloat {
      func area(_ a: CGRect) -> CGFloat { a.isNull ? 0 : a.width * a.height }
      return area(r.intersection(target)) * 6 + (hand.map { area(r.intersection($0)) } ?? 0)
    }
    let all = (side.map { [$0] } ?? []) + order.filter { $0 != side }
    let spots = all.map(spot)
    func best(_ spots: [CGRect]) -> CGRect? { spots.min { covered($0) + 1 < covered($1) } }
    let first = best(spots) ?? spots[0]
    guard !opens(first, about: target, among: others) else { return first }
    return best(
      spots.filter { opens($0, about: target, among: others) && !OverlaySeats.covers($0, target) })
      ?? first
  }

  /// Whether the card fits here with its tail.
  private static func opens(_ card: CGRect, about target: CGRect, among others: OverlaySeats.Taken) -> Bool {
    OverlaySeats.fits(
      card, tail: PaperTail(card: card, about: target)?.box(on: card), among: others)
  }

  private static func keep(_ r: CGRect, in room: CGRect) -> CGRect {
    CGRect(
      x: min(max(r.minX, room.minX), max(room.minX, room.maxX - r.width)),
      y: min(max(r.minY, room.minY), max(room.minY, room.maxY - r.height)), width: r.width,
      height: r.height)
  }

  // MARK: Going away

  func letGo() { liftRing() }

  func wipe() {
    liftRing()
    isWaiting = false
    side = nil
    target = nil
    guard let old = card else { return }
    card = nil
    guard !still, window?.isVisible == true else { return old.removeFromSuperview() }
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.18
      old.animator().alphaValue = 0
    } completionHandler: {
      old.removeFromSuperview()
    }
  }

  // MARK: The fingertip

  func finger(at p: CGPoint?) {
    if let p, !isShowing { enter(p) }
    let shown = p.map(area.contains) ?? false
    if shown, let p {
      let to = CGPoint(x: p.x - area.minX - 7, y: p.y - area.minY - 7)
      if dot.alphaValue < 0.5 || still || window?.isVisible != true {
        dot.setFrameOrigin(to)
      } else if pointDistance(dot.frame.origin, to) > 0.5 {
        NSAnimationContext.runAnimationGroup { ctx in
          ctx.duration = 0.12
          ctx.timingFunction = CAMediaTimingFunction(name: .linear)
          dot.animator().setFrameOrigin(to)
        }
      }
    }
    if (dot.alphaValue > 0.5) != shown { dot.alphaValue = shown ? 1 : 0 }
  }
}

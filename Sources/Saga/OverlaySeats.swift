import AppKit

/// Finds a place on the screen for a note where it covers no other note.
///
/// Every card, label and list goes through here. Each one used to look only at its own target,
/// so two notes about things close together landed on top of each other.
enum OverlaySeats {
  /// Room between two notes. A card's tail sticks out 10 points, so it fits in here too.
  static let gap: CGFloat = 14
  static let edge: CGFloat = 8

  /// What is on the screen already. Tails lie in the room around their card, so they need less of it.
  struct Taken {
    var cards: [CGRect] = []
    var tails: [CGRect] = []
    var all: [CGRect] { cards + tails }

    static func + (a: Taken, b: Taken) -> Taken {
      Taken(cards: a.cards + b.cards, tails: a.tails + b.tails)
    }
  }

  static func covers(_ a: CGRect, _ b: CGRect) -> Bool {
    a.minX < b.maxX - 0.5 && b.minX < a.maxX - 0.5 && a.minY < b.maxY - 0.5
      && b.minY < a.maxY - 0.5
  }

  /// Whether a card and its tail fit in between what is there. It works out the same for both notes,
  /// so the one that is there already never has to move for the one that came.
  static func fits(_ card: CGRect, tail: CGRect? = nil, among taken: Taken, room: CGFloat = gap) -> Bool {
    func clear(_ r: CGRect, of others: [CGRect], by room: CGFloat) -> Bool {
      !others.contains { covers(r, $0.insetBy(dx: -room, dy: -room)) }
    }
    let close = min(room, gap - PaperTail.depth)
    return clear(card, of: taken.cards, by: room) && clear(card, of: taken.tails, by: close)
      && (tail.map { clear($0, of: taken.all, by: close) } ?? true)
  }

  /// The tail of a card that goes here. Squeezed in between others there may be no room for one, and
  /// no tail is better than one on top of another note or in the menu bar.
  static func tail(_ card: CGRect, about target: CGRect, taken: Taken, within screen: CGRect)
    -> PaperTail?
  {
    guard let tail = PaperTail(card: card, about: target) else { return nil }
    let box = tail.box(on: card)
    let room = fits(card, among: taken) ? gap : 2
    return screen.insetBy(dx: -0.5, dy: -0.5).contains(box)
      && fits(card, tail: box, among: taken, room: room) ? tail : nil
  }

  /// `taken` is never covered. `clear` is what other notes point at, and drawings: those are kept
  /// free when there is room. `options` are the buttons and choices around the target: a place that
  /// leaves them readable wins, unless it is far away. `tails` are the tails of `taken`, and a card
  /// that is `tailed` itself looks for a place where its own fits too. One that goes `aside` is never
  /// meant to lie on its target. Nil when the whole screen has no free place of this size.
  static func seat(
    _ wanted: CGRect, about target: CGRect? = nil, taken cards: [CGRect], tails: [CGRect] = [],
    tailed: Bool = false, aside: Bool = false, clear: [CGRect] = [], options: [CGRect] = [],
    within screen: CGRect
  ) -> CGRect? {
    let taken = Taken(cards: cards, tails: tails)
    let onTarget = target.map { covers(wanted, $0) }
    let overTarget = !aside && onTarget ?? true
    func losesTail(_ box: CGRect, _ room: CGFloat) -> Bool {
      guard tailed, let target, let tail = PaperTail(card: box, about: target) else { return false }
      return !fits(box, tail: tail.box(on: box), among: taken, room: room)
    }
    // A note that is meant to lie on its target may lie on that button as well.
    let options = options.filter { option in
      !(overTarget && target.map { covers(option, $0) } ?? false)
    }
    let tied = target.map { PaperTail(card: wanted, about: $0, reach: 160) != nil } ?? false
    // Moved right up against its target it would lose its line, and could be about any of the
    // buttons there.
    func apart(_ box: CGRect, _ target: CGRect) -> CGFloat {
      max(box.minX - target.maxX, target.minX - box.maxX, box.minY - target.maxY, target.minY - box.maxY)
    }
    let line = !options.isEmpty && tied && target.map { apart(wanted, $0) >= 24 } ?? false
    // Only words, right beside what they are about. Further away they need a line, and have none.
    let close = !options.isEmpty && tied && !line
    func away(_ a: CGRect, _ b: CGRect) -> CGFloat {
      hypot(max(0, a.minX - b.maxX, b.minX - a.maxX), max(0, a.minY - b.maxY, b.minY - a.maxY))
    }
    // Nearer to another button, words look like they are about that one. And the line, which is a
    // little bent, shouldn't go through its name.
    func strays(_ box: CGRect, _ target: CGRect) -> Bool {
      if close {
        let own = away(box, target)
        return options.contains { !covers($0, target) && away(box, $0) < own }
      }
      let tie = CalloutCardView.plan(card: box, about: target, within: screen).tie
      return !tie.isEmpty
        && options.contains { r in
          !covers(r, target) && tie.contains(where: r.insetBy(dx: -4, dy: -4).contains)
        }
    }
    if fits(wanted, among: taken), !losesTail(wanted, gap), !(aside && onTarget == true),
      !(clear + options).contains(where: { covers(wanted, $0) }),
      !(tied && target.map { strays(wanted, $0) } ?? false)
    {
      return wanted
    }
    let room = screen.insetBy(dx: edge, dy: edge).union(wanted.intersection(screen))
    let size = wanted.size
    guard size.width <= room.width, size.height <= room.height else { return nil }
    let beside =
      target.map { close ? apart(wanted, $0) : wanted.midX > $0.maxX ? wanted.minX - $0.maxX : 46 } ?? 46

    for space in [gap, 2] {
      // When a free place exists, one also exists that touches an edge of the screen or of
      // something in the way. So these places are enough to be sure.
      var xs = [wanted.minX, room.minX, room.maxX - size.width]
      var ys = [wanted.minY, room.minY, room.maxY - size.height]
      for r in taken.all.map({ $0.insetBy(dx: -space, dy: -space) }) + clear
        + options.map({ $0.insetBy(dx: -4, dy: -4) })
      {
        xs += [r.maxX, r.minX - size.width]
        ys += [r.maxY, r.minY - size.height]
      }
      if let target {
        xs += [
          target.midX - size.width / 2, target.minX, target.maxX - size.width,
          target.maxX + beside, target.minX - beside - size.width,
        ]
        ys += [
          target.midY - size.height / 2, target.minY, target.maxY - size.height,
          target.maxY + beside, target.minY - beside - size.height,
        ]
      }
      xs = Set(xs.filter { $0 >= room.minX - 0.01 && $0 + size.width <= room.maxX + 0.01 }).sorted()
      ys = Set(ys.filter { $0 >= room.minY - 0.01 && $0 + size.height <= room.maxY + 0.01 }).sorted()
      var best: (box: CGRect, cost: CGFloat)?
      for x in xs {
        for y in ys {
          let box = CGRect(origin: CGPoint(x: x, y: y), size: size)
          var cost = hypot(box.midX - wanted.midX, box.midY - wanted.midY)
          if let best, cost >= best.cost { continue }
          guard fits(box, among: taken, room: space) else { continue }
          if losesTail(box, space) { cost += 90 }
          for r in clear where covers(box, r) {
            let part = box.intersection(r)
            cost += 200 + 600 * part.width * part.height / max(1, size.width * size.height)
          }
          // In a window full of buttons no place is free, and then the nearest one is best.
          var hidden: CGFloat = 0
          for r in options where covers(box, r) {
            let part = box.intersection(r)
            hidden += 150 + 100 * part.width * part.height / max(1, r.width * r.height)
          }
          cost += min(hidden, 340)
          if let target {
            if !overTarget, covers(box, target) { cost += 500 }
            if close {
              // Right above, under or next to it, not off a corner.
              let next = (box.minX...box.maxX).contains(target.midX) || (box.minY...box.maxY).contains(target.midY)
              cost += (next ? 0 : 90) + 2 * max(0, apart(box, target) - max(24, apart(wanted, target)))
            } else if tied, PaperTail(card: box, about: target, reach: 160) == nil {
              cost += line ? 220 : 90
            }
            // Following the line takes the longest, so only for a place that can still win.
            if let best, cost >= best.cost { continue }
            if tied, strays(box, target) { cost += 250 } else if line, apart(box, target) < 24 { cost += 90 }
          }
          if cost < best?.cost ?? .infinity { best = (box, cost) }
        }
      }
      if let best { return best.box }
    }
    return nil
  }
}

/// A plain list of places is one without tails.
extension OverlaySeats.Taken: ExpressibleByArrayLiteral {
  init(arrayLiteral cards: CGRect...) { self.init(cards: cards) }
}

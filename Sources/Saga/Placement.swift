import AppKit

enum Backing: String {
  case lightInk, darkInk, darkCard, lightCard
  var isCard: Bool { self == .lightCard || self == .darkCard }

  var foreground: NSColor {
    switch self {
    case .darkInk, .lightCard: return NSColor(srgbRed: 0.06, green: 0.09, blue: 0.15, alpha: 1)
    case .lightInk, .darkCard: return .white
    }
  }
  var background: NSColor {
    switch self {
    case .lightInk, .darkInk: return .clear
    case .lightCard: return NSColor(srgbRed: 0.985, green: 0.99, blue: 1, alpha: 1)
    case .darkCard: return NSColor(srgbRed: 0.07, green: 0.095, blue: 0.15, alpha: 1)
    }
  }
}

enum ReplySurface: String {
  case glass, bubble, paper, notice

  func backing(on tone: ReplyTone?, solid: Bool = false) -> Backing {
    if self == .paper { return .lightCard }
    guard let tone, self != .notice else { return .darkCard }
    if self == .glass, !solid, let ink = tone.ink { return ink }
    return tone.dark ? .lightCard : .darkCard
  }
}

struct Placement {
  let box: CGRect
  let backing: Backing
  let cost: CGFloat

  // Score in global Quartz points. Try natural stacking first, then scan
  // both margins and the interior for quiet gaps between windows.
  static func best(
    in area: CGRect, size: CGSize, hud: CGRect, avoid: [CGRect], previous: CGRect? = nil,
    surface: ReplySurface, solid: Bool = false, map: ReplyMap?
  ) -> Placement {
    let w = min(area.width, size.width)
    let h = min(area.height, size.height)
    let anchor = previous ?? hud
    let preferred = CGPoint(x: anchor.midX, y: anchor.maxY + 10 + h / 2)
    func positions(_ first: [CGFloat], from start: CGFloat, to end: CGFloat, divisions: Int)
      -> [CGFloat]
    {
      var values = [CGFloat]()
      let span = max(0, end - start)
      for value in first + (0...divisions).map({ start + span * CGFloat($0) / CGFloat(divisions) })
      {
        let clamped = max(start, min(value.rounded(), end))
        if !values.contains(clamped) { values.append(clamped) }
      }
      return values
    }
    let xs = positions(
      [anchor.midX - w / 2, hud.midX - w / 2, anchor.maxX + 14, anchor.minX - 14 - w],
      from: area.minX, to: area.maxX - w, divisions: 12)
    let ys = positions(
      [anchor.maxY + 10, anchor.minY - 10 - h, hud.maxY + 10, anchor.midY - h / 2],
      from: area.minY, to: area.maxY - h, divisions: 14)
    var winner: Placement?
    for x in xs {
      for y in ys {
        let box = CGRect(x: x, y: y, width: w, height: h)
        let travel =
          hypot(x + w / 2 - preferred.x, y + h / 2 - preferred.y)
          / max(1, hypot(area.width, area.height))
        var score = travel * (previous == nil ? 0.32 : 0.58)
        if box.intersects(hud.insetBy(dx: -6, dy: -6)) { score += 100 }
        if let previous, box.intersects(previous.insetBy(dx: -6, dy: -6)) { score += 40 }
        for r in avoid {
          let overlap = box.intersection(r)
          if !overlap.isEmpty { score += 6 + overlap.width * overlap.height / (w * h) }
        }
        if let winner, score >= winner.cost { continue }
        let tone = map?.tone(in: box)
        let backing = surface.backing(on: tone, solid: solid)
        if let tone {
          // A blank margin beats even a thin line of type under the words.
          // For a full editor favor the least occupied edge over its center.
          score += tone.clutter
          if tone.clutter > 0 {
            score += 0.7
          } else if let margin = map?.tone(in: box.insetBy(dx: -10, dy: -10).intersection(area)),
            margin.clutter > 0
          {
            score += 0.12
          }
          if surface == .glass && !solid && tone.ink == nil { score += 0.4 }
          if tone.clutter > 0 || surface == .paper {
            let side = min(x - area.minX, area.maxX - box.maxX)
            let end = min(y - area.minY, area.maxY - box.maxY)
            score += min(1, side / 160) * 0.28 + min(1, end / 180) * 0.08
          }
        }
        if score < (winner?.cost ?? .infinity) {
          winner = Placement(box: box, backing: backing, cost: score)
        }
      }
    }
    return winner ?? Placement(box: area, backing: surface.backing(on: nil), cost: 0)
  }
}

func flip(_ r: CGRect) -> CGRect {
  let top = NSScreen.screens.first?.frame.maxY ?? 0
  return CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
}

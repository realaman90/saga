import AppKit
import QuartzCore

/// The way to something as little steps, left and right, in place of an arrow's line.
enum PawPrints {
  static let step: CGFloat = 27
  static let size: CGFloat = 1.3
  static let most = 80

  /// Along the arrow's own line. The last one is where the arrow's point would be.
  static func spots(along line: [CGPoint]) -> [(at: CGPoint, turn: CGFloat)] {
    guard line.count > 1 else { return [] }
    var far: [CGFloat] = [0]
    for (a, b) in zip(line, line.dropFirst()) { far.append(far.last! + hypot(b.x - a.x, b.y - a.y)) }
    let whole = far.last!
    let count = max(2, min(most, Int(whole / step) + 1))
    // A very long way gets longer steps, so it still begins at its start.
    let step = count == most ? whole : step
    return (0..<count).map { n in
      let goal = whole - 8 - CGFloat(count - 1 - n) * min(step, (whole - 8) / CGFloat(count - 1))
      let i = min(max(1, far.firstIndex { $0 >= goal } ?? 1), line.count - 1)
      let (a, b) = (line[i - 1], line[i])
      let t = min(1, max(0, (goal - far[i - 1]) / max(0.001, far[i] - far[i - 1])))
      let turn = atan2(b.y - a.y, b.x - a.x)
      let side: CGFloat = n % 2 == 0 ? 6.5 : -6.5
      return (
        CGPoint(
          x: a.x + (b.x - a.x) * t - sin(turn) * side, y: a.y + (b.y - a.y) * t + cos(turn) * side),
        turn
      )
    }
  }

  static func path(at spot: (at: CGPoint, turn: CGFloat), _ paw: DoodleDrawing) -> CGPath {
    let turn = CGAffineTransform(translationX: spot.at.x, y: spot.at.y).rotated(by: spot.turn)
      .scaledBy(x: size, y: size)
    let path = CGMutablePath()
    for line in paw.parts.flatMap(\.lines) {
      path.addLines(between: line.points.map { $0.applying(turn) })
      path.closeSubpath()
    }
    return path
  }

  /// One print after the other, as if something walks there.
  static func lay(_ prints: [CGPath], ink: NSColor, on home: CALayer, in bounds: CGRect, animate: Bool) {
    let now = home.convertTime(CACurrentMediaTime(), from: nil)
    let pace = min(0.09, 0.9 / Double(max(1, prints.count)))
    for (i, print) in prints.enumerated() {
      let step = CALayer()
      let box = print.boundingBoxOfPath
      step.bounds = bounds
      step.anchorPoint = CGPoint(x: box.midX / bounds.width, y: box.midY / bounds.height)
      step.position = CGPoint(x: box.midX, y: box.midY)
      step.addSublayer(MarkerView.shape(print, in: bounds, fill: .white, line: .white, width: 5))
      step.addSublayer(MarkerView.shape(print, in: bounds, fill: ink, line: nil, width: 0))
      home.addSublayer(step)
      guard animate else { continue }
      for (key, from) in [("opacity", 0.0), ("transform.scale", 1.35)] {
        let go = CABasicAnimation(keyPath: key)
        go.fromValue = from
        go.toValue = 1
        go.duration = 0.12
        go.beginTime = now + Double(i) * pace
        go.fillMode = .backwards
        go.timingFunction = CAMediaTimingFunction(name: .easeOut)
        step.add(go, forKey: key)
      }
    }
  }

  static func paint(_ prints: [CGPath], ink: NSColor, in ctx: CGContext) {
    for print in prints {
      ctx.setFillColor(.white)
      ctx.setStrokeColor(.white)
      ctx.setLineWidth(5)
      ctx.addPath(print)
      ctx.drawPath(using: .fillStroke)
      ctx.setFillColor(ink.cgColor)
      ctx.addPath(print)
      ctx.fillPath()
    }
  }
}

import AppKit

enum Mark: String, CaseIterable {
  case arrow, circle, underline, star, check, highlight
}

enum InkColor: String {
  case yellow, blue, pink, green
  func pigment(onDark: Bool) -> NSColor {
    switch self {
    case .yellow: return NSColor(srgbRed: 1, green: onDark ? 0.90 : 0.76, blue: 0.06, alpha: 1)
    case .blue: return onDark ? InkView.cyan : InkView.cobalt
    case .pink: return NSColor(srgbRed: 1, green: onDark ? 0.48 : 0.16, blue: 0.58, alpha: 1)
    case .green: return NSColor(srgbRed: 0.08, green: onDark ? 0.91 : 0.65, blue: 0.50, alpha: 1)
    }
  }
}

// All paths are in the same top-left coordinate system as the capture.
// The transient panel covers only the drawing and never accepts input.
struct Ink {
  let box: CGRect, bounds: CGRect, mark: Mark
  var label: String? = nil
  var color: InkColor? = nil
  var dx: CGFloat { box.midX > bounds.midX ? -1 : 1 }
  var dy: CGFloat {
    box.maxY + 102 <= bounds.maxY || bounds.maxY - box.maxY >= box.minY - bounds.minY ? 1 : -1
  }
  var anchor: CGPoint {
    CGPoint(x: box.midX, y: dy > 0 ? box.maxY : box.minY)
  }
  var titleBox: CGRect {
    guard let label else { return .null }
    let width = ceil((label as NSString).size(withAttributes: [.font: Self.font]).width) + 32
    let x = anchor.x + dx * 80 + (dx > 0 ? 0 : -width)
    return CGRect(
      x: max(bounds.minX + 6, min(x, bounds.maxX - width - 6)),
      y: max(bounds.minY + 3, min(anchor.y + 71 * dy - 23, bounds.maxY - 49)), width: width,
      height: 46)
  }
  static var font: NSFont { NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .semibold) }
  var symbolCenter: CGPoint {
    let y = max(bounds.minY + 17, min(box.midY, bounds.maxY - 17))
    if box.minX - 40 > bounds.minX { return CGPoint(x: box.minX - 22, y: y) }
    if box.maxX + 40 < bounds.maxX { return CGPoint(x: box.maxX + 22, y: y) }
    return CGPoint(x: anchor.x, y: anchor.y + 23 * dy)
  }
  var path: CGPath {
    let p = CGMutablePath()
    func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: anchor.x + x * dx, y: anchor.y + y * dy)
    }
    switch mark {
    case .arrow:
      p.move(to: at(71, 69))
      p.addCurve(to: at(0, 10), control1: at(27, 68), control2: at(5, 44))
      p.move(to: at(14, 20))
      p.addQuadCurve(to: at(0, 10), control: at(6, 15))
      p.addQuadCurve(to: at(-8, 26), control: at(-5, 17))
    case .circle:
      let r = box.insetBy(dx: -10, dy: -6).intersection(bounds.insetBy(dx: 4, dy: 4))
      let w = r.width
      let h = r.height
      func q(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: r.minX + x * w, y: r.minY + y * h)
      }
      p.move(to: q(0.65, 0.02))
      p.addCurve(to: q(0, 0.55), control1: q(0.29, -0.05), control2: q(0.005, 0.1))
      p.addCurve(to: q(0.56, 0.99), control1: q(-0.005, 0.97), control2: q(0.33, 1.05))
      p.addCurve(to: q(1, 0.44), control1: q(0.86, 0.94), control2: q(1, 0.76))
      p.addCurve(to: q(0.55, 0.06), control1: q(1, 0.1), control2: q(0.8, -0.02))
    case .highlight:
      let y = box.midY
      p.move(to: CGPoint(x: box.minX, y: y + 1.5))
      p.addQuadCurve(to: CGPoint(x: box.maxX, y: y - 1.5), control: CGPoint(x: box.midX, y: y - 3))
    case .underline:
      let y = min(box.maxY + 5, bounds.maxY - 4)
      p.move(to: CGPoint(x: max(bounds.minX + 4, box.minX - 2), y: y + 1))
      p.addQuadCurve(
        to: CGPoint(x: min(bounds.maxX - 4, box.maxX + 3), y: y),
        control: CGPoint(x: box.midX, y: y - 3))
    case .star:
      let c = symbolCenter
      for i in 0...10 {
        let a = CGFloat(i) * .pi / 5 - 1.68
        let r: CGFloat = i.isMultiple(of: 2) ? 13 : 6
        let v = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
        if i == 0 { p.move(to: v) } else { p.addLine(to: v) }
      }
    case .check:
      let c = symbolCenter
      p.move(to: CGPoint(x: c.x - 11, y: c.y))
      p.addLine(to: CGPoint(x: c.x - 4, y: c.y + 8))
      p.addQuadCurve(
        to: CGPoint(x: c.x + 12, y: c.y - 10), control: CGPoint(x: c.x + 4, y: c.y - 4))
    }
    return p
  }
  var area: CGRect {
    let pad: CGFloat = 23
    return path.boundingBoxOfPath.union(titleBox).insetBy(dx: -pad, dy: -pad).intersection(bounds)
      .integral
  }
}

final class InkView: NSView {
  override var isFlipped: Bool { true }
  static let cyan = NSColor(srgbRed: 0.23, green: 0.90, blue: 1, alpha: 1)
  static let cobalt = NSColor(srgbRed: 0.10, green: 0.31, blue: 0.92, alpha: 1)
  var text: NSAttributedString?
  var titleBox = CGRect.null
  var labelStyle: Backing = .darkCard
  init(_ ink: Ink, animate: Bool, sample: (CGRect) -> [UInt8]) {
    let area = ink.area
    super.init(frame: CGRect(origin: .zero, size: area.size))
    wantsLayer = true
    let line = ink.path
    var transform = CGAffineTransform(translationX: -area.minX, y: -area.minY)
    let tone = ReplyTone(samples: sample(line.boundingBoxOfPath.insetBy(dx: -4, dy: -4)))
    let busy = tone?.ink == nil
    func stroke(_ color: NSColor, _ width: CGFloat) {
      let shape = CAShapeLayer()
      shape.frame = bounds
      shape.contentsScale = 2
      shape.path = line.copy(using: &transform)
      shape.strokeColor = color.cgColor
      shape.lineWidth = width
      shape.lineCap = .round
      shape.lineJoin = .round
      shape.fillColor = nil
      layer?.addSublayer(shape)
      if animate {
        let a = CABasicAnimation(keyPath: "strokeEnd")
        a.fromValue = 0
        a.toValue = 1
        a.duration = ink.mark == .circle ? 0.42 : 0.32
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        shape.add(a, forKey: "trace")
      }
    }
    let marker = ink.mark == .highlight
    let color = ink.color ?? (marker ? .yellow : .blue)
    let pigment = color.pigment(onDark: tone?.dark == true)
    if marker {
      stroke(pigment.withAlphaComponent(0.42), min(34, max(10, ink.box.height + 4)))
    } else {
      if busy || color == .yellow {
        stroke(color == .yellow ? .black.withAlphaComponent(0.3) : .white, 4.5)
      }
      stroke(pigment, 2.7)
    }
    if animate, let trace = line.copy(using: &transform) {
      // The nib and stroke use the same path and easing in display points.
      let tip = CAShapeLayer()
      tip.contentsScale = 2
      let pen = CGMutablePath()
      pen.move(to: .zero)
      pen.addLine(to: .init(x: 2, y: -7))
      pen.addLine(to: .init(x: 12, y: -17))
      pen.addQuadCurve(to: .init(x: 17, y: -12), control: .init(x: 18, y: -18))
      pen.addLine(to: .init(x: 7, y: -2))
      pen.closeSubpath()
      tip.path = pen
      tip.fillColor = NSColor(white: 0.06, alpha: 0.98).cgColor
      tip.strokeColor = NSColor.white.cgColor
      tip.lineWidth = 1.25
      tip.lineJoin = .round
      tip.opacity = 0
      layer?.addSublayer(tip)
      let travel = CAKeyframeAnimation(keyPath: "position")
      travel.path = trace
      travel.calculationMode = .paced
      let visibility = CABasicAnimation(keyPath: "opacity")
      visibility.fromValue = 1
      visibility.toValue = 1
      let group = CAAnimationGroup()
      let duration = ink.mark == .circle ? 0.42 : 0.32
      group.duration = duration
      travel.duration = duration
      visibility.duration = duration
      group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      group.animations = [travel, visibility]
      tip.add(group, forKey: "write")
    }
    if let label = ink.label {
      labelStyle = ReplySurface.glass.backing(on: ReplyTone(samples: sample(ink.titleBox)))
      titleBox = ink.titleBox.offsetBy(dx: -area.minX, dy: -area.minY)
      text = NSAttributedString(
        string: label, attributes: [.font: Ink.font, .foregroundColor: labelStyle.foreground])
    }
  }
  required init?(coder: NSCoder) { nil }
  override func draw(_ dirtyRect: NSRect) {
    guard let text else { return }
    if labelStyle.isCard {
      labelStyle.background.setFill()
      NSBezierPath(roundedRect: titleBox, xRadius: 15, yRadius: 15).fill()
    }
    let size = text.size()
    text.draw(at: CGPoint(x: titleBox.midX - size.width / 2, y: titleBox.midY - size.height / 2))
  }
}

@MainActor
final class Annotation {
  private let panel = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private var dismiss: Task<Void, Never>?
  init() {
    panel.ignoresMouseEvents = true
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
  }
  func hide() {
    dismiss?.cancel()
    panel.orderOut(nil)
  }
  func show(_ ink: Ink, frame: Frame) {
    hide()
    let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let view = InkView(ink, animate: motion) { (try? frame.samples(in: $0)) ?? [] }
    panel.setFrame(flip(ink.area), display: false)
    panel.contentView = view
    panel.alphaValue = 1
    panel.orderFrontRegardless()
    dismiss = Task { @MainActor [weak self] in
      do {
        try await Task.sleep(nanoseconds: 6_000_000_000)
        if motion {
          for i in 1...14 {
            try await Task.sleep(nanoseconds: 16_000_000)
            self?.panel.alphaValue = 1 - CGFloat(i) / 14
          }
        }
        self?.panel.orderOut(nil)
      } catch {}
    }
  }
}

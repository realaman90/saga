import SwiftUI

// How the notebook looks: white paper (navy at night), one coral pen, doors, and the blue ribbon
// that runs through a day. Drawn in code, so it stays sharp and needs no files.

enum NotebookColor {
  static let sheet = color(0xFFFFFF, 0x13203A)
  static let ink = color(0x0A1A33, 0xF1F6FF)
  static let quiet = color(0x4C5A72, 0xA9B8D3)
  static let ice = color(0xE4F4FF, 0x23365A)
  static let blue = color(0x0A49E8, 0x2A62F0)
  static let coral = Color(nsColor: Pen.coral)
  static let sun = color(0xFFB01F, 0xE79A10)
  static let marker = color(0xFFE1A6, 0x6B5320)
  static let sky = color(0x7BE9FF, 0x7BE9FF)
  static let edge = color(0xD9E4F1, 0x2A3D61)
  /// The quiet side of Settings, and the tiles on it.
  static let soft = color(0xF1F5FA, 0x1C2A49)

  private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        return NSColor(
          srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
          blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
      })
  }
}

// MARK: - Small pen drawings, 40 by 40

struct Doodle: Shape {
  enum Kind { case pen, window, globe, swap, book, day, glasses, loop, tick, talk, pause }
  let kind: Kind

  func path(in rect: CGRect) -> Path {
    var p = Path()
    func line(_ points: [(CGFloat, CGFloat)], closed: Bool = false) {
      p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
      if closed { p.closeSubpath() }
    }
    func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) {
      p.addEllipse(in: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
    }
    switch kind {
    case .pen:
      line([(8, 31), (11, 21), (28, 5), (34, 11), (18, 28)], closed: true)
      line([(24, 9), (30, 15)])
    case .window:
      p.addRoundedRect(
        in: CGRect(x: 5, y: 7, width: 30, height: 26), cornerSize: CGSize(width: 4, height: 4))
      line([(5, 15), (35, 15)])
      line([(10, 11), (10.1, 11)])
      line([(15, 11), (15.1, 11)])
    case .globe:
      oval(20, 20, 15, 15)
      oval(20, 20, 6, 15)
      line([(5, 20), (35, 20)])
    case .swap:
      line([(6, 14), (32, 14)])
      line([(26, 7), (33, 14), (26, 21)])
      line([(34, 27), (8, 27)])
      line([(14, 20), (7, 27), (14, 34)])
    case .book:
      p.addRoundedRect(
        in: CGRect(x: 8, y: 4, width: 25, height: 32), cornerSize: CGSize(width: 3, height: 3))
      line([(14, 4), (14, 36)])
      line([(19, 13), (28, 13)])
      line([(19, 20), (28, 20)])
    case .day:
      oval(20, 20, 15, 15)
      line([(20, 11), (20, 20), (27, 24)])
    case .glasses:
      oval(11, 22, 7, 7)
      oval(29, 22, 7, 7)
      p.move(to: CGPoint(x: 18, y: 21))
      p.addQuadCurve(to: CGPoint(x: 22, y: 21), control: CGPoint(x: 20, y: 18))
    case .loop:
      p.addArc(
        center: CGPoint(x: 20, y: 21), radius: 13, startAngle: .degrees(-40), endAngle: .degrees(265),
        clockwise: false)
      line([(13, 3), (20, 8), (14, 14)])
    case .tick:
      line([(6, 21), (16, 31), (35, 8)])
    case .talk:
      line([(12, 36), (12, 29), (8, 29), (5, 26), (5, 9), (8, 6), (32, 6), (35, 9), (35, 26), (32, 29), (20, 29)], closed: true)
    case .pause:
      line([(13, 8), (13, 32)])
      line([(27, 8), (27, 32)])
    }
    return p.applying(
      CGAffineTransform(translationX: rect.minX, y: rect.minY)
        .scaledBy(x: rect.width / 40, y: rect.height / 40))
  }
}

struct Sketch: View {
  let kind: Doodle.Kind
  var size: CGFloat = 30

  var body: some View {
    Doodle(kind: kind)
      .stroke(
        NotebookColor.coral,
        style: StrokeStyle(lineWidth: max(1.7, size * 0.078), lineCap: .round, lineJoin: .round))
      .frame(width: size, height: size)
      .accessibilityHidden(true)
  }
}

extension MemoryPage {
  var doodle: Doodle.Kind {
    if basis == .corrected { return .swap }
    switch fact.kind {
    case .app: return .window
    case .website: return .globe
    case .preference: return .pen
    }
  }
}

extension AskedLine.Ending {
  var doodle: Doodle.Kind {
    switch self {
    case .done: .tick
    case .answered: .talk
    case .stopped: .pause
    }
  }
}

// MARK: - Calendar leaves

/// One day, like a leaf from a tear-off calendar. "Lately" has a loop where the number goes.
struct DayLeaf: View {
  let name: String
  /// Nil for "Lately".
  let number: Int?
  let open: Bool

  static let height: CGFloat = 50

  var body: some View {
    VStack(spacing: 0) {
      Text(name)
        .font(.system(size: 10.5, weight: .bold))
        .foregroundStyle(open ? .white : NotebookColor.quiet)
        .lineLimit(1).minimumScaleFactor(0.75).padding(.horizontal, 4)
        .frame(maxWidth: .infinity).frame(height: 18)
        .background(open ? NotebookColor.blue : NotebookColor.ice)
      Group {
        if let number {
          Text(String(number)).font(.system(size: 18, weight: .black).monospacedDigit())
        } else {
          Sketch(kind: .loop, size: 19)
        }
      }
      .frame(maxHeight: .infinity)
    }
    .frame(minWidth: 62, maxWidth: 74).frame(height: Self.height)
    .background(NotebookColor.sheet)
    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 9, style: .continuous)
        .stroke(open ? NotebookColor.blue : NotebookColor.edge, lineWidth: open ? 2 : 1))
    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
  }
}

/// Two weeks of small dots, the days it was asked for filled in.
struct DayDots: View {
  let days: [Bool]

  var body: some View {
    HStack(spacing: 5) {
      ForEach(days.indices, id: \.self) { index in
        Circle().fill(days[index] ? NotebookColor.coral : NotebookColor.ice)
          .frame(width: 9, height: 9)
      }
    }
    .accessibilityHidden(true)
  }
}

// MARK: - Doors

struct Door<Sign: View>: View {
  let color: Color
  var knob: Color = .white
  @ViewBuilder let sign: () -> Sign

  static var size: CGSize { CGSize(width: 74, height: 104) }

  var body: some View {
    UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12, style: .continuous)
      .fill(color)
      .overlay { sign().offset(y: -14) }
      .overlay(alignment: .trailing) {
        Circle().fill(knob).frame(width: 8, height: 8).padding(.trailing, 8).offset(y: 18)
      }
      .frame(width: Self.size.width, height: Self.size.height)
      .accessibilityHidden(true)
  }
}

struct DoorSign: Shape {
  enum Kind { case lock, noEye, plus }
  let kind: Kind

  func path(in rect: CGRect) -> Path {
    var p = Path()
    switch kind {
    case .lock:
      p.addRoundedRect(
        in: CGRect(x: 5, y: 17, width: 30, height: 20), cornerSize: CGSize(width: 3, height: 3))
      p.move(to: CGPoint(x: 10, y: 17))
      p.addLine(to: CGPoint(x: 10, y: 13))
      p.addArc(
        center: CGPoint(x: 20, y: 13), radius: 10, startAngle: .degrees(180), endAngle: .degrees(0),
        clockwise: false)
      p.addLine(to: CGPoint(x: 30, y: 17))
    case .noEye:
      p.move(to: CGPoint(x: 2, y: 20))
      p.addQuadCurve(to: CGPoint(x: 38, y: 20), control: CGPoint(x: 20, y: 2))
      p.addQuadCurve(to: CGPoint(x: 2, y: 20), control: CGPoint(x: 20, y: 38))
      p.move(to: CGPoint(x: 6, y: 35))
      p.addLine(to: CGPoint(x: 34, y: 5))
    case .plus:
      p.move(to: CGPoint(x: 20, y: 6))
      p.addLine(to: CGPoint(x: 20, y: 34))
      p.move(to: CGPoint(x: 6, y: 20))
      p.addLine(to: CGPoint(x: 34, y: 20))
    }
    return p.applying(
      CGAffineTransform(translationX: rect.minX, y: rect.minY)
        .scaledBy(x: rect.width / 40, y: rect.height / 40))
  }
}

extension DoorSign.Kind {
  @ViewBuilder var drawn: some View {
    DoorSign(kind: self)
      .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
      .frame(width: 34, height: 34)
  }
}

// MARK: - The ribbon through a day

/// One row's bend. Rows alternate, and each starts in the direction the last one ended.
struct RibbonBend: Shape {
  let right: Bool

  func path(in rect: CGRect) -> Path {
    let x = rect.midX
    let out = right ? rect.maxX : rect.minX
    var p = Path()
    p.move(to: CGPoint(x: x, y: rect.minY))
    p.addCurve(
      to: CGPoint(x: x, y: rect.maxY),
      control1: CGPoint(x: out, y: rect.minY + rect.height / 3),
      control2: CGPoint(x: out, y: rect.minY + rect.height * 2 / 3))
    return p
  }
}

struct Ribbon: View {
  let index: Int
  let count: Int

  private func shade(_ step: Int) -> Color {
    let t = min(1, Double(step) / Double(max(count, 1)))
    let from = (0x7B / 255.0, 0xE9 / 255.0, 1.0), to = (0x1C / 255.0, 0x58 / 255.0, 0xF0 / 255.0)
    return Color(
      .sRGB, red: from.0 + (to.0 - from.0) * t, green: from.1 + (to.1 - from.1) * t,
      blue: from.2 + (to.2 - from.2) * t)
  }

  var body: some View {
    RibbonBend(right: index % 2 == 0)
      .stroke(
        LinearGradient(
          colors: [shade(index), shade(index + 1)], startPoint: .top, endPoint: .bottom),
        style: StrokeStyle(lineWidth: 9, lineCap: .round)
      )
      .frame(width: 22)
      .accessibilityHidden(true)
  }
}

/// Long pages scroll. Lines fade at the edges instead of being cut in half.
struct FadingScroll<Content: View>: View {
  @ViewBuilder let content: () -> Content

  var body: some View {
    ScrollView { content().padding(.vertical, 12) }
      .scrollBounceBehavior(.basedOnSize)
      .mask(
        VStack(spacing: 0) {
          LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
            .frame(height: 12)
          Color.black
          LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
            .frame(height: 12)
        })
  }
}

// MARK: - Buttons

struct PillStyle: ButtonStyle {
  var strong = false
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 12.5, weight: .bold))
      .foregroundStyle(strong ? .white : NotebookColor.ink)
      .multilineTextAlignment(.center)
      .padding(.horizontal, 12).padding(.vertical, 6)
      .background(
        strong ? NotebookColor.blue : NotebookColor.ice, in: RoundedRectangle(cornerRadius: 14, style: .continuous)
      )
      .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
      .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.4)
  }
}

/// A small round button for what is needed less often. Its name shows on hover.
struct DotStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  @State private var over = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 11.5, weight: .bold))
      .foregroundStyle(over ? NotebookColor.ink : NotebookColor.quiet)
      .frame(width: 26, height: 26)
      .background(over ? NotebookColor.ice : .clear, in: Circle())
      .contentShape(Circle())
      .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
      .onHover { over = $0 }
  }
}

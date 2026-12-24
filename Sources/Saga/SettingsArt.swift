import SwiftUI

// How the new Settings looks: official logos, Saga's own face, and the one coral pen. The colours
// and the small buttons are the notebook's.

// MARK: - Standing still

private struct StillKey: EnvironmentKey { static let defaultValue: Bool? = nil }
extension EnvironmentValues {
  /// Pictures in the tests stand still, whatever this Mac is set to.
  var settingsStill: Bool? {
    get { self[StillKey.self] }
    set { self[StillKey.self] = newValue }
  }
}

/// Less motion: nothing slides, grows or draws itself.
@propertyWrapper struct Still: DynamicProperty {
  @Environment(\.accessibilityReduceMotion) private var less
  @Environment(\.settingsStill) private var asked
  var wrappedValue: Bool { asked ?? less }
}

// MARK: - Logos

@MainActor enum Logo {
  /// The tests have no app around them and read the files from the repository.
  static var folder: URL? = Bundle.main.resourceURL?.appendingPathComponent("logos")
  private static var seen = [String: NSImage]()

  static func image(_ helper: Helper) -> NSImage? {
    let file: String
    switch helper {
    case .plan, .company(.anthropic): file = "claude"
    case .local, .company(.ollama): file = "ollama"
    case .chatGPT, .company(.openAI): file = "openai"
    case .company(.gemini): file = "gemini"
    case .company(.openRouter): file = "openrouter"
    // No official file for these yet, so they get a plain drawing and never a copy of a logo.
    case .mac, .company(.cloudflare), .company(.soniox), .company(.fish): return nil
    }
    return named(file)
  }
  static func named(_ file: String) -> NSImage? {
    if let image = seen[file] { return image }
    let image = folder.flatMap { NSImage(contentsOf: $0.appendingPathComponent(file + ".webp")) }
    seen[file] = image
    return image
  }

  static func symbol(_ helper: Helper) -> String {
    switch helper {
    case .mac: "laptopcomputer"
    case .company(.cloudflare): "cloud"
    case .company(.soniox), .company(.fish): "waveform"
    default: "circle.dotted"
    }
  }
}

/// Always on white, because that is how the marks are meant to be seen.
struct LogoTile: View {
  let helper: Helper
  var size: CGFloat = 34

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: size * 0.29, style: .continuous).fill(.white)
      if let image = Logo.image(helper) {
        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
          .padding(size * 0.15)
      } else {
        Image(systemName: Logo.symbol(helper))
          .font(.system(size: size * 0.46, weight: .semibold))
          .foregroundStyle(Color(nsColor: Pen.navy))
      }
    }
    .frame(width: size, height: size)
    .overlay(
      RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
        .stroke(Color(nsColor: Pen.navy).opacity(0.09)))
    .accessibilityHidden(true)
  }
}

// MARK: - Saga's face

@MainActor enum Portrait {
  /// The tests put the file from the repository here.
  static var book: FaceBook? = FaceBook.bundled

  /// One fixed moment of a mood.
  static func look(
    _ mood: NotchMotionState, _ book: FaceBook, amber: Bool = false, hidden: Bool = false,
    gaze: CGPoint = CGPoint(x: 0, y: 0.25)
  ) -> FaceLook {
    var motion = FaceMotion(book)
    motion.show(mood, at: 0)
    motion.amber = amber
    motion.hidden = hidden
    motion.gaze = gaze
    motion.advance(to: 0, still: true)
    return motion.look
  }

  static func look(_ job: Job?, _ book: FaceBook) -> FaceLook {
    switch job {
    case .think, .listen, .quick: return look(job!.mood, book)
    case .talk, nil: return FaceLook(pose: book.rest)
    }
  }

  /// The two faces the notch never makes: talking, with the mouth open, and asleep.
  static func draw(_ job: Job?, _ book: FaceBook, in ctx: CGContext) {
    let look = look(job, book)
    guard job == nil || job == .talk else { return draw(look, book, starry: false, in: ctx) }
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    if job == nil {
      ctx.setStrokeColor(.white)
      ctx.setLineWidth(7)
      for eye in book.eyes {
        ctx.move(to: CGPoint(x: eye.x - 14, y: eye.y + 2))
        ctx.addQuadCurve(
          to: CGPoint(x: eye.x + 14, y: eye.y + 2), control: CGPoint(x: eye.x, y: eye.y + 15))
      }
      ctx.strokePath()
      ctx.setStrokeColor(CGColor(srgbRed: 0.74, green: 0.78, blue: 0.86, alpha: 1))
      ctx.move(to: CGPoint(x: book.pivot.x - 11, y: 82))
      ctx.addLine(to: CGPoint(x: book.pivot.x + 11, y: 82))
      ctx.strokePath()
      return
    }
    draw(look, book, starry: false, without: .mouth, in: ctx)
    let mouth = CGMutablePath()
    let (x, y) = (book.pivot.x, CGFloat(72))
    mouth.move(to: CGPoint(x: x - 21, y: y))
    mouth.addLine(to: CGPoint(x: x + 21, y: y))
    mouth.addQuadCurve(to: CGPoint(x: x, y: y + 21), control: CGPoint(x: x + 19, y: y + 21))
    mouth.addQuadCurve(to: CGPoint(x: x - 21, y: y), control: CGPoint(x: x - 19, y: y + 21))
    mouth.closeSubpath()
    ctx.addPath(mouth)
    ctx.addPath(mouth.copy(strokingWithWidth: 4, lineCap: .round, lineJoin: .round, miterLimit: 4))
    ctx.clip()
    let shades = [CGColor(srgbRed: 0.48, green: 0.91, blue: 1, alpha: 1), CGColor(srgbRed: 0.18, green: 0.42, blue: 0.94, alpha: 1)]
    if let blend = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: shades as CFArray, locations: nil) {
      ctx.drawLinearGradient(
        blend, start: CGPoint(x: x - 23, y: y), end: CGPoint(x: x + 23, y: y),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
  }

  static func draw(
    _ look: FaceLook, _ book: FaceBook, starry: Bool, without gone: FaceArt.Part? = nil,
    in ctx: CGContext
  ) {
    for part in FaceArt.Part.allCases where part != gone && (part != .sparks || starry) {
      let cut = FaceArt.cut(part, book)
      ctx.saveGState()
      ctx.translateBy(x: cut.midX, y: cut.midY)
      ctx.concatenate(FaceArt.lean(part, look, book, together: true))
      ctx.translateBy(x: -cut.midX, y: -cut.midY)
      FaceArt.draw(part, look, book, in: ctx)
      ctx.restoreGState()
    }
  }
}

/// A face that stands still. The card it is drawn on is 140 by 100.
struct FacePicture: View {
  let look: FaceLook
  var starry = false
  var width: CGFloat = 140

  var body: some View {
    Canvas { context, size in
      guard let book = Portrait.book else { return }
      context.withCGContext { ctx in
        ctx.scaleBy(x: size.width / 140, y: size.width / 140)
        Portrait.draw(look, book, starry: starry, in: ctx)
      }
    }
    .frame(width: width, height: width * 100 / 140)
    .accessibilityHidden(true)
  }
}

/// The same face as in the notch, alive. Without motion it is a picture.
struct LiveFace: View {
  var mood: NotchMotionState = .idle
  var level: CGFloat = 0
  var amber = false
  var hidden = false
  var gaze = CGPoint(x: 0, y: 0.25)
  var width: CGFloat = 140
  @Still private var still

  var body: some View {
    if let book = Portrait.book {
      if still {
        FacePicture(
          look: Portrait.look(mood, book, amber: amber, hidden: hidden, gaze: gaze),
          starry: mood == .confirm, width: width)
      } else {
        Moving(book: book, face: self).frame(width: width, height: width * 100 / 140)
      }
    } else {
      Image(nsImage: SagaArtwork.icon).resizable().frame(width: width / 2, height: width / 2)
        .frame(width: width, height: width * 100 / 140)
    }
  }

  private struct Moving: NSViewRepresentable {
    let book: FaceBook
    let face: LiveFace
    func makeNSView(context: Context) -> NotchFaceView {
      let size = CGSize(width: face.width, height: face.width * 100 / 140)
      let view = NotchFaceView(book, frame: NSRect(origin: .zero, size: size))
      let k = face.width / 140
      view.place(.whole(at: CGPoint(x: 70 * k, y: 54 * k), scale: k), animated: false)
      return view
    }
    func updateNSView(_ view: NotchFaceView, context: Context) {
      view.show(
        face.mood, level: face.level, voiced: false, amber: face.amber, hidden: face.hidden,
        gaze: face.gaze)
    }
  }
}

/// Black with round lower corners, like the notch.
struct NotchShape: Shape {
  var radius: CGFloat
  func path(in rect: CGRect) -> Path {
    UnevenRoundedRectangle(
      bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous
    ).path(in: rect)
  }
}

enum Night {
  static let black = Color(.sRGB, red: 5 / 255, green: 8 / 255, blue: 15 / 255)
  static let quiet = Color(.sRGB, red: 188 / 255, green: 200 / 255, blue: 220 / 255)
  static let field = Color(.sRGB, red: 24 / 255, green: 33 / 255, blue: 53 / 255)
}

/// The face Saga makes while doing one job. Nil is resting.
struct JobPicture: View {
  let job: Job?
  let book: FaceBook
  var width: CGFloat = 116
  var body: some View {
    Canvas { context, size in
      context.withCGContext { ctx in
        ctx.scaleBy(x: size.width / 140, y: size.width / 140)
        Portrait.draw(job, book, in: ctx)
      }
    }.frame(width: width, height: width * 100 / 140)
  }
}

struct JobFace: View {
  let job: Job?
  var width: CGFloat = 70

  var body: some View {
    ZStack {
      NotchShape(radius: width * 0.24).fill(Night.black)
      if let book = Portrait.book {
        JobPicture(job: job, book: book, width: width * 1.06).offset(y: -width * 0.03)
      }
    }
    .frame(width: width, height: width * 50 / 70)
    .clipShape(NotchShape(radius: width * 0.24))
    .accessibilityHidden(true)
  }
}

// MARK: - The pen

/// One stroke of the coral pen. It draws itself once, unless less motion is on.
struct PenLine: View {
  let strokes: (CGSize) -> [Pen.Stroke]
  var delay: Double = 0
  @Still private var still
  @State private var drawn = false

  var body: some View {
    GeometryReader { place in
      let all = strokes(place.size)
      ForEach(all.indices, id: \.self) { index in
        Path(all[index].ribbon).fill(NotebookColor.coral)
          .mask(
            Path(all[index].spine).trim(from: 0, to: drawn || still ? 1 : 0)
              .stroke(style: StrokeStyle(lineWidth: all[index].width * 2.4, lineCap: .round))
              .animation(
                still ? nil : .easeOut(duration: all[index].duration).delay(delay + all[index].delay),
                value: drawn))
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onAppear { drawn = true }
  }
}

extension View {
  /// A box drawn by hand round something that is chosen.
  func ringed(_ on: Bool) -> some View {
    overlay {
      if on {
        PenLine(strokes: { size in
          [
            Pen.Stroke(
              points: Self.ring(CGRect(origin: .zero, size: size).insetBy(dx: -3, dy: -3)),
              width: 4.5, edge: 0)
          ]
        })
      }
    }
  }
  /// Once round with soft corners, at any width, and a bit past where it began.
  private static func ring(_ r: CGRect) -> [CGPoint] {
    let c = min(20, min(r.width, r.height) * 0.36)
    var points = [CGPoint]()
    func side(_ a: CGPoint, _ b: CGPoint, bow: CGVector) {
      for i in 0..<10 {
        let t = CGFloat(i) / 10
        let bend = sin(t * .pi)
        points.append(
          CGPoint(x: a.x + (b.x - a.x) * t + bow.dx * bend, y: a.y + (b.y - a.y) * t + bow.dy * bend))
      }
    }
    func corner(_ x: CGFloat, _ y: CGFloat, from start: CGFloat, lift: CGFloat = 0) {
      for i in 0..<8 {
        let angle = start + CGFloat(i) / 8 * .pi / 2
        points.append(CGPoint(x: x + c * cos(angle), y: y + (c + lift) * sin(angle)))
      }
    }
    side(
      CGPoint(x: r.minX + c, y: r.minY + 1.5), CGPoint(x: r.maxX - c, y: r.minY),
      bow: CGVector(dx: 0, dy: -1.2))
    corner(r.maxX - c, r.minY + c, from: -.pi / 2)
    side(
      CGPoint(x: r.maxX, y: r.minY + c), CGPoint(x: r.maxX - 0.5, y: r.maxY - c),
      bow: CGVector(dx: 1.2, dy: 0))
    corner(r.maxX - c - 0.5, r.maxY - c, from: 0)
    side(
      CGPoint(x: r.maxX - c, y: r.maxY), CGPoint(x: r.minX + c, y: r.maxY - 0.5),
      bow: CGVector(dx: 0, dy: 1.4))
    corner(r.minX + c, r.maxY - c - 0.5, from: .pi / 2)
    side(
      CGPoint(x: r.minX, y: r.maxY - c), CGPoint(x: r.minX + 0.5, y: r.minY + c),
      bow: CGVector(dx: -1.2, dy: 0))
    corner(r.minX + c, r.minY + c, from: .pi, lift: 2.5)
    let past = min(r.width * 0.42, 130)
    side(
      CGPoint(x: r.minX + c, y: r.minY - 2.5), CGPoint(x: r.minX + c + past, y: r.minY - 3.5),
      bow: CGVector(dx: 0, dy: -0.6))
    return points
  }
  /// A loop round one word or button.
  func looped(delay: Double = 0.3) -> some View {
    overlay {
      PenLine(
        strokes: { size in
          [
            Pen.Stroke(
              points: Pen.loop(
                around: CGRect(origin: .zero, size: size), room: CGSize(width: 12, height: 6)),
              width: 4, edge: 0)
          ]
        }, delay: delay)
    }
  }
}

/// A small tick, drawn with the pen.
struct PenTick: View {
  var body: some View {
    Doodle(kind: .tick)
      .stroke(NotebookColor.coral, style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
      .frame(width: 13, height: 13).accessibilityHidden(true)
  }
}

/// Your voice, and who gets it.
struct VoiceWay: View {
  let helper: Helper
  var size: CGFloat = 34

  var body: some View {
    HStack(spacing: 10) {
      Canvas { context, box in
        let k = box.width / 34
        context.scaleBy(x: k, y: k)
        context.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: 34, height: 34)), with: .color(NotebookColor.sun))
        let navy = GraphicsContext.Shading.color(Color(nsColor: Pen.navy))
        for x in [11.0, 23.0] {
          context.fill(Path(ellipseIn: CGRect(x: x - 1.9, y: 11.6, width: 3.8, height: 4.6)), with: navy)
        }
        var mouth = Path()
        mouth.move(to: CGPoint(x: 10.4, y: 20.6))
        mouth.addQuadCurve(to: CGPoint(x: 23.6, y: 20.6), control: CGPoint(x: 17, y: 30))
        mouth.closeSubpath()
        context.fill(mouth, with: navy)
      }
      .frame(width: size, height: size)
      PenLine(strokes: { box in
        let end = box.width - 5
        let points = stride(from: 4.0, to: end - 12, by: 6).map { x -> CGPoint in
          let grow = sin(min(1, x / box.width) * .pi)
          return CGPoint(x: x, y: box.height / 2 + sin(x / 9 * 1.7) * 8 * grow)
        }
        let tip = CGPoint(x: end, y: box.height / 2)
        return [
          Pen.Stroke(points: Pen.curve(points + [tip], steps: 4), width: 4.5, edge: 0, duration: 0.6),
          Pen.Stroke(
            points: Pen.head(at: tip, angle: 0, length: 11), width: 4.5, edge: 0, from: 0.7, to: 0.7,
            duration: 0.15, delay: 0.55),
        ]
      })
      .frame(height: 30)
      LogoTile(helper: helper, size: size)
    }
    .accessibilityHidden(true)
  }
}

// MARK: - Words and buttons

/// Plain words with some of them **heavy**.
struct Said: View {
  let text: String
  var size: CGFloat = 14
  init(_ text: String, size: CGFloat = 14) {
    self.text = text
    self.size = size
  }
  var body: some View {
    let parts = text.components(separatedBy: "**")
    parts.enumerated().reduce(Text("")) { done, part in
      done + Text(part.element).fontWeight(part.offset % 2 == 1 ? .heavy : .medium)
    }
    .font(.system(size: size)).lineSpacing(2)
    .fixedSize(horizontal: false, vertical: true)
  }
}

struct BigTitle: View {
  let text: String
  var body: some View {
    Text(text).font(.system(size: 26, weight: .black)).tracking(-0.6)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
  }
}

/// The big button of a page or a card.
struct BigButton: ButtonStyle {
  enum Look { case strong, soft, night, nightSoft }
  var look = Look.strong
  var wide = true
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    let (back, ink): (Color, Color) =
      switch look {
      case .strong: (NotebookColor.blue, .white)
      case .soft: (NotebookColor.sheet, NotebookColor.ink)
      case .night: (.white, Color(nsColor: Pen.navy))
      case .nightSoft: (Night.field, .white)
      }
    configuration.label
      .font(.system(size: 14, weight: .heavy))
      .foregroundStyle(ink).multilineTextAlignment(.center)
      .padding(.horizontal, 20).padding(.vertical, 6)
      .frame(maxWidth: wide ? .infinity : nil, minHeight: 42)
      .background(back, in: Capsule())
      .contentShape(Capsule())
      .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
  }
}

/// OpenAI asks for this button as it is: its logo and these words, in black or white.
struct ChatGPTButton: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  @Environment(\.colorScheme) private var scheme
  func makeBody(configuration: Configuration) -> some View {
    let (back, ink): (Color, Color) = scheme == .dark ? (.white, .black) : (.black, .white)
    HStack(spacing: 9) {
      if let logo = Logo.image(.chatGPT) {
        Image(nsImage: logo).renderingMode(.template).resizable().interpolation(.high)
          .scaledToFit().frame(width: 22, height: 22)
      }
      configuration.label.font(.system(size: 14, weight: .heavy))
    }
    .foregroundStyle(ink)
    .frame(maxWidth: .infinity, minHeight: 42)
    .background(back, in: Capsule()).contentShape(Capsule())
    .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
  }
}

extension View {
  /// A line around a pill. The usual, softer ends leave a stray mark at each side.
  func pillLine(_ color: Color = NotebookColor.edge, width: CGFloat = 1.5) -> some View {
    overlay(Capsule(style: .circular).strokeBorder(color, lineWidth: width))
  }
}

/// Google asks for its logo in its own colours and one of these pairs of colours around it.
/// https://developers.google.com/identity/branding-guidelines
struct GoogleButton: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  @Environment(\.colorScheme) private var scheme
  private static func grey(_ hex: UInt32) -> Color {
    Color(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
  }
  func makeBody(configuration: Configuration) -> some View {
    let dark = scheme == .dark
    HStack(spacing: 10) {
      if let logo = Logo.named("google") {
        Image(nsImage: logo).resizable().interpolation(.high).scaledToFit().frame(width: 18, height: 18)
      }
      configuration.label.font(.system(size: 14, weight: .semibold))
    }
    .foregroundStyle(Self.grey(dark ? 0xE3E3E3 : 0x1F1F1F))
    .frame(maxWidth: .infinity, minHeight: 42)
    .background(Self.grey(dark ? 0x131314 : 0xFFFFFF), in: Capsule(style: .circular))
    .pillLine(Self.grey(dark ? 0x8E918F : 0x747775), width: 1)
    .contentShape(Capsule())
    .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
  }
}

struct LinkStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 13, weight: .bold)).underline()
      .contentShape(Rectangle())
      .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
  }
}

/// A tile that can be picked.
struct TileStyle: ButtonStyle {
  var radius: CGFloat = 15
  @State private var over = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        over ? NotebookColor.ice : NotebookColor.soft,
        in: RoundedRectangle(cornerRadius: radius, style: .continuous)
      )
      .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
      .opacity(configuration.isPressed ? 0.75 : 1)
      .onHover { over = $0 }
  }
}

/// One line with a switch, a button or a word at the end.
struct SettingRow<End: View>: View {
  let title: String
  let detail: String
  @ViewBuilder let end: () -> End

  var body: some View {
    HStack(alignment: .center, spacing: 18) {
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.system(size: 15, weight: .heavy))
        if !detail.isEmpty {
          Said(detail, size: 13).foregroundStyle(NotebookColor.quiet)
        }
      }
      Spacer(minLength: 0)
      end()
    }
    .padding(.vertical, 12)
    .overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
  }
}

struct BlueSwitch: View {
  let title: String
  @Binding var on: Bool
  var body: some View {
    Toggle(title, isOn: $on).toggleStyle(DrawnSwitch())
  }
}
/// The switch from the drawings. It stays blue when another window is in front.
private struct DrawnSwitch: ToggleStyle {
  @Still private var still
  @Environment(\.isEnabled) private var enabled
  @Environment(\.colorScheme) private var scheme
  func makeBody(configuration: Configuration) -> some View {
    let on = configuration.isOn
    Button { configuration.isOn.toggle() } label: {
      Capsule().fill(on ? NotebookColor.blue : NotebookColor.quiet.opacity(scheme == .dark ? 0.45 : 0.4))
        .frame(width: 46, height: 27)
        .overlay(alignment: on ? .trailing : .leading) {
          Circle().fill(.white).padding(3).shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
        }
        .contentShape(Capsule())
        .animation(still ? nil : .easeOut(duration: 0.16), value: on)
    }
    .buttonStyle(.plain).opacity(enabled ? 1 : 0.4)
    .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
  }
}

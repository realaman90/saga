import AppKit

/// Keeps every part of an unrolling answer where it will end up, from the first frame. The black
/// shape grows around the words, and the words never move.
private final class ReplyStage: NSView {
  var full = CGSize.zero
  var pinned: [(view: NSView, frame: CGRect)] = []
  var plate: (view: NSView, lip: CGFloat)?

  override func resizeSubviews(withOldSize oldSize: NSSize) {
    guard let plate else { return super.resizeSubviews(withOldSize: oldSize) }
    let dx = (bounds.width - full.width) / 2
    let dy = bounds.height - full.height
    for (view, frame) in pinned { view.frame = frame.offsetBy(dx: dx, dy: dy) }
    let lip = min(plate.lip, max(0, bounds.height - 24))
    plate.view.frame = CGRect(x: 0, y: lip, width: bounds.width, height: bounds.height - lip)
  }
}

/// The edge of an older answer. Pressing it brings that answer forward.
private final class ReplyEdge: NSView {
  var press: (() -> Void)?
  init() {
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerCurve = .continuous
    layer?.cornerRadius = 16
    isHidden = true
    toolTip = translated("Earlier answer")
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(translated("Earlier answer"))
  }
  required init?(coder: NSCoder) { nil }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {
    if bounds.contains(convert(event.locationInWindow, from: nil)) { press?() }
  }
  override func accessibilityPerformPress() -> Bool {
    press?()
    return press != nil
  }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

@MainActor final class ReplyPanel: NSObject {
  private(set) var pane = NSPanel(
    contentRect: .init(x: 0, y: 0, width: 400, height: 120),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  let answer = NSTextField(wrappingLabelWithString: "")
  let sheet = NSScrollView()
  private let plate = NSVisualEffectView()
  private(set) var accessButton: NSButton?
  private var review: (() -> Void)?
  private(set) var backing: Backing = .darkCard
  private(set) var sampled = false
  private(set) var rawText = ""
  private var destination: CGRect?
  var restingFrame: CGRect { destination ?? pane.frame }
  /// True while the answer is the notch itself, unrolled.
  private(set) var hung = false
  /// How many older answers peek out behind this one.
  private(set) var waiting = 0
  /// How much of the notch sits above the words.
  private(set) var hungHeight: CGFloat = 0
  var showEarlier: (() -> Void)?
  /// What it takes to show the same answer again at another bar.
  var surface = ReplySurface.notice
  var hint: AccessHint?
  /// Points at the thing the answer is about. Only the newest answer has it.
  private(set) var showMe: (() -> Void)?
  var correction: String?
  /// The bar this card was last put next to.
  private(set) var neighbour: CGRect?
  private let edges = [ReplyEdge(), ReplyEdge()]
  private let timeLeft = NSView()
  private let line = CAGradientLayer()
  private let stage = ReplyStage()
  private var card = CGSize.zero
  private var page: CGFloat = 0
  private var clickThrough = false
  private var lift: CGFloat = 0

  override init() {
    super.init()
    pane.backgroundColor = .clear
    pane.isOpaque = false
    pane.hasShadow = false
    pane.level = .floating
    pane.hidesOnDeactivate = false
    pane.isReleasedWhenClosed = false
    pane.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    pane.title = translated("Saga reply")
    pane.animationBehavior = .none
    pane.contentView = stage
    // Older answers: two edges in a softer blue, each a little narrower than the one before.
    for (edge, colour) in zip(edges, [(0.106, 0.153, 0.251), (0.192, 0.255, 0.373)]) {
      edge.layer?.backgroundColor = CGColor(
        srgbRed: colour.0, green: colour.1, blue: colour.2, alpha: 1)
      edge.press = { [weak self] in self?.showEarlier?() }
      pane.contentView?.addSubview(edge, positioned: .below, relativeTo: nil)
    }
    pane.contentView?.addSubview(plate)
    timeLeft.wantsLayer = true
    timeLeft.isHidden = true
    line.anchorPoint = CGPoint(x: 0, y: 0.5)
    line.startPoint = CGPoint(x: 0, y: 0.5)
    line.endPoint = CGPoint(x: 1, y: 0.5)
    line.colors = [
      CGColor(srgbRed: 0.31, green: 0.87, blue: 1, alpha: 1),
      CGColor(srgbRed: 0.18, green: 0.42, blue: 0.94, alpha: 1),
    ]
    line.cornerRadius = 1.5
    timeLeft.layer?.addSublayer(line)
    pane.contentView?.addSubview(timeLeft)
    plate.appearance = NSAppearance(named: .darkAqua)
    plate.material = .hudWindow
    plate.blendingMode = .behindWindow
    plate.state = .active
    plate.wantsLayer = true
    plate.layer?.cornerCurve = .continuous
    plate.layer?.masksToBounds = true
    pane.contentView?.addSubview(sheet)
    sheet.documentView = answer
    sheet.hasVerticalScroller = true
    sheet.hasHorizontalScroller = false
    sheet.horizontalScrollElasticity = .none
    sheet.scrollerStyle = .overlay
    sheet.wantsLayer = true
    sheet.layer?.masksToBounds = true
    sheet.drawsBackground = false
    sheet.contentView.drawsBackground = false
    sheet.automaticallyAdjustsContentInsets = false
    sheet.contentInsets = NSEdgeInsetsZero
    answer.isSelectable = true
    answer.isEditable = false
    answer.maximumNumberOfLines = 0
    answer.lineBreakMode = .byWordWrapping
    answer.isBordered = false
    answer.drawsBackground = false
  }

  func offer(_ hint: AccessHint, review: @escaping () -> Void) {
    offer(title: hint.button, review: review)
  }

  func offer(title: String, review: @escaping () -> Void) {
    self.review = review
    let button = NSButton(title: title, target: self, action: #selector(reviewAccess))
    button.bezelStyle = .rounded
    button.bezelColor = .systemBlue
    button.font = .systemFont(ofSize: 13, weight: .semibold)
    button.contentTintColor = .white
    button.setAccessibilityLabel(title)
    button.sizeToFit()
    accessButton?.removeFromSuperview()
    accessButton = button
    pane.contentView?.addSubview(button)
  }

  func offerToShow(_ action: @escaping () -> Void) {
    showMe = action
    offer(title: translated("Show me"), review: action)
  }

  /// A newer answer came, and "that" would now mean the newer one.
  func stopOfferingToShow() {
    guard showMe != nil else { return }
    showMe = nil
    review = nil
    accessButton?.removeFromSuperview()
    accessButton = nil
    if card != .zero {
      card.height -= Self.buttonRow
      sheet.frame.origin.y -= Self.buttonRow
    }
  }
  private static let buttonRow: CGFloat = 46

  @objc private func reviewAccess() {
    let action = review
    review = nil
    action?()
  }

  // Format plain/markdown model text into structured, scannable typography with
  // real paragraph spacing, indented bullet/numbered lists, bold emphasis and inline code.
  static func format(_ raw: String, paper: Bool) -> NSAttributedString {
    let normalizedText = raw
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let baseSize: CGFloat = paper ? 14.5 : 15
    let bodyFont = NSFont.systemFont(ofSize: baseSize, weight: .regular)
    let boldFont = NSFont.systemFont(ofSize: baseSize, weight: .semibold)
    let headingFont = NSFont.systemFont(ofSize: baseSize + 1.5, weight: .semibold)
    let codeFont = NSFont.monospacedSystemFont(ofSize: baseSize - 1, weight: .medium)

    func appendInline(
      _ line: String, to output: NSMutableAttributedString, regular: NSFont,
      style: NSParagraphStyle
    ) {
      let scanner = line
      var idx = scanner.startIndex
      while idx < scanner.endIndex {
        let rest = scanner[idx...]
        if rest.hasPrefix("**"),
          let end = scanner.range(of: "**", range: scanner.index(idx, offsetBy: 2)..<scanner.endIndex)
        {
          let content = String(scanner[scanner.index(idx, offsetBy: 2)..<end.lowerBound])
          if !content.isEmpty {
            output.append(
              NSAttributedString(
                string: content, attributes: [.font: boldFont, .paragraphStyle: style]))
          }
          idx = end.upperBound
          continue
        }
        if rest.hasPrefix("`"),
          let end = scanner.range(of: "`", range: scanner.index(after: idx)..<scanner.endIndex)
        {
          let content = String(scanner[scanner.index(after: idx)..<end.lowerBound])
          if !content.isEmpty {
            output.append(
              NSAttributedString(
                string: content, attributes: [.font: codeFont, .paragraphStyle: style]))
          }
          idx = end.upperBound
          continue
        }
        let nextBold = scanner.range(of: "**", range: scanner.index(after: idx)..<scanner.endIndex)?.lowerBound
        let nextCode = scanner.range(of: "`", range: scanner.index(after: idx)..<scanner.endIndex)?.lowerBound
        let stop = [nextBold, nextCode].compactMap { $0 }.min() ?? scanner.endIndex
        let plain = String(scanner[idx..<stop])
        output.append(
          NSAttributedString(string: plain, attributes: [.font: regular, .paragraphStyle: style]))
        idx = stop
      }
    }

    let lines = normalizedText.components(separatedBy: "\n")
    let out = NSMutableAttributedString()
    var emittedAny = false
    for rawLine in lines {
      let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
      if trimmed.isEmpty { continue }
      if emittedAny {
        out.append(NSAttributedString(string: "\n"))
      }
      emittedAny = true

      let style = NSMutableParagraphStyle()
      style.lineBreakMode = .byWordWrapping
      style.lineSpacing = 3.5

      if let match = trimmed.firstMatch(of: /^#{1,3}\s+(.+)$/) {
        style.paragraphSpacingBefore = out.length > 0 ? 6 : 0
        style.paragraphSpacing = 4
        appendInline(String(match.1), to: out, regular: headingFont, style: style)
      } else if let match = trimmed.firstMatch(of: /^(?:[-*•])\s+(.+)$/) {
        style.firstLineHeadIndent = 4
        style.headIndent = 18
        style.paragraphSpacing = 5
        out.append(
          NSAttributedString(string: "•  ", attributes: [.font: boldFont, .paragraphStyle: style]))
        appendInline(String(match.1), to: out, regular: bodyFont, style: style)
      } else if let match = trimmed.firstMatch(of: /^(\d{1,2}[.)])\s+(.+)$/) {
        style.firstLineHeadIndent = 4
        style.headIndent = 24
        style.paragraphSpacing = 5
        out.append(
          NSAttributedString(
            string: String(match.1) + " ", attributes: [.font: boldFont, .paragraphStyle: style]))
        appendInline(String(match.2), to: out, regular: bodyFont, style: style)
      } else {
        style.paragraphSpacing = 7
        appendInline(trimmed, to: out, regular: bodyFont, style: style)
      }
    }
    return out
  }

  func layout(
    _ text: String, surface: ReplySurface, visible: CGRect, map: ReplyMap?, hud: CGRect,
    avoid: [CGRect], previous: CGRect?, solid: Bool
  ) {
    rawText = text
    let paper = surface == .paper
    sampled = map != nil
    let formatted = Self.format(text, paper: paper)
    answer.attributedStringValue = formatted
    let buttonSpace: CGFloat = accessButton == nil ? 0 : Self.buttonRow
    let natural = max(
      ceil(formatted.size().width) + 42,
      (accessButton?.frame.width ?? 0) + 42,
      64)
    let maxW: CGFloat = paper ? 500 : 448
    let wide: CGFloat = min(visible.width, maxW, max(64, natural))
    func fit(_ width: CGFloat) -> (placement: Placement, height: CGFloat) {
      let document = CGRect(x: 0, y: 0, width: max(1, width - 36), height: 25000)
      let height = ceil(answer.cell!.cellSize(forBounds: document).height) + 6
      let h = min(height + 24 + buttonSpace, 460, visible.height)
      let choice = Placement.best(
        in: visible, size: CGSize(width: width, height: h), hud: hud, avoid: avoid,
        previous: previous, surface: surface, solid: solid || h < height + 24,
        map: map)
      return (choice, height)
    }
    let full = fit(wide)
    var (choice, height) = full
    if !paper && map != nil && full.placement.cost > 0.4 {
      for width: CGFloat in [336, 256] where width < wide - 20 {
        let next = fit(width)
        if next.height <= full.height + 52 && next.placement.cost + 0.36 < choice.cost {
          (choice, height) = next
        }
      }
    }
    let width = choice.box.width
    let h = choice.box.height
    let sideInset: CGFloat = 18
    let verticalInset: CGFloat = 12
    let contentWidth = max(1, width - sideInset * 2)
    let sheetHeight = max(1, h - buttonSpace - verticalInset * 2)
    destination = flip(choice.box)
    pane.setFrame(restingFrame, display: false)
    pane.ignoresMouseEvents = accessButton == nil && !paper && h >= height + 24
    plate.frame = NSRect(x: 0, y: 0, width: width, height: h)
    plate.layer?.cornerRadius = min(16, h / 2)
    sheet.contentInsets = NSEdgeInsetsZero
    sheet.hasHorizontalScroller = false
    sheet.hasVerticalScroller = height > sheetHeight
    sheet.frame = CGRect(x: sideInset, y: buttonSpace + verticalInset, width: contentWidth, height: sheetHeight)
    if let button = accessButton {
      button.setFrameOrigin(.init(x: sideInset, y: 9))
      button.setFrameSize(.init(width: min(button.frame.width, contentWidth), height: 32))
    }
    answer.preferredMaxLayoutWidth = contentWidth
    answer.frame = .init(x: 0, y: 0, width: contentWidth, height: height)
    sheet.contentView.scroll(to: .zero)
    sheet.reflectScrolledClipView(sheet.contentView)
    apply(choice.backing)
  }

  /// Holds the words until the notch has room for them.
  func prepare(_ text: String) { rawText = text }

  /// Makes this answer the notch itself: black, joined to the top of the screen, and hanging from
  /// `bar`. Nothing is written behind the camera, because the words start below the bar.
  func hang(_ text: String, from bar: CGRect, tallest: CGFloat, waiting: Int) {
    // The same answer under a bar that grew or shrank. Keep the place where someone is reading.
    let again = hung && text == rawText && !answer.attributedStringValue.string.isEmpty
    let reading = again ? sheet.contentView.bounds.origin : .zero
    hung = true
    hungHeight = bar.height
    rawText = text
    backing = .darkCard
    let width = max(bar.width, text.count > 320 ? 440 : 360)
    let left: CGFloat = 22
    let content = width - left - 36
    if !again {
      let words = NSMutableAttributedString(attributedString: Self.format(text, paper: false))
      words.addAttribute(
        .foregroundColor, value: NSColor.white, range: NSRange(location: 0, length: words.length))
      answer.attributedStringValue = words
    }
    answer.preferredMaxLayoutWidth = content
    let tall =
      ceil(answer.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: content, height: 25000)).height)
      + 6
    let buttonSpace: CGFloat = accessButton == nil ? 0 : 38
    let around = bar.height + 12 + buttonSpace + 20
    let shown = min(tall, max(60, tallest - around))
    let height = around + shown
    let lip = CGFloat(waiting) * Self.peek
    destination = CGRect(
      x: (bar.midX - width / 2).rounded(), y: bar.maxY - height - lip, width: width,
      height: height + lip)
    pane.level = .statusBar
    pane.hasShadow = false
    pane.ignoresMouseEvents = false
    stage.plate = nil
    pane.setFrame(restingFrame, display: false)
    plate.isHidden = false
    plate.frame = NSRect(x: 0, y: lip, width: width, height: height)
    GlassNotch.applyGlassStyle(to: plate, cornerRadius: 24, topCornersFlush: true)
    sheet.hasVerticalScroller = tall > shown
    sheet.frame = CGRect(
      x: left, y: lip + 20 + buttonSpace, width: content, height: shown)
    answer.frame = CGRect(x: 0, y: 0, width: content, height: tall)
    sheet.contentView.scroll(
      to: CGPoint(x: 0, y: min(max(0, reading.y), max(0, tall - shown))))
    sheet.reflectScrolledClipView(sheet.contentView)
    if let button = accessButton {
      button.isBordered = false
      button.wantsLayer = true
      button.layer?.backgroundColor = .white
      button.layer?.cornerRadius = 13
      button.attributedTitle = NSAttributedString(
        string: button.title,
        attributes: [
          .font: NSFont.systemFont(ofSize: 13, weight: .bold),
          .foregroundColor: NSColor(srgbRed: 0.06, green: 0.12, blue: 0.24, alpha: 1),
        ])
      button.frame = CGRect(
        x: left, y: lip + 20, width: min(content, ceil(button.attributedTitle.size().width) + 28),
        height: 26)
    }
    timeLeft.frame = CGRect(x: left, y: lip + 8, width: width - left * 2, height: 3)
    tuck(waiting, width: width, above: false)
    stage.full = restingFrame.size
    stage.pinned = [sheet, timeLeft, accessButton].compactMap { $0 }.map { ($0, $0.frame) }
      + edges.map { ($0, $0.frame) }
    stage.plate = (plate, lip)
  }

  private static let peek: CGFloat = 9

  private func tuck(_ waiting: Int, width: CGFloat, above: Bool) {
    self.waiting = waiting
    let lip = CGFloat(waiting) * Self.peek
    let height = pane.frame.height
    for (i, edge) in edges.enumerated() {
      edge.isHidden = i >= waiting
      let step = CGFloat(i + 1)
      let y = above ? height - lip + step * Self.peek - 40 : lip - step * Self.peek
      edge.frame = CGRect(x: 12 * step, y: y, width: width - 24 * step, height: 40)
    }
    if waiting > 1 {
      pane.contentView?.addSubview(edges[1], positioned: .below, relativeTo: edges[0])
    }
  }

  /// Puts the card right by a floating bar, with older answers peeking out on its far side.
  func settle(by bar: CGRect, in area: CGRect, waiting: Int) {
    if card == .zero {
      card = restingFrame.size
      page = sheet.frame.height
      clickThrough = pane.ignoresMouseEvents
    }
    neighbour = bar
    let up = bar.midY < area.midY
    let lip = CGFloat(waiting) * Self.peek
    // A long answer by a bar in the middle of the screen gets shorter and scrolls. It never
    // covers the bar.
    let room = up ? area.maxY - bar.maxY - 1 : bar.minY - 1 - area.minY
    let cut = min(max(0, card.height + lip - room), max(0, page - 40))
    let size = CGSize(width: card.width, height: card.height - cut + lip)
    let x = min(max(area.minX, bar.midX - size.width / 2), area.maxX - size.width)
    let y = up ? bar.maxY + 1 : bar.minY - 1 - size.height
    destination = CGRect(
      x: x.rounded(), y: min(max(area.minY, y), area.maxY - size.height).rounded(),
      width: size.width, height: size.height)
    pane.setFrame(restingFrame, display: false)
    for view in [plate, sheet, accessButton].compactMap({ $0 }) {
      view.frame.origin.y += (up ? 0 : lip) - lift
    }
    plate.frame.size.height = card.height - cut
    sheet.frame.size.height = page - cut
    if cut > 0 { sheet.hasVerticalScroller = true }
    lift = up ? 0 : lip
    if backing == .lightCard {
      for (edge, white) in zip(edges, [0.86, 0.76]) {
        edge.layer?.backgroundColor = CGColor(gray: white, alpha: 1)
      }
    }
    timeLeft.frame = CGRect(x: 18, y: lift + 4, width: size.width - 36, height: 3)
    tuck(waiting, width: size.width, above: up)
    pane.ignoresMouseEvents = clickThrough && waiting == 0 && cut == 0
  }

  /// The thin line under the words: how much of its time an answer has left.
  func runDown(from part: CGFloat, over seconds: TimeInterval, still: Bool) {
    timeLeft.isHidden = still
    guard !still else { return line.removeAllAnimations() }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    line.removeAllAnimations()
    line.bounds = CGRect(origin: .zero, size: timeLeft.bounds.size)
    line.position = CGPoint(x: 0, y: timeLeft.bounds.midY)
    line.transform = CATransform3DMakeScale(max(0.001, part), 1, 1)
    if seconds > 0 {
      let shrink = CABasicAnimation(keyPath: "transform.scale.x")
      shrink.fromValue = part
      shrink.toValue = 0.001
      shrink.duration = seconds
      shrink.fillMode = .forwards
      shrink.isRemovedOnCompletion = false
      // It moves a pixel or so a second. Ten pictures a second are plenty.
      shrink.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
      line.add(shrink, forKey: "time")
    }
    CATransaction.commit()
  }

  /// Grows out of `start`, which is the notch or the answer that was there before.
  func unroll(from start: CGRect, under bar: NSWindow, still: Bool) {
    let final = restingFrame
    let show = { [pane] in
      if bar.isVisible {
        pane.order(.below, relativeTo: bar.windowNumber)
      } else {
        pane.orderFront(nil)
      }
    }
    pane.alphaValue = 1
    guard !still else {
      sheet.alphaValue = 1
      pane.setFrame(final, display: true)
      show()
      return
    }
    let fresh = !pane.isVisible
    pane.setFrame(start, display: false)
    show()
    if fresh {
      sheet.alphaValue = 0
      accessButton?.alphaValue = 0
    }
    GlassNotch.animateFrame(of: pane, to: final, reduceMotion: false)
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.26
      ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.6, 0, 0.7, 1)
      sheet.animator().alphaValue = 1
      accessButton?.animator().alphaValue = 1
    }
  }

  /// Rolls back up into the notch and goes away.
  func rollUp(into bar: CGRect, still: Bool) {
    pane.ignoresMouseEvents = true
    guard !still else { return pane.orderOut(nil) }
    timeLeft.isHidden = true
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.1
      sheet.animator().alphaValue = 0
      accessButton?.animator().alphaValue = 0
    }
    GlassNotch.animateFrame(of: pane, to: bar, expanded: false, reduceMotion: false) {
      self.pane.orderOut(nil)
    }
  }

  private func apply(_ value: Backing) {
    backing = value
    let text = NSMutableAttributedString(attributedString: answer.attributedStringValue)
    let all = NSRange(location: 0, length: text.length)
    text.addAttribute(.foregroundColor, value: value.foreground, range: all)
    if value.isCard {
      text.removeAttribute(.shadow, range: all)
    } else {
      let shadow = NSShadow()
      shadow.shadowColor = (value == .lightInk ? NSColor.black : NSColor.white).withAlphaComponent(
        0.52)
      shadow.shadowOffset = NSSize(width: 0, height: -1)
      shadow.shadowBlurRadius = 2
      text.addAttribute(.shadow, value: shadow, range: all)
    }
    answer.attributedStringValue = text
    plate.isHidden = !value.isCard
    if value.isCard {
      let light = value == .lightCard
      plate.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
      plate.material = light ? .popover : .hudWindow
      plate.blendingMode = .behindWindow
      plate.state = .active
      plate.layer?.backgroundColor =
        (light
        ? GlassNotch.smokedLightTint
        : GlassNotch.smokedReplyDarkTint).cgColor
      plate.layer?.borderColor =
        (light ? GlassNotch.specularRimLight : GlassNotch.specularRimDark).cgColor
      plate.layer?.borderWidth = 0.8
      if let layer = plate.layer {
        GlassNotch.installSpecularHairline(on: layer, bounds: plate.bounds, light: light)
      }
    } else {
      plate.layer?.backgroundColor = NSColor.clear.cgColor
      plate.layer?.borderWidth = 0
    }
    pane.hasShadow = value.isCard
    pane.invalidateShadow()
  }

  func setInvisibleOnShare(_ hidden: Bool) {
    GlassNotch.setInvisibleOnShare(hidden, on: pane)
    // macOS 27.2.1 latches sharingType = .none on an existing NSWindow instance;
    // recreate the panel cleanly when transitioning back to capturable (.readOnly).
    if !hidden && pane.sharingType != .readOnly {
      let old = pane
      let content = old.contentView
      let wasVisible = old.isVisible
      let frame = old.frame
      let alpha = old.alphaValue
      let ignoresMouse = old.ignoresMouseEvents
      let shadow = old.hasShadow
      let level = old.level
      let behavior = old.collectionBehavior
      let title = old.title
      old.contentView = nil
      old.orderOut(nil)

      let fresh = NSPanel(
        contentRect: frame,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false)
      fresh.backgroundColor = .clear
      fresh.isOpaque = false
      fresh.hasShadow = shadow
      fresh.level = level
      fresh.hidesOnDeactivate = false
      fresh.isReleasedWhenClosed = false
      fresh.collectionBehavior = behavior
      fresh.title = title
      fresh.animationBehavior = .none
      fresh.ignoresMouseEvents = ignoresMouse
      fresh.alphaValue = alpha
      fresh.sharingType = .readOnly
      fresh.contentView = content
      if wasVisible { fresh.orderFront(nil) }
      pane = fresh
    }
  }

  // A new app or Space can replace a clear patch with code. Keep the text
  // where the user is reading it, without taking another screenshot.
  func protect() {
    if !backing.isCard { apply(backing == .lightInk ? .lightCard : .darkCard) }
  }

  func show(reduceMotion: Bool) {
    if reduceMotion {
      pane.alphaValue = 1
      pane.orderFront(nil)
      return
    }
    let final = restingFrame
    pane.alphaValue = 0
    pane.setFrame(final.offsetBy(dx: 0, dy: -7), display: false)
    pane.orderFront(nil)
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.22
      ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.82, 0.28, 1)
      pane.animator().setFrame(final, display: true)
      pane.animator().alphaValue = 1
    }
  }

  func fadeOut(reduceMotion: Bool) {
    pane.ignoresMouseEvents = true
    if reduceMotion {
      pane.orderOut(nil)
      return
    }
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.16
      ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
      pane.animator().alphaValue = 0
    } completionHandler: {
      Task { @MainActor in self.pane.orderOut(nil) }
    }
  }
}

/// How long an answer stays. The clock stands still while the mouse rests on the answer.
struct ReplyTime {
  private(set) var total: TimeInterval = 0
  private var left: TimeInterval = 0
  private var started: TimeInterval?
  var held: Bool { started == nil && total > 0 }

  mutating func begin(_ seconds: TimeInterval, at now: TimeInterval) {
    total = seconds
    left = seconds
    started = now
  }
  func remaining(at now: TimeInterval) -> TimeInterval {
    max(0, left - (started.map { now - $0 } ?? 0))
  }
  mutating func hold(at now: TimeInterval) {
    left = remaining(at: now)
    started = nil
  }
  /// Never so little that the answer vanishes as the mouse leaves.
  mutating func resume(at now: TimeInterval) {
    left = max(min(4, total), left)
    started = now
  }
}

/// One thing a note can do for somebody, with a button of its own.
struct ReplyOffer {
  let title: String
  let action: () -> Void
}

extension Writer {
  var canSampleReply: Bool {
    Preferences.shared.sharing && CGPreflightScreenCaptureAccess()
  }

  func display(
    _ s: String, surface: ReplySurface = .notice, hint: AccessHint? = nil,
    correction: String? = nil, showMe: (() -> Void)? = nil, offer: ReplyOffer? = nil
  ) {
    annotation.hide()
    presentation?.cancel()
    presentation = Task { @MainActor [weak self] in
      guard !Task.isCancelled, let self, let screen = self.win.screen ?? NSScreen.main else {
        return
      }
      let visible = flip(screen.visibleFrame).insetBy(dx: 18, dy: 18)
      let scene = self.replyScene
      var map: ReplyMap?
      // Errors, permission hints and session status never initiate capture.
      if self.barShape == nil && surface != .notice && self.canSampleReply {
        map = try? await ScreenCheck.bounded(until: .now.advanced(by: .milliseconds(300))) {
          let frame = try await Eyes().take(containing: visible, forReply: true)
          guard let map = ReplyMap(frame) else { throw Stop.screen }
          return map
        }
      }
      guard !Task.isCancelled, let current = self.win.screen ?? NSScreen.main else { return }
      let area = flip(current.visibleFrame).insetBy(dx: 18, dy: 18)
      if !self.canSampleReply || area != visible || scene != self.replyScene {
        map = nil
      }
      self.present(
        s, surface: s.count > 320 ? .paper : surface, visible: area, map: map, hint: hint,
        correction: correction, showMe: showMe, offer: offer)
    }
  }

  /// A question that waits for a yes. While it waits it stays in front, for as long as it takes:
  /// nobody should say yes to something they can no longer read.
  var question: ReplyPanel? {
    asked.flatMap { text in replies.last { $0.rawText == text } }
  }
  private var asked: String? {
    guard let review = lastOperator?.review, review.isWaiting else { return nil }
    return review.conversationalMessage
  }

  /// Shows the newest answer on the bar. Up to two older ones wait behind it.
  private func arrangeReplies(from start: CGRect? = nil) {
    let asking = question
    if let asking, asking !== replies.last {
      replies.removeAll { $0 === asking }
      replies.append(asking)
    }
    let place = barPlace ?? win.frame
    let middle = CGPoint(x: place.midX, y: place.midY)
    guard let top = replies.last,
      let screen = NSScreen.screens.first(where: { $0.frame.contains(middle) }) ?? win.screen
        ?? NSScreen.main
    else { return }
    let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let earlier = asking == nil ? replies.count - 1 : 0
    for old in replies.dropLast() { old.pane.orderOut(nil) }
    top.showEarlier = { [weak self] in self?.showEarlierReply() }
    if let bar = barShape {
      let old = start ?? (top.pane.isVisible ? top.pane.frame : bar)
      top.hang(top.rawText, from: bar, tallest: screen.frame.height * 0.6, waiting: earlier)
      top.unroll(from: old, under: win, still: still)
    } else {
      let fresh = !top.pane.isVisible
      top.settle(
        by: place, in: screen.visibleFrame.insetBy(dx: 18, dy: 18), waiting: earlier)
      if fresh { top.show(reduceMotion: still) }
    }
    overlayController.makeRoom(for: flip(top.restingFrame))
    if asking != nil {
      lastOperator?.review?.canBeRead(from: still ? .now : .now.advanced(by: .milliseconds(260)))
    }
  }

  /// The bar grew, shrank, or went to another place. The answer goes with it.
  func followBar() {
    defer { callsMade?.makeWay() }
    guard let top = replies.last else { return }
    guard top.hung == (barShape != nil) else { return rehangReply() }
    guard let bar = barShape else {
      if top.neighbour != (barPlace ?? win.frame) { arrangeReplies() }
      return
    }
    let now = top.restingFrame
    let same =
      abs(now.midX - bar.midX) < 1 && now.maxY == bar.maxY && top.hungHeight == bar.height
    if !same { arrangeReplies() }
  }

  /// The bar left the notch or came back to it. The answers change shape with it.
  private func rehangReply() {
    if let asked, question == nil {
      // The question was on its way. Older answers make room, and it is shown at the new place.
      hidePanels()
      return display(asked, surface: .bubble)
    }
    guard run == nil || question != nil, let screen = win.screen ?? NSScreen.main else {
      return hideReply()
    }
    let again = question.map { [$0] } ?? replies
    let time = replyTime
    hidePanels()
    for old in again {
      present(
        old.rawText, surface: old.surface,
        visible: flip(screen.visibleFrame).insetBy(dx: 18, dy: 18), map: nil, hint: old.hint,
        correction: old.correction, showMe: old.showMe)
    }
    replyTime = time
    countDown()
  }

  private func startReplyTime(_ seconds: TimeInterval) {
    replyTime.begin(seconds, at: ProcessInfo.processInfo.systemUptime)
    countDown()
  }

  func countDown() {
    let now = ProcessInfo.processInfo.systemUptime
    let left = replyTime.remaining(at: now)
    fade?.invalidate()
    fade = nil
    guard question == nil else {
      replies.last?.runDown(from: 0, over: 0, still: true)
      return
    }
    guard !replies.isEmpty else { return }
    replies.last?.runDown(
      from: left / max(1, replyTime.total), over: replyTime.held ? 0 : left,
      still: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    guard !replyTime.held else { return }
    fade = Timer.scheduledTimer(withTimeInterval: left, repeats: false) { [weak self] expired in
      Task { @MainActor in
        guard let self, self.fade === expired else { return }
        self.dismissal.stop()
        self.putAwayReplies()
      }
    }
  }

  /// The mouse rests on the answer, or has left it again.
  func holdReply(_ on: Bool) {
    guard on != replyTime.held, !replies.isEmpty else { return }
    let now = ProcessInfo.processInfo.systemUptime
    if on { replyTime.hold(at: now) } else { replyTime.resume(at: now) }
    countDown()
  }

  private func putAwayReplies() {
    let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let top = replies.last
    lastOperator?.review?.cannotBeRead()
    replies.removeAll()
    if let top, top.hung, let bar = barShape {
      top.rollUp(into: bar, still: still)
    } else {
      top?.fadeOut(reduceMotion: still)
    }
  }

  private func showEarlierReply() {
    guard replies.count > 1, let top = replies.popLast() else { return }
    let start = top.pane.frame
    top.pane.orderOut(nil)
    replies.insert(top, at: 0)
    arrangeReplies(from: start)
    startReplyTime(replyTime.total)
  }

  /// Closes one answer. The one behind it comes forward.
  func closeReply(_ reply: ReplyPanel) {
    guard replies.contains(where: { $0 === reply }) else { return }
    let refused = reply === question
    if refused { lastOperator?.review?.turnDown() }
    guard replies.count > 1, !refused else {
      fade?.invalidate()
      fade = nil
      return putAwayReplies()
    }
    let start = reply.pane.frame
    reply.pane.orderOut(nil)
    replies.removeAll { $0 === reply }
    arrangeReplies(from: start)
    startReplyTime(replyTime.total)
  }

  func present(
    _ s: String, surface: ReplySurface, visible: CGRect, map: ReplyMap?, hint: AccessHint? = nil,
    correction: String? = nil, showMe: (() -> Void)? = nil, offer: ReplyOffer? = nil
  ) {
    fade?.invalidate()
    let reply = ReplyPanel()
    reply.surface = surface
    reply.hint = hint
    reply.correction = correction
    reply.setInvisibleOnShare(Preferences.shared.invisibleOnShare)
    if let hint, surface == .notice {
      reply.offer(hint) { [weak self, weak reply] in
        guard let self, self.run == nil, let reply,
          self.replies.contains(where: { $0 === reply })
        else { return }
        self.access.review(hint)
      }
    } else if let correction, surface == .notice {
      reply.offer(title: translated("Review request")) { [weak self, weak reply] in
        guard let self, self.run == nil, let reply,
          self.replies.contains(where: { $0 === reply })
        else { return }
        self.reviewCorrection(correction)
      }
    } else if let offer {
      reply.offer(title: offer.title) { [weak self] in
        self?.hideReply()
        offer.action()
      }
    } else if let showMe {
      reply.offerToShow(showMe)
    }
    for old in replies { old.stopOfferingToShow() }
    let start = replies.last.flatMap { $0.pane.isVisible && $0.hung ? $0.pane.frame : nil }
    let hasAction = hint != nil || correction != nil || offer != nil
    let long = hasAction || surface == .paper || s.count > 180
    // Only a permission or a correction still has a button here.
    if hasAction || replies.contains(where: { $0.accessButton != nil }) { hidePanels() }
    if surface == .notice, let last = replies.last, last.rawText == s {
      replies.removeLast().pane.orderOut(nil)
    }
    while replies.count >= 3 { replies.removeFirst().pane.orderOut(nil) }
    if barShape == nil {
      reply.layout(
        s, surface: surface, visible: visible, map: map, hud: flip(win.frame), avoid: [],
        previous: nil, solid: true)
    } else {
      reply.prepare(s)
    }
    replies.append(reply)
    arrangeReplies(from: start)
    dismissal.track(self)
    startReplyTime(long ? 42 : 26)
    // Whatever else is said meanwhile, a question that waits for a yes can always be read.
    if let asked, question == nil { display(asked, surface: .bubble) }
  }

  func protectReplies() {
    replyScene &+= 1
    for reply in replies { reply.protect() }
  }

  /// The person went on with something else.
  func dismissReplies() {
    presentation?.cancel()
    fade?.invalidate()
    fade = nil
    dismissal.stop()
    putAwayReplies()
  }

  private func hidePanels() {
    dismissal.stop()
    lastOperator?.review?.cannotBeRead()
    for reply in replies { reply.pane.orderOut(nil) }
    replies.removeAll()
  }
  func hideReply() {
    presentation?.cancel()
    fade?.invalidate()
    fade = nil
    hidePanels()
  }
}

import AppKit

// A nonactivating panel should take keyboard focus on the very first click,
// even when another app owns the menu bar.
final class CommandField: NSTextField {
  override var needsPanelToBecomeKey: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    window?.makeKey()
    if currentEditor() == nil { window?.makeFirstResponder(self) }
    super.mouseDown(with: event)
  }
}

enum NotchBarPresentation: Equatable {
  case tuckedNotch
  case expandedNotch
  case externalIsland
}

// Pure deterministic layout metrics covering all 3 bar states:
// 1. tuckedNotch: exact hardware-notch height (0pt below menu bar) with symmetric
//    34pt ears (right ear: 18×18pt Saga logo, left ear: quiet steady status dot)
// 2. expandedNotch: dropped drawer strictly below the physical camera bezel (0pt overlap)
// 3. externalIsland: sleek floating glass pill on non-notch displays
// With the face on, `withFace` measures the same three states around it.
struct NotchBarLayout: Equatable {
  static let restingEarWidth: CGFloat = 34
  static let restingLogoSize: CGFloat = 18
  static let restingDotSize: CGFloat = 6

  let presentation: NotchBarPresentation
  let dockedNotch: Bool
  let small: Bool
  let notchHeight: CGFloat
  let earWidth: CGFloat
  let contentHeight: CGFloat
  let glassHeight: CGFloat
  let width: CGFloat
  let padX: CGFloat
  let padBottom: CGFloat
  let padTop: CGFloat
  let windowSize: CGSize
  let glassFrame: CGRect
  let contentBandRect: CGRect
  let contentCenterY: CGFloat
  let logoRect: CGRect
  let statusDotRect: CGRect
  let cornerRadius: CGFloat
  /// Where the face goes, from the top left of the glass. Nil shows the logo and dot.
  var face: FaceSpot?
  /// Where words, the text field and the caption begin, inside the glass.
  var textLeft: CGFloat?

  var tuckedNotch: Bool { presentation == .tuckedNotch }

  static func compute(
    geometry: NotchGeometry?,
    dockedNotch: Bool,
    tucked: Bool = false,
    small: Bool,
    captionWidth: CGFloat,
    style: NotchFaceStyle = .off,
    humming: Bool = false,
    ringed: Bool = false
  ) -> NotchBarLayout {
    if style != .off {
      return withFace(
        style, geometry: geometry, dockedNotch: dockedNotch, tucked: tucked, small: small,
        captionWidth: captionWidth, humming: humming, ringed: ringed)
    }
    if dockedNotch && tucked {
      let notchHeight = ceil(geometry?.hardwareNotchRect?.height ?? 32)
      let notchWidth = ceil(geometry?.hardwareNotchRect?.width ?? 180)
      let earWidth = restingEarWidth
      let width = notchWidth + earWidth * 2
      let windowSize = CGSize(width: width, height: notchHeight)
      let glassFrame = CGRect(x: 0, y: 0, width: width, height: notchHeight)
      let logoX = width - earWidth + round((earWidth - restingLogoSize) / 2)
      let logoY = round((notchHeight - restingLogoSize) / 2)
      let logoRect = CGRect(x: logoX, y: logoY, width: restingLogoSize, height: restingLogoSize)
      let dotX = round((earWidth - restingDotSize) / 2)
      let dotY = round((notchHeight - restingDotSize) / 2)
      let statusDotRect = CGRect(x: dotX, y: dotY, width: restingDotSize, height: restingDotSize)
      return NotchBarLayout(
        presentation: .tuckedNotch,
        dockedNotch: true,
        small: false,
        notchHeight: notchHeight,
        earWidth: earWidth,
        contentHeight: 0,
        glassHeight: notchHeight,
        width: width,
        padX: 0,
        padBottom: 0,
        padTop: 0,
        windowSize: windowSize,
        glassFrame: glassFrame,
        contentBandRect: .zero,
        contentCenterY: notchHeight / 2,
        logoRect: logoRect,
        statusDotRect: statusDotRect,
        cornerRadius: 11)
    }

    let notchHeight: CGFloat = dockedNotch ? ceil(geometry?.hardwareNotchRect?.height ?? 32) : 0
    let notchWidth: CGFloat = dockedNotch ? ceil(geometry?.hardwareNotchRect?.width ?? 180) : 0
    let contentHeight: CGFloat
    let width: CGFloat
    if dockedNotch {
      contentHeight = small ? 28 : 42
      width =
        small
        ? max(notchWidth + 24, min(260, ceil(captionWidth) + 58))
        : max(316, notchWidth + 48)
    } else {
      contentHeight = small ? 30 : 38
      width = small ? max(142, min(204, ceil(captionWidth) + 46)) : 276
    }
    let glassHeight = notchHeight + contentHeight
    let padX: CGFloat = dockedNotch ? 0 : 10
    let padBottom: CGFloat = dockedNotch ? 6 : 7
    let padTop: CGFloat = dockedNotch ? 0 : 7
    let windowSize = CGSize(width: width + padX * 2, height: glassHeight + padBottom + padTop)
    let glassFrame = CGRect(x: padX, y: padBottom, width: width, height: glassHeight)
    let contentBandRect = CGRect(x: padX, y: padBottom, width: width, height: contentHeight)
    let contentCenterY = contentBandRect.midY
    let cornerRadius: CGFloat = dockedNotch ? 16 : contentHeight / 2
    return NotchBarLayout(
      presentation: dockedNotch ? .expandedNotch : .externalIsland,
      dockedNotch: dockedNotch,
      small: small,
      notchHeight: notchHeight,
      earWidth: 0,
      contentHeight: contentHeight,
      glassHeight: glassHeight,
      width: width,
      padX: padX,
      padBottom: padBottom,
      padTop: padTop,
      windowSize: windowSize,
      glassFrame: glassFrame,
      contentBandRect: contentBandRect,
      contentCenterY: contentCenterY,
      logoRect: .zero,
      statusDotRect: .zero,
      cornerRadius: cornerRadius)
  }

  /// Resting: an eye in each ear. Humming: the microphone is on but nobody talks, so the mouth
  /// shows under the camera. Open: the whole face on the left and room for words beside it.
  private static func withFace(
    _ style: NotchFaceStyle, geometry: NotchGeometry?, dockedNotch: Bool, tucked: Bool,
    small: Bool, captionWidth: CGFloat, humming: Bool, ringed: Bool
  ) -> NotchBarLayout {
    let notch = geometry?.hardwareNotchRect?.size ?? CGSize(width: 180, height: 32)
    let notchHeight: CGFloat = dockedNotch ? ceil(notch.height) : 0
    let ear: CGFloat = dockedNotch && tucked ? restingEarWidth : 0
    let content: CGFloat
    let width: CGFloat
    let radius: CGFloat
    var face: FaceSpot
    var textLeft: CGFloat?
    var dot: CGPoint?
    if dockedNotch && tucked {
      let mouth = humming && style == .around
      content = 0
      width = ceil(notch.width) + ear * 2
      radius = mouth ? 16 : 11
      face =
        style == .around
        ? .around(
          width: width, notchHeight: notchHeight, ear: ear, showsMouth: mouth, ringed: ringed)
        : .whole(at: CGPoint(x: width - ear / 2 - 1, y: notchHeight / 2 + 0.5), scale: 0.34)
      face.starry = false
      if style == .beside { dot = CGPoint(x: ear / 2, y: notchHeight / 2) }
    } else if dockedNotch {
      content = 48
      width = max(330, ceil(notch.width) + 48)
      radius = 22
      face = .whole(at: CGPoint(x: 42, y: notchHeight + 23), scale: 0.5)
      textLeft = 74
      dot = CGPoint(x: width - 22, y: content + notchHeight / 2 + 6)
    } else {
      content = small ? 30 : 38
      width = small ? max(142, min(236, ceil(captionWidth) + 76)) : 300
      radius = content / 2
      let scale: CGFloat = small ? 0.3 : 0.36
      face = .whole(at: CGPoint(x: small ? 24 : 40, y: content / 2 + 1), scale: scale)
      textLeft = small ? 42 : 62
      dot = CGPoint(x: 10 + (small ? 40 : 60), y: 7 + content / 2 + 10)
    }
    let lip: CGFloat = dockedNotch && tucked && humming && style == .around ? 22 : 0
    let height = notchHeight + content + lip
    let resting = dockedNotch && tucked
    let padX: CGFloat = dockedNotch ? 0 : 10
    let padBottom: CGFloat = resting ? 0 : dockedNotch ? 6 : 7
    let padTop: CGFloat = dockedNotch ? 0 : 7
    let band = resting ? .zero : CGRect(x: padX, y: padBottom, width: width, height: content)
    return NotchBarLayout(
      presentation: resting ? .tuckedNotch : dockedNotch ? .expandedNotch : .externalIsland,
      dockedNotch: dockedNotch,
      small: small && !dockedNotch,
      notchHeight: notchHeight,
      earWidth: ear,
      contentHeight: content,
      glassHeight: height,
      width: width,
      padX: padX,
      padBottom: padBottom,
      padTop: padTop,
      windowSize: CGSize(width: width + padX * 2, height: height + padBottom + padTop),
      glassFrame: CGRect(x: padX, y: padBottom, width: width, height: height),
      contentBandRect: band,
      contentCenterY: resting ? height - notchHeight / 2 : band.midY,
      logoRect: .zero,
      statusDotRect: dot.map { CGRect(x: $0.x - 3, y: $0.y - 3, width: 6, height: 6) } ?? .zero,
      cornerRadius: radius,
      face: face,
      textLeft: textLeft)
  }
}

/// Decides when somebody is talking, so the notch opens for words and not for a passing noise.
struct TalkWatch: Equatable {
  static let loud: CGFloat = 0.35
  private var ticks = 0
  private var last: TimeInterval = -.infinity

  /// Words arrived, or the microphone just came on.
  mutating func heard(at now: TimeInterval) { last = now }

  /// Called 24 times a second while the microphone is on.
  mutating func hear(_ level: CGFloat, at now: TimeInterval) {
    // The meter needs four ticks to fall back after one bang, so a voice has to outlast that.
    ticks = level >= Self.loud ? min(9, ticks + 1) : max(0, ticks - 1)
    if ticks >= 7 { last = now }
  }

  func isTalking(at now: TimeInterval) -> Bool { now - last < 4 }
}

extension Writer: NSTextFieldDelegate {
  func installBar(_ host: NSView) {
    win.becomesKeyOnlyIfNeeded = true
    command.isBordered = false
    command.drawsBackground = false
    command.textColor = .white
    command.appearance = NSAppearance(named: .darkAqua)
    command.font = .systemFont(ofSize: 13, weight: .medium)
    command.focusRingType = .none
    command.maximumNumberOfLines = 1
    command.usesSingleLineMode = true
    command.cell?.isScrollable = true
    command.delegate = self
    command.target = self
    command.action = #selector(submitText)
    command.cell?.sendsActionOnEndEditing = false
    host.addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    caption.addGestureRecognizer(
      NSClickGestureRecognizer(target: self, action: #selector(expandBar)))
    caption.toolTip = translated("Talk or type")
    command.setAccessibilityLabel(translated("Ask Saga"))
    host.addSubview(command)
    stop.isBordered = false
    stop.title = ""
    stop.focusRingType = .none
    stop.contentTintColor = .white
    stop.target = self
    stop.action = #selector(stopSession)
    stop.imagePosition = .imageOnly
    symbol(stop, "stop.circle.fill", translated("Stop Saga"), 17)
    host.addSubview(stop)
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.appearance = NSAppearance(named: .darkAqua)
    spinner.isDisplayedWhenStopped = false
    host.addSubview(spinner)
    caption.font = .systemFont(ofSize: 11.5, weight: .semibold)
    caption.lineBreakMode = .byTruncatingTail
    words.font = .systemFont(ofSize: 13, weight: .medium)
    words.textColor = .white
    words.maximumNumberOfLines = 2
    words.lineBreakMode = .byWordWrapping
    words.cell?.truncatesLastVisibleLine = true
    words.isSelectable = false
    words.isHidden = true
    words.wantsLayer = true
    host.addSubview(words)
    glass.alphaValue = 1.0
    barDrag.owner = self
    barDrag.setAccessibilityElement(false)
    host.addSubview(barDrag)
  }

  /// The text field can be ready for keys while they still go to another app. AppKit does that on
  /// its own when the bar comes back from a screen without a notch. Only real typing counts.
  var typing: Bool { win.isKeyWindow && command.currentEditor() != nil }

  /// A click on Saga, or typing in it, while it waits for a yes or no. That is an answer, not
  /// someone taking over the Mac. The bar takes keys without Saga becoming the front app.
  func isAnswering(at mouse: CGPoint) -> Bool {
    if [wasThatYou.panel, callCard.panel].contains(where: {
      $0?.isVisible == true && $0?.frame.contains(mouse) == true
    }) {
      return true
    }
    guard lastOperator?.review?.isWaiting == true else { return false }
    return win.isKeyWindow || NSWorkspace.shared.frontmostApplication == .current
      || (win.isVisible && win.frame.contains(mouse))
      || replies.contains { $0.pane.isVisible && $0.pane.frame.contains(mouse) }
  }

  func windowDidResignKey(_ note: Notification) {
    guard note.object as? NSWindow === win, dockedToHardwareNotch else { return }
    scheduleHoverCollapse()
  }

  func showBar() {
    let geo = testGeometryOverride ?? (win.screen ?? NSScreen.main).map(NotchGeometry.init(screen:))
    showBar(geometry: geo)
  }

  func showBar(
    geometry: NotchGeometry?, forcePosition: Bool = false, forceSmall: Bool? = nil,
    forceTucked: Bool? = nil
  ) {
    let listening = voice?.started == true
    let starting = (voice != nil && !listening) || (native != nil && native?.ready != true)
    syncSession()
    let captioning = captionsOn
    let active = sessionActive || captioning
    let awaitingReply = lastOperator?.review?.isWaiting == true
    let dockedNotch = geometry.map { barPosition.isDockedToHardwareNotch(geometry: $0) } ?? false
    dockedToHardwareNotch = dockedNotch
    let style = notchMotion.faceStyle
    let faced = style != .off
    let small =
      (forceSmall ?? (compact && listening && !awaitingReply)) && !(faced && dockedNotch)
    let hearing = listening || native?.micOn == true
    // The face also listens to a call. Only the microphone makes it write down words.
    let humming = hearing || captioning
    let now = ProcessInfo.processInfo.systemUptime
    if hearing && !wasHearing { talk.heard(at: now) }
    wasHearing = hearing
    let talking = faced && hearing && talk.isTalking(at: now)
    let wantsControls =
      hovering
      || forceNotchExpanded
      || typing
      || !command.stringValue.isEmpty
      || morePopover != nil
      || liveLauncher != nil
      || awaitingReply
    let canTuck =
      dockedNotch && !wantsControls && !talking && !starting && run == nil && held == nil && aside == nil
    let tucked = dockedNotch && (forceTucked ?? canTuck)
    isNotchTucked = tucked
    // The face and one line of words, until someone reaches for the notch.
    let saying = faced && dockedNotch && !tucked && !wantsControls
    let pointedAt = overlayController.pointedAt
    let layout = NotchBarLayout.compute(
      geometry: geometry,
      dockedNotch: dockedNotch,
      tucked: tucked,
      small: small,
      captionWidth: caption.attributedStringValue.size().width,
      style: style,
      humming: humming,
      ringed: pointedAt != nil && run == nil && !confirmingMotion)
    let size = layout.windowSize
    let padX = layout.padX
    let width = layout.width
    contentBandRect = layout.contentBandRect
    barShape = geometry.flatMap { geo in
      dockedNotch
        ? geo.expandedFrame(size: CGSize(width: layout.width, height: layout.glassHeight)) : nil
    }
    if (forcePosition || win.frame.size != size), !barDrag.tracking, let geo = geometry {
      let target = barPosition.notchFrame(size: size, geometry: geo, expanded: !tucked && !small)
      barPlace = target
      win.level = dockedNotch ? .statusBar : .floating
      if target != win.frame {
        if win.isVisible && !forcePosition {
          GlassNotch.animateFrame(of: win, to: target, expanded: !tucked && !small)
        } else {
          win.setFrame(target, display: win.isVisible)
        }
      }
    }
    barDrag.frame = CGRect(origin: .zero, size: size)
    win.invalidateCursorRects(for: barDrag)
    barDrag.needsDisplay = true
    let center = layout.contentCenterY
    let isScreenOn =
      (universalLive && universalShare && voice != nil) || (native?.video == true)
    let isFocused = typing
    let radius = layout.cornerRadius
    glass.frame = layout.glassFrame
    glass.autoresizingMask = []
    if dockedNotch, let host = glass.superview {
      // The black shape keeps its round corners while the window around it grows or shrinks.
      let room = host.bounds
      glass.frame = CGRect(
        x: layout.padX, y: layout.padBottom, width: room.width - layout.padX * 2,
        height: room.height - layout.padBottom - layout.padTop)
      glass.autoresizingMask = [.width, .height]
    }
    GlassNotch.applyGlassStyle(
      to: glass,
      cornerRadius: radius,
      topCornersFlush: dockedNotch,
      screenOn: isScreenOn,
      focused: isFocused)
    notchMotion.frame = CGRect(origin: .zero, size: layout.glassFrame.size)
    notchMotion.cornerRadius = radius
    notchMotion.topCornersFlush = dockedNotch
    notchMotion.screenOn = isScreenOn
    eyeFlight.amber = isScreenOn
    notchMotion.invisibleOnShare = Preferences.shared.invisibleOnShare
    if let spot = layout.face {
      notchMotion.face?.frame = notchMotion.bounds
      notchMotion.face?.place(spot, animated: win.isVisible && !forcePosition)
    }
    notchMotion.gaze = pointedAt.map(gaze(at:)) ?? CGPoint(x: 0, y: 0.25)
    notchMotion.voiced = humming && run == nil
    if confirmingMotion {
      notchMotion.mode = .confirm
    } else if run != nil || starting {
      notchMotion.mode = .thinking
      notchMotion.audioLevel = 0
    } else if pointedAt != nil {
      notchMotion.mode = .pointing
    } else if humming {
      notchMotion.mode = .listening
    } else {
      notchMotion.mode = .idle
      notchMotion.audioLevel = 0
    }

    // Resting tucked MacBook notch ears: right ear holds the crisp 18×18pt Saga logo
    // (briefly cross-fading to emerald checkmark during completion bling), left ear
    // stays empty at rest and shows a steady 6pt dot only for Screen ON / Listening.
    // The face says all of this with its eyes and mouth instead.
    earLogoView.isHidden = !tucked || faced
    // While the face thinks or points, a dot keeps saying that the microphone is on. A live
    // service opens it before it is ready to listen.
    let micOpen = hearing || native != nil
    earStatusDot.isHidden =
      faced
      ? layout.statusDotRect.isEmpty || !micOpen || notchMotion.mode == .listening
      : !tucked || (!isScreenOn && !humming)
    earStatusDot.frame = layout.statusDotRect
    earStatusDot.toolTip = micOpen ? translated("Microphone on") : callLabel
    if isScreenOn && !faced {
      earStatusDot.layer?.backgroundColor = GlassNotch.amberBorder.cgColor
    } else if micOpen || captioning {
      earStatusDot.layer?.backgroundColor = GlassNotch.ribbonAccent.cgColor
    }
    if tucked {
      earLogoView.frame = layout.logoRect
      earLogoView.toolTip =
        shortcuts.activeShortcutDisplay(for: "activate").map { "Saga (\($0))" } ?? "Saga"
      if showingConfirmEarIcon != confirmingMotion {
        showingConfirmEarIcon = confirmingMotion
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
          let fade = CATransition()
          fade.type = .fade
          fade.duration = 0.18
          earLogoView.layer?.add(fade, forKey: "saga.ear.crossfade")
        }
        if confirmingMotion {
          earLogoView.image = NSImage(
            systemSymbolName: "checkmark", accessibilityDescription: translated("Completed")
          )?.withSymbolConfiguration(.init(pointSize: 12, weight: .bold))
          earLogoView.contentTintColor = GlassNotch.confirmAccent
          earLogoView.layer?.backgroundColor =
            GlassNotch.confirmAccent.withAlphaComponent(0.16).cgColor
        } else {
          earLogoView.image = SagaArtwork.icon
          earLogoView.contentTintColor = nil
          earLogoView.layer?.backgroundColor = NSColor.clear.cgColor
        }
      }
    } else if showingConfirmEarIcon && !confirmingMotion {
      showingConfirmEarIcon = false
      earLogoView.image = SagaArtwork.icon
      earLogoView.contentTintColor = nil
      earLogoView.layer?.backgroundColor = NSColor.clear.cgColor
    }

    closeButton.isHidden = tucked || small || !hovering
    closeButton.layer?.cornerRadius = dockedNotch ? 9 : 9.5
    closeButton.frame =
      dockedNotch
      ? CGRect(
        x: padX + (faced ? 10 : 6),
        // The eyes have left the ear, so the button can have it.
        y: faced ? layout.contentBandRect.maxY + (layout.notchHeight - 18) / 2 : center - 9,
        width: 18, height: 18)
      : CGRect(
        x: max(2, padX - 7), y: layout.contentBandRect.maxY - 13, width: 20, height: 20)
    let right = padX + width - (dockedNotch ? 10 : 6)
    moreButton.isHidden = tucked || small || saying
    // In the notch, Stop has the outer place whether or not the mouse is there. It never moves
    // away from a hand that reaches for it.
    let stopLast = faced && dockedNotch
    moreButton.frame = CGRect(
      x: right - (stopLast && active ? 52 : 24), y: center - 12, width: 24, height: 24)
    stop.isHidden = tucked || !active || saying && run == nil && !starting
    stop.frame = CGRect(
      x: right - (small || stopLast ? 26 : 50), y: center - 12, width: 24, height: 24)
    let micX = active ? (right - 82) : (right - 56)
    mic.frame = CGRect(x: micX, y: center - 14, width: 28, height: 28)
    mic.layer?.cornerRadius = 14
    mic.isHidden =
      tucked || small || saying || native != nil || UserDefaults.standard.bool(forKey: "disableSagaVoice")
      || (run != nil && !muted && !listening)
    let nativeMode = Preferences.shared.mode == .native
    let universalLivePref = Preferences.shared.isUniversalLive
    symbol(
      mic,
      muted ? "mic.slash.fill" : listening ? "mic.fill" : "mic",
      muted
        ? translated("Unmute microphone")
        : listening
          ? translated("Mute microphone")
          : universalLivePref
            ? translated("Start Saga Live")
            : nativeMode
              ? translated("Start \(Preferences.shared.liveModel.title)")
              : (Preferences.shared.speech?.microphoneLabel ?? VoiceSource.current.label), 13.5)
    mic.isEnabled =
      listening
      || (nativeMode && !universalLivePref) || Preferences.shared.speech != nil
      || VoiceSource.current != .unavailable
    if muted {
      mic.contentTintColor = .systemOrange
      mic.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.20).cgColor
      mic.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.45).cgColor
    } else if listening {
      let tint: NSColor = isScreenOn ? GlassNotch.amberBorder : GlassNotch.ribbonAccent
      mic.contentTintColor = tint
      mic.layer?.backgroundColor = tint.withAlphaComponent(0.20).cgColor
      mic.layer?.borderColor = tint.withAlphaComponent(0.50).cgColor
    } else {
      mic.contentTintColor = NSColor(white: 1, alpha: 0.90)
      mic.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.11).cgColor
      mic.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
    }
    caption.isHidden =
      tucked || saying || ((!small && !starting && native == nil) || awaitingReply)
    if let native, native.ready {
      caption.stringValue = native.caption
      caption.textColor = native.video ? GlassNotch.screenOnCaption : .white
    } else if universalLive && universalShare && voice != nil {
      caption.textColor = GlassNotch.screenOnCaption
    } else {
      caption.textColor = .white
    }
    let captionLeft = padX + (layout.textLeft ?? (small ? 12 : 34))
    let buttonsLeft = active ? min(stop.frame.minX, moreButton.frame.minX) : moreButton.frame.minX
    let captionRight =
      small ? (active ? stop.frame.minX - 6 : padX + width - 12) : buttonsLeft - 6
    caption.frame = CGRect(
      x: captionLeft, y: center - 8, width: max(40, captionRight - captionLeft), height: 16)
    caption.alignment = small && !faced ? .center : .left
    spinner.frame = CGRect(x: padX + 12, y: center - 8, width: 16, height: 16)
    if starting && !tucked && !faced {
      spinner.startAnimation(nil)
    } else {
      spinner.stopAnimation(nil)
    }
    let arriving = saying && words.isHidden
    words.isHidden = !saying
    if arriving && win.isVisible
      && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    {
      // The eyes cross this place on their way to the left. The words wait for them.
      let appear = CAKeyframeAnimation(keyPath: "opacity")
      appear.values = [0, 0, 1]
      appear.keyTimes = [0, 0.55, 1]
      appear.duration = 0.42
      words.layer?.add(appear, forKey: "appear")
    }
    if saying {
      words.textColor = caption.textColor
      sayWords(
        from: padX + (layout.textLeft ?? 74), to: stop.isHidden ? padX + width - 16 : stop.frame.minX - 8,
        middle: center)
    }
    command.isHidden = tucked || saying || (!awaitingReply && (small || starting || native != nil))
    let trailingEdge = mic.isHidden ? buttonsLeft : mic.frame.minX
    let commandLeft =
      padX + (layout.textLeft ?? (dockedNotch ? (closeButton.isHidden ? 14 : 28) : 26))
    command.frame = CGRect(
      x: commandLeft, y: center - 9, width: max(60, trailingEdge - commandLeft - 8), height: 18)
    let hint =
      aside ?? (awaitingReply
      ? (callsMade?.microphone.isCareful == true && captioning
        ? translated("Type yes or no…") : translated("Reply yes or no…"))
      : run != nil
        ? caption.stringValue
        : muted
          ? translated("Type while muted")
          : captioning
          ? (callLabel ?? "")
          : listening
          ? (universalLive ? idleVoiceCaption : translated("Talk or type"))
          : talkSign.map { translated("Type, or hold \($0) to talk") } ?? translated("Ask Saga…"))
    command.placeholderAttributedString = NSAttributedString(
      string: hint,
      attributes: [
        .font: NSFont.systemFont(ofSize: 13, weight: .medium),
        .foregroundColor: NSColor(srgbRed: 0.85, green: 0.90, blue: 1, alpha: 0.78),
      ])
    if humming && meterTimer == nil {
      meterTimer = Timer.scheduledTimer(withTimeInterval: 1 / 24, repeats: true) { [weak self] _ in
        Task { @MainActor in
          guard let self else { return }
          let meter: LevelMeter?
          if let native = self.native, native.micOn {
            meter = native.inputMeter
            if meter != nil, self.caption.stringValue != native.caption {
              self.caption.stringValue = native.caption
              if !self.words.isHidden { self.showBar() }
            }
          } else if let voice = self.voice, voice.started {
            meter = voice.meter
          } else if self.captionsOn { meter = nil } else { return }
          let level = CGFloat(meter?.read() ?? 0)
          let call = self.captionsOn ? self.callsMade?.meter.read() ?? 0 : 0
          self.notchMotion.audioLevel = self.run == nil ? max(level, call) : 0
          let now = ProcessInfo.processInfo.systemUptime
          let talked = self.talk.isTalking(at: now)
          self.talk.hear(level, at: now)
          let prefs = Preferences.shared
          if self.voice != nil || self.native != nil, self.talk.isTalking(at: now),
            prefs.memoryEnabled || prefs.passiveContextOptIn || prefs.learnsWords
          {
            self.spokenPlace.speaking()
          }
          if self.talk.isTalking(at: now) != talked || talked != self.talkShown {
            self.talkShown = self.talk.isTalking(at: now)
            if !self.talkShown { self.heard = nil }
            if self.notchMotion.face != nil, self.run == nil { self.showBar() }
          }
        }
      }
    } else if !humming {
      meterTimer?.invalidate()
      meterTimer = nil
      notchMotion.audioLevel = 0
    }
    followBar()
    goHomeLater()
  }

  /// Up to two lines beside the face: what you just said, or what Saga is doing.
  private func sayWords(from left: CGFloat, to right: CGFloat, middle: CGFloat) {
    let waiting = [translated("Thinking…"), translated("Working…")].contains(caption.stringValue)
    // Passwords and codes are never shown, just as they are never acted on.
    let said = heard.flatMap { Sharing.sensitive($0) ? nil : $0 }
    let line = aside ?? said.flatMap { run == nil || waiting ? $0 : nil } ?? caption.stringValue
    let width = max(60, right - left)
    words.stringValue = Self.tail(of: line, width: width, font: words.font!)
    let height = min(
      34, ceil(words.cell!.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 200)).height))
    words.frame = CGRect(x: left, y: (middle - height / 2).rounded(), width: width, height: height)
  }

  /// The end of a long sentence, because the newest words are the ones to check.
  static func tail(of line: String, width: CGFloat, font: NSFont) -> String {
    // Two short lines never hold more words than this, however long somebody talks.
    let all = line.split(whereSeparator: \.isWhitespace)
    var words = all.suffix(60)
    func fits(_ text: String) -> Bool {
      let box = (text as NSString).boundingRect(
        with: CGSize(width: width - 4, height: 999), options: .usesLineFragmentOrigin,
        attributes: [.font: font])
      return box.height <= font.boundingRectForFont.height * 2.4
    }
    if all.count == words.count && fits(line) { return words.joined(separator: " ") }
    while words.count > 1 {
      words.removeFirst()
      let rest = "… " + words.joined(separator: " ")
      if fits(rest) { return rest }
    }
    return line
  }

  /// Words from a live service. They come in pieces that bring their own spaces.
  func hearLive(_ text: String) {
    guard run == nil else { return }
    let now = ProcessInfo.processInfo.systemUptime
    let pause = now - heardAt > 1 && heard?.isEmpty == false && text.first?.isLetter == true
    heardAt = now
    heard = (heard ?? "") + (pause ? " " : "") + text
    talk.heard(at: now)
    showBar()
  }

  /// Which way to look from the notch to see a place on the screen.
  private func gaze(at target: CGRect) -> CGPoint {
    let box = flip(target)
    let across = (box.midX - win.frame.midX) / 420
    let down = (win.frame.midY - box.midY) / 420
    return CGPoint(x: min(1, max(-1, across)), y: min(1, max(-1, down)))
  }

  func collapseLater() {
    collapse?.invalidate()
    guard voice?.started == true, !compact else { return }
    collapse = Timer.scheduledTimer(withTimeInterval: 5, repeats: false) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.voice?.started == true, !self.typing,
          self.command.stringValue.isEmpty
        else { return }
        self.compact = true
        self.showBar()
      }
    }
  }
  // Writer is an NSObject, so it does not inherit NSResponder's Objective-C
  // selectors. NSTrackingArea sends mouseEntered: and mouseExited: directly.
  @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {
    hoverCollapseTimer?.invalidate()
    hoverCollapseTimer = nil
    hovering = true
    if dockedToHardwareNotch {
      showBar()
    } else {
      closeButton.isHidden = compact
    }
  }
  @objc(mouseExited:) func mouseExited(with event: NSEvent) {
    hovering = false
    closeButton.isHidden = true
    if dockedToHardwareNotch {
      scheduleHoverCollapse()
    }
  }
  func scheduleHoverCollapse() {
    hoverCollapseTimer?.invalidate()
    hoverCollapseTimer = nil
    guard dockedToHardwareNotch else { return }
    hoverCollapseTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) {
      [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        self.hoverCollapseTimer = nil
        guard self.dockedToHardwareNotch, !self.hovering,
          !self.typing,
          self.command.stringValue.isEmpty,
          self.morePopover == nil,
          self.liveLauncher == nil,
          self.lastOperator?.review?.isConversational != true,
          self.run == nil
        else { return }
        self.forceNotchExpanded = false
        self.showBar()
      }
    }
  }
  @objc func expandNotchForInput() {
    hoverCollapseTimer?.invalidate()
    hoverCollapseTimer = nil
    comeOver()
    forceNotchExpanded = true
    compact = false
    showBar()
    win.orderFrontRegardless()
    win.makeKey()
    if !command.isHidden {
      win.makeFirstResponder(command)
    }
    mentionNewVersion()
  }
  @objc func tuckNotch() {
    hoverCollapseTimer?.invalidate()
    hoverCollapseTimer = nil
    forceNotchExpanded = false
    hovering = false
    if command.currentEditor() != nil {
      handBackKeyboard()
    }
    showBar()
  }
  /// The X. Saga stays, out of the way: as its eyes in the notch, or unseen on a screen without one. The talk key, the
  /// other keys and the Dock bring it back. Only Quit ends it.
  @objc func putAway() {
    endVoiceLog("hidden")
    stopSession()
    // Nothing stays on the screen, and nothing goes on looking at it.
    overlayController.clear()
    callsMade?.card.close()
    asideTask?.cancel()
    aside = nil
    dismissMorePopover()
    dismissLiveLauncher()
    command.stringValue = ""
    if dockedToHardwareNotch { return tuckNotch() }
    // The mouse is still on it, and never leaves a window that isn't there.
    hovering = false
    closeButton.isHidden = true
    win.orderOut(nil)
  }
  @objc func expandBar() {
    if isNotchTucked {
      expandNotchForInput()
      return
    }
    guard voice?.started == true else { return }
    compact = false
    showBar()
    win.makeKey()
    win.makeFirstResponder(command)
    collapseLater()
  }
  @objc func mute() {
    guard voice?.started == true else { return }
    stopListening()
    muted = true
    showBar()
    moments.come(.quiet)
  }
  @objc func stopSession() {
    stopCalls()
    // Pointing keeps reading the screen, so Stop ends that too. Drawings may stay.
    overlayController.stopPointing()
    moments.leave()
    stopActiveSession()
    hideReply()
  }
  @objc func dockToNotch() {
    dismissMorePopover()
    barPosition.anchor = nil
    barPosition.leftNotch = false
    keepPlace(on: nil)
    if let screen = homeScreen {
      placeBar(on: screen)
    }
    showBar()
  }
  @objc func toggleMorePopover() {
    if morePopover != nil {
      dismissMorePopover()
      return
    }
    dismissLiveLauncher()
    let screen = (win.screen ?? NSScreen.main)?.visibleFrame ?? win.frame
    morePopover = NotchMorePopover(
      owner: self,
      anchor: win.frame,
      anchorView: moreButton,
      screen: screen,
      onClose: { [weak self] in
        guard let self else { return }
        self.morePopover = nil
        if self.dockedToHardwareNotch && !self.hovering {
          self.scheduleHoverCollapse()
        }
      })
  }
  func dismissMorePopover() {
    let current = morePopover
    morePopover = nil
    current?.dismiss()
    if dockedToHardwareNotch && !hovering {
      scheduleHoverCollapse()
    }
  }
  func controlTextDidBeginEditing(_ notification: Notification) {
    collapse?.invalidate()
    hoverCollapseTimer?.invalidate()
    hoverCollapseTimer = nil
    forceNotchExpanded = false
    dismissMorePopover()
    let isScreenOn =
      (universalLive && universalShare && voice != nil) || (native?.video == true)
    GlassNotch.applyGlassStyle(
      to: glass,
      cornerRadius: glass.layer?.cornerRadius ?? (dockedToHardwareNotch ? 16 : 19),
      topCornersFlush: dockedToHardwareNotch,
      screenOn: isScreenOn,
      focused: true)
  }
  private var draft: String {
    (command.currentEditor() as? NSTextView)?.string ?? command.stringValue
  }
  // A suggestion only fills an empty draft. Return is still
  // required, so a fuzzy match never authorizes a desktop action.
  func reviewCorrection(_ value: String) {
    guard run == nil, draft.isEmpty,
      (command.currentEditor() as? NSTextView)?.hasMarkedText() != true
    else { return }
    if native != nil { stopSession() }
    if voice != nil { mute() }
    hideReply()
    hoverCollapseTimer?.invalidate()
    hoverCollapseTimer = nil
    forceNotchExpanded = true
    compact = false
    command.stringValue = value
    showBar()
    win.orderFrontRegardless()
    win.makeKey()
    win.makeFirstResponder(command)
    command.selectText(nil)
  }
  func controlTextDidChange(_ notification: Notification) {
    let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.count >= 3 {
      triggerContextPrefetch(query: trimmed)
    }
  }
  func controlTextDidEndEditing(_ notification: Notification) {
    forceNotchExpanded = false
    let isScreenOn =
      (universalLive && universalShare && voice != nil) || (native?.video == true)
    GlassNotch.applyGlassStyle(
      to: glass,
      cornerRadius: glass.layer?.cornerRadius ?? (dockedToHardwareNotch ? 16 : 19),
      topCornersFlush: dockedToHardwareNotch,
      screenOn: isScreenOn,
      focused: false)
    collapseLater()
    if dockedToHardwareNotch && !hovering {
      scheduleHoverCollapse()
    }
  }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard control === command, !textView.hasMarkedText() else { return false }
    if selector == #selector(NSResponder.insertNewline(_:)) {
      // Capture the editor before AppKit ends editing on the nonactivating
      // panel. Consume Return so it cannot also trigger the field's action.
      submitDraft(textView.string)
      return true
    }
    if selector == #selector(NSResponder.cancelOperation(_:)) {
      command.stringValue = ""
      handBackKeyboard()
      endVoiceLog("escape")
      stopSession()
      if dockedToHardwareNotch {
        tuckNotch()
      }
      return true
    }
    return false
  }
  /// Esc while the bar has the keyboard but nobody is typing in it.
  func stopTaskFromBar() {
    handBackKeyboard()
    stopTask()
    if dockedToHardwareNotch {
      tuckNotch()
    }
  }
  /// Someone finished typing. The keyboard belongs to the app in front again, also for the keys
  /// Saga presses there.
  func handBackKeyboard() {
    win.makeFirstResponder(nil)
    OwnKeyboard.handBack()
  }
  @objc func submitText() {
    guard (command.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
    submitDraft(draft)
  }
  private func submitDraft(_ source: String) {
    let request = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !request.isEmpty else { return }
    if let review = lastOperator?.review, review.isConversational {
      handBackKeyboard()
      command.stringValue = ""
      if review.submitTyped(request) { return }
      guard native == nil else { return }
      cancelTask()
      if handledAsCall(OwnWords(typed: request)) { return }
      live(request, followup: true, typed: true)
      collapseLater()
      return
    }
    guard native == nil else { return }
    guard request.utf16.count <= 1500 else {
      display(translated("Please shorten your request to 1,500 characters."))
      return
    }
    handBackKeyboard()
    command.stringValue = ""
    // Asking about a call doesn't end the task that is running.
    if handledAsCall(OwnWords(typed: request)) { return }
    cancelTask()
    live(request, followup: true, typed: true)
    collapseLater()
  }
}

private final class MorePopoverPanel: NSPanel {
  override var canBecomeKey: Bool { false }
}

private final class MorePopoverButton: NSButton {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// Quiet "..." glass popover holding secondary notch toggles:
// Share screen, Voice replies, Hide from screen share, and Active overlays.
@MainActor final class NotchMorePopover {
  private var panel: MorePopoverPanel
  var content: NSView? { panel.contentView }
  private weak var owner: Writer?
  private let onClose: () -> Void
  private var globalMonitor: Any?
  private var localMonitor: Any?
  private var closed = false
  private let shareToggle = MorePopoverButton()
  private let listenToggle = MorePopoverButton()
  private let voiceRepliesToggle = MorePopoverButton()
  private let invisibleToggle = MorePopoverButton()
  private let overlaysToggle = MorePopoverButton()

  init(
    owner: Writer, anchor: CGRect, anchorView: NSView, screen: CGRect,
    onClose: @escaping () -> Void
  ) {
    self.owner = owner
    self.onClose = onClose
    let settings = Preferences.shared

    let panel = MorePopoverPanel(
      contentRect: NSRect(x: 0, y: 0, width: 256, height: 196),
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false)
    panel.isReleasedWhenClosed = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.level = .popUpMenu
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.title = translated("Saga options")
    GlassNotch.setInvisibleOnShare(settings.invisibleOnShare, on: panel)
    self.panel = panel

    let glass = GlassNotch.makeGlassSurface(cornerRadius: 13)
    glass.translatesAutoresizingMaskIntoConstraints = false

    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 8
    stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
    stack.translatesAutoresizingMaskIntoConstraints = false

    func configureToggle(_ toggle: MorePopoverButton, title: String, isOn: Bool, action: Selector) {
      toggle.setButtonType(.switch)
      toggle.state = isOn ? .on : .off
      toggle.attributedTitle = NSAttributedString(
        string: title,
        attributes: [
          .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
          .foregroundColor: NSColor.white.withAlphaComponent(0.92),
        ])
      toggle.target = self
      toggle.action = action
      toggle.focusRingType = .none
      toggle.translatesAutoresizingMaskIntoConstraints = false
      toggle.widthAnchor.constraint(equalToConstant: 228).isActive = true
    }

    let live = settings.mode == .native && !settings.isUniversalLive
    let shareActive =
      owner.universalLive ? owner.universalShare
      : live ? owner.native?.video ?? settings.talkSees ?? false
      // Without the permission it can't, and a click on the switch opens the guide.
      : settings.sharing && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess()
    configureToggle(
      shareToggle, title: translated("Share screen"), isOn: shareActive, action: #selector(toggleShare(_:)))
    shareToggle.isEnabled = settings.imageSupport != .text

    configureToggle(
      listenToggle, title: owner.callLabel ?? translated("Listen to this app"), isOn: owner.captionsOn,
      action: #selector(toggleListen(_:)))

    configureToggle(
      voiceRepliesToggle, title: translated("Voice replies"), isOn: !settings.liveTextOnly,
      action: #selector(toggleVoiceReplies(_:)))

    configureToggle(
      invisibleToggle, title: translated("Hide from screen share"), isOn: settings.invisibleOnShare,
      action: #selector(toggleInvisible(_:)))

    let activeCount = owner.overlayController.activeIDs.count
    let overlayTitle =
      translated(activeCount > 0 ? "Active overlays (\(activeCount))" : "Active overlays")
    configureToggle(
      overlaysToggle, title: overlayTitle, isOn: owner.overlaysEnabled,
      action: #selector(toggleOverlays(_:)))

    stack.addArrangedSubview(shareToggle)
    stack.addArrangedSubview(listenToggle)
    stack.addArrangedSubview(voiceRepliesToggle)
    stack.addArrangedSubview(invisibleToggle)
    stack.addArrangedSubview(overlaysToggle)

    let divider = NSBox()
    divider.boxType = .separator
    divider.translatesAutoresizingMaskIntoConstraints = false
    divider.widthAnchor.constraint(equalToConstant: 228).isActive = true
    stack.addArrangedSubview(divider)

    if let number = NewVersion.shared.number {
      let newer = MorePopoverButton()
      newer.isBordered = false
      newer.attributedTitle = NSAttributedString(
        string: translated("Get Saga \(number)"),
        attributes: [
          .font: NSFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: NSColor.white,
        ])
      newer.alignment = .left
      newer.target = self
      newer.action = #selector(getNewVersion)
      newer.focusRingType = .none
      newer.translatesAutoresizingMaskIntoConstraints = false
      newer.widthAnchor.constraint(equalToConstant: 228).isActive = true
      stack.addArrangedSubview(newer)
    }

    let dockBtn = MorePopoverButton()
    dockBtn.isBordered = false
    dockBtn.attributedTitle = NSAttributedString(
      string: translated("Dock to Notch"),
      attributes: [
        .font: NSFont.systemFont(ofSize: 12, weight: .medium),
        .foregroundColor: NSColor.white.withAlphaComponent(0.86),
      ])
    dockBtn.alignment = .left
    dockBtn.target = self
    dockBtn.action = #selector(dockToNotch)
    dockBtn.focusRingType = .none
    dockBtn.translatesAutoresizingMaskIntoConstraints = false
    dockBtn.widthAnchor.constraint(equalToConstant: 228).isActive = true
    stack.addArrangedSubview(dockBtn)

    let settingsBtn = MorePopoverButton()
    settingsBtn.isBordered = false
    settingsBtn.attributedTitle = NSAttributedString(
      string: translated("Saga Settings…"),
      attributes: [
        .font: NSFont.systemFont(ofSize: 12, weight: .medium),
        .foregroundColor: NSColor.white.withAlphaComponent(0.76),
      ])
    settingsBtn.alignment = .left
    settingsBtn.target = self
    settingsBtn.action = #selector(openSettings)
    settingsBtn.focusRingType = .none
    settingsBtn.translatesAutoresizingMaskIntoConstraints = false
    settingsBtn.widthAnchor.constraint(equalToConstant: 228).isActive = true
    stack.addArrangedSubview(settingsBtn)

    glass.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
      stack.topAnchor.constraint(equalTo: glass.topAnchor),
      stack.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
    ])

    let container = NSView()
    container.addSubview(glass)
    NSLayoutConstraint.activate([
      glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      glass.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      glass.topAnchor.constraint(equalTo: container.topAnchor),
      glass.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    panel.contentView = container
    container.layoutSubtreeIfNeeded()
    let fitting = stack.fittingSize
    let size = NSSize(width: max(256, ceil(fitting.width)), height: max(168, ceil(fitting.height)))

    var x = anchor.maxX - size.width
    x = max(screen.minX + 8, min(x, screen.maxX - size.width - 8))
    var y = anchor.minY - size.height - 6
    if y < screen.minY + 8 {
      y = min(screen.maxY - size.height - 8, anchor.maxY + 6)
    }
    panel.setFrame(NSRect(origin: NSPoint(x: round(x), y: round(y)), size: size), display: true)
    panel.orderFrontRegardless()

    globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [weak self] _ in
      Task { @MainActor in self?.dismiss() }
    }
    localMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .keyDown]
    ) { [weak self, weak anchorView] event in
      guard let self else { return event }
      if event.type == .keyDown && event.keyCode == 53 {
        self.dismiss()
        return nil
      }
      if event.type == .leftMouseDown || event.type == .rightMouseDown,
        event.window !== self.panel
      {
        if let anchorView, event.window === anchorView.window,
          anchorView.bounds.contains(anchorView.convert(event.locationInWindow, from: nil))
        {
          return event
        }
        self.dismiss()
      }
      return event
    }
  }

  func setInvisibleOnShare(_ hidden: Bool) {
    GlassNotch.setInvisibleOnShare(hidden, on: panel)
  }

  @objc private func toggleShare(_ sender: NSButton) {
    guard let owner else { return }
    let enabled = sender.state == .on
    let settings = Preferences.shared
    if enabled && (!AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess()) {
      sender.state = .off
      dismiss()
      owner.access.show()
      owner.access.section = .talk
      return
    }
    if enabled && settings.sharingStep != .ready {
      sender.state = .off
      dismiss()
      owner.access.show()
      owner.access.section = .brain
      return
    }
    // A live company gets the screen or it doesn't, from the start. So it starts again.
    let again = owner.native.map { $0.video != enabled } ?? false
    if again {
      owner.endVoiceLog("screen switch")
      owner.stopActiveSession()
    }
    settings.rememberTalkSees(enabled)
    // Off is off for everybody. On is only for the one who talks, unless the brain does the tasks.
    if !enabled || settings.clientDelegation { settings.share(enabled) }
    if again {
      dismiss()
      owner.startTalking(sees: enabled)
      return
    }
    // Also while muted: typed requests still go along with the screen then.
    if owner.universalLive {
      owner.universalShare = enabled && settings.imageSupport != .text
      owner.caption.stringValue = owner.idleVoiceCaption
    }
    owner.showBar()
  }

  @objc private func toggleListen(_ sender: NSButton) {
    guard let owner else { return }
    let on = sender.state == .on
    dismiss()
    on ? owner.chooseCaptions() : owner.stopCalls()
  }

  /// Captions can end by themselves while this is open.
  func showListening() { listenToggle.state = owner?.captionsOn == true ? .on : .off }

  @objc private func toggleVoiceReplies(_ sender: NSButton) {
    let voiceRepliesOn = sender.state == .on
    Preferences.shared.setLiveTextOnly(!voiceRepliesOn)
  }

  @objc private func toggleInvisible(_ sender: NSButton) {
    let hidden = sender.state == .on
    Preferences.shared.setInvisibleOnShare(hidden)
    owner?.applyInvisibleOnShare(hidden)
  }

  @objc private func toggleOverlays(_ sender: NSButton) {
    guard let owner else { return }
    let enabled = sender.state == .on
    owner.overlaysEnabled = enabled
    if !enabled {
      owner.overlayController.clear()
      owner.moments.leave()
    }
  }

  @objc private func dockToNotch() {
    dismiss()
    owner?.dockToNotch()
  }

  @objc private func openSettings() {
    dismiss()
    owner?.showSetup()
  }

  @objc private func getNewVersion() {
    dismiss()
    NewVersion.open()
  }

  func dismiss() {
    guard !closed else { return }
    closed = true
    if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
    if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    globalMonitor = nil
    localMonitor = nil
    panel.orderOut(nil)
    onClose()
  }
}

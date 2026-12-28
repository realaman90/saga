import AppKit

extension NativeChecks {
  @MainActor static func glassNotchChecks() throws {
    // 1. Hardware MacBook notch geometry
    let macScreen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let macVisible = CGRect(x: 0, y: 64, width: 1512, height: 880)
    let auxLeft = CGRect(x: 0, y: 944, width: 660, height: 38)
    let auxRight = CGRect(x: 852, y: 944, width: 660, height: 38)
    let hw = NotchGeometry(
      screenFrame: macScreen, visibleFrame: macVisible, auxLeft: auxLeft, auxRight: auxRight)
    try require(hw.hasHardwareNotch && hw.kind == .hardwareNotch)
    try require(hw.hardwareNotchRect == CGRect(x: 660, y: 944, width: 192, height: 38))
    let hwRest = hw.restedFrame()
    try require(hwRest == CGRect(x: 660, y: 944, width: 192, height: 38))
    let hwExpanded = hw.expandedFrame(size: CGSize(width: 420, height: 68))
    try require(hwExpanded.width == 420 && hwExpanded.height == 68)
    try require(hwExpanded.midX == 756 && hwExpanded.maxY == 982)
    let hwSmall = hw.expandedFrame(size: CGSize(width: 100, height: 20))
    try require(hwSmall.width == 192 && hwSmall.height == 38)

    // 2. External display glass island fallback
    let extScreen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let extVisible = CGRect(x: 0, y: 48, width: 1920, height: 1007)
    let island = NotchGeometry(
      screenFrame: extScreen, visibleFrame: extVisible, auxLeft: nil, auxRight: nil)
    try require(!island.hasHardwareNotch && island.kind == .island && island.hardwareNotchRect == nil)
    let islandRest = island.restedFrame()
    try require(extVisible.contains(islandRest))
    try require(abs(islandRest.midX - extVisible.midX) <= 1)
    try require(islandRest.maxY == extVisible.maxY - NotchGeometry.defaultIslandTopInset)
    let islandZero = NotchGeometry(
      screenFrame: extScreen, visibleFrame: extVisible, auxLeft: .zero, auxRight: .zero)
    try require(!islandZero.hasHardwareNotch && islandZero.kind == .island)

    // 3. Glass surface builder uses translucent obsidian .hudWindow + warm amber Screen ON border + caption tint
    let idleGlass = GlassNotch.makeGlassSurface(
      frame: NSRect(x: 0, y: 0, width: 240, height: 42), cornerRadius: 18, screenOn: false)
    try require(idleGlass.material == .hudWindow && idleGlass.blendingMode == .behindWindow)
    let idleBg = idleGlass.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))
    try require(
      idleBg != nil && idleBg!.alphaComponent >= 0.76 && idleBg!.alphaComponent <= 0.85)
    try require(
      idleBg!.redComponent < 0.10 && idleBg!.greenComponent < 0.10 && idleBg!.blueComponent < 0.14)
    try require(
      GlassNotch.screenOnCaption.redComponent > GlassNotch.screenOnCaption.blueComponent
        && GlassNotch.screenOnCaption.greenComponent >= 0.80)
    let idleBorder = idleGlass.layer?.borderColor
    let screenOnGlass = GlassNotch.makeGlassSurface(
      frame: NSRect(x: 0, y: 0, width: 240, height: 42), cornerRadius: 18, screenOn: true)
    try require(screenOnGlass.layer?.borderColor != idleBorder)
    let screenOnBorder = screenOnGlass.layer?.borderColor.flatMap(NSColor.init(cgColor:))
    try require(screenOnBorder != nil && screenOnBorder!.redComponent > screenOnBorder!.blueComponent)

    // 4. RiveNotchAdapter inputs clamping & 100% idle stillness
    let adapter = RiveNotchAdapter(frame: NSRect(x: 0, y: 0, width: 240, height: 40))
    adapter.reduceMotionOverride = false
    adapter.layoutSubtreeIfNeeded()
    try require(adapter.mode == .idle && !adapter.isAnimating)
    try require(adapter.activeAnimationCount() == 0)
    try require(!adapter.usesRiveRuntime && adapter.hitTest(NSPoint(x: 10, y: 10)) == nil)

    adapter.audioLevel = 2.5
    try require(adapter.audioLevel == 1.0)
    adapter.audioLevel = -0.4
    try require(adapter.audioLevel == 0.0)
    adapter.audioLevel = .nan
    try require(adapter.audioLevel == 0.0)

    adapter.screenOn = true
    adapter.invisibleOnShare = true
    adapter.mode = .listening
    adapter.audioLevel = 0.65
    try require(adapter.isAnimating)
    try require(adapter.inputs == RiveNotchInputs(
      mode: .listening, audioLevel: 0.65, screenOn: true, invisibleOnShare: true))

    adapter.mode = .thinking
    adapter.layoutSubtreeIfNeeded()
    try require(adapter.isAnimating && adapter.activeAnimationCount() > 0)

    adapter.reduceMotionOverride = true
    adapter.mode = .confirm
    try require(!adapter.isAnimating && adapter.activeAnimationCount() == 0)

    adapter.reduceMotionOverride = false
    adapter.mode = .idle
    try require(!adapter.isAnimating && adapter.activeAnimationCount() == 0)

    // 5. setInvisibleOnShare helper & ReplyPanel.setInvisibleOnShare
    // Note: on macOS 27.2.1, setting NSWindow.sharingType to .none latches for
    // that window instance (setting .readOnly afterward reads back .none), so
    // verify .readOnly before .none on each fresh window.
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 80),
      styleMask: [.borderless], backing: .buffered, defer: false)
    GlassNotch.setInvisibleOnShare(false, on: window)
    try require(window.sharingType == .readOnly)
    GlassNotch.setInvisibleOnShare(true, on: window)
    try require(window.sharingType == .none)

    // 6. ReplyPanel has zero "SAGA" header text for short, multiline, long, and paper replies
    let area = CGRect(x: 0, y: 0, width: 1200, height: 800)
    let hud = CGRect(x: 480, y: 60, width: 240, height: 60)
    let samples: [(String, ReplySurface)] = [
      ("Done.", .notice),
      ("Line one\nLine two\nLine three", .bubble),
      (String(repeating: "Detailed explanation of the visible window state. ", count: 4), .glass),
      ("## Summary\n- First item\n- Second item\n\nComplete paper response.", .paper),
    ]
    func allTextFields(in view: NSView) -> [NSTextField] {
      var found = [NSTextField]()
      if let field = view as? NSTextField { found.append(field) }
      for child in view.subviews { found.append(contentsOf: allTextFields(in: child)) }
      return found
    }
    for (text, surface) in samples {
      let panel = ReplyPanel()
      panel.setInvisibleOnShare(false)
      try require(panel.pane.sharingType == .readOnly)
      panel.setInvisibleOnShare(true)
      try require(panel.pane.sharingType == .none)
      panel.layout(
        text, surface: surface, visible: area, map: nil, hud: hud, avoid: [],
        previous: nil, solid: true)
      guard let content = panel.pane.contentView else { throw Stop.screen }
      let fields = allTextFields(in: content)
      for field in fields {
        let plain = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let rich = field.attributedStringValue.string.trimmingCharacters(in: .whitespacesAndNewlines)
        try require(plain != "SAGA" && rich != "SAGA")
        try require(!plain.uppercased().hasPrefix("SAGA\n"))
        try require(!rich.uppercased().hasPrefix("SAGA\n"))
      }
      if panel.backing.isCard {
        let effectViews = content.subviews.compactMap { $0 as? NSVisualEffectView }
        try require(!effectViews.isEmpty)
        let plateBg = effectViews[0].layer?.backgroundColor.flatMap(NSColor.init(cgColor:))
        try require(plateBg != nil && plateBg!.alphaComponent < 0.90)
        if panel.backing == .darkCard {
          try require(plateBg!.alphaComponent >= 0.78 && plateBg!.alphaComponent <= 0.86)
          try require(plateBg!.redComponent < 0.10 && plateBg!.greenComponent < 0.10)
        }
        try require((effectViews[0].layer?.borderWidth ?? 0) > 0)
      }
      // 7. Zero horizontal clipping: text stays strictly inside 18pt side insets at origin.x == 0
      content.layoutSubtreeIfNeeded()
      let answerInContent = panel.answer.convert(panel.answer.bounds, to: content)
      try require(panel.sheet.contentInsets.left == 0 && panel.sheet.contentInsets.right == 0)
      try require(panel.sheet.contentView.bounds.origin.x == 0)
      try require(panel.sheet.frame.minX == 18)
      try require(abs(answerInContent.minX - 18) <= 0.5)
      try require(answerInContent.maxX <= content.bounds.maxX - 17.5)
      try require(panel.answer.preferredMaxLayoutWidth == panel.sheet.frame.width)
      try require(!panel.sheet.hasHorizontalScroller)
    }

    // Screen-edge clipping regression checks (left edge, right edge, and long live stop message)
    let edgeMessage = "The action stopped before I could replace the old drawing with the new one."
    let edgeCases: [(CGRect, CGRect)] = [
      (CGRect(x: 18, y: 18, width: 1200, height: 800), CGRect(x: 18, y: 18, width: 220, height: 48)),
      (CGRect(x: 18, y: 18, width: 1200, height: 800), CGRect(x: 998, y: 18, width: 220, height: 48)),
      (CGRect(x: 18, y: 18, width: 320, height: 240), CGRect(x: 18, y: 18, width: 220, height: 48)),
    ]
    for (edgeArea, edgeHud) in edgeCases {
      let edgePanel = ReplyPanel()
      edgePanel.layout(
        edgeMessage, surface: .notice, visible: edgeArea, map: nil, hud: edgeHud, avoid: [],
        previous: nil, solid: true)
      guard let content = edgePanel.pane.contentView else { throw Stop.screen }
      content.layoutSubtreeIfNeeded()
      let answerInContent = edgePanel.answer.convert(edgePanel.answer.bounds, to: content)
      try require(edgePanel.sheet.contentView.bounds.origin.x == 0)
      try require(abs(answerInContent.minX - 18) <= 0.5)
      try require(answerInContent.maxX <= content.bounds.maxX - 17.5)
      try require(edgePanel.answer.frame.width == edgePanel.sheet.frame.width)
      // Verify rendered white text glyphs never clip off the left 18pt inset.
      if let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
        content.cacheDisplay(in: content.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / max(1, content.bounds.width)
        var leftmostTextPixel = bitmap.pixelsWide
        for y in Int(4 * scale)..<max(Int(4 * scale) + 1, bitmap.pixelsHigh - Int(4 * scale)) {
          for x in 0..<bitmap.pixelsWide {
            if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
              color.redComponent > 0.7 && color.greenComponent > 0.7 && color.blueComponent > 0.7
            {
              if x < leftmostTextPixel { leftmostTextPixel = x }
              break
            }
          }
        }
        try require(
          leftmostTextPixel < bitmap.pixelsWide && leftmostTextPixel >= Int(floor(17 * scale)))
      }
      edgePanel.pane.orderOut(nil)
    }

    // 8. MacBook 180×37 hardware-notch clearance regression:
    //    Both expanded and compact docked drawers must place the content band and ALL
    //    interactive controls strictly below the physical camera bezel (0pt overlap).
    let mbpScreen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let mbpVisible = CGRect(x: 0, y: 64, width: 1512, height: 881)
    let mbpLeft = CGRect(x: 0, y: 945, width: 666, height: 37)
    let mbpRight = CGRect(x: 846, y: 945, width: 666, height: 37)
    let mbpGeo = NotchGeometry(
      screenFrame: mbpScreen, visibleFrame: mbpVisible, auxLeft: mbpLeft, auxRight: mbpRight)
    try require(mbpGeo.hasHardwareNotch)
    let physicalNotch = mbpGeo.hardwareNotchRect!
    try require(physicalNotch == CGRect(x: 666, y: 945, width: 180, height: 37))

    // Seamless deep obsidian bezel blend for docked topCornersFlush surface (no harsh blue focus ring)
    let dockedSurface = GlassNotch.makeGlassSurface(
      frame: NSRect(x: 0, y: 0, width: 316, height: 79),
      cornerRadius: 16, topCornersFlush: true, screenOn: false, focused: true)
    let dockedBg = dockedSurface.layer?.backgroundColor
      .flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB)
    try require(dockedBg != nil && dockedBg!.alphaComponent >= 0.90 && dockedBg!.redComponent < 0.05)
    let dockedFocusRim = dockedSurface.layer?.borderColor
      .flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB)
    try require(dockedFocusRim != nil && abs(dockedFocusRim!.blueComponent - dockedFocusRim!.redComponent) < 0.05)

    let notchWriter = Writer()
    notchWriter.configureBar()
    notchWriter.barPosition.anchor = nil
    notchWriter.barPosition.obstacle = nil
    notchWriter.caption.stringValue = "Live · Screen ON"

    // 8a. Resting tucked MacBook notch (180×37): exact height == 37 (0pt below menu bar),
    //     right-ear 18×18 Saga logo strictly right of hardwareNotchRect.maxX, drawer controls hidden.
    notchWriter.compact = false
    notchWriter.hovering = false
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    try require(notchWriter.isNotchTucked)
    let tuckedWinFrame = notchWriter.win.frame
    try require(tuckedWinFrame.maxY == mbpScreen.maxY)
    try require(tuckedWinFrame.height == 37)
    try require(tuckedWinFrame.minY == physicalNotch.minY)
    try require(tuckedWinFrame.width == 180 + NotchBarLayout.restingEarWidth * 2)
    try require(notchWriter.glass.frame == CGRect(x: 0, y: 0, width: tuckedWinFrame.width, height: 37))
    try require(!notchWriter.earLogoView.isHidden)
    try require(notchWriter.earLogoView.frame.size == CGSize(width: 18, height: 18))
    let logoScreenRect = notchWriter.earLogoView.frame.offsetBy(
      dx: tuckedWinFrame.minX, dy: tuckedWinFrame.minY)
    try require(logoScreenRect.minX >= physicalNotch.maxX)
    try require(!logoScreenRect.intersects(physicalNotch))
    try require(notchWriter.earStatusDot.isHidden)
    try require(notchWriter.command.isHidden)
    try require(notchWriter.caption.isHidden)
    try require(notchWriter.mic.isHidden)
    try require(notchWriter.moreButton.isHidden)
    try require(notchWriter.closeButton.isHidden)
    try require(notchWriter.stop.isHidden)

    // 8b. Hover-to-expand on 180×37 MacBook Pro notch drops strictly below notchHeight (0pt overlap)
    notchWriter.hovering = true
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    try require(!notchWriter.isNotchTucked)
    try require(notchWriter.earLogoView.isHidden)
    try require(!notchWriter.command.isHidden && !notchWriter.moreButton.isHidden)
    let expWinFrame = notchWriter.win.frame
    try require(expWinFrame.maxY == mbpScreen.maxY)
    try require(notchWriter.glass.frame.height == 37 + 42)
    try require(notchWriter.glass.frame.width >= 316)
    let expContentScreen = notchWriter.contentBandRect.offsetBy(
      dx: expWinFrame.minX, dy: expWinFrame.minY)
    try require(expContentScreen.maxY <= expWinFrame.maxY - 37)
    try require(!expContentScreen.intersects(physicalNotch))
    let expControls: [CGRect] = [
      notchWriter.command.frame,
      notchWriter.caption.frame,
      notchWriter.mic.frame,
      notchWriter.stop.frame,
      notchWriter.moreButton.frame,
      notchWriter.spinner.frame,
      notchWriter.closeButton.frame,
      CGRect(
        x: notchWriter.contentBandRect.minX + 12,
        y: notchWriter.contentRowCenterY - 5,
        width: 6, height: 10),
    ]
    for ctrl in expControls {
      let inScreen = ctrl.offsetBy(dx: expWinFrame.minX, dy: expWinFrame.minY)
      try require(inScreen.maxY <= expWinFrame.maxY - 37)
      try require(!inScreen.intersects(physicalNotch))
    }

    // Compact docked drawer on 180×37 MacBook Pro notch (verify actual Writer subview frames)
    notchWriter.compact = true
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true, forceSmall: true, forceTucked: false)
    let compactWinFrame = notchWriter.win.frame
    try require(compactWinFrame.maxY == mbpScreen.maxY)
    try require(notchWriter.glass.frame.height == 37 + 28)
    try require(notchWriter.glass.frame.width >= 180 + 24)
    let compactContentScreen = notchWriter.contentBandRect.offsetBy(
      dx: compactWinFrame.minX, dy: compactWinFrame.minY)
    try require(compactContentScreen.maxY <= compactWinFrame.maxY - 37)
    try require(!compactContentScreen.intersects(physicalNotch))
    for ctrl in [
      notchWriter.caption.frame,
      notchWriter.stop.frame,
      notchWriter.spinner.frame,
      notchWriter.closeButton.frame,
    ] {
      let inScreen = ctrl.offsetBy(dx: compactWinFrame.minX, dy: compactWinFrame.minY)
      try require(inScreen.maxY <= compactWinFrame.maxY - 37)
      try require(!inScreen.intersects(physicalNotch))
    }

    // 8c. Tuck-lifecycle regression checks:
    //     (i) reviewCorrection expands a tucked notch before focusing command
    //     (ii) dismissing NotchMorePopover / LiveLauncherPanel via onClose while !hovering
    //          schedules the 0.45s hoverCollapseTimer so the notch never stays stuck expanded.
    notchWriter.compact = false
    notchWriter.hovering = false
    notchWriter.command.stringValue = ""
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    try require(notchWriter.isNotchTucked && notchWriter.command.isHidden)
    notchWriter.reviewCorrection("Open Notes")
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    try require(!notchWriter.isNotchTucked && !notchWriter.command.isHidden)
    try require(
      notchWriter.command.stringValue == "Open Notes"
        && (notchWriter.command.currentEditor() != nil || notchWriter.forceNotchExpanded))
    notchWriter.win.makeFirstResponder(nil)
    notchWriter.command.stringValue = ""
    notchWriter.forceNotchExpanded = false
    notchWriter.win.orderOut(nil)

    // Popover outside-dismissal path: open popover while hovered, leave notch, dismiss popover directly
    notchWriter.hovering = true
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    notchWriter.toggleMorePopover()
    try require(notchWriter.morePopover != nil)
    notchWriter.hovering = false
    notchWriter.hoverCollapseTimer?.invalidate()
    notchWriter.hoverCollapseTimer = nil
    notchWriter.morePopover?.dismiss()
    try require(notchWriter.morePopover == nil && notchWriter.hoverCollapseTimer != nil)
    notchWriter.hoverCollapseTimer?.invalidate()
    notchWriter.hoverCollapseTimer = nil

    // "Share screen" off has to count while muted too: typed requests go along with it then.
    notchWriter.universalLive = true
    notchWriter.universalShare = true
    notchWriter.muted = true
    notchWriter.toggleMorePopover()
    func buttons(_ view: NSView) -> [NSButton] {
      view.subviews.flatMap { ($0 as? NSButton).map { [$0] } ?? buttons($0) }
    }
    let menu = notchWriter.morePopover!.content!
    let share = buttons(menu).first { $0.title.contains("Share screen") || $0.attributedTitle.string.contains("Share screen") }
    guard let share else { fatalError("No share switch") }
    try require(share.state == .on)
    share.state = .off
    _ = share.target?.perform(share.action, with: share)
    try require(!notchWriter.universalShare)
    try require(
      buttons(menu).contains { ($0.title + $0.attributedTitle.string).contains("Listen to this app") })
    notchWriter.morePopover?.dismiss()
    notchWriter.universalLive = false
    notchWriter.muted = false
    notchWriter.hoverCollapseTimer?.invalidate()
    notchWriter.hoverCollapseTimer = nil

    // LiveLauncherPanel outside-dismissal path: open launcher while hovered, leave notch, dismiss directly
    notchWriter.hovering = true
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    notchWriter.chooseLiveSession()
    try require(notchWriter.liveLauncher != nil)
    notchWriter.hovering = false
    notchWriter.hoverCollapseTimer?.invalidate()
    notchWriter.hoverCollapseTimer = nil
    notchWriter.liveLauncher?.dismiss()
    try require(notchWriter.liveLauncher == nil && notchWriter.hoverCollapseTimer != nil)
    notchWriter.hoverCollapseTimer?.invalidate()
    notchWriter.hoverCollapseTimer = nil

    // External non-notch display keeps floating island geometry unchanged
    notchWriter.hovering = false
    notchWriter.compact = false
    notchWriter.showBar(geometry: island, forcePosition: true, forceSmall: false)
    try require(!notchWriter.dockedToHardwareNotch && !notchWriter.isNotchTucked)
    try require(notchWriter.glass.frame.width == 276 && notchWriter.glass.frame.height == 38)

    // 9. CompletionFeedback routine-completion classifier: suppresses routine done chatter,
    //    always preserves Q&A answers, confirmations, errors/stops, AccessHint, and corrections.
    for routine in [
      "Done.", "Task completed.", "Completed 3 steps.", "Cleared the canvas.",
      "Done · 1 action completed.", "Done · Opened excalidraw.com.", "Opened Notes.", "Scrolled down.",
    ] {
      try require(
        CompletionFeedback.isRoutineCompletion(
          routine, phase: "completed", failure: nil, hint: nil, correction: nil))
    }
    try require(
      CompletionFeedback.isRoutineCompletion(
        nil, phase: "completed", failure: nil, hint: nil, correction: nil))
    try require(
      !CompletionFeedback.isRoutineCompletion(
        "The total budget is 42,500 SEK.", phase: "answered", failure: nil, hint: nil, correction: nil))
    try require(
      !CompletionFeedback.isRoutineCompletion(
        "Done.", phase: "answered", failure: nil, hint: nil, correction: nil))
    try require(
      !CompletionFeedback.isRoutineCompletion(
        "Send this email? Reply yes or no", phase: "reviewAction", failure: nil, hint: nil, correction: nil))
    try require(
      !CompletionFeedback.isRoutineCompletion(
        "Send this email? Reply yes or no", phase: "completed", failure: nil, hint: nil, correction: nil))
    try require(
      !CompletionFeedback.isRoutineCompletion(
        "Done.", phase: "completed", failure: .cancelled, hint: nil, correction: nil))
    try require(
      !CompletionFeedback.isRoutineCompletion(
        "Done.", phase: "completed", failure: nil, hint: .sharing, correction: nil))
    try require(
      !CompletionFeedback.isRoutineCompletion(
        "Done.", phase: "completed", failure: nil, hint: nil, correction: "Open Notes"))
    try require(
      !CompletionFeedback.isRoutineCompletion(
        "Saved diagram.png on your Desktop.", phase: "completed", failure: nil, hint: nil, correction: nil))

    // 10. Upgraded .confirm bling animates emerald glint + border glow, respects reduceMotion,
    //     and returns cleanly to 0 active animations in .idle.
    let blingAdapter = RiveNotchAdapter(frame: NSRect(x: 0, y: 0, width: 248, height: 37))
    blingAdapter.reduceMotionOverride = false
    blingAdapter.layoutSubtreeIfNeeded()
    try require(blingAdapter.mode == .idle && !blingAdapter.isAnimating && blingAdapter.activeAnimationCount() == 0)
    blingAdapter.mode = .confirm
    try require(blingAdapter.isAnimating && blingAdapter.activeAnimationCount() >= 2)
    blingAdapter.mode = .idle
    try require(!blingAdapter.isAnimating && blingAdapter.activeAnimationCount() == 0)
    blingAdapter.reduceMotionOverride = true
    blingAdapter.mode = .confirm
    try require(!blingAdapter.isAnimating && blingAdapter.activeAnimationCount() == 0)
    blingAdapter.mode = .idle
    try require(!blingAdapter.isAnimating && blingAdapter.activeAnimationCount() == 0)

    // 11. Solid pitch-black docked hardware notch: opaque #000000 backing subview strictly
    //     below motion overlay, zero border at rest, pure-black bitmap render over a bright
    //     white backdrop, and clean restoration to translucent smoked glass when undocked.
    final class WhiteBackdropView: NSView {
      override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
      }
      required init?(coder: NSCoder) { fatalError("unused") }
      override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        dirtyRect.fill()
      }
    }
    let whiteBackdrop = WhiteBackdropView(frame: NSRect(x: 0, y: 0, width: 280, height: 60))
    let pitchGlass = GlassNotch.makeGlassSurface(
      frame: NSRect(x: 16, y: 12, width: 248, height: 37),
      cornerRadius: 11, topCornersFlush: false, screenOn: false, focused: false)
    let motionChild = RiveNotchAdapter(frame: pitchGlass.bounds)
    pitchGlass.addSubview(motionChild)
    GlassNotch.applyGlassStyle(
      to: pitchGlass, cornerRadius: 11, topCornersFlush: true, screenOn: false, focused: false)
    try require(pitchGlass.blendingMode == .withinWindow)
    try require(pitchGlass.state == .inactive)
    let pitchBg = pitchGlass.layer?.backgroundColor
      .flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB)
    try require(
      pitchBg != nil
        && pitchBg!.redComponent == 0
        && pitchBg!.greenComponent == 0
        && pitchBg!.blueComponent == 0
        && pitchBg!.alphaComponent == 1.0)
    try require(pitchGlass.layer?.borderWidth == 0)
    let solidIdx = pitchGlass.subviews.firstIndex { $0.identifier?.rawValue == "saga.notch.solidBlack" }
    let motionIdx = pitchGlass.subviews.firstIndex { $0 === motionChild }
    try require(solidIdx != nil && motionIdx != nil && solidIdx! < motionIdx!)
    let solidBacking = pitchGlass.subviews[solidIdx!]
    try require(!solidBacking.isHidden)

    whiteBackdrop.addSubview(pitchGlass)
    whiteBackdrop.layoutSubtreeIfNeeded()
    guard let pitchRep = whiteBackdrop.bitmapImageRepForCachingDisplay(in: whiteBackdrop.bounds) else {
      fatalError("Could not allocate bitmap rep for pitch-black notch check")
    }
    whiteBackdrop.cacheDisplay(in: whiteBackdrop.bounds, to: pitchRep)
    let outerWhite = pitchRep.colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB)
    try require(
      outerWhite != nil
        && outerWhite!.redComponent > 0.95
        && outerWhite!.greenComponent > 0.95
        && outerWhite!.blueComponent > 0.95)
    for (sx, sy) in [(40, 30), (140, 30), (240, 30), (140, 22), (140, 38)] {
      guard let px = pitchRep.colorAt(x: sx, y: sy)?.usingColorSpace(.sRGB) else {
        fatalError("Missing pixel at (\(sx), \(sy)) in pitch-black notch bitmap")
      }
      if !(px.redComponent < 0.02 && px.greenComponent < 0.02
        && px.blueComponent < 0.02 && px.alphaComponent > 0.98)
      {
        fatalError(
          "Docked notch bitmap pixel at (\(sx),\(sy)) not pure black: r=\(px.redComponent) g=\(px.greenComponent) b=\(px.blueComponent) a=\(px.alphaComponent)"
        )
      }
    }

    // Undocking the same NSVisualEffectView restores translucent smoked glass & hides solidBlack
    GlassNotch.applyGlassStyle(
      to: pitchGlass, cornerRadius: 18, topCornersFlush: false, screenOn: false, focused: false)
    try require(pitchGlass.material == .hudWindow)
    try require(pitchGlass.blendingMode == .behindWindow)
    try require(pitchGlass.state == .active)
    let restoredBg = pitchGlass.layer?.backgroundColor
      .flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB)
    try require(restoredBg != nil && (0.76...0.85).contains(restoredBg!.alphaComponent))
    try require(solidBacking.isHidden)

    // 12. Move handle ONLY when undocked: hidden (and 0 drawn grip pixels) while docked
    //     tucked or expanded, tight left padding when docked without hover close button,
    //     and visible + rendered when undocked or on an external display.
    func hasDrawnGripPixels(_ view: NSView) -> Bool {
      guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        fatalError("Could not allocate bitmap rep for BarDrag")
      }
      view.cacheDisplay(in: view.bounds, to: rep)
      for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
          if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
            c.alphaComponent > 0.1 && c.redComponent > 0.5
          {
            return true
          }
        }
      }
      return false
    }

    notchWriter.barPosition.anchor = nil
    notchWriter.compact = false
    notchWriter.hovering = false
    notchWriter.forceNotchExpanded = false
    notchWriter.command.stringValue = ""
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    try require(notchWriter.dockedToHardwareNotch && notchWriter.isNotchTucked)
    try require(!notchWriter.barDrag.showsMoveHandle)
    try require(!hasDrawnGripPixels(notchWriter.barDrag))
    let writerSolidIdx = notchWriter.glass.subviews.firstIndex {
      $0.identifier?.rawValue == "saga.notch.solidBlack"
    }
    let writerMotionIdx = notchWriter.glass.subviews.firstIndex { $0 === notchWriter.notchMotion }
    try require(writerSolidIdx != nil && writerMotionIdx != nil && writerSolidIdx! < writerMotionIdx!)

    // Docked expanded without hover (e.g. hotkey-activated): no move handle, commandLeft == 14
    notchWriter.forceNotchExpanded = true
    notchWriter.hovering = false
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    try require(notchWriter.dockedToHardwareNotch && !notchWriter.isNotchTucked)
    try require(notchWriter.closeButton.isHidden)
    try require(!notchWriter.barDrag.showsMoveHandle)
    try require(!hasDrawnGripPixels(notchWriter.barDrag))
    try require(notchWriter.command.frame.minX == 14)

    // Docked expanded with hover: closeButton visible, no move handle, command clears closeButton
    notchWriter.forceNotchExpanded = false
    notchWriter.hovering = true
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    try require(notchWriter.dockedToHardwareNotch && !notchWriter.closeButton.isHidden)
    try require(!notchWriter.barDrag.showsMoveHandle)
    try require(!hasDrawnGripPixels(notchWriter.barDrag))
    try require(notchWriter.command.frame.minX >= notchWriter.closeButton.frame.maxX)
    // The X puts Saga away and doesn't end it: only its eyes stay, and what was half typed is gone.
    try require(notchWriter.closeButton.action == #selector(Writer.putAway))
    notchWriter.testGeometryOverride = mbpGeo
    notchWriter.command.stringValue = "half a sen"
    notchWriter.whisper("A word")
    notchWriter.putAway()
    try require(notchWriter.isNotchTucked && notchWriter.closeButton.isHidden && !notchWriter.hovering)
    try require(notchWriter.command.stringValue.isEmpty && !notchWriter.sessionActive && notchWriter.win.contentView != nil)
    // Without a notch nothing of it stays, and the mouse that was on it counts for nothing any more.
    notchWriter.testGeometryOverride = island
    notchWriter.hovering = true
    notchWriter.showBar(geometry: island, forcePosition: true)
    notchWriter.putAway()
    try require(!notchWriter.dockedToHardwareNotch && !notchWriter.win.isVisible)
    try require(!notchWriter.hovering && notchWriter.closeButton.isHidden)
    notchWriter.testGeometryOverride = nil

    // Undocked on MacBook: move handle visible & grip dots drawn
    notchWriter.hovering = false
    notchWriter.barPosition.anchor = CGPoint(x: 0.5, y: 0.3)
    notchWriter.barPosition.leftNotch = true
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    try require(!notchWriter.dockedToHardwareNotch && notchWriter.barDrag.showsMoveHandle)
    try require(hasDrawnGripPixels(notchWriter.barDrag))

    // External non-notch display: move handle visible & grip dots drawn
    notchWriter.barPosition.anchor = nil
    notchWriter.showBar(geometry: island, forcePosition: true, forceSmall: false)
    try require(!notchWriter.dockedToHardwareNotch && notchWriter.barDrag.showsMoveHandle)
    try require(hasDrawnGripPixels(notchWriter.barDrag))

    // 13. Discoverable, customizable notch activation hotkeys (incl. Space combos,
    //     default Command+Shift+K, opt-out, conflict-yield, toggle tucked<->expanded, center).
    try require(SagaChord("Option+Space") != nil)
    try require(SagaChord("Control+Space") != nil)
    try require(SagaChord("Command+Shift+Space") != nil)
    try require(SagaChord("Command+Space") == nil)
    try require(SagaChord("Shift+Space") == nil)
    try require(SagaChord.display("Command+Shift+K") == "⌘⇧K")
    try require(SagaChord.display("Option+Space") == "⌥Space")
    try require(SagaShortcuts.resolvedShortcuts(from: "{}")["activate"] == "Command+Shift+K")
    try require(SagaShortcuts.resolvedShortcuts(from: #"{"activate":""}"#)["activate"] == nil)
    try require(
      SagaShortcuts.resolvedShortcuts(from: #"{"toggle":"Command+Shift+K"}"#)["activate"] == nil)
    try require(
      SagaShortcuts.resolvedShortcuts(from: #"{"activate":"Option+Space"}"#)["activate"]
        == "Option+Space")

    let savedBarAnchor = UserDefaults.standard.object(forKey: "barAnchor")
    defer {
      notchWriter.testGeometryOverride = nil
      notchWriter.barPosition.anchor = nil
      notchWriter.forceNotchExpanded = false
      notchWriter.hovering = false
      notchWriter.win.makeFirstResponder(nil)
      notchWriter.win.orderOut(nil)
      if let savedBarAnchor {
        UserDefaults.standard.set(savedBarAnchor, forKey: "barAnchor")
      } else {
        UserDefaults.standard.removeObject(forKey: "barAnchor")
      }
    }

    notchWriter.shortcuts.owner = notchWriter
    notchWriter.testGeometryOverride = mbpGeo
    notchWriter.barPosition.anchor = nil
    notchWriter.hovering = false
    notchWriter.forceNotchExpanded = false
    notchWriter.compact = false
    notchWriter.command.stringValue = ""
    notchWriter.showBar(geometry: mbpGeo, forcePosition: true)
    notchWriter.win.orderFrontRegardless()
    try require(notchWriter.isNotchTucked && notchWriter.command.isHidden)

    // First activate expands tucked notch for input
    notchWriter.shortcuts.perform(action: "activate")
    try require(!notchWriter.isNotchTucked && !notchWriter.command.isHidden && notchWriter.win.isVisible)

    // Second activate tucks it back cleanly
    notchWriter.shortcuts.perform(action: "activate")
    try require(notchWriter.isNotchTucked && notchWriter.command.isHidden)

    // Center action undocks to (0.5, 0.5) and shows move handle
    notchWriter.shortcuts.perform(action: "center")
    try require(notchWriter.barPosition.anchor == CGPoint(x: 0.5, y: 0.5))
    try require(!notchWriter.dockedToHardwareNotch && notchWriter.barDrag.showsMoveHandle)

    print(
      "Glass notch geometry, pitch-black docked notch, undocked-only move handle, activation hotkeys, tucked 180x37 notch + hover expand, .confirm bling, CompletionFeedback, sharingType and unclipped ReplyPanel passed."
    )
  }
}

import AppKit

extension NativeChecks {
  /// The face, the bar around it and the answers that unroll from it, all without a screen.
  @MainActor static func notchFaceChecks() async throws {
    let file = try Data(contentsOf: URL(fileURLWithPath: "Resources/saga_face.json"))
    guard let book = FaceBook(file) else { fatalError("The face file does not load") }
    let moods: [NotchMotionState] = [.idle, .listening, .thinking, .confirm, .pointing]

    // 1. A damaged file shows today's logo, never half a face.
    try require(FaceBook(Data()) == nil && FaceBook(Data("{}".utf8)) == nil)
    var page = try JSONSerialization.jsonObject(with: file) as! [String: Any]
    for missing in ["rest", "moods", "colours", "pivot", "sparks"] {
      var broken = page
      broken[missing] = nil
      try require(FaceBook(try JSONSerialization.data(withJSONObject: broken)) == nil)
    }
    var rest = page["rest"] as! [String: Any]
    rest["pupL.x"] = nil
    page["rest"] = rest
    try require(FaceBook(try JSONSerialization.data(withJSONObject: page)) == nil)
    let plain = RiveNotchAdapter()
    plain.wear(nil, style: .around)
    try require(plain.face == nil && plain.faceStyle == .off && !plain.fallbackView.isHidden)

    // 2. Timelines start and end where they should, and curves stay on their ends.
    for curve in [[0.42, 0, 0.58, 1], [0.34, 1.4, 0.64, 1]] as [[CGFloat]] {
      try require(abs(FaceBook.bend(0, curve)) < 0.001 && abs(FaceBook.bend(1, curve) - 1) < 0.001)
    }
    try require(book.pose("idle", at: 0) == book.rest && book.pose("idle", at: 900) == book.rest)
    for name in ["quiet", "loud", "thinking"] {
      let line = book.timeline(name)
      let start = book.pose(name, at: 0)
      let round = book.pose(name, at: line.frames - 0.001)
      try require(line.loop && zip(start, round).allSatisfy { abs($0 - $1) < 0.6 })
    }

    // 3. Resting draws nothing. Moving moods stop again, and less motion never starts.
    var motion = FaceMotion(book)
    func play(_ seconds: Double, from start: Double, still: Bool = false) {
      var t = 0.0
      while t <= seconds {
        motion.advance(to: start + t, still: still)
        t += 1 / 60
      }
    }
    play(1, from: 0)
    let calm = motion.look
    try require(!motion.moving)
    motion.show(.listening, at: 10)
    motion.level = 0.8
    play(3, from: 10)
    try require(motion.moving && motion.look != calm)
    motion.show(.idle, at: 20)
    play(1, from: 20)
    try require(!motion.moving && motion.look.pose == book.rest)
    for mood in [NotchMotionState.confirm, .pointing] {
      motion.show(mood, at: 30)
      play(3, from: 30)
      try require(!motion.moving)
      motion.show(.idle, at: 40)
      play(1, from: 40)
    }
    motion.amber = true
    motion.wake()
    play(1, from: 50)
    try require(!motion.moving && motion.look.amber == 1)
    for mood in moods {
      motion.show(mood, at: 60)
      motion.advance(to: 60, still: true)
      let first = motion.look
      motion.advance(to: 61, still: true)
      try require(!motion.moving && motion.look == first)
    }

    let host = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 254, height: 32), styleMask: [.borderless],
      backing: .buffered, defer: false)
    host.isReleasedWhenClosed = false
    let adapter = RiveNotchAdapter(frame: NSRect(x: 0, y: 0, width: 254, height: 32))
    adapter.wear(book, style: .around)
    adapter.reduceMotionOverride = false
    host.contentView?.addSubview(adapter)
    guard let face = adapter.face else { fatalError("No face") }
    face.place(
      .around(width: 254, notchHeight: 32, ear: 34, showsMouth: false), animated: false)
    try await Task.sleep(for: .milliseconds(500))
    let drawn = face.frames
    try require(!adapter.isAnimating && adapter.activeAnimationCount() == 0)
    try await Task.sleep(for: .milliseconds(300))
    try require(face.frames == drawn)
    adapter.audioLevel = 0.6
    try require(face.frames == drawn && !adapter.isAnimating)

    // "Hidden from sharing" can stay on for weeks. The dashed eyes say so once and then make room
    // for the face's own eyes, in every mood.
    try require(!adapter.showsHidden && !face.motion.hidden)
    adapter.invisibleOnShare = true
    try require(adapter.showsHidden && face.motion.hidden)
    adapter.invisibleOnShare = true
    try await Task.sleep(for: RiveNotchAdapter.hiddenMoment + .milliseconds(400))
    try require(!adapter.showsHidden && !face.motion.hidden && adapter.invisibleOnShare)
    for mood in moods {
      adapter.mode = mood
      try require(!face.motion.hidden)
    }
    adapter.mode = .idle
    adapter.invisibleOnShare = false
    try require(!adapter.showsHidden)
    adapter.mode = .listening
    try require(adapter.isAnimating)
    adapter.reduceMotionOverride = true
    for mood in moods {
      adapter.mode = mood
      try require(!adapter.isAnimating && adapter.activeAnimationCount() == 0)
    }
    try require(face.accessibilityLabel() == "Saga, pointing")
    adapter.screenOn = true
    try require(face.accessibilityLabel() == "Saga, pointing, sees your screen")

    // 4. Every eye and mouth stays on the black shape, and nothing sits behind the camera.
    func box(_ part: FaceArt.Part, _ spot: FaceSpot, _ mood: String, _ frame: CGFloat) -> CGRect {
      let look = FaceLook(pose: book.pose(mood, at: frame))
      let cut = FaceArt.cut(part, book)
      guard let image = NotchFaceView.picture(part, look, book, scale: 1),
        let data = image.dataProvider?.data as Data?
      else { return .null }
      var ink = CGRect.null
      for y in 0..<image.height {
        for x in 0..<image.width where data[y * image.bytesPerRow + x * 4] > 40 {
          ink = ink.union(CGRect(x: x, y: y, width: 1, height: 1))
        }
      }
      let lean = FaceArt.lean(part, look, book, together: spot.together)
      let at = [spot.left, spot.right, spot.mouth][part.rawValue]
      return ink.offsetBy(dx: -cut.width / 2, dy: -cut.height / 2).applying(lean)
        .applying(CGAffineTransform(scaleX: spot.scale, y: spot.scale))
        .offsetBy(dx: at.x, dy: at.y)
    }
    func fake(_ width: CGFloat, _ height: CGFloat) -> NotchGeometry {
      NotchGeometry(
        screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 64, width: 1512, height: 918 - height),
        auxLeft: CGRect(x: 0, y: 982 - height, width: 756 - width / 2, height: height),
        auxRight: CGRect(
          x: 756 + width / 2, y: 982 - height, width: 756 - width / 2, height: height))
    }
    let closed = (tucked: true, humming: false, ringed: false, moods: ["idle", "confirm"])
    let humming = (tucked: true, humming: true, ringed: false, moods: ["quiet", "loud"])
    let ringed = (tucked: true, humming: false, ringed: true, moods: ["pointing"])
    let open = (
      tucked: false, humming: false, ringed: false,
      moods: ["idle", "quiet", "loud", "thinking", "pointing", "confirm"]
    )
    for size in [CGSize(width: 180, height: 37), .init(width: 186, height: 32), .init(width: 200, height: 38)] {
      for style in [NotchFaceStyle.around, .beside] {
        for state in [closed, humming, ringed, open] {
          let bar = NotchBarLayout.compute(
            geometry: fake(size.width, size.height), dockedNotch: true, tucked: state.tucked,
            small: false, captionWidth: 60, style: style, humming: state.humming,
            ringed: state.ringed)
          guard let spot = bar.face else { fatalError("No place for the face") }
          let glass = CGRect(origin: .zero, size: bar.glassFrame.size).insetBy(dx: -0.5, dy: -0.5)
          let camera = CGRect(
            x: (bar.width - size.width) / 2, y: 0, width: size.width, height: size.height)
          let parts: [FaceArt.Part] = spot.showsMouth ? [.left, .right, .mouth] : [.left, .right]
          for mood in state.moods {
            var frame: CGFloat = 0
            while frame <= book.timeline(mood).frames {
              for part in parts {
                let ink = box(part, spot, mood, frame)
                if !glass.contains(ink) || ink.insetBy(dx: 0.5, dy: 0.5).intersects(camera) {
                  fatalError("\(style) \(size) \(mood) \(frame) \(part) \(ink) leaves \(glass)")
                }
              }
              frame += 6
            }
          }
          if state.tucked && !state.humming {
            try require(
              bar.windowSize == CGSize(width: size.width + 68, height: size.height))
            // An ear has no room for the little stars.
            try require(!spot.starry)
          }
        }
      }
    }

    // 5. The bar: closed at rest, open for words, a mouth under the camera while it is quiet.
    let geo = fake(186, 32)
    let island = NotchGeometry(
      screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
      visibleFrame: CGRect(x: 0, y: 48, width: 1920, height: 1007))
    let writer = Writer()
    writer.configureBar()
    writer.barPosition.anchor = nil
    writer.testGeometryOverride = geo
    writer.notchMotion.wear(book, style: .around)
    writer.notchMotion.reduceMotionOverride = true
    defer {
      writer.replies.removeAll()
      writer.fade?.invalidate()
      writer.dismissal.stop()
      writer.win.orderOut(nil)
    }
    func show(_ place: NotchGeometry) { writer.showBar(geometry: place, forcePosition: true) }
    show(geo)
    try require(writer.isNotchTucked)
    try require(writer.win.frame == CGRect(x: 629, y: 950, width: 254, height: 32))
    try require(
      writer.earLogoView.isHidden && writer.earStatusDot.isHidden && writer.words.isHidden)
    let voice = Dictation()
    voice.started = true
    writer.voice = voice
    writer.caption.stringValue = "Listening"
    show(geo)
    try require(
      !writer.isNotchTucked && writer.glass.frame.size == CGSize(width: 330, height: 80))
    try require(writer.words.stringValue == "Listening")
    try require(!writer.words.isHidden && writer.command.isHidden)
    try require(writer.words.frame.maxY <= writer.glass.frame.maxY - 32)
    writer.heard = "Make a launch budget"
    show(geo)
    try require(writer.words.stringValue == "Make a launch budget")
    writer.talk = TalkWatch()
    show(geo)
    try require(
      writer.isNotchTucked && writer.glass.frame.height == 54 && writer.words.isHidden)
    try require(writer.notchMotion.mode == .listening)
    writer.hovering = true
    show(geo)
    try require(!writer.command.isHidden && !writer.mic.isHidden && !writer.stop.isHidden)
    try require(writer.words.isHidden && writer.command.frame.minX >= 74)
    try require(writer.closeButton.frame.minY >= writer.contentBandRect.maxY)
    writer.hovering = false
    writer.caption.stringValue = "Thinking…"
    writer.heard = "Text Anna"
    writer.run = Task {}
    show(geo)
    try require(writer.words.stringValue == "Text Anna" && !writer.stop.isHidden)
    writer.caption.stringValue = "Clicking…"
    show(geo)
    try require(
      writer.words.stringValue == "Clicking…" && writer.notchMotion.mode == .thinking)
    // The microphone is still on: a dot says so, in the ear right of the camera.
    let dot = writer.earStatusDot.frame
    try require(!writer.earStatusDot.isHidden && dot.width == 6)
    try require(dot.minX > (330 + 186) / 2 && dot.minY > writer.contentBandRect.maxY)
    try require(!dot.intersects(writer.words.frame))
    // Reaching for Stop never moves it, and nothing else takes its place.
    let halt = writer.stop.frame
    writer.hovering = true
    show(geo)
    try require(writer.stop.frame == halt && !writer.stop.isHidden)
    for other in [writer.moreButton, writer.mic, writer.closeButton] where !other.isHidden {
      try require(!other.frame.intersects(halt))
    }
    writer.hovering = false
    show(geo)

    // Work far from the notch leaves the bar in it. Work right under it sends the bar away,
    // and never halfway, with words behind the camera.
    writer.barPosition.obstacle = CGRect(x: 300, y: 200, width: 80, height: 30)
    show(geo)
    try require(writer.dockedToHardwareNotch && writer.win.frame.maxY == 982)
    writer.barPosition.obstacle = CGRect(x: 740, y: 900, width: 60, height: 30)
    show(geo)
    try require(!writer.dockedToHardwareNotch && writer.win.frame.maxY <= geo.visibleFrame.maxY)
    writer.barPosition.obstacle = nil
    show(geo)
    writer.run = nil
    writer.heard = nil
    writer.voice = nil
    writer.meterTimer?.invalidate()
    writer.meterTimer = nil

    // Pointing turns the eyes towards the thing and puts a ring round one of them.
    let scene = try OverlayScene.decode(
      from:
        #"{"version":1,"primitives":[{"kind":"highlight","id":"h","shape":"circle","target":{"kind":"screen","rect":{"x":0.8,"y":0.3,"width":0.05,"height":0.05}}}]}"#
    )
    // The bar looks again by itself, as it does in the app.
    var changes = 0
    writer.overlayController.onChange = {
      changes += 1
      show(geo)
    }
    writer.overlayController.render(
      scene, on: CGRect(x: 0, y: 0, width: 1440, height: 900), invisibleOnShare: true)
    try require(changes > 0 && writer.notchMotion.mode == .pointing)
    try require(writer.notchMotion.gaze.x > 0.5)
    writer.overlayController.clear(wipe: false)
    writer.overlayController.onChange = nil
    try require(writer.notchMotion.mode == .idle && writer.isNotchTucked)

    // A screen without a notch gets the same face in the floating bar.
    show(island)
    try require(writer.barShape == nil && writer.notchMotion.face?.spot?.together == true)
    try require(writer.command.frame.minX >= 62)
    // The field can hold the cursor without anyone typing. The notch still closes.
    writer.win.makeFirstResponder(writer.command)
    try require(writer.command.currentEditor() != nil && !writer.win.isKeyWindow)
    show(geo)
    try require(writer.isNotchTucked)
    writer.win.makeFirstResponder(nil)
    // A floating bar has room for the microphone dot as well, clear of the text.
    let working = Dictation()
    working.started = true
    writer.voice = working
    writer.run = Task {}
    show(island)
    try require(!writer.earStatusDot.isHidden)
    try require(writer.glass.frame.contains(writer.earStatusDot.frame))
    try require(writer.earStatusDot.frame.minY >= writer.command.frame.maxY - 4)
    writer.run = nil
    writer.voice = nil
    show(geo)

    // A live service sends pieces of words. They wake the notch as well.
    writer.heard = nil
    writer.hearLive("Text An")
    writer.hearLive("na that")
    writer.hearLive(" it is ready")
    try require(writer.heard == "Text Anna that it is ready")
    try require(writer.talk.isTalking(at: ProcessInfo.processInfo.systemUptime))
    // A password that is said aloud never shows.
    let secret = Dictation()
    secret.started = true
    writer.voice = secret
    writer.caption.stringValue = "Listening"
    writer.heard = "my password is horse battery"
    show(geo)
    try require(!writer.words.isHidden && writer.words.stringValue == "Listening")
    writer.voice = nil
    writer.heard = nil
    writer.talk = TalkWatch()
    show(geo)

    // A long sentence keeps its end.
    let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    let said = (1...40).map { "word\($0)" }.joined(separator: " ")
    let tail = Writer.tail(of: said, width: 200, font: font)
    try require(tail.hasPrefix("… ") && tail.hasSuffix("word40"))
    try require(Writer.tail(of: "Short", width: 200, font: font) == "Short")

    // 6. The notch opens for a voice, not for a cough, and closes four seconds after it.
    var talk = TalkWatch()
    let meter = LevelMeter()
    [Int16](repeating: 12000, count: 800).withUnsafeBufferPointer { meter.push($0) }
    for i in 0..<24 { talk.hear(meter.read(), at: 1 + Double(i) / 24) }
    try require(!talk.isTalking(at: 1.05) && !talk.isTalking(at: 2))
    for i in 0..<8 { talk.hear(0.6, at: 2 + Double(i) / 24) }
    try require(talk.isTalking(at: 2.3) && talk.isTalking(at: 6) && !talk.isTalking(at: 6.4))
    for i in 0..<400 { talk.hear(0.2, at: 10 + Double(i) / 24) }
    try require(!talk.isTalking(at: 27))

    // 7. Answers: one at a time, joined to the top of the screen, with the words below the bar.
    let area = flip(geo.visibleFrame).insetBy(dx: 18, dy: 18)
    writer.dismissal.mouse = { .zero }
    for text in ["First", "Second", "Your invite is ready. **12 guests** are on the list."] {
      writer.present(text, surface: .notice, visible: area, map: nil)
    }
    guard let top = writer.replies.last else { fatalError("No answer") }
    try require(writer.replies.count == 3 && top.waiting == 2 && top.hung)
    try require(writer.replies.dropLast().allSatisfy { !$0.pane.isVisible })
    let frame = top.restingFrame
    try require(frame.maxY == 982 && frame.midX == 756 && frame.width == 360)
    try require(
      top.answer.attributedStringValue.string == "Your invite is ready. 12 guests are on the list.")
    // The bar opens over an answer, and the words move down with it.
    writer.hovering = true
    show(geo)
    try require(top.hungHeight == 80 && top.restingFrame.height == frame.height + 48)
    writer.hovering = false
    show(geo)
    try require(top.restingFrame == frame)
    // Once it is still, the words fit on the black shape, below the camera. A busy Mac takes longer.
    for _ in 0..<50 {
      try await Task.sleep(for: .milliseconds(100))
      if top.pane.frame == frame { break }
    }
    try require(top.pane.frame == frame && top.sheet.frame.minX == 22)
    try require(top.sheet.frame.maxY <= frame.height - 32)
    // The mouse on it stops the clock. The × closes only this one.
    writer.dismissal.update(at: CGPoint(x: frame.midX, y: frame.midY))
    try require(writer.replyTime.held && writer.fade == nil)
    let cross = writer.dismissal.window.frame
    try require(frame.contains(cross))
    try require(!cross.intersects(top.sheet.frame.offsetBy(dx: frame.minX, dy: frame.minY)))
    writer.dismissal.update(at: .zero)
    try require(!writer.replyTime.held && writer.fade != nil)
    top.showEarlier?()
    try require(writer.replies.last?.rawText == "Second" && writer.replies.count == 3)
    writer.closeReply(writer.replies.last!)
    try require(writer.replies.count == 2 && writer.replies.last?.waiting == 1)
    // Another answer arrives under a mouse that stands still. The × belongs to the new one,
    // and goes along when the bar opens.
    let still = CGPoint(x: frame.midX, y: frame.maxY - 50)
    writer.dismissal.mouse = { still }
    writer.dismissal.update(at: still)
    let before = writer.dismissal.window.frame
    writer.present("Fourth", surface: .notice, visible: area, map: nil)
    writer.hovering = true
    show(geo)
    writer.dismissal.update(at: still)
    try require(writer.dismissal.window.frame.minY == before.minY - 48)
    writer.hovering = false
    show(geo)
    writer.dismissal.update(at: still)
    writer.dismissal.dismiss()
    try require(!writer.replies.contains { $0.rawText == "Fourth" } && writer.replies.count == 2)
    writer.dismissal.mouse = { .zero }

    // An answer about something on the screen can also point at it. One press, one time. When a
    // newer answer comes, the older one loses its button.
    var pointed = 0
    writer.present("Row 12", surface: .bubble, visible: area, map: nil, showMe: { pointed += 1 })
    guard let shown = writer.replies.last, let button = shown.accessButton else {
      fatalError("No Show me button")
    }
    try require(button.title == "Show me" && writer.replies.count == 3 && shown.hung)
    try require(!shown.pane.ignoresMouseEvents && !button.frame.intersects(shown.sheet.frame))
    let withButton = shown.restingFrame.height
    button.performClick(nil)
    button.performClick(nil)
    try require(pointed == 1)
    writer.present("Fifth", surface: .bubble, visible: area, map: nil)
    try require(writer.replies.count == 3 && shown.accessButton == nil && shown.showMe == nil)
    writer.closeReply(writer.replies.last!)
    // Without the button's row, and with one answer fewer behind it.
    try require(writer.replies.last === shown && shown.restingFrame.height == withButton - 38 - 9)
    writer.closeReply(shown)

    // The front answer is the one that closes, also right after an earlier one came forward.
    writer.present("Sixth", surface: .notice, visible: area, map: nil)
    writer.dismissal.update(at: still)
    writer.replies.last?.showEarlier?()
    let front = writer.replies.last
    writer.dismissal.dismiss()
    try require(front != nil && !writer.replies.contains { $0 === front })
    try require(writer.replies.contains { $0.rawText == "Sixth" })

    // A question that waits for a yes stays in front, without a clock. Closing it is a no.
    let asker = Operator()
    let review = ActionReview(website: "example.com", voice: false)
    asker.review = review
    writer.lastOperator = asker
    let ask = Task { @MainActor in
      try await review.askConversational(
        targetApp: nil, targetWindow: nil,
        announce: { writer.present($0, surface: .bubble, visible: area, map: nil) },
        dismiss: {}, validate: {})
    }
    try await Task.sleep(for: .milliseconds(60))
    // Words from before the question could be read are not an answer to it.
    try require(review.hear("yes") && review.submitTyped("yes") && review.isWaiting)
    writer.present("Something else", surface: .notice, visible: area, map: nil)
    guard let asked = writer.replies.last else { fatalError("No question") }
    try require(asked.rawText == review.conversationalMessage && asked.pane.isVisible)
    try require(asked.waiting == 0 && writer.fade == nil)
    writer.dismissal.update(at: still)
    writer.dismissal.update(at: .zero)
    try require(writer.fade == nil)
    // It goes along to a floating bar and back, still without a clock.
    show(island)
    try require(writer.replies.last?.rawText == review.conversationalMessage)
    show(geo)
    try require(
      writer.replies.last?.rawText == review.conversationalMessage && writer.fade == nil)
    // Even when it was not on the screen yet as the bar moved.
    writer.replies.removeAll()
    writer.present("An older answer", surface: .notice, visible: area, map: nil)
    try await Task.sleep(for: .milliseconds(500))
    guard let again = writer.replies.last else { fatalError("No question") }
    try require(again.rawText == review.conversationalMessage && again.pane.isVisible)
    // Clicking the bar or the question to answer does not cancel it. Clicking elsewhere does.
    let bar = CGPoint(x: writer.win.frame.midX, y: writer.win.frame.midY)
    let words = CGPoint(x: again.pane.frame.midX, y: again.pane.frame.midY)
    try require(writer.isAnswering(at: bar) && writer.isAnswering(at: words))
    try require(!writer.isAnswering(at: CGPoint(x: -9000, y: -9000)))
    // It moved: the wait starts again.
    show(island)
    try require(review.hear("yes") && review.isWaiting)
    show(geo)
    writer.closeReply(writer.replies.last!)
    try require(writer.replies.isEmpty && !review.isWaiting && !writer.isAnswering(at: bar))
    var refused = false
    do { try await ask.value } catch { refused = true }
    try require(refused && !review.isConversational)
    // A yes to a question that has been there for a moment still works.
    let second = ActionReview(website: "example.com", voice: false)
    asker.review = second
    let answer = Task { @MainActor in
      try await second.askConversational(
        targetApp: nil, targetWindow: nil,
        announce: { writer.present($0, surface: .bubble, visible: area, map: nil) },
        dismiss: {}, validate: {})
    }
    // "Don’t" came too early, and "approve" right behind it is no yes.
    // Said as soon as it is asked, since 0.7 seconds later it would be a clear no.
    for _ in 0..<200 where !second.isWaiting { try await Task.sleep(for: .milliseconds(10)) }
    second.overhear()
    let settled = ContinuousClock.now
    try require(second.hear("Don’t", began: settled - .seconds(1), ended: settled - .seconds(1)))
    for _ in 0..<50 where !second.takesAnswers { try await Task.sleep(for: .milliseconds(100)) }
    try require(second.takesAnswers && second.isWaiting)
    try require(second.hear("approve", began: settled + .milliseconds(500)) && second.isWaiting)
    // A yes to another question is none to this one.
    second.missed()
    try require(second.hear("yes") && second.isWaiting)
    try require(second.hear("yes please", began: .now - .seconds(9)) && second.isWaiting)
    try require(second.hear("yes", began: .now + .seconds(2)) && !second.isWaiting)
    try await answer.value
    writer.hideReply()
    writer.lastOperator = nil
    writer.hideReply()
    // A very long answer scrolls inside the notch.
    writer.present(
      (1...80).map { "- Point \($0) about the party" }.joined(separator: "\n"), surface: .paper,
      visible: area, map: nil)
    guard let long = writer.replies.last else { fatalError("No answer") }
    try require(long.restingFrame.width == 440 && long.sheet.hasVerticalScroller)
    try require(long.restingFrame.height < (NSScreen.main?.frame.height ?? 982))
    // Moving the mouse to the bar and back keeps the place where someone was reading.
    long.sheet.contentView.scroll(to: CGPoint(x: 0, y: 240))
    writer.hovering = true
    show(geo)
    try require(long.sheet.contentView.bounds.minY == 240)
    writer.hovering = false
    show(geo)
    try require(long.sheet.contentView.bounds.minY == 240)
    // The answer goes along when the bar leaves the notch, and comes back with it.
    show(island)
    try require(writer.replies.count == 1 && writer.replies.last?.hung == false)
    try require(writer.replies.last?.rawText == long.rawText)
    show(geo)
    try require(writer.replies.count == 1 && writer.replies.last?.hung == true)
    writer.hideReply()
    show(island)
    try require(writer.replies.isEmpty && writer.fade == nil)

    // 8. By a floating bar: a card next to it, older ones on its far side.
    writer.testGeometryOverride = island
    for text in ["First", "Your invite is ready and it looks lovely"] {
      writer.present(
        text, surface: .notice, visible: flip(island.visibleFrame).insetBy(dx: 18, dy: 18),
        map: nil)
    }
    if let card = writer.replies.last, let screen = writer.win.screen ?? NSScreen.main {
      try require(!card.hung && card.waiting == 1)
      try require(screen.visibleFrame.contains(card.restingFrame))
      // Drag the bar, and the card comes along.
      let bar = CGRect(
        x: screen.visibleFrame.midX + 80, y: screen.visibleFrame.midY, width: 320, height: 52)
      writer.barPlace = bar
      writer.followBar()
      try require(abs(card.restingFrame.midX - bar.midX) <= 1)
      try require(card.restingFrame.maxY < bar.minY && card.restingFrame.maxY > bar.minY - 4)
      // With nothing waiting behind it, clicks go through a short card again.
      writer.closeReply(writer.replies.first!)
      try require(writer.replies.count == 1 && card.waiting == 0 && card.pane.ignoresMouseEvents)
      // A very long one gets shorter before it covers the bar.
      writer.present(
        (1...60).map { "- Point \($0)" }.joined(separator: "\n"), surface: .paper,
        visible: flip(screen.visibleFrame).insetBy(dx: 18, dy: 18), map: nil)
      guard let tall = writer.replies.last else { fatalError("No answer") }
      try require(!tall.restingFrame.intersects(bar) && tall.sheet.hasVerticalScroller)
      try require(tall.sheet.frame.maxY <= tall.restingFrame.height)
    }
    writer.hideReply()
    try require(writer.replies.isEmpty)

    var time = ReplyTime()
    time.begin(26, at: 0)
    time.hold(at: 25)
    try require(time.held && time.remaining(at: 400) == 1)
    time.resume(at: 400)
    try require(!time.held && time.remaining(at: 400) == 4 && time.remaining(at: 500) == 0)
    print("Notch face, words, humming, pointing, answers that unroll and their clock passed.")
    try await keyboardGoesBack(writer)
  }

  /// After typing, the keyboard belongs to the app in front, and Esc never quits Saga.
  @MainActor private static func keyboardGoesBack(_ writer: Writer) async throws {
    final class Watch: NSObject, NSWindowDelegate {
      var closed = false
      func windowWillClose(_ note: Notification) { closed = true }
    }
    let watch = Watch()
    // Off the screen, and only for a moment: a key window takes what someone types.
    let panel = Panel(
      contentRect: CGRect(x: -4000, y: -4000, width: 20, height: 20),
      styleMask: [.borderless, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.delegate = watch
    defer {
      panel.delegate = nil
      panel.orderOut(nil)
    }
    panel.cancelOperation(nil)
    try require(!watch.closed)
    // Behind a locked screen macOS gives no window the keyboard.
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    let locked = (session?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue == true
    if locked {
      print("NOT CHECKED, the screen is locked: handing the keyboard back. Run this part again.")
    } else {
      let typed = NSTextView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
      panel.contentView?.addSubview(typed)
      panel.orderFrontRegardless()
      panel.makeFirstResponder(typed)
      // macOS gives the keyboard away when it suits, above all with other tests running.
      for _ in 0..<40 where !panel.isKeyWindow {
        panel.makeKey()
        if !panel.isKeyWindow { try await Task.sleep(for: .milliseconds(50)) }
      }
      try require(panel.isKeyWindow)
      typed.string = "wait"
      // Someone is typing to Saga, so it presses nothing elsewhere.
      try require((try? OwnKeyboard.clear()) == nil && panel.isKeyWindow)
      // Just opened: they are about to.
      typed.string = ""
      try require((try? OwnKeyboard.clear()) == nil && panel.isKeyWindow)
      // A field left open long ago is nobody typing.
      OwnKeyboard.openedAt -= OwnKeyboard.aboutToType
      let start = ProcessInfo.processInfo.systemUptime
      try OwnKeyboard.clear()
      try require(ProcessInfo.processInfo.systemUptime - start >= 0.045)
      try require(!panel.isKeyWindow && panel.isVisible && panel.frame.minX == -4000)
      try OwnKeyboard.clear()
    }

    let (delegate, shown) = (writer.win.delegate, writer.win.isVisible)
    writer.win.delegate = writer
    defer { writer.win.delegate = delegate }
    let task = Task<Void, Never> { try? await Task.sleep(for: .seconds(60)) }
    let listening = Dictation()
    writer.voice = listening
    writer.run = task
    writer.win.cancelOperation(nil)
    // Only the task. Listening goes on.
    try require(task.isCancelled && writer.voice === listening)
    writer.voice = nil
    try require(writer.win.isVisible == shown)
    writer.run = nil
    if !locked { print("The keyboard goes back to the other app after typing.") }
    print("Esc stops the task without closing Saga.")
  }
}

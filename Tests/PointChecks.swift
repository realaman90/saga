import AppKit
import Vision

@MainActor
private final class FakeReader: PointReading {
  var mayLook = true
  var words: [PointTarget] = []
  var blocked: String??
  var front: PointPlace? = PointPlace(pid: 1, box: CGRect(x: 0, y: 0, width: 1000, height: 700))
  var hand: CGRect?
  var tips: [CGPoint]? = []
  var reads = 0
  /// What happens on the Mac while the picture is being read.
  var meanwhile: (() -> Void)?
  func read(at p: CGPoint, by source: PointFocus.Source) async -> PointRead {
    reads += 1
    await Task.yield()
    meanwhile?()
    if let blocked { return .blocked(blocked) }
    return words.isEmpty ? .nothing : .found(words)
  }
  func read(inside shape: [CGPoint]) async -> PointRead {
    let ring = CGMutablePath()
    ring.addLines(between: shape)
    ring.closeSubpath()
    return PointReader.together(words, inside: ring).map { .found([$0]) } ?? .nothing
  }
  func fingers() async -> [CGPoint]? {
    lookingForHands?()
    return tips
  }
  var lookingForHands: (() -> Void)?
  /// Where a word the app itself reports is now. Nil when it is gone.
  var live: CGRect?
  func follow(_ target: PointTarget) async -> CGRect? { live }
  func place() -> PointPlace? { front }
  func forget() {}
}

@MainActor
private final class FakeAnswers: PointAnswering {
  var asked: [String] = []
  var failure: Error?
  private var said: [String: String] = [:]
  /// Holds the answer back until the test lets it through, like a slow model.
  var slow = false
  /// The provider turns the first request down, so it has to be sent a second time.
  var again = false
  var gate: CheckedContinuation<Void, Never>?
  func known(_ ask: String, about target: PointTarget) -> String? { said[target.text] }
  var closed = false
  func close() { closed = true }
  func answer(_ ask: String, about target: PointTarget, while allowed: () -> Bool) async throws
    -> String
  {
    asked.append(target.text)
    if slow { await withCheckedContinuation { gate = $0 } }
    if again {
      guard allowed() else { throw CancellationError() }
      asked.append(target.text + " again")
    }
    if let failure { throw failure }
    said[target.text] = "en:" + target.text
    return "en:" + target.text
  }
}

extension NativeChecks {
  /// Pointing keeps reading the screen, so Stop ends it. A drawing stays.
  @MainActor private static func stopEndsPointing() async throws {
    let overlays = OverlayController(presentOnScreen: false)
    let note = BubbleOverlay(
      id: "note", text: "Here", anchor: .screen(rect: nil, point: nil, placement: .bottom))
    overlays.render(
      OverlayScene(
        sceneId: nil,
        primitives: [.point(PointOverlay(id: "p", ask: "Into English")), .bubble(note)]),
      on: CGRect(x: 0, y: 0, width: 1440, height: 900), invisibleOnShare: true)
    try require(overlays.pointTracker(for: "p") != nil && overlays.activeIDs.count == 2)
    overlays.stopPointing()
    try require(overlays.pointTracker(for: "p") == nil && overlays.activeIDs == ["note"])
    // Stopped while Saga was still looking for the spots of the next drawing.
    let slow = Task { @MainActor in
      await overlays.renderResolved(
        OverlayScene(sceneId: nil, primitives: [.point(PointOverlay(id: "q", ask: "Into English"))]),
        on: CGRect(x: 0, y: 0, width: 1440, height: 900))
    }
    slow.cancel()
    await slow.value
    try require(overlays.pointTracker(for: "q") == nil && overlays.activeIDs == ["note"])
    overlays.clear(wipe: false)
  }

  @MainActor static func pointChecks() async throws {
    try pointFocusChecks()
    try pointLoopChecks()
    try pointStageChecks()
    try pointAnswerChecks()
    try pointSceneChecks()
    try await pointTrackerChecks()
    try await pointSafetyChecks()
    try await pointReadingChecks()
    try await stopEndsPointing()
    print("Pointing: focus, circling, stage, answers, tracker and reading checks passed.")
  }

  @MainActor private static func word(_ text: String, _ x: CGFloat, _ y: CGFloat = 100, w: CGFloat = 60)
    -> PointTarget
  {
    PointTarget(text: text, line: nil, box: CGRect(x: x, y: y, width: w, height: 16), live: nil)
  }

  @MainActor private static func pointFocusChecks() throws {
    let a = CGPoint(x: 100, y: 100)
    let b = CGPoint(x: 400, y: 100)

    // Passing over a word does not count. Resting on it does, once.
    var mouse = PointFocus(.auto)
    for i in 0..<20 {
      mouse.moveMouse(to: CGPoint(x: 100 + CGFloat(i) * 12, y: 100), now: Double(i) * 0.033)
      try require(mouse.step(now: Double(i) * 0.033) == .none)
    }
    mouse.moveMouse(to: b, now: 1)
    try require(mouse.step(now: 1.05) == .none)
    try require(mouse.step(now: 1.14) == .look(b, .mouse))
    mouse.moveMouse(to: CGPoint(x: b.x + 2, y: b.y), now: 1.2)
    try require(mouse.step(now: 1.5) == .none)

    // A finger needs longer, and a moving mouse beats it until the mouse has rested a second.
    var both = PointFocus(.auto)
    both.moveMouse(to: a, now: 0)
    both.moveFingers(to: [b], now: 0)
    try require(both.step(now: 0.2) == .look(a, .mouse))
    func tremble(_ i: Int) -> CGPoint { CGPoint(x: b.x + (i % 2 == 0 ? 0.8 : -0.8), y: b.y) }
    for i in 0..<8 {
      let t = 0.2 + Double(i) * 0.1
      both.moveFingers(to: [tremble(i)], now: t)
      try require(both.step(now: t) == .none)
    }
    both.moveFingers(to: [tremble(8)], now: 1.05)
    guard case .look(let spot, .finger) = both.step(now: 1.06), pointDistance(spot, b) < 2 else {
      throw Stop.model
    }

    // A hand in a photo or a drawing never moves, so it never takes the circle from the mouse.
    var photo = PointFocus(.auto)
    photo.moveMouse(to: a, now: 0)
    try require(photo.step(now: 0.2) == .look(a, .mouse))
    for i in 0..<40 {
      photo.moveFingers(to: [b], now: Double(i) * 0.1)
      try require(photo.step(now: Double(i) * 0.1) == .none && photo.finger == nil)
    }
    // Scrolling moves the photo. It still is not a hand.
    for i in 0..<20 {
      photo.moveFingers(to: [CGPoint(x: b.x, y: b.y - CGFloat(min(i, 5)) * 20)], now: 4 + Double(i) * 0.1)
      if i < 6 { photo.pageMoved() }
      try require(photo.step(now: 4 + Double(i) * 0.1) == .none)
    }
    both.moveMouse(to: CGPoint(x: 200, y: 100), now: 1.3)
    both.moveFingers(to: [b], now: 1.45)
    try require(both.step(now: 1.46) == .look(CGPoint(x: 200, y: 100), .mouse))

    // The first finger to hold still keeps it, even when another one is steadier later.
    var two = PointFocus(.finger)
    two.moveFingers(to: [a, b], now: 0)
    two.moveFingers(to: [CGPoint(x: 160, y: 100), b], now: 0.2)
    two.moveFingers(to: [CGPoint(x: 160, y: 100), b], now: 0.4)
    try require(two.step(now: 0.4) == .look(b, .finger))
    two.moveFingers(to: [CGPoint(x: 142, y: 100), b], now: 0.7)
    two.moveFingers(to: [CGPoint(x: 142, y: 100), b], now: 0.9)
    try require(two.step(now: 1.2) == .none)
    // One lost frame is not a hand that left. Half a second is.
    two.moveFingers(to: [], now: 1.0)
    try require(two.step(now: 1.0) == .none)
    two.moveFingers(to: [], now: 1.6)
    try require(two.step(now: 1.6) == .left)
    try require(two.step(now: 1.7) == .none)

    // Mouse only never listens to a hand, and finger only never listens to the mouse.
    var only = PointFocus(.mouse)
    only.moveFingers(to: [a], now: 0)
    try require(only.step(now: 1) == .none && only.finger == nil)
    var hands = PointFocus(.finger)
    hands.moveMouse(to: a, now: 0)
    try require(hands.step(now: 1) == .none)

    // The word you are on wins until another is clearly closer.
    let (left, right) = (word("one", 100), word("two", 170))
    let between = CGPoint(x: 166, y: 108)
    try require(PointFocus.pick([left, right], at: between, holding: nil) == right)
    try require(PointFocus.pick([left, right], at: between, holding: left) == left)
    try require(
      PointFocus.pick([left, right], at: CGPoint(x: 200, y: 108), holding: left) == right)
    try require(PointFocus.pick([left], at: CGPoint(x: 100, y: 400), holding: nil) == nil)
    try require(PointFocus.pick([], at: between, holding: left) == nil)
  }

  @MainActor private static func pointLoopChecks() throws {
    func feed(_ points: [CGPoint], every step: TimeInterval = 0.033) -> [CGPoint]? {
      var loop = PointLoop()
      for (i, p) in points.enumerated() {
        if let shape = loop.add(p, now: Double(i) * step) { return shape }
      }
      return nil
    }
    func circle(_ rx: CGFloat, _ ry: CGFloat, turns: CGFloat, clockwise: Bool = true) -> [CGPoint] {
      (0...40).map {
        let a = CGFloat($0) / 40 * turns * 2 * .pi * (clockwise ? 1 : -1)
        return CGPoint(x: 500 + cos(a) * rx, y: 300 + sin(a) * ry)
      }
    }
    try require(feed(circle(120, 60, turns: 1.05)) != nil)
    try require(feed(circle(120, 60, turns: 1.05, clockwise: false)) != nil)
    try require(feed(circle(120, 60, turns: 0.6)) == nil)
    try require(feed(circle(120, 60, turns: 1.05), every: 0.2) == nil)
    try require(feed((0...60).map { CGPoint(x: 100 + CGFloat($0) * 14, y: 300) }) == nil)
    // Coming from the word next to it first is not part of the circle.
    let approach = (0...12).map { CGPoint(x: 430 + CGFloat($0) * 14, y: 300) }
    var loop = PointLoop()
    var shape: [CGPoint]?
    for (i, p) in approach.enumerated() { try require(loop.add(p, now: Double(i) * 0.02) == nil) }
    for (i, p) in circle(170, 34, turns: 1.05).enumerated() where shape == nil {
      shape = loop.add(p, now: 1 + Double(i) * 0.02)
    }
    try require((shape?.map(\.x).min() ?? 999) < 340 && (shape?.map(\.x).max() ?? 0) > 660)
    // Going back and forth is reading, not circling.
    try require(
      feed((0...60).map { CGPoint(x: 300 + CGFloat(abs($0 % 20 - 10)) * 20, y: 300) }) == nil)

    let menu = [word("Räksmörgås", 460, 280), word("89", 540, 281), word("Kaffe", 460, 310)]
    let ring = CGMutablePath()
    ring.addLines(between: circle(140, 60, turns: 1))
    ring.closeSubpath()
    let all = PointReader.together(menu + [word("Hej", 900, 280)], inside: ring)
    try require(all?.text == "Räksmörgås 89\nKaffe")
    try require(all?.caption == "Räksmörgås 89 · Kaffe")
    try require(all?.box == CGRect(x: 460, y: 280, width: 140, height: 46))
    try require(PointReader.together([word("Hej", 900)], inside: ring) == nil)
    let said = ["Hej", "du"].enumerated().map { i, text in
      PointTarget(
        text: text, line: "Hej, du!",
        box: CGRect(x: 460 + CGFloat(i) * 60, y: 290, width: 40, height: 16), live: nil)
    }
    try require(PointReader.together(said, inside: ring)?.text == "Hej, du!")
    let part = PointReader.together([said[0]], inside: ring)
    try require(part?.text == "Hej" && part?.line == "Hej, du!")
    // Circling only the password does not hide what it is.
    let field = PointTarget(
      text: "sunflower", line: "Password: sunflower", box: CGRect(x: 460, y: 290, width: 60, height: 16),
      live: nil)
    guard let only = PointReader.together([field], inside: ring) else { throw Stop.model }
    try require(PointAnswer.message("Read", about: only) == nil)
    let more = PointTarget(
      text: "Hej", line: "Hej", box: CGRect(x: 460, y: 320, width: 40, height: 16), live: nil)
    guard let two = PointReader.together([field, more], inside: ring) else { throw Stop.model }
    try require(two.text == "sunflower\nHej" && PointAnswer.message("Read", about: two) == nil)
  }

  @MainActor private static func pointStageChecks() throws {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let room = screen.insetBy(dx: 10, dy: 10)
    let sizes = [CGSize(width: 90, height: 42), CGSize(width: 340, height: 130)]
    for x in stride(from: CGFloat(20), through: 1400, by: 138) {
      for y in stride(from: CGFloat(20), through: 880, by: 86) {
        let ring = PointStage.ringRect(CGRect(x: x - 30, y: y - 8, width: 60, height: 16))
        for size in sizes {
          let card = PointStage.place(size, about: ring, avoiding: nil, within: room)
          try require(room.contains(card) && !card.intersects(ring))
        }
      }
    }
    // Above by default, out from under the hand, and on the side it already is when both are free.
    let ring = CGRect(x: 600, y: 400, width: 120, height: 40)
    let size = CGSize(width: 200, height: 60)
    try require(PointStage.place(size, about: ring, avoiding: nil, within: room).maxY < ring.minY)
    let above = CGRect(x: 560, y: 250, width: 260, height: 150)
    let clear = PointStage.place(size, about: ring, avoiding: above, within: room)
    try require(!clear.intersects(above) && !clear.intersects(ring))
    try require(
      PointStage.place(size, about: ring, avoiding: nil, within: room, keeping: .top).minY
        > ring.maxY)

    let stage = PointStage(area: screen, still: true)
    try require(!stage.isShowing && stage.hitTest(CGPoint(x: 5, y: 5)) == nil)
    let box = CGRect(x: 620, y: 412, width: 80, height: 16)
    stage.circle(box, near: box)
    stage.wait(about: "Räksmörgås")
    try require(stage.isCircling && stage.isWaiting && stage.card?.text == "Räksmörgås")
    let first = stage.card
    stage.say("Shrimp sandwich", about: "Räksmörgås")
    try require(!stage.isWaiting && stage.card === first)
    try require(stage.card?.text == "Shrimp sandwich" && stage.card?.sourceText == "Räksmörgås")
    try require(stage.card?.tail != nil && !(stage.card!.frame.intersects(box)))
    let was = stage.card!.frame
    stage.slide(to: box.offsetBy(dx: 0, dy: -90))
    try require(stage.card!.frame == was.offsetBy(dx: 0, dy: -90))
    stage.letGo()
    try require(!stage.isCircling && stage.card != nil)
    stage.wipe()
    try require(!stage.isShowing && stage.subviews.count == 1)
  }

  @MainActor private static func pointAnswerChecks() throws {
    let bank = PointTarget(
      text: "bank", line: "the bank of the river", box: .zero, live: nil)
    let sent = try payload(PointAnswer.message("Explain", about: bank))
    try require(sent["pointedAt"] as? String == "bank" && sent["request"] as? String == "Explain")
    try require(sent["line"] as? String == "the bank of the river" && sent.count == 3)
    // Private text stays on the Mac: the words themselves, and the line around them.
    let card = PointTarget(text: "4111 1111 1111 1111", line: nil, box: .zero, live: nil)
    try require(PointAnswer.message("Read", about: card) == nil)
    let near = PointTarget(text: "Total", line: "Total 4111 1111 1111 1111", box: .zero, live: nil)
    try require(PointAnswer.message("Read", about: near) == nil)
    let field = PointTarget(text: "sunflower", line: "Password: sunflower", box: .zero, live: nil)
    try require(PointAnswer.message("Read", about: field) == nil)

    try require(try PointAnswer.parse(#"{"answer":"Shrimp sandwich"}"#) == "Shrimp sandwich")
    try require(try PointAnswer.parse("```json\n{\"answer\":\"Kaffe\"}\n```") == "Kaffe")
    try require(
      try PointAnswer.parse(#"{"answer":"\#(String(repeating: "a", count: 900))"}"#).count == 400)
    for bad in ["", "Shrimp sandwich", #"{"answer":""}"#, #"{"answer":3}"#, #"{"op":"done"}"#] {
      try require((try? PointAnswer.parse(bad)) == nil)
    }
  }

  @MainActor private static func payload(_ text: String?) throws -> [String: Any] {
    guard let text,
      let out = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
    else { throw Stop.model }
    return out
  }

  @MainActor private static func pointSceneChecks() throws {
    let json = #"{"version":1,"primitives":[{"kind":"point","id":"p","ask":"Translate to English"}]}"#
    let scene = try OverlayScene.decode(from: json)
    guard case .point(let point) = scene.primitives[0] else { throw Stop.bridge }
    try require(point.source == .auto && point.follow && point.ttlMs == nil)
    let again = try OverlayScene.decode(from: JSONEncoder().encode(scene))
    try require(again == scene)
    for bad in [
      #"{"kind":"point","id":"p"}"#, #"{"kind":"point","id":"p","ask":""}"#,
      #"{"kind":"point","id":"p","ask":"x","source":"eyes"}"#,
      #"{"kind":"point","id":"p","ask":"x","anchor":{"kind":"screen"}}"#,
      #"{"kind":"point","id":"p","ask":"x"},{"kind":"point","id":"q","ask":"y"}"#,
    ] {
      try require((try? OverlayScene.decode(from: #"{"version":1,"primitives":[\#(bad)]}"#)) == nil)
    }

    let controller = OverlayController(presentOnScreen: false)
    controller.render(scene, on: CGRect(x: 0, y: 0, width: 1440, height: 900))
    try require(controller.activeIDs == ["p"] && controller.pointTracker(for: "p") != nil)
    try require(controller.panel(for: "p")?.ignoresMouseEvents == true)
    controller.setInvisibleOnShare(true)
    try require(controller.panel(for: "p")?.sharingType == NSWindow.SharingType.none)
    // Esc, a finished answer and Clear all end it.
    controller.pointTracker(for: "p")?.onEnd?()
    try require(controller.activeIDs.isEmpty && controller.pointTracker(for: "p") == nil)
    controller.render(scene, on: CGRect(x: 0, y: 0, width: 1440, height: 900))
    controller.clear()
    try require(controller.activeIDs.isEmpty)

    // Drawn again under the same name, or next to another one: the old one stops watching.
    let all = CGRect(x: 0, y: 0, width: 1440, height: 900)
    func more(_ id: String) throws -> OverlayScene {
      try OverlayScene.decode(
        from: #"{"version":1,"replace":false,"primitives":[{"kind":"point","id":"\#(id)","ask":"x"}]}"#)
    }
    controller.render(scene, on: all)
    let first = controller.pointTracker(for: "p")
    controller.render(try more("p"), on: all)
    let second = controller.pointTracker(for: "p")
    try require(first !== second && first?.isStopped == true && second?.isStopped == false)
    try require(controller.activeIDs == ["p"] && controller.activePanels.count == 1)
    controller.render(try more("q"), on: all)
    try require(controller.activeIDs == ["q"] && second?.isStopped == true)
    controller.clear()
  }

  /// Everything that can change while Saga is reading or waiting for an answer.
  @MainActor private static func pointSafetyChecks() async throws {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
    let spot = CGPoint(x: 120, y: 108)
    var base: TimeInterval { ProcessInfo.processInfo.systemUptime }
    func make(_ overlay: PointOverlay = PointOverlay(id: "p", ask: "Translate"))
      -> (PointTracker, FakeReader, FakeAnswers)
    {
      let (reader, answers) = (FakeReader(), FakeAnswers())
      reader.words = [word("Kaffe", 100), word("Bulle", 300)]
      return (
        PointTracker(
          overlay, stage: PointStage(area: screen, still: true), reader: reader, answers: answers,
          now: base), reader, answers
      )
    }
    func rest(_ tracker: PointTracker, at p: CGPoint) async {
      let t = base
      tracker.step(now: t, mouse: p)
      tracker.step(now: t + 0.2, mouse: p)
      await tracker.reading?.value
    }
    func until(_ done: () -> Bool) async throws {
      for _ in 0..<200 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
      try require(done())
    }
    let elsewhere = PointPlace(pid: 2, box: screen)

    // Another app, or a private window, came to the front while Saga was reading.
    for next in [elsewhere, nil] {
      let (tracker, reader, answers) = make()
      reader.meanwhile = { [unowned reader] in reader.front = next }
      await rest(tracker, at: spot)
      try require(tracker.held == nil && !tracker.stage.isShowing && tracker.asking == nil)
      try require(answers.asked.isEmpty)
    }
    // It came to the front after reading: the words are not sent.
    let (early, front, never) = make()
    await rest(early, at: spot)
    front.front = nil
    await early.asking?.value
    try require(never.asked.isEmpty && early.held == nil && !early.stage.isShowing)
    // It came to the front while a slow model was thinking: the answer is thrown away.
    for next in [elsewhere, nil] {
      let (tracker, reader, answers) = make()
      answers.slow = true
      await rest(tracker, at: spot)
      try await until { answers.gate != nil }
      reader.front = next
      answers.gate?.resume()
      await tracker.asking?.value
      try require(!tracker.stage.isShowing && tracker.held == nil)
    }
    // Another page opened in the same window while the model was thinking.
    let (page, turned, thinking) = make()
    thinking.slow = true
    await rest(page, at: spot)
    try await until { thinking.gate != nil }
    turned.words = [word("Kontakt", 100)]
    turned.front?.title = "Kontakt"
    thinking.gate?.resume()
    await page.asking?.value
    try require(page.held == nil && page.stage.card?.text != "en:Kaffe")
    // A slow answer to the last word does not land on this one.
    let (moved, _, late) = make()
    late.slow = true
    await rest(moved, at: spot)
    try await until { late.gate != nil }
    let (old, asking) = (late.gate, moved.asking)
    late.slow = false
    await rest(moved, at: CGPoint(x: 320, y: 108))
    old?.resume()
    await asking?.value
    await moved.asking?.value
    try require(moved.held?.text == "Bulle" && moved.stage.card?.text == "en:Bulle")

    // The page scrolled while Saga was reading: those words are not there any more.
    let (rolling, below, _) = make()
    for (dx, dy) in [(0.0, -30.0), (-30.0, 0.0)] {
      below.meanwhile = { [unowned rolling] in rolling.scrolled(by: dy, across: dx, now: base) }
      await rest(rolling, at: dx == 0 ? spot : CGPoint(x: 320, y: 108))
      try require(rolling.held == nil && !rolling.stage.isShowing)
    }
    // A scroll and another window at the same moment: a single answer ends, and reads nothing there.
    let (both1, next, unsent) = make(PointOverlay(id: "p", ask: "x", source: .mouse, follow: false))
    next.meanwhile = { [unowned both1, unowned next] in
      both1.scrolled(by: -30, now: base)
      next.front = elsewhere
    }
    both1.start(asked: spot)
    await both1.reading?.value
    try await until { both1.isStopped }
    try require(next.reads == 1 && unsent.asked.isEmpty)

    // The title changed while the next word was being read. It is read once more, and wins.
    let (busy, news, _) = make()
    await rest(busy, at: spot)
    news.meanwhile = { [unowned busy, unowned news] in
      news.meanwhile = nil
      news.front?.title = "(2) Meny"
      busy.step(now: base + 5, mouse: CGPoint(x: 320, y: 108))
    }
    await rest(busy, at: CGPoint(x: 320, y: 108))
    busy.step(now: base + 5.3, mouse: CGPoint(x: 320, y: 108))
    await busy.reading?.value
    try require(busy.held?.text == "Bulle")
    // The same word at the same spot, but on another page and in another line: asked anew.
    let (site, web, model) = make()
    let still = CGRect(x: 100, y: 100, width: 60, height: 16)
    web.words = [PointTarget(text: "Kaffe", line: "Kaffe med bulle", box: still, live: nil)]
    await rest(site, at: spot)
    await site.asking?.value
    try require(site.stage.card?.text == "en:Kaffe" && model.asked.count == 1)
    web.words = [PointTarget(text: "Kaffe", line: "Kontakta Kaffe Berlin", box: still, live: nil)]
    web.front?.title = "Kontakt"
    site.step(now: base + 6, mouse: spot)
    await site.reading?.value
    try require(site.held == nil && site.stage.card == nil)
    site.step(now: base + 6.3, mouse: spot)
    await site.reading?.value
    try require(site.held?.line == "Kontakta Kaffe Berlin")

    // The app put other text where the word was, so the circle lets go.
    let (typed, app, _) = make()
    let me = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
    app.live = CGRect(x: 100, y: 100, width: 60, height: 16)
    app.words = [
      PointTarget(
        text: "Kaffe", line: nil, box: app.live!,
        live: .init(element: me, range: CFRange(location: 0, length: 5)))
    ]
    await rest(typed, at: spot)
    typed.step(now: base + 1, mouse: spot)
    await typed.following?.value
    try require(typed.held?.text == "Kaffe")
    app.live = nil
    typed.step(now: base + 2, mouse: spot)
    await typed.following?.value
    try require(typed.held == nil && !typed.stage.isCircling)

    // A new title can mean a new page in the same window. The word has to be found again.
    let (paged, tab, _) = make()
    await rest(paged, at: spot)
    tab.words = [word("Kaffe", 108, 104)]
    tab.front?.title = "(1) Meny"
    paged.step(now: base + 1, mouse: spot)
    await paged.reading?.value
    try require(paged.held?.box.minX == 108)
    // The same word far away on the new page is another word.
    tab.words = [word("Kaffe", 100, 170)]
    tab.front?.title = "Kontakt"
    paged.step(now: base + 2, mouse: spot)
    await paged.reading?.value
    try require(paged.held == nil && !paged.stage.isCircling)

    // The page turned while it was being read. What was read belongs to the old page.
    let (leaf, pages, silent) = make()
    pages.meanwhile = { [unowned pages] in pages.front?.title = "Kontakt" }
    await rest(leaf, at: spot)
    try require(leaf.held == nil && !leaf.stage.isShowing && silent.asked.isEmpty)
    // Nothing is sent a second time once the window or the page is another one.
    for change in [{ $0.front = elsewhere }, { $0.front?.title = "Kontakt" }, { $0.front = nil }]
      as [(FakeReader) -> Void]
    {
      let (left, view, model) = make()
      model.slow = true
      model.again = true
      await rest(left, at: spot)
      try await until { model.gate != nil }
      change(view)
      view.words = []
      model.gate?.resume()
      await left.asking?.value
      try await until { left.held == nil }
      try require(model.asked == ["Kaffe"] && !left.stage.isShowing)
    }
    // The page turned and scrolled while the model was thinking, so the word was never found again.
    let (lost, moving, ponder) = make()
    ponder.slow = true
    await rest(lost, at: spot)
    try await until { ponder.gate != nil }
    moving.front?.title = "Kontakt"
    moving.meanwhile = { [unowned lost] in lost.scrolled(by: -5, now: base) }
    ponder.gate?.resume()
    await lost.asking?.value
    try require(lost.held == nil && !lost.stage.isShowing)
    let (stay, _, twice) = make()
    twice.again = true
    await rest(stay, at: spot)
    await stay.asking?.value
    try require(twice.asked == ["Kaffe", "Kaffe again"] && stay.stage.card?.text == "en:Kaffe")
    // A fingertip seen in one window is not used in the next.
    let (tip, desk, unasked) = make(
      PointOverlay(id: "p", ask: "x", source: .finger, follow: false))
    desk.tips = [spot]
    desk.lookingForHands = { [unowned desk] in desk.front = elsewhere }
    tip.start(asked: spot)
    await tip.reading?.value
    try require(desk.reads == 0 && unasked.asked.isEmpty && tip.held == nil)
    // The same word in other company is another word. A line cut off elsewhere is still the same.
    func among(_ line: String) -> PointTarget {
      PointTarget(text: "Kaffe", line: line, box: .zero, live: nil)
    }
    try require(PointTracker.sameLine(among("Kaffe med bulle"), among("Kaffe med bulle 45")))
    try require(PointTracker.sameLine(among("och Kaffe med"), among("Te och Kaffe med bulle")))
    try require(!PointTracker.sameLine(among("Kaffe med bulle"), among("Kontakta Kaffe Berlin")))
    // "What is my finger on?" never falls back to a mouse left lying somewhere.
    let (finger, blind, none) = make(PointOverlay(id: "p", ask: "x", source: .finger, follow: false))
    finger.start(asked: spot)
    await finger.reading?.value
    try require(blind.reads == 0 && none.asked.isEmpty && finger.held == nil)
    try require(finger.stage.card?.text.contains("finger") == true)
    // Esc is watched while pointing runs, and by nobody after it stopped.
    try require(!finger.monitors.isEmpty)
    finger.stop()
    try require(finger.monitors.isEmpty && finger.isStopped)

    // A single answer ends as soon as its window has gone, not minutes later.
    let (once, gone, _) = make(PointOverlay(id: "p", ask: "x", source: .mouse, follow: false))
    var ended = 0
    once.onEnd = { ended += 1 }
    once.start(asked: spot)
    await once.reading?.value
    try require(once.held?.text == "Kaffe")
    gone.front = elsewhere
    try await until { ended == 1 }
    try require(once.isStopped && once.monitors.isEmpty)

    // Following with nothing under the mouse says how it works, then goes away.
    let (idle, empty, _) = make(PointOverlay(id: "p", ask: "x", source: .mouse))
    empty.words = []
    idle.start(asked: nil)
    let begun = base
    idle.step(now: begun + 1.5, mouse: CGPoint(x: 500, y: 400))
    try require(idle.stage.card?.text.contains("Esc") == true && !idle.stage.isCircling)
    idle.step(now: begun + 7, mouse: CGPoint(x: 500, y: 400))
    try require(!idle.stage.isShowing)
    idle.stop()

    // Two windows of one app: only the one that was checked may be read, even with a private one
    // right beside it or on top of it.
    func row(_ pid: Int, _ box: CGRect, layer: Int = 0) -> [String: Any] {
      [
        kCGWindowLayer as String: layer, kCGWindowAlpha as String: 1.0,
        kCGWindowOwnerPID as String: pid,
        kCGWindowBounds as String: box.dictionaryRepresentation,
      ]
    }
    let (open, hidden) = (
      CGRect(x: 0, y: 0, width: 500, height: 600), CGRect(x: 510, y: 0, width: 480, height: 600)
    )
    func owner(_ p: CGPoint, _ rows: [[String: Any]]) -> PointReader.Owner {
      PointReader.owner(of: p, front: 7, box: open, in: rows)
    }
    let both = [row(7, open), row(7, hidden)]
    try require(owner(CGPoint(x: 200, y: 200), both) == .front)
    try require(owner(CGPoint(x: 700, y: 200), both) == .other)
    let above = [row(7, CGRect(x: 100, y: 100, width: 300, height: 300)), row(7, open)]
    try require(owner(CGPoint(x: 200, y: 200), above) == .other)
    try require(owner(CGPoint(x: 20, y: 20), above) == .front)
    try require(owner(CGPoint(x: 200, y: 200), [row(9, open), row(7, open)]) == .other)
    try require(owner(CGPoint(x: 900, y: 900), both) == .nobody)
    let mine = Int(ProcessInfo.processInfo.processIdentifier)
    try require(owner(CGPoint(x: 20, y: 20), [row(mine, open), row(7, open)]) == .saga)

    // Same app, same size, same spot, but another window.
    let other = AXUIElementCreateApplication(1)
    try require(
      PointPlace(pid: 1, box: open, window: me) == PointPlace(pid: 1, box: open, window: me, title: "x"))
    try require(PointPlace(pid: 1, box: open, window: me) != PointPlace(pid: 1, box: open, window: other))
    try require(PointPlace(pid: 1, box: open, window: me) != PointPlace(pid: 1, box: open))
  }

  @MainActor private static func pointTrackerChecks() async throws {
    let screen = CGRect(x: 0, y: 0, width: 1000, height: 700)
    let base = ProcessInfo.processInfo.systemUptime
    func make(_ overlay: PointOverlay = PointOverlay(id: "p", ask: "Translate"))
      -> (PointTracker, FakeReader, FakeAnswers)
    {
      let (reader, answers) = (FakeReader(), FakeAnswers())
      reader.words = [word("Kaffe", 100), word("Bulle", 300)]
      let tracker = PointTracker(
        overlay, stage: PointStage(area: screen, still: true), reader: reader, answers: answers,
        now: base)
      return (tracker, reader, answers)
    }
    func rest(_ tracker: PointTracker, at p: CGPoint, from t: TimeInterval) async {
      tracker.step(now: t, mouse: p)
      tracker.step(now: t + 0.2, mouse: p)
      await tracker.reading?.value
    }

    let (tracker, reader, answers) = make()
    await rest(tracker, at: CGPoint(x: 120, y: 108), from: base)
    try require(tracker.held?.text == "Kaffe" && tracker.stage.isWaiting)
    await tracker.asking?.value
    try require(tracker.stage.card?.text == "en:Kaffe" && answers.asked == ["Kaffe"])
    // Another word, then back: the answer Saga already has comes without asking again.
    await rest(tracker, at: CGPoint(x: 320, y: 108), from: base + 1)
    await tracker.asking?.value
    try require(tracker.stage.card?.text == "en:Bulle" && answers.asked == ["Kaffe", "Bulle"])
    await rest(tracker, at: CGPoint(x: 120, y: 108), from: base + 2)
    try require(tracker.stage.card?.text == "en:Kaffe" && answers.asked.count == 2)
    // Moving on before the answer: the late answer never lands on the new word.
    reader.words.append(word("Te", 500))
    await rest(tracker, at: CGPoint(x: 520, y: 108), from: base + 3)
    let late = tracker.asking
    await rest(tracker, at: CGPoint(x: 320, y: 108), from: base + 4)
    await late?.value
    try require(tracker.stage.card?.text == "en:Bulle" && !answers.asked.contains("Te"))
    // Off the words: the circle goes, the answer stays a moment, then that goes too.
    reader.words = []
    await rest(tracker, at: CGPoint(x: 600, y: 600), from: base + 5)
    try require(tracker.held == nil && !tracker.stage.isCircling && tracker.stage.card != nil)
    tracker.step(now: ProcessInfo.processInfo.systemUptime + 2.2, mouse: CGPoint(x: 600, y: 600))
    try require(!tracker.stage.isShowing)

    // A scroll carries the circle along, and what slides under a still mouse is not picked.
    let (page, under, _) = make()
    await rest(page, at: CGPoint(x: 120, y: 108), from: base)
    await page.asking?.value
    page.scrolled(by: -40, now: base + 1)
    try require(page.held?.box.minY == 60)
    under.words = [word("Kaffe", 100, 62), word("Annat", 100, 100)]
    page.step(now: base + 1.3, mouse: CGPoint(x: 120, y: 108))
    await page.reading?.value
    try require(page.held?.text == "Kaffe" && page.held?.box.minY == 62)
    let reads = under.reads
    page.step(now: base + 2, mouse: CGPoint(x: 124, y: 108))
    page.step(now: base + 3, mouse: CGPoint(x: 124, y: 108))
    try require(under.reads == reads && page.held?.text == "Kaffe")
    await rest(page, at: CGPoint(x: 130, y: 128), from: base + 4)
    try require(page.held?.text == "Annat")

    // Another window or a password field: everything goes at once.
    under.front = nil
    page.step(now: base + 6, mouse: CGPoint(x: 130, y: 128))
    try require(page.held == nil && !page.stage.isShowing)

    // Circling several things asks about them together.
    let (group, bare, together) = make()
    var t = base
    for i in 0...44 {
      let a = CGFloat(i) / 40 * 2 * .pi
      t += 0.03
      group.step(now: t, mouse: CGPoint(x: 230 + cos(a) * 170, y: 108 + sin(a) * 60))
    }
    await group.reading?.value
    try require(group.held?.text == "Kaffe Bulle")
    await group.asking?.value
    try require(together.asked == ["Kaffe Bulle"])
    // Resting inside that circle does not break it up.
    await rest(group, at: CGPoint(x: 320, y: 108), from: t + 1)
    bare.words = []
    await rest(group, at: CGPoint(x: 330, y: 150), from: t + 2)
    try require(group.held?.text == "Kaffe Bulle")

    // A failed answer says why. A refusal with nothing to say shows nothing.
    let (broken, shut, failing) = make()
    failing.failure = Stop.notConfigured
    await rest(broken, at: CGPoint(x: 120, y: 108), from: base)
    await broken.asking?.value
    try require(broken.stage.card?.text == Stop.notConfigured.explanation)
    shut.blocked = .some(nil)
    await rest(broken, at: CGPoint(x: 320, y: 108), from: base + 1)
    try require(!broken.stage.isShowing)
    shut.blocked = "Click that window first."
    await rest(broken, at: CGPoint(x: 120, y: 108), from: base + 2)
    try require(broken.stage.card?.text == "Click that window first." && !broken.stage.isCircling)

    // Turning Share screen off ends it, and so does a long time without use.
    for reason in 0...1 {
      let (over, eyes, _) = make()
      var ended = 0
      over.onEnd = { ended += 1 }
      if reason == 0 { eyes.mayLook = false }
      over.step(now: base + (reason == 0 ? 1 : 301), mouse: .zero)
      over.step(now: base + 400, mouse: .zero)
      try require(ended == 1)
    }
  }

  @MainActor private static func pointReadingChecks() async throws {
    // Words come back in their own language, each with its own box.
    let menu = CGRect(x: 200, y: 300, width: 460, height: 230)
    func paper(_ lines: [String], flipped: Bool = false) -> CGImage {
      let ctx = CGContext(
        data: nil, width: 920, height: 460, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.setFillColor(.white)
      ctx.fill(CGRect(x: 0, y: 0, width: 920, height: 460))
      if flipped {
        ctx.translateBy(x: 920, y: 0)
        ctx.scaleBy(x: -1, y: 1)
      }
      let before = NSGraphicsContext.current
      NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
      for (i, line) in lines.enumerated() {
        (line as NSString).draw(
          at: NSPoint(x: 60, y: 350 - CGFloat(i) * 90),
          withAttributes: [
            .font: NSFont.systemFont(ofSize: 40, weight: .medium), .foregroundColor: NSColor.black,
          ])
      }
      NSGraphicsContext.current = before
      return ctx.makeImage()!
    }
    // The Mac's newest reader sometimes fails to start in a program that was only just built, and
    // then keeps failing in it. The app moves to the one before it, so these checks do the same.
    let readers = await ReaderProbe.available()
    var reader: Int? = readers.standard
    do { try await ReaderPreparation.prime(revision: readers.standard) } catch {
      print("The newest text reader did not start, so the one before it is checked:", error)
      reader = readers.fallback
    }
    let lines = ["Räksmörgås med dill", "Köttbullar och potatis", "Kaffe med kanelbulle"]
    for flipped in [false, true] {
      let words = try await PointReader.words(
        in: paper(lines, flipped: flipped), at: menu, mirrored: flipped, revision: reader)
      guard let dish = words.first(where: { $0.text == "Köttbullar" }) else {
        print("read instead:", flipped, words.map(\.text))
        throw Stop.unreadable
      }
      try require(dish.line == "Köttbullar och potatis" && menu.contains(dish.box))
      // Second line, first word. In a mirror the first word is on the right.
      try require(abs(dish.box.midY - (menu.minY + 92)) < 12)
      try require(flipped ? dish.box.midX > menu.midX : dish.box.midX < menu.midX)
      try require(dish.box.width > 60 && dish.box.width < 130)
      try require(words.contains { $0.text == "Räksmörgås" })
    }
    try require(PointReader.words(in: "Åh, vad roligt!").count == 3)
    try require(PointReader.words(in: "今日は天気がいい").count > 2)
    let crop = PointReader.crop(
      paper(lines), to: CGRect(x: 300, y: 350, width: 100, height: 50), of: menu)
    try require(crop?.width == 200 && crop?.height == 100)

    // Only a pointing hand points.
    func hand(_ emoji: String) -> CGImage {
      let ctx = CGContext(
        data: nil, width: 700, height: 700, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.setFillColor(NSColor(white: 0.85, alpha: 1).cgColor)
      ctx.fill(CGRect(x: 0, y: 0, width: 700, height: 700))
      let before = NSGraphicsContext.current
      NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
      (emoji as NSString).draw(
        at: NSPoint(x: 150, y: 150), withAttributes: [.font: NSFont.systemFont(ofSize: 320)])
      NSGraphicsContext.current = before
      return ctx.makeImage()!
    }
    let view = CGRect(x: 100, y: 100, width: 350, height: 350)
    let up = try await VisionAnchors.pointingFingers(in: hand("👆🏽"), at: view)
    try require(up.count == 1 && up[0].tip.y < up[0].hand.midY && view.contains(up[0].tip))
    let right = try await VisionAnchors.pointingFingers(in: hand("👉🏽"), at: view)
    try require(right.count == 1 && right[0].tip.x > right[0].hand.midX)
    for other in ["✋🏽", "👍🏽", "✊🏽", "✌🏽"] {
      let found = try await VisionAnchors.pointingFingers(in: hand(other), at: view)
      try require(found.isEmpty)
    }

    if leftOut("reading words from the text of a real window") { return }
    // An app that knows its own text gives the exact word, and never a password.
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    app.finishLaunching()
    let window = NSWindow(
      contentRect: NSRect(x: 80, y: 120, width: 500, height: 200), styleMask: [.borderless],
      backing: .buffered, defer: false)
    let text = NSTextView(frame: NSRect(x: 0, y: 60, width: 500, height: 140))
    text.font = .systemFont(ofSize: 24)
    text.string = "Räksmörgås 89 kr\nKöttbullar med potatis"
    let secret = NSSecureTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 30))
    secret.stringValue = "hemligt"
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 500, height: 200))
    content.addSubview(text)
    content.addSubview(secret)
    window.contentView = content
    window.isReleasedWhenClosed = false
    window.level = NSWindow.Level(rawValue: -20)
    window.orderFrontRegardless()
    defer { window.orderOut(nil) }
    try await Task.sleep(nanoseconds: 200_000_000)
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    let pid = ProcessInfo.processInfo.processIdentifier
    let me = AXUIElementCreateApplication(pid)
    func ask(_ x: CGFloat, _ y: CGFloat) async -> PointReader.Hit {
      await PointReader.ask(me, at: CGPoint(x: 80 + x, y: top - 320 + y), pid: pid)
    }
    /// A busy Mac can be slow to answer about a window that has only just appeared.
    func patiently(_ x: CGFloat, _ y: CGFloat) async throws -> PointReader.Hit {
      for _ in 0..<40 {
        let hit = await ask(x, y)
        if case .nothing = hit { try await Task.sleep(nanoseconds: 100_000_000) } else { return hit }
      }
      return .nothing
    }
    let first = try await patiently(60, 42)
    guard case .word(let word) = first else {
      print("the app said:", first)
      var hit: AXUIElement?
      let at = CGPoint(x: 140, y: top - 278)
      let code = AXUIElementCopyElementAtPosition(me, Float(at.x), Float(at.y), &hit)
      let role = hit.flatMap { axValueOf($0, kAXRoleAttribute) as? String } ?? "no element"
      print("macOS answered \(code.rawValue), \(role). Windows:", app.windows.filter(\.isVisible).map(\.frame))
      throw Stop.unreadable
    }
    try require(word.text == "Köttbullar" && word.line == "Köttbullar med potatis")
    try require(word.box.contains(CGPoint(x: 140, y: top - 278)) && word.live != nil)
    if case .word(let far) = await ask(460, 15) {
      print("too far away to count:", far.text)
      throw Stop.unreadable
    }
    guard case .secret = try await patiently(60, 175) else { throw Stop.sensitive }
    // What a picture shows inside a password field is dropped with its whole line.
    func seen(_ text: String, _ x: CGFloat, _ y: CGFloat, line: String) -> PointTarget {
      PointTarget(
        text: text, line: line, box: CGRect(x: 80 + x, y: top - 320 + y, width: 40, height: 14),
        live: nil)
    }
    let read = await PointReader.withoutSecrets(
      [
        seen("Räksmörgås", 40, 8, line: "Räksmörgås 89 kr"),
        seen("Lösenord", 250, 168, line: "hemligt Lösenord"),
        seen("hemligt", 40, 168, line: "hemligt Lösenord"),
      ], in: pid)
    try require(read.map(\.text) == ["Räksmörgås"])
    // The circle follows a word only while the word is still there.
    guard let live = word.live else { throw Stop.unreadable }
    var there: CGRect?
    for _ in 0..<20 where there == nil { there = await PointReader.follow(live, saying: "Köttbullar") }
    try require(there == word.box)
    text.string = "Räksmörgås 89 kr\nPannkakor med sylt"
    let replaced = await PointReader.follow(live, saying: "Köttbullar")
    try require(replaced == nil)
    // Something from another window of this app is not read.
    let stranger = AXUIElementCreateApplication(1)
    let point = CGPoint(x: 140, y: top - 278)
    if case .word = await PointReader.ask(me, at: point, pid: pid, in: stranger) {
      throw Stop.sensitive
    }
  }
}

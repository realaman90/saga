import AppKit

// Four places where a drawing landed wrong on a real screen: on a beard, on a thumb, cut off by the
// menu bar, and over the choice next to the right one.
extension NativeChecks {
  private static let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
  private static let free = CGRect(x: 0, y: 38, width: 1512, height: 944)

  private static func at(_ r: CGRect) -> String {
    #"{"kind":"screen","rect":{"x":\#(r.minX),"y":\#(r.minY),"width":\#(r.width),"height":\#(r.height),"units":"absolute"}}"#
  }

  private static func scene(_ parts: String...) throws -> OverlayScene {
    try OverlayScene.decode(from: #"{"version":1,"primitives":[\#(parts.joined(separator: ","))]}"#)
  }

  /// A web page that keeps its buttons to itself: the words in the picture are enough.
  @MainActor static func labelChecks() async throws {
    let window = CGRect(x: 200, y: 100, width: 800, height: 500)
    let names = [("Auto", 300.0), ("Light", 392), ("Dark", 484)]
    let line = "A line of running text is longer than the name of any button on this page"
    let page = NSImage(size: window.size, flipped: true) { all in
      NSColor.white.setFill()
      all.fill()
      let font: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black,
      ]
      for (name, x) in names { (name as NSString).draw(at: CGPoint(x: x, y: 200), withAttributes: font) }
      (line as NSString).draw(at: CGPoint(x: 150, y: 260), withAttributes: font)
      return true
    }
    guard let pixels = page.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw Stop.screen }
    func frame(_ secret: Bool) -> Frame {
      Frame(pixels: pixels, bounds: window, display: 0, protectedBackground: secret)
    }
    let dark = CGRect(x: 680, y: 296, width: 40, height: 24)
    let found = await VisionAnchors.options(around: [dark], in: nil, picture: frame(false), on: free)
    try require(found.count == 3)
    for (name, x) in names {
      guard found.contains(where: { $0.contains(CGPoint(x: window.minX + x + 14, y: window.minY + 209)) })
      else { fatalError("Didn’t find \(name) in \(found)") }
    }
    // Not of a window that is private, not around a whole window, and not without a picture.
    for (target, picture) in [(dark, frame(true)), (free, frame(false)), (dark, nil)] as [(CGRect, Frame?)] {
      let none = await VisionAnchors.options(around: [target], in: nil, picture: picture, on: free)
      try require(none.isEmpty)
    }

    // All the way through, as Saga draws: the note leaves the two other names free.
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    let note = try scene(
      #"{"kind":"callout","id":"d","step":1,"title":"Select Dark","body":"Everything turns dark.","anchor":\#(at(dark).replacingOccurrences(of: #""rect":{"#, with: #""placement":"left","rect":{"#))}"#)
    for glance in [nil, frame(false)] {
      await controller.renderResolved(note, on: free, targetWindowBounds: window, glance: glance)
      guard let box = controller.papers.first?.box else { throw Stop.noTarget }
      try require(found.contains { OverlaySeats.covers(box, $0) } == (glance == nil))
    }
    try await changedMeanwhile(note, frame(false))
  }

  /// The two screens this went wrong on, measured from their recordings on 23 December.
  @MainActor private static func filmed() throws {
    let bar = CGRect(x: 0, y: 33, width: 1512, height: 949)
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    func circle(_ label: String, _ target: CGRect, _ options: [CGRect]) throws -> (box: CGRect, ring: CGRect) {
      controller.render(
        try scene(
          #"{"kind":"highlight","id":"d","shape":"circle","label":"\#(label)","target":\#(at(target))}"#),
        context: AnchorResolutionContext(screenFrame: bar, display: laptop, options: options))
      guard let box = controller.papers.first?.box, let panel = controller.panel(for: "d"),
        let ink = (panel.contentView as? HighlightOverlayView)?.strokes.first
      else { throw Stop.noTarget }
      let frame = flip(panel.frame)
      let half = ink.width / 2
      let line = ink.points.map { CGRect(x: $0.x - half, y: $0.y - half, width: half * 2, height: half * 2) }
      return (box, line.dropFirst().reduce(line[0]) { $0.union($1) }.offsetBy(dx: frame.minX, dy: frame.minY))
    }
    // Wikipedia, "make this page dark": Automatic, Light and Dark under each other.
    let rows = [565.0, 598, 630]
    let choices = rows.map { CGRect(x: 1252, y: $0, width: 18, height: 18) }
      + zip(rows, [63.0, 31, 30]).map { CGRect(x: 1276, y: $0 + 1, width: $1, height: 16) }
    for target in [choices[5], choices[2].union(choices[5])] {
      let before = try circle("Select Dark", target, []).box
      try require(choices.contains { OverlaySeats.covers(before, $0) })
      let (box, ring) = try circle("Select Dark", target, choices)
      guard !choices.contains(where: { OverlaySeats.covers(box, $0) }) else {
        fatalError("Select Dark at \(box) covers one of \(choices), before at \(before)")
      }
      // Right beside the ring, with no other choice in between.
      guard box.insetBy(dx: -16, dy: -16).intersects(ring), !OverlaySeats.covers(box, target),
        box.midY > choices[1].maxY
      else { fatalError("Select Dark at \(box) doesn’t belong to \(ring)") }
    }
    // The ring keeps off the choice above and the heading below, and still goes around its own word.
    // Measured from the Cinnamon Bun and Owl pages: "Large" under "Standard", "Dark" under "Light".
    let sizes = [CGRect(x: 1174, y: 312, width: 34, height: 16), CGRect(x: 1174, y: 340, width: 57, height: 16)]
    let large = CGRect(x: 1174, y: 369, width: 36, height: 16)
    let width = CGRect(x: 1150, y: 405, width: 36, height: 16)
    let close = CGRect(x: 1174, y: 387, width: 40, height: 16)
    for (target, others, room) in [
      (large, sizes + [width], true), (choices[5], [choices[3], choices[4]], true), (large, sizes + [close], false),
    ] {
      for shape in ["circle", "roundedRect"] {
        controller.render(
          try scene(#"{"kind":"highlight","id":"d","shape":"\#(shape)","padding":6,"target":\#(at(target))}"#),
          context: AnchorResolutionContext(screenFrame: bar, display: laptop, options: others))
        guard let panel = controller.panel(for: "d"),
          let ink = (panel.contentView as? HighlightOverlayView)?.strokes.first
        else { throw Stop.noTarget }
        let frame = flip(panel.frame)
        let points = ink.points.map { CGPoint(x: $0.x + frame.minX, y: $0.y + frame.minY) }
        let half = ink.width / 2
        func hits(_ r: CGRect) -> Bool { points.contains(where: r.insetBy(dx: -half + 0.2, dy: -half + 0.2).contains) }
        for other in others where room && hits(other) {
          fatalError("The \(shape) around \(target) runs over \(other)")
        }
        // Letters don't fill their box to the edge.
        try require(!hits(target.insetBy(dx: 0, dy: 3)))
        try require(points.contains { $0.y < target.minY } && points.contains { $0.y > target.maxY })
      }
    }
    // Preview, "Tools" in the menu bar, with the name of the picture in the title bar below it.
    let tools = CGRect(x: 296, y: 9, width: 32, height: 16)
    let title = CGRect(x: 164, y: 50, width: 81, height: 18)
    let (box, ring) = try circle("Open Tools, then look for Remove Background", tools, [title])
    try require(laptop.contains(ring) && ring.minY < tools.minY && ring.maxY > tools.maxY)
    try require(bar.contains(box) && !OverlaySeats.covers(box, title))
  }

  /// Things that change while Saga is still looking for the place.
  @MainActor private static func changedMeanwhile(_ note: OverlayScene, _ picture: Frame) async throws {
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    func drawing(_ change: @escaping @MainActor () -> Void) async {
      let task = Task { @MainActor in
        await controller.renderResolved(note, on: free, targetWindowBounds: picture.bounds, glance: picture)
      }
      // Its first wait is the first time anything else gets a turn.
      while !controller.placing { await Task.yield() }
      change()
      await task.value
    }
    await drawing {}
    try require(controller.papers.count == 1 && !controller.invisibleOnShare)
    // Hidden from a shared screen meanwhile: it stays hidden.
    await drawing { controller.setInvisibleOnShare(true) }
    try require(controller.papers.count == 1 && controller.invisibleOnShare)
    // Switched off meanwhile: nothing comes back.
    await drawing { controller.clear(wipe: false) }
    try require(controller.papers.isEmpty)
  }

  @MainActor static func placementChecks() throws {
    try withDoodles { _ in
      try besideFaces()
      try onPalms()
    }
    try inTheMenuBar()
    try filmed()
    try besideOtherChoices()
    try cardsAndTails()
  }

  /// Everything on paper as it is really drawn, with its tail, from the top left of the screen.
  @MainActor private static func drawn(_ controller: OverlayController) -> [(id: String, shape: CGPath)] {
    controller.activeIDs.compactMap { id in
      guard let panel = controller.panel(for: id), panel.alphaValue > 0, let root = panel.contentView
      else { return nil }
      let view =
        root as? PaperView ?? (root as? CalloutCardView)?.paper ?? (root as? PointStage)?.card
        ?? root.subviews.lazy.compactMap { $0 as? PaperView }.first
      guard let view, !view.isHidden else { return nil }
      let (frame, inside) = (flip(panel.frame), view === root ? .zero : view.frame.origin)
      var move = CGAffineTransform(translationX: frame.minX + inside.x, y: frame.minY + inside.y)
      return view.outline.copy(using: &move).map { (id, $0) }
    }
  }

  /// What is wrong with the notes on this screen. Nil when nothing touches and nothing sticks out.
  /// `solid` is what no note may cover either.
  @MainActor private static func fault(
    _ controllers: OverlayController..., solid: [CGRect] = [], within free: CGRect
  ) -> String? {
    let all = controllers.flatMap(drawn)
    for (i, a) in all.enumerated() {
      let box = a.shape.boundingBoxOfPath
      if !free.insetBy(dx: -0.6, dy: -0.6).contains(box) { return "\(a.id) at \(box) leaves \(free)" }
      if let under = solid.first(where: {
        a.shape.intersects(CGPath(rect: $0.insetBy(dx: 0.6, dy: 0.6), transform: nil))
      }) {
        return "\(a.id) at \(box) is on \(under)"
      }
      for b in all.dropFirst(i + 1) where a.shape.intersects(b.shape) {
        return "\(a.id) at \(box) touches \(b.id) at \(b.shape.boundingBoxOfPath)"
      }
    }
    return nil
  }

  private static func bubble(_ id: String, _ side: String, _ target: CGRect) -> String {
    let anchor = at(target).replacingOccurrences(of: #""rect":{"#, with: #""placement":"\#(side)","rect":{"#)
    return #"{"kind":"bubble","id":"\#(id)","text":"Look at this","anchor":\#(anchor)}"#
  }

  private static let pointing = #"{"kind":"point","id":"p","ask":"Translate"}"#

  private static func added(_ part: String) throws -> OverlayScene {
    try OverlayScene.decode(from: #"{"version":1,"replace":false,"primitives":[\#(part)]}"#)
  }

  /// Somebody points at this word, and the answer is there.
  @MainActor private static func point(at word: CGRect, _ controller: OverlayController) throws
    -> PointStage
  {
    guard let stage = controller.pointTracker(for: "p")?.stage else { throw Stop.noTarget }
    stage.circle(word, near: word)
    stage.wait(about: "Räksmörgås")
    stage.say("Shrimp sandwich", about: "Räksmörgås")
    return stage
  }

  /// The answer to a word somebody points at is a note as well, and a tail belongs to its note.
  @MainActor private static func cardsAndTails() throws {
    var faults: [String] = []
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    func look(_ what: String, _ count: Int, within free: CGRect = free) {
      if let wrong = fault(controller, within: free) { faults.append("\(what): \(wrong)") }
      let seen = drawn(controller).count
      if seen != count { faults.append("\(what): \(seen) of \(count) notes are there") }
    }

    // On the laptop, and on a second screen that starts somewhere else.
    let second = CGRect(x: 1512, y: -98, width: 1920, height: 1080)
    for (display, bar) in [(laptop, 38.0), (second, 24.0)] {
      let free = CGRect(
        x: display.minX, y: display.minY + bar, width: display.width, height: display.height - bar)
      let context = AnchorResolutionContext(screenFrame: free, display: display)
      func on(_ y: CGFloat, _ height: CGFloat) -> CGRect {
        CGRect(x: display.minX + 500, y: display.minY + y, width: 40, height: height)
      }
      // 1. A note is there, and then somebody points at a word below it. And the other way round.
      controller.render(try scene(bubble("a", "top", on(386, 20)), pointing), context: context)
      _ = try point(at: on(400, 20), controller)
      look("pointing below a note", 2, within: free)
      controller.render(try scene(pointing), context: context)
      _ = try point(at: on(400, 20), controller)
      controller.render(try added(bubble("b", "top", on(386, 20))), context: context)
      look("a note after the answer", 2, within: free)

      // 2. A word right under the menu bar.
      controller.render(try scene(pointing), context: context)
      _ = try point(at: on(90, 20), controller)
      look("pointing under the menu bar", 1, within: free)

      // 3. One note above and one below, with their tails towards each other.
      controller.render(
        try scene(bubble("a", "top", on(412, 2)), bubble("b", "bottom", on(400, 2))), context: context)
      look("two tails", 2, within: free)
      try require(controller.papers.count == 2 && controller.papers.allSatisfy { $0.tail != nil })
    }
    try scrolling(controller, look)
    try newcomers(controller, look)
    try amongMany(controller, look)
    guard faults.isEmpty else {
      fatalError(faults.prefix(12).joined(separator: "\n") + "\n\(faults.count) in all")
    }
    try gliding()
  }

  /// The page scrolls. The card goes along with its word, around whatever stays where it is.
  @MainActor private static func scrolling(
    _ controller: OverlayController, _ look: (String, Int, CGRect) -> Void
  ) throws {
    let context = AnchorResolutionContext(screenFrame: free, display: laptop)
    /// A hop is a card that goes further than its word does. At the end it is beside the word, or the
    /// word is under something. `each` runs after every step.
    func scroll(
      _ what: String, x: Double, from: Double, to: Double, steps: [Double], notes: Int,
      under: Bool = false, each: () throws -> Void = {}
    ) throws -> Int {
      var word = CGRect(x: x, y: from, width: 40, height: 20)
      let stage = try point(at: word, controller)
      guard var last = stage.paper else { throw Stop.noTarget }
      var hops = 0
      let down = to > from ? 1.0 : -1
      while (to - word.minY) * down > 0 {
        for step in steps {
          word.origin.y += step * down
          stage.slide(to: word)
          try each()
          look("\(what) at \(word.minY)", notes, free)
          guard let now = stage.paper else { throw Stop.noTarget }
          let tail = stage.card?.tail?.box(on: now)
          guard OverlaySeats.fits(now, tail: tail, among: stage.taken(), room: 13) else {
            fatalError("\(what) at \(word.minY): the card at \(now) is too close to something")
          }
          if stage.card?.tail != nil, PaperTail(card: now, about: PointStage.ringRect(word)) == nil {
            fatalError("\(what) at \(word.minY): the card stayed behind at \(now)")
          }
          if hypot(now.minX - last.minX, now.minY - last.minY) > abs(step) + 1 { hops += 1 }
          last = now
        }
      }
      guard under || stage.card?.tail != nil else {
        fatalError("\(what) by \(steps): the word is at \(word), and the card stayed at \(last)")
      }
      return hops
    }
    // Every page also goes back a little now and then.
    let ways = [[3.0], [9, -6], [2, -4, 5]]
    for steps in ways {
      controller.render(try scene(pointing), context: context)
      try require(try scroll("scrolling", x: 500, from: 700, to: 200, steps: steps, notes: 1) == 0)
      for x in [440.0, 640, 760] {
        controller.render(
          try scene(
            #"{"kind":"sticky","id":"s","title":"Stay","body":"I do not move","anchor":\#(at(CGRect(x: 520, y: 380, width: 200, height: 90)))}"#,
            pointing), context: context)
        for (from, to) in [(800.0, 120.0), (120, 800)] {
          let hops = try scroll("scrolling past a note", x: x, from: from, to: to, steps: steps, notes: 2)
          // Around the note and back beside the word. More would be hopping about.
          guard hops <= 4 else {
            fatalError("Scrolling past a note at \(x) from \(from) by \(steps): \(hops) hops")
          }
        }
      }
      // Under something big there is no place beside the word. The card waits at the edge for it.
      controller.render(try scene(pointing), context: context)
      controller.inTheWay = { [CGRect(x: 350, y: 300, width: 400, height: 320)] }
      defer { controller.inTheWay = { [] } }
      for (from, to) in [(880.0, 120.0), (120, 880)] {
        let hops = try scroll(
          "scrolling under something big", x: 520, from: from, to: to, steps: steps, notes: 1)
        guard hops <= 4 else { fatalError("Under something big from \(from) by \(steps): \(hops) hops") }
      }
    }

    // A list that belongs to a window doesn't move for a card that comes close, only the card does.
    let window = CGRect(x: 0, y: 38, width: 1512, height: 944)
    let state = TrackedWindowState(
      windowID: 77, bounds: window, ownerPID: 1, bundleIdentifier: nil, layer: 0, isOnScreen: true,
      isFrontmostApp: true, alpha: 1)
    controller.render(
      try scene(
        #"{"kind":"sticky","id":"s","windowId":77,"title":"Stay","body":"I belong to this window","anchor":{"kind":"window","windowId":77,"placement":"topRight"}}"#,
        pointing), context: context)
    controller.syncTrackedStickies { _ in state }
    guard let sticky = controller.papers.first?.box else { throw Stop.noTarget }
    for (from, to) in [(400.0, 60.0), (60, 400)] {
      _ = try scroll(
        "scrolling to a list", x: sticky.midX - 20, from: from, to: to, steps: [3], notes: 2,
        under: to < from
      ) {
        controller.syncTrackedStickies { _ in state }
        try require(controller.papers.first?.box == sticky)
      }
    }

    // A note comes as close as it may, with its tail towards the card. Then nothing has to move.
    controller.render(try scene(pointing), context: context)
    let word = CGRect(x: 500, y: 400, width: 40, height: 20)
    let stage = try point(at: word, controller)
    guard let card = stage.paper else { throw Stop.noTarget }
    controller.render(
      try added(bubble("a", "top", CGRect(x: 500, y: card.minY - 2, width: 40, height: 16))),
      context: context)
    guard let near = controller.papers.last, near.tail != nil, card.minY - near.box.maxY < 16 else {
      throw Stop.noTarget
    }
    stage.slide(to: word.offsetBy(dx: 0, dy: 3))
    try require(stage.paper == card.offsetBy(dx: 0, dy: 3))
  }

  /// Something new comes where the card is.
  @MainActor private static func newcomers(
    _ controller: OverlayController, _ look: (String, Int, CGRect) -> Void
  ) throws {
    let context = AnchorResolutionContext(screenFrame: free, display: laptop)
    let word = CGRect(x: 500, y: 400, width: 40, height: 20)
    // An answer opens: the card steps aside, and pointing goes on.
    controller.render(try scene(pointing), context: context)
    var stage = try point(at: word, controller)
    guard let answer = stage.paper else { throw Stop.noTarget }
    controller.makeRoom(for: answer)
    guard let aside = stage.paper else { throw Stop.noTarget }
    try require(controller.activeIDs == ["p"] && !OverlaySeats.covers(aside, answer))
    try require(stage.card?.tail != nil)
    controller.makeRoom(for: answer)
    try require(stage.paper == aside)
    // Over the tail of a note it takes only the tail, and over its words that note goes.
    controller.render(try scene(bubble("a", "top", CGRect(x: 500, y: 386, width: 40, height: 20))), context: context)
    guard let note = controller.papers.first, let tail = note.tail else { throw Stop.noTarget }
    controller.makeRoom(for: tail.offsetBy(dx: 0, dy: 4))
    try require(controller.papers.first?.box == note.box && controller.papers.first?.tail == nil)
    try require(drawn(controller).first?.shape.boundingBoxOfPath.maxY ?? .infinity <= note.box.maxY)
    controller.makeRoom(for: note.box)
    try require(controller.papers.isEmpty)

    // Saga's own bar opens over it, and closes. The same check runs while somebody points.
    controller.render(try scene(pointing), context: context)
    stage = try point(at: word, controller)
    controller.inTheWay = { [CGRect(x: 0, y: 0, width: 1512, height: 600)] }
    stage.stepAside()
    try require(stage.paper.map { $0.minY >= 600 } == true && stage.card?.tail == nil)
    stage.comeBack()
    try require(stage.card?.tail == nil)
    controller.inTheWay = { [] }
    stage.comeBack()
    try require(stage.card?.tail != nil)

    // Between others with hardly any room the card still fits, without its tail. On a full screen it
    // waits out of sight, and comes back beside its word.
    guard let size = stage.paper?.size else { throw Stop.noTarget }
    let slot = CGRect(x: 470, y: 440, width: size.width + 6, height: size.height + 6)
    controller.inTheWay = {
      [
        CGRect(x: 0, y: 0, width: 1512, height: slot.minY), CGRect(x: 0, y: slot.maxY, width: 1512, height: 982),
        CGRect(x: 0, y: 0, width: slot.minX, height: 982), CGRect(x: slot.maxX, y: 0, width: 1512, height: 982),
      ]
    }
    stage.slide(to: word)
    try require(stage.paper.map(slot.contains) == true && stage.card?.tail == nil)
    controller.inTheWay = { [laptop] }
    stage.slide(to: word)
    try require(stage.paper == nil && stage.card?.isHidden == true && controller.papers.isEmpty && stage.isCircling)
    controller.inTheWay = { [] }
    stage.comeBack()
    look("after a full screen", 1, free)
    try require(stage.card?.tail != nil)

    // A character on somebody's face goes past the card and its tail.
    try withDoodles { _ in
      let guest = try scene(
        #"{"kind":"sketch","id":"guest","name":"frog","anchor":{"kind":"face","fallbackRect":{"x":0.05,"y":0.5,"width":0.07,"height":0.1}}}"#,
        pointing)
      controller.render(guest, context: context)
      stage = try point(at: word, controller)
      var met = 0
      for y in [330.0, 380, 430, 480, 520] {
        for x in stride(from: 100.0, through: 1000, by: 40) {
          let before = stage.paper
          controller.follow("guest", to: CGRect(x: x, y: y, width: 90, height: 90), within: free)
          look("a character at \(x), \(y)", 1, free)
          guard let paper = stage.paper else { throw Stop.noTarget }
          met += paper != before || controller.characters.isEmpty ? 1 : 0
          guard let body = controller.characters["guest"] else { continue }
          for part in [paper, stage.card?.tail?.box(on: paper)] {
            if let part, OverlaySeats.covers(part, body) {
              fatalError("The character at \(body) is on the card at \(paper)")
            }
          }
        }
      }
      try require(met > 0)

      // It comes under the card, just high enough for the tail. The card turns, and both are there.
      controller.render(guest, context: context)
      stage = try point(at: word, controller)
      @MainActor func lead(to face: CGRect) throws -> CGRect {
        for _ in 0..<30 { controller.follow("guest", to: face, within: free) }
        guard let body = controller.characters["guest"] else { throw Stop.noTarget }
        return body
      }
      let far = CGRect(x: 100, y: 500, width: 90, height: 90)
      let start = try lead(to: far)
      guard let above = stage.paper, let tail = stage.card?.tail?.box(on: above) else { throw Stop.noTarget }
      let under = far.offsetBy(dx: tail.midX - start.midX, dy: above.maxY + 4 - start.minY)
      _ = try lead(to: under.offsetBy(dx: -300, dy: 0))
      try require(stage.paper == above)
      let body = try lead(to: under)
      guard let turned = stage.paper, let its = stage.card?.tail?.box(on: turned) else { throw Stop.noTarget }
      try require(OverlaySeats.covers(tail, body) && !OverlaySeats.covers(above, body))
      try require(!OverlaySeats.covers(turned, body) && !OverlaySeats.covers(its, body))
    }
  }

  /// Every kind of note with somebody pointing among them, before or after they came.
  @MainActor private static func amongMany(
    _ controller: OverlayController, _ look: (String, Int, CGRect) -> Void
  ) throws {
    let context = AnchorResolutionContext(screenFrame: free, display: laptop)
    var seed: UInt64 = 20_261_224
    func random(_ range: ClosedRange<Double>) -> Double {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      let part = Double(seed >> 33) / Double(UInt32.max >> 1)
      return range.lowerBound + part * (range.upperBound - range.lowerBound)
    }
    for round in 0..<32 {
      let count = [2, 4, 7, 12][round % 4]
      let (cx, cy) = (random(80...1100), random(60...700))
      func near(_ width: Double, _ height: Double) -> CGRect {
        CGRect(x: cx + random(0...260), y: cy + random(0...160), width: width, height: height)
      }
      let notes = (0..<count).map { i -> String in
        let (target, side) = (near(random(20...90), random(2...30)), sides[Int(random(0...3.99))])
        return i % 3 < 2
          ? bubble("n\(i)", side, target)
          : #"{"kind":"callout","id":"n\#(i)","step":1,"title":"Step","body":"This is where it goes.","anchor":\#(at(target))}"#
      }.joined(separator: ",")
      controller.render(try scene(round % 2 == 0 ? notes : pointing), context: context)
      if round % 2 == 0 { controller.render(try added(pointing), context: context) }
      var word = near(40, 16)
      let stage = try point(at: word, controller)
      if round % 2 == 1 { controller.render(try added(notes), context: context) }
      look("round \(round)", count + 1, free)
      for _ in 0..<8 {
        word = word.offsetBy(dx: 0, dy: random(-24...24))
        stage.slide(to: word)
        look("round \(round), scrolled", count + 1, free)
        _ = controller.updateBubble(id: "n0", text: String(repeating: "word ", count: Int(random(1...40))))
        look("round \(round), a note that grows", count + 1, free)
      }
    }
  }

  /// On the way to the next word the card never goes over another note either.
  @MainActor private static func gliding() throws {
    let area = CGRect(x: 0, y: 0, width: 1000, height: 600)
    let panel = NSPanel(
      contentRect: area.offsetBy(dx: -9_000, dy: -9_000), styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    panel.alphaValue = 0
    defer { panel.orderOut(nil) }
    let stage = PointStage(area: area, still: false)
    panel.contentView = stage
    panel.orderFrontRegardless()
    try require(panel.isVisible)
    var isGliding: Bool { stage.card?.layer?.animation(forKey: "position") != nil }
    func glides(to x: CGFloat) throws -> Bool {
      let word = CGRect(x: x, y: 300, width: 40, height: 20)
      stage.circle(word, near: word)
      stage.say("Shrimp sandwich", about: nil)
      guard let paper = stage.paper else { throw Stop.noTarget }
      try require(stage.card?.tail != nil && stage.taken().cards.allSatisfy { !OverlaySeats.covers($0, paper) })
      return isGliding
    }
    let note = CGRect(x: 420, y: 200, width: 60, height: 80)
    _ = try glides(to: 200)
    try require(try glides(to: 700))
    stage.taken = { .init(cards: [note]) }
    try require(!(try glides(to: 200)))
    try require(try glides(to: 260))
    // The note comes when the card is on its way already.
    stage.taken = { .init() }
    try require(try glides(to: 700))
    stage.stepAside()
    try require(isGliding)
    let paper = stage.paper
    stage.taken = { .init(cards: [note]) }
    stage.stepAside()
    try require(!isGliding && stage.paper == paper)
    panel.orderOut(nil)

    // The same with a note that Saga draws at that moment.
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    controller.render(try scene(pointing), context: AnchorResolutionContext(screenFrame: free, display: laptop))
    if let window = controller.pointTracker(for: "p")?.stage.window,
      !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    {
      window.alphaValue = 0
      window.setFrameOrigin(CGPoint(x: -9_000, y: -9_000))
      window.orderFrontRegardless()
      defer { window.orderOut(nil) }
      _ = try point(at: CGRect(x: 200, y: 500, width: 40, height: 20), controller)
      let moving = try point(at: CGRect(x: 900, y: 500, width: 40, height: 20), controller)
      let there = moving.paper
      var glides: Bool { moving.card?.layer?.animation(forKey: "position") != nil }
      try require(glides)
      controller.render(
        try added(bubble("a", "top", CGRect(x: 560, y: 480, width: 40, height: 20))),
        context: AnchorResolutionContext(screenFrame: free, display: laptop))
      try require(!glides && moving.paper == there)

      // The same with a caption, an answer and a question of a call, which are drawn elsewhere.
      for kind in ["caption", "answer", "question"] {
        guard let screen = kind == "caption" ? free : VisionAnchors.screens.first?.usable else { continue }
        controller.clear(wipe: false)
        let stage = CallStage(screen)
        defer { stage.clear() }
        stage.calls.stayOff(controller, questions: [stage.language.seat]) { [] }
        let bar = CGRect(x: screen.midX - 110, y: screen.minY, width: 220, height: 34)
        stage.calls.card.bar = { flip(bar) }
        controller.render(try scene(pointing), context: stage.context)
        guard let window = controller.pointTracker(for: "p")?.stage.window else { throw Stop.noTarget }
        window.alphaValue = 0
        window.setFrameOrigin(CGPoint(x: -9_000, y: -9_000))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        // The card glides from one side to the other, over the middle where they come.
        let y = kind == "caption" ? 500 : screen.minY + 150
        _ = try point(at: CGRect(x: screen.midX - 560, y: y, width: 40, height: 20), controller)
        let moving = try point(at: CGRect(x: screen.midX + 520, y: y, width: 40, height: 20), controller)
        let there = moving.paper
        var glides: Bool { moving.card?.layer?.animation(forKey: "position") != nil }
        try require(glides)
        switch kind {
        case "answer": stage.calls.card.show("They want the slides by Friday.")
        case "question": stage.ask(.language, under: bar)
        default:
          stage.say(1, two: true)
          stage.calls.screen.move(to: .face(CGRect(x: screen.midX - 50, y: 340, width: 100, height: 100)), on: free)
        }
        try require(!glides && moving.paper == there)
      }
    }

    // Pointing goes on on a real screen: the card stays out of its menu bar.
    for screen in VisionAnchors.screens where screen.usable.minY > screen.frame.minY {
      let away = PointStage(area: CGRect(x: 90_000, y: 0, width: 100, height: 100), still: true)
      panel.contentView = away
      @MainActor func say(_ y: CGFloat) throws -> CGRect {
        let word = CGRect(x: screen.frame.midX, y: y, width: 40, height: 16)
        away.circle(word, near: word)
        away.say("Shrimp sandwich", about: "Räksmörgås")
        guard let paper = away.paper else { throw Stop.noTarget }
        return paper
      }
      // The word is so high that a card above it would be in the menu bar.
      let (y, room) = (screen.frame.midY, screen.usable)
      let paper = try say(y)
      try require(away.area == screen.frame && paper.maxY < y)
      try require(room.contains(try say(y - (paper.minY - screen.frame.minY - 12))))
    }
  }

  // MARK: During a call

  /// Everything that draws during a call, connected the way the app does it. Nothing of it is shown.
  @MainActor private final class CallStage {
    let notes = OverlayController(presentOnScreen: false)
    let captions = OverlayController(presentOnScreen: false)
    let answers = OverlayController(presentOnScreen: false)
    let calls: CallCaptions
    let language: CallCard
    let wasThat: WasThatYou
    var replies: [String?] = []
    let free: CGRect
    /// Saga's own bar and answers.
    var own: [CGRect] = []
    var faults: [String] = []

    init(_ free: CGRect, settle: TimeInterval = 0) {
      self.free = free
      language = CallCard(show: false, settle: settle)
      wasThat = WasThatYou(show: false, settle: settle)
      let defaults = UserDefaults.forTest()
      let (workspace, system) = (NotificationCenter(), NotificationCenter())
      calls = CallCaptions(
        settings: .forTest(defaults: defaults, vault: TestVault()), liveVoice: { false },
        microphone: CallGuard(
          look: { _ in Room(route: HearingRoute(kinds: [.head], devices: []), others: false) },
          watch: { _, _, _ in nil }),
        consent: CallConsent(defaults: defaults),
        screen: CaptionScreen(overlay: captions, hidden: { true }),
        card: CallAnswerCard(
          overlay: answers, hidden: { true },
          sleep: { SleepWatch(workspace: workspace, system: system, $0) },
          reading: { _ in .seconds(600) }))
      calls.stayOff(notes, questions: [language.seat, wasThat.seat]) { [unowned self] in own }
    }

    /// "What do they speak in Zoom?" and "Was that you?"
    enum Question: CaseIterable { case language, wasThat }

    func ask(_ question: Question, under bar: CGRect) {
      switch question {
      case .language:
        language.show(
          "What do they speak in Zoom?", languages: [CallLanguage("fr-FR"), CallLanguage("sv-SE")],
          buttons: [
            CallCard.Button(title: "Translate to English", main: true) { [unowned self] in replies.append($0?.name) },
            CallCard.Button(title: "Captions only") { _ in },
          ], under: flip(bar))
      case .wasThat:
        wasThat.ask(
          SpokenWords(text: "open my notes", span: nil), calls.microphone, under: flip(bar), invisibleOnShare: true
        ) { [unowned self] in replies.append($0?.text) }
      }
    }

    func seat(_ question: Question) -> QuestionSeat { question == .language ? language.seat : wasThat.seat }
    func place(_ question: Question) -> CGRect? { seat(question).place }
    var questions: [CGRect] { Question.allCases.compactMap(place) }

    /// The coral button.
    func press(_ question: Question) {
      let paper = seat(question).panel?.contentView
      ((paper as? CallCardPaper)?.buttons ?? (paper as? WasThatYouCard)?.buttons)?[0].performClick(nil)
    }

    func closeQuestions() {
      language.close()
      wasThat.close()
    }

    /// Notes all over the screen, below the bar.
    func fill() throws -> Int {
      for y in stride(from: free.minY + 80, to: free.maxY - 60, by: 120) {
        for x in stride(from: free.minX + 100, to: free.maxX - 60, by: 250) {
          let note = sticky("t\(Int(x))-\(Int(y))", CGRect(x: x, y: y, width: 10, height: 10))
          notes.render(try added(note), context: context)
        }
      }
      return notes.papers.count
    }

    var context: AnchorResolutionContext { AnchorResolutionContext(screenFrame: free, display: free) }
    var caption: CGRect? { captions.papers.first?.box }
    var captionsTail: CGRect? { captions.papers.first?.tail }
    var answer: CGRect? { answers.papers.first?.box }

    /// The speaker said this many words so far, in one language or in two.
    func say(_ count: Int, two: Bool) {
      func last(_ word: String, _ font: NSFont) -> String {
        let words = (0..<count).map { word + String($0) }.joined(separator: " ")
        return CaptionRoll.wrap(words, font: font, width: CaptionScreen.textWidth).suffix(CaptionRoll.shown)
          .joined(separator: "\n")
      }
      calls.screen.show(
        last("word", CaptionScreen.large), original: two ? last("mot", CaptionScreen.small) : nil)
    }

    func look(_ what: String) {
      let (solid, asked) = (own + notes.characters.values, questions)
      if let wrong = NativeChecks.fault(notes, captions, answers, solid: solid + asked, within: free) {
        faults.append("\(what): \(wrong)")
      }
      for (i, box) in asked.enumerated() {
        if let under = (solid + asked.dropFirst(i + 1)).first(where: { OverlaySeats.covers(box, $0) }) {
          faults.append("\(what): a question at \(box) is on \(under)")
        }
        if !free.contains(box) { faults.append("\(what): a question at \(box) leaves \(free)") }
      }
    }

    /// Lets the speaker talk on. Says how often the caption went to another place meanwhile: its first
    /// or its last line stays where it is when only the words change.
    func talk(_ what: String, two: Bool) -> Int {
      var hops = 0
      var before: CGRect?
      for count in stride(from: 1, through: 34, by: 3) {
        say(count, two: two)
        look("\(what), \(count) words")
        if let before, let now = caption,
          abs(now.minX - before.minX) > 1
            || (abs(now.minY - before.minY) > 1 && abs(now.maxY - before.maxY) > 1)
        {
          hops += 1
        }
        before = caption
      }
      return hops
    }

    func clear() {
      closeQuestions()
      for controller in [notes, captions, answers] { controller.clear(wipe: false) }
      own = []
    }

    /// The caption with only a word on it, where it goes when nothing is in its way.
    func usual(_ place: CaptionPlace, two: Bool = true) throws -> CGRect {
      clear()
      say(1, two: two)
      calls.screen.move(to: place, on: free)
      guard let caption else { throw Stop.noTarget }
      return caption
    }

    func done() throws {
      guard faults.isEmpty else {
        fatalError(faults.prefix(16).joined(separator: "\n") + "\n\(faults.count) in all")
      }
    }
  }

  private static let sides = ["top", "bottom", "left", "right"]

  private static func sticky(_ id: String, _ place: CGRect) -> String {
    #"{"kind":"sticky","id":"\#(id)","title":"Stay","body":"I do not move","anchor":\#(at(place))}"#
  }

  /// Captions and the answers of a call are notes as well. Nothing covers them, and they cover nothing.
  @MainActor static func callPlacementChecks() async throws {
    let second = CGRect(x: 1512, y: -74, width: 1920, height: 1056)
    for free in [free, second] {
      let stage = CallStage(free)
      defer { stage.clear() }
      try captionsAmongNotes(stage)
      try captionsMakeWay(stage)
      try movingFaces(stage)
      try fullScreens(stage)
      try callsInACrowd(stage)
      try stage.done()
    }
    // The answer goes under the bar, and that is on a real screen.
    guard let screen = VisionAnchors.screens.first else { return print("No screen, so no answers of a call") }
    let stage = CallStage(screen.usable)
    defer { stage.clear() }
    try answersOfACall(stage)
    try stage.done()
    // Something that nobody tells about comes over the answer. It looks for itself.
    stage.clear()
    stage.calls.card.show("They want the slides by Friday.")
    guard let answer = stage.answer else { throw Stop.noTarget }
    stage.own = [answer]
    for _ in 0..<40 where stage.answer == answer { try await Task.sleep(for: .milliseconds(50)) }
    stage.look("an answer that looks for itself")
    try require(stage.answer != nil && stage.answer != answer)
    try stage.done()
    stage.calls.card.close()
    try questionsOfACall(stage)
    try questionsInACrowd(stage)
    try stage.done()
    try await questionsKeepStill(screen.usable)
  }

  @MainActor private static func captionsAmongNotes(_ stage: CallStage) throws {
    let free = stage.free
    func face(_ x: CGFloat, _ y: CGFloat) -> CGRect {
      CGRect(x: free.minX + x, y: free.minY + y, width: 160, height: 190)
    }
    let window = CGRect(x: free.minX + 120, y: free.minY + 60, width: 1100, height: 760)
    let places: [(String, CaptionPlace)] = [
      ("under a face", .face(face(560, 200))), ("above a face", .face(face(560, 740))),
      ("in a window", .window(window)), ("on the screen", .screen),
    ]
    for (name, place) in places {
      for two in [false, true] {
        let usual = try stage.usual(place, two: two)
        let hops = stage.talk("\(name), alone", two: two)
        guard hops == 0, let tallest = stage.caption else { fatalError("\(name), alone: \(hops) hops") }
        try require(tallest.height > usual.height && tallest.width == usual.width)
        // Beside a face it has its tail, also when all the words are there.
        if case .face = place { try require(stage.captionsTail != nil) }
        // On a note, just above it and just below it.
        for (where_, y) in [("on", usual.minY), ("above", usual.minY - 60), ("below", usual.maxY + 6)] {
          let spot = CGRect(x: usual.midX - 20, y: y, width: 40, height: 30)
          for kind in [sticky("n", spot), bubble("n", "top", spot), bubble("n", "bottom", spot)] {
            let what = "\(name), \(two ? 2 : 1) languages, \(where_) a note"
            // The note is there first.
            stage.captions.clear(wipe: false)
            stage.notes.render(try scene(kind), context: stage.context)
            let note = stage.notes.papers.first?.box
            var hops = stage.talk(what, two: two)
            if hops > 0 { stage.faults.append("\(what): \(hops) hops") }
            if note != stage.notes.papers.first?.box { stage.faults.append("\(what): the note moved") }
            // The caption is there first, with only a word on it.
            stage.clear()
            stage.say(1, two: two)
            stage.notes.render(try scene(kind), context: stage.context)
            hops = stage.talk(what + " that came later", two: two)
            if hops > 0 { stage.faults.append("\(what) that came later: \(hops) hops") }
          }
        }
      }
    }
  }

  /// Things that can't go anywhere else come where the caption is, and leave again.
  @MainActor private static func captionsMakeWay(_ stage: CallStage) throws {
    let free = stage.free
    let face = CGRect(x: free.minX + 560, y: free.minY + 200, width: 160, height: 190)
    let place = CaptionPlace.face(face)
    // Saga's bar or an answer opens.
    var usual = try stage.usual(place)
    stage.own = [usual.insetBy(dx: 60, dy: -10)]
    stage.calls.makeWay()
    stage.look("the bar opens over a caption")
    guard let aside = stage.caption else { throw Stop.noTarget }
    try require(aside != usual)
    try require(stage.talk("beside the bar", two: true) == 0)
    // The same when only the call's window is looked at again, and nobody says that something came.
    usual = try stage.usual(place)
    stage.own = [usual]
    stage.calls.screen.move(to: place, on: free)
    stage.look("the caption looks for itself")
    try require(stage.caption != nil && stage.caption != usual)
    // Only its tail is covered: the words stay, and the tail goes.
    usual = try stage.usual(place)
    guard let tail = stage.captionsTail else { throw Stop.noTarget }
    stage.own = [tail.offsetBy(dx: 0, dy: -2)]
    stage.calls.makeWay()
    try require(stage.caption == usual && stage.captionsTail == nil)
    stage.own = []
    stage.calls.makeWay()
    try require(stage.caption == usual && stage.captionsTail == tail)

    // A note is in its place. When that goes, the caption is back under the face, also in the middle
    // of a sentence.
    stage.captions.clear(wipe: false)
    stage.notes.render(try scene(sticky("n", usual)), context: stage.context)
    stage.say(1, two: true)
    guard let near = stage.caption else { throw Stop.noTarget }
    try require(near != usual && hypot(near.midX - usual.midX, near.midY - usual.midY) < 200)
    stage.notes.clear(wipe: false)
    stage.say(1, two: true)
    try require(stage.caption == usual)

    // The Mac moved the caption's window, like when a screen comes or goes.
    if let window = stage.captions.activePanels.first {
      let place = window.frame
      window.setFrameOrigin(CGPoint(x: place.minX + 300, y: place.minY - 40))
      stage.calls.makeWay()
      try require(window.frame == place)
    }

    // The face comes down to where the caption is, with a note under it. The caption doesn't stay on it.
    _ = try stage.usual(place)
    let lower = face.offsetBy(dx: 0, dy: 100)
    stage.own = [CGRect(x: lower.minX, y: lower.maxY + 14, width: 160, height: 90)]
    stage.calls.screen.move(to: .face(lower), on: free)
    stage.look("a face comes to its caption")
    try require(stage.caption.map { !OverlaySeats.covers($0, lower) } == true)

    // The Dock comes back while the caption is in another place than its own.
    usual = try stage.usual(.screen)
    stage.own = [usual]
    stage.calls.makeWay()
    guard let up = stage.caption else { throw Stop.noTarget }
    let less = CGRect(x: free.minX, y: up.minY + 20, width: free.width, height: free.maxY - up.minY - 20)
    stage.calls.screen.move(to: .screen, on: less)
    guard let moved = stage.caption else { throw Stop.noTarget }
    try require(up != usual && less.contains(moved) && !OverlaySeats.covers(moved, usual))

    // Somebody points at a word, before the caption comes and after.
    usual = try stage.usual(place)
    let word = CGRect(x: usual.midX - 20, y: usual.maxY + 6, width: 40, height: 20)
    for captionFirst in [true, false] {
      stage.clear()
      if captionFirst { stage.say(1, two: true) }
      stage.notes.render(try scene(pointing), context: stage.context)
      let pointer = try point(at: word, stage.notes)
      try require(pointer.paper != nil)
      let hops = stage.talk("pointing, caption first \(captionFirst)", two: true)
      if hops > 0 { stage.faults.append("pointing: \(hops) hops") }
      var places = [stage.caption]
      for step in 1...20 {
        pointer.slide(to: word.offsetBy(dx: 0, dy: CGFloat(step) * -9))
        stage.calls.makeWay()
        stage.look("scrolling a word under a caption, step \(step)")
        if stage.caption != places.last { places.append(stage.caption) }
      }
      // The answer goes around a caption that was there first. And when it has scrolled away, a caption
      // that came later goes under the face after all.
      try require(places.count == (captionFirst ? 1 : 2) && !places.contains(nil))
    }

    // A list that belongs to a window comes back to its place several times a second. The caption goes
    // around it once, and then neither of the two moves.
    stage.clear()
    let window = CGRect(x: free.minX + 100, y: free.minY + 40, width: 900, height: 700)
    let state = TrackedWindowState(
      windowID: 77, bounds: window, ownerPID: 1, bundleIdentifier: nil, layer: 0, isOnScreen: true,
      isFrontmostApp: true, alpha: 1)
    stage.notes.render(
      try scene(
        #"{"kind":"sticky","id":"s","windowId":77,"title":"Stay","body":"I belong to this window","anchor":{"kind":"window","windowId":77,"placement":"topRight"}}"#
      ), context: stage.context)
    stage.notes.syncTrackedStickies { _ in state }
    guard let list = stage.notes.papers.first?.box else { throw Stop.noTarget }
    let above = CGRect(x: list.midX - 60, y: list.minY - 130, width: 120, height: 120)
    stage.say(1, two: true)
    stage.calls.screen.move(to: .face(above), on: free)
    let settled = stage.caption
    try require(settled != nil)
    for _ in 0..<6 {
      stage.notes.syncTrackedStickies { _ in state }
      stage.calls.screen.move(to: .face(above), on: free)
      try require(stage.notes.papers.first?.box == list && stage.caption == settled)
    }
    stage.look("a caption and a list of a window")
    // Another app is in front: the list is hidden and takes no room, and nothing removes it unseen.
    // When it is back, the caption was there first.
    stage.notes.syncTrackedStickies { _ in nil }
    stage.calls.makeWay()
    guard let alone = stage.caption else { throw Stop.noTarget }
    try require(alone != settled && OverlaySeats.covers(alone, list))
    stage.notes.makeRoom(for: alone)
    stage.notes.syncTrackedStickies { _ in state }
    stage.calls.makeWay()
    try require(stage.caption == alone && stage.notes.papers.count == 1)
    stage.look("a list of a window is back")

    // A character stands on the caption, and walks past it with a face.
    try withDoodles { _ in
      usual = try stage.usual(place)
      let guest = try scene(
        #"{"kind":"sketch","id":"guest","name":"frog","anchor":{"kind":"face","fallbackRect":{"x":0.4,"y":0.5,"width":0.07,"height":0.1}}}"#)
      stage.notes.render(guest, context: stage.context)
      stage.look("a character comes")
      var met = 0
      for y in [360.0, 420, 480] {
        for x in stride(from: 300.0, through: 1000, by: 35) {
          let before = stage.caption
          stage.notes.follow(
            "guest", to: CGRect(x: free.minX + x, y: free.minY + y, width: 90, height: 90), within: free)
          stage.look("a character at \(x), \(y)")
          met += stage.caption == before ? 0 : 1
        }
      }
      try require(met > 0 && stage.notes.characters.count == 1)
      stage.notes.clear(wipe: false)
      stage.calls.makeWay()
      try require(stage.caption == usual)
    }
  }

  /// The caption goes along with a face, around everything that stays where it is.
  @MainActor private static func movingFaces(_ stage: CallStage) throws {
    let free = stage.free
    for two in [false, true] {
      stage.clear()
      stage.notes.render(
        try scene(
          sticky("a", CGRect(x: free.minX + 420, y: free.minY + 420, width: 200, height: 90)),
          bubble("b", "bottom", CGRect(x: free.minX + 900, y: free.minY + 380, width: 60, height: 20)),
          bubble("c", "top", CGRect(x: free.minX + 700, y: free.minY + 640, width: 60, height: 20))),
        context: stage.context)
      let notes = stage.notes.papers.map(\.box)
      var hops = 0
      var last: CGRect?
      var count = 0
      for y in stride(from: 40.0, through: 640, by: 60) {
        for x in stride(from: 120.0, through: 1100, by: 28) {
          count = count % 30 + 1
          let face = CGRect(x: free.minX + x, y: free.minY + y, width: 150, height: 170)
          stage.calls.screen.move(to: .face(face), on: free)
          stage.say(count, two: two)
          stage.look("a face at \(x), \(y)")
          guard let now = stage.caption else { throw Stop.noTarget }
          if OverlaySeats.covers(now, face) { stage.faults.append("a face at \(x), \(y) is under \(now)") }
          // Further than the face went: around a note, or back.
          if x > 120, let last, abs(now.midX - last.midX) > 60 { hops += 1 }
          last = now
        }
      }
      try require(stage.notes.papers.map(\.box) == notes)
      // Eleven rows with three notes in them.
      guard hops <= 44 else { fatalError("A caption with a moving face: \(hops) hops") }
      // A face that trembles at the edge of a note doesn't make the caption jump.
      for x in stride(from: 300.0, through: 760, by: 20) {
        var places = Set<CGFloat>()
        for step in 0..<12 {
          let face = CGRect(x: free.minX + x + (step % 2 == 0 ? 0 : 24), y: free.minY + 230, width: 150, height: 170)
          stage.calls.screen.move(to: .face(face), on: free)
          stage.look("a face that trembles at \(x)")
          if step > 1, let caption = stage.caption { places.insert(caption.midX) }
        }
        guard (places.max() ?? 0) - (places.min() ?? 0) <= 60 else {
          fatalError("A face that trembles at \(x) makes the caption jump between \(places)")
        }
      }
    }
  }

  @MainActor private static func fullScreens(_ stage: CallStage) throws {
    let free = stage.free
    let usual = try stage.usual(.screen)
    // Nothing is free: the caption waits out of sight, also one that is new. Then it comes back.
    for new in [false, true] {
      if new { stage.captions.clear(wipe: false) }
      stage.own = [free]
      stage.say(2, two: true)
      stage.calls.makeWay()
      try require(stage.caption == nil && stage.calls.screen.isShown && stage.calls.taken.all.isEmpty)
      stage.own = []
      stage.calls.makeWay()
      try require(stage.caption == usual)
      stage.look("after a full screen")
    }
    // Lines that are taller than expected: the caption keeps that much room from then on.
    stage.clear()
    stage.calls.screen.show("Hello", original: nil)
    let small = stage.calls.taken.cards.first?.height ?? 0
    stage.calls.screen.show("One\nTwo\nThree\nFour", original: nil)
    guard let tall = stage.caption, tall.height > small else { throw Stop.noTarget }
    stage.calls.screen.show("Hello", original: nil)
    try require(stage.calls.taken.cards == [tall] && stage.caption?.maxY == tall.maxY)
    // Room for one line only: that is better than no caption.
    let slot = CGRect(x: free.minX + 300, y: free.minY + 400, width: 500, height: usual.height + 6)
    stage.own = [
      CGRect(x: free.minX, y: free.minY, width: free.width, height: slot.minY - free.minY),
      CGRect(x: free.minX, y: slot.maxY, width: free.width, height: free.maxY - slot.maxY),
      CGRect(x: free.minX, y: free.minY, width: slot.minX - free.minX, height: free.height),
      CGRect(x: slot.maxX, y: free.minY, width: free.maxX - slot.maxX, height: free.height),
    ]
    stage.calls.makeWay()
    try require(stage.caption.map(slot.contains) == true)
    stage.look("a caption with hardly any room")
    // Two free strips, and neither has room for all the lines. The caption goes where it can grow most,
    // and not to the closest and then away from there with the next word.
    stage.clear()
    stage.say(1, two: true)
    guard let first = stage.caption?.height, let most = stage.calls.taken.cards.first?.height else {
      throw Stop.noTarget
    }
    let (high, low) = (free.minY + 200, free.maxY - first - 60)
    let (roomy, tight) = (most - 6, first + 4)
    stage.own = [
      CGRect(x: free.minX, y: free.minY, width: free.width, height: high - free.minY),
      CGRect(x: free.minX, y: high + roomy, width: free.width, height: low - high - roomy),
      CGRect(x: free.minX, y: low + tight, width: free.width, height: free.maxY - low - tight),
    ]
    for new in [false, true] {
      if new { stage.captions.clear(wipe: false) } else { stage.calls.makeWay() }
      // It belongs at the bottom of the screen, so the words grow up from an edge that stays.
      var edges = Set<CGFloat>()
      for count in 1...30 {
        stage.say(count, two: true)
        stage.look("a caption in a strip, word \(count)")
        if let caption = stage.caption { edges.insert(caption.maxY) }
      }
      try require(most > first + 12 && edges.count == 1 && edges.first.map { $0 > high && $0 <= high + roomy } == true)
    }
  }

  /// All kinds of notes around a caption, while the speaker talks and moves, notes grow and the page
  /// scrolls. When nothing changes any more, nothing moves any more.
  @MainActor private static func callsInACrowd(_ stage: CallStage) throws {
    let free = stage.free
    var seed: UInt64 = 20_261_223
    func random(_ range: ClosedRange<Double>) -> Double {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return range.lowerBound + Double(seed >> 33) / Double(UInt32.max >> 1) * (range.upperBound - range.lowerBound)
    }
    for round in 0..<24 {
      stage.clear()
      let count = [2, 4, 6, 9][round % 4]
      let (cx, cy) = (random(80...900), random(80...600))
      func near(_ width: Double, _ height: Double) -> CGRect {
        CGRect(
          x: free.minX + cx + random(0...360), y: free.minY + cy + random(0...220), width: width, height: height)
      }
      let notes = (0..<count).map { i -> String in
        let (target, side) = (near(random(20...90), random(2...30)), sides[Int(random(0...3.99))])
        return i % 3 < 2
          ? bubble("n\(i)", side, target)
          : #"{"kind":"callout","id":"n\#(i)","step":1,"title":"Step","body":"This is where it goes.","anchor":\#(at(target))}"#
      }.joined(separator: ",")
      var face = near(130, 150)
      let captionFirst = round % 2 == 0
      if captionFirst {
        stage.say(1, two: true)
        stage.calls.screen.move(to: .face(face), on: free)
      }
      stage.notes.render(try scene(notes + "," + pointing), context: stage.context)
      var word = near(40, 16)
      let pointer = try point(at: word, stage.notes)
      for step in 0..<10 {
        let what = "round \(round), step \(step)"
        stage.say(1 + step * 3, two: true)
        stage.look(what + ", words")
        face = face.offsetBy(dx: random(-30...30), dy: random(-20...20))
        stage.calls.screen.move(to: .face(face), on: free)
        stage.look(what + ", the face")
        _ = stage.notes.updateBubble(id: "n0", text: String(repeating: "word ", count: Int(random(1...30))))
        stage.look(what + ", a note that grows")
        word = word.offsetBy(dx: 0, dy: random(-24...24))
        pointer.slide(to: word)
        stage.calls.makeWay()
        stage.look(what + ", scrolled")
      }
      stage.calls.makeWay()
      pointer.comeBack()
      let still = (stage.notes.papers.map(\.box), stage.caption)
      for _ in 0..<5 {
        stage.calls.makeWay()
        pointer.stepAside()
        pointer.comeBack()
        guard stage.notes.papers.map(\.box) == still.0, stage.caption == still.1 else {
          fatalError("Round \(round): the notes and the caption keep pushing each other away")
        }
      }
    }
  }

  @MainActor private static func answersOfACall(_ stage: CallStage) throws {
    let free = stage.free
    let bar = CGRect(x: free.midX - 110, y: free.minY, width: 220, height: 34)
    let open = CGRect(x: free.midX - 170, y: free.minY, width: 340, height: 64)
    stage.calls.card.bar = { flip(bar) }
    let long = String(repeating: "They want the slides by Friday. ", count: 9)
    func ask() throws -> CGRect {
      stage.calls.card.wait()
      stage.look("an answer that is on its way")
      stage.calls.card.show(long)
      stage.look("an answer")
      guard let answer = stage.answer else { throw Stop.noTarget }
      return answer
    }
    let usual = try ask()
    try require(abs(usual.midX - bar.midX) < 2 && usual.minY - bar.maxY < 30)
    let spot = CGRect(x: usual.midX - 20, y: usual.midY - 10, width: 40, height: 20)
    // Notes that are there stay, and the answer goes beside them.
    for kind in [sticky("n", spot), bubble("n", "bottom", spot), pointing] {
      stage.clear()
      stage.notes.render(try scene(kind), context: stage.context)
      if kind == pointing { _ = try point(at: spot, stage.notes) }
      let there = stage.notes.papers.map(\.box)
      let answer = try ask()
      try require(there.count == 1 && stage.notes.papers.map(\.box) == there && answer != usual)
      // Somebody is reading it, so it doesn't go back under the bar when the note leaves.
      stage.notes.clear(wipe: false)
      stage.calls.makeWay()
      try require(stage.answer == answer)
      // A note that comes later keeps off it.
      stage.notes.render(
        try scene(sticky("n", CGRect(x: answer.midX, y: answer.midY, width: 40, height: 20))), context: stage.context)
      try require(stage.answer == answer && stage.notes.papers.count == 1)
      stage.look("a note after the answer")
    }
    // Something that only comes close doesn't move it either.
    stage.clear()
    let read = try ask()
    stage.own = [CGRect(x: read.minX, y: read.maxY + 5, width: 200, height: 50)]
    stage.calls.makeWay()
    try require(stage.answer == read)
    // Its screen is gone.
    try require(stage.answers.rests("call-answer", on: [free]))
    try require(!stage.answers.rests("call-answer", on: [free.offsetBy(dx: free.width, dy: 0)]))

    // Saga's own bar with room to open, and another answer under it.
    stage.clear()
    stage.own = [open]
    let under = try ask()
    stage.own = [open, under]
    stage.calls.makeWay()
    stage.look("an answer opens over the answer of a call")
    try require(stage.answer != nil && stage.answer != under)
    _ = try ask()

    // A caption that is there stays too, and one that comes goes around the answer.
    for captionFirst in [true, false] {
      stage.clear()
      let face = CGRect(x: usual.midX - 60, y: max(free.minY, usual.minY - 150), width: 120, height: 120)
      if captionFirst {
        stage.say(1, two: true)
        stage.calls.screen.move(to: .face(face), on: free)
      }
      let before = stage.caption
      let answer = try ask()
      if !captionFirst {
        stage.say(1, two: true)
        stage.calls.screen.move(to: .face(face), on: free)
      }
      let hops = stage.talk("a caption and an answer", two: true)
      if hops > 0 { stage.faults.append("a caption and an answer: \(hops) hops") }
      try require(stage.answer == answer && stage.caption != nil && (before == nil || stage.caption?.minX == before?.minX))
    }

    // A character comes where the answer is.
    try withDoodles { _ in
      stage.clear()
      let answer = try ask()
      stage.notes.render(
        try scene(#"{"kind":"sketch","id":"guest","name":"frog","anchor":\#(at(CGRect(x: answer.midX, y: answer.midY, width: 60, height: 60)))}"#),
        context: stage.context)
      try require(stage.notes.characters.count == 1 && stage.answer != nil && stage.answer != answer)
      stage.look("a character comes where the answer is")
    }

    // Notes all over the screen. The answer is the newest: it is shown, and only the notes under it go.
    stage.clear()
    let full = try stage.fill()
    _ = try ask()
    let left = stage.notes.papers.count
    guard full > 12, left < full, left > full / 2 else {
      fatalError("On a full screen \(left) of \(full) notes are left beside the answer")
    }
    stage.calls.card.close()
    try require(stage.answer == nil && stage.calls.taken.all.isEmpty)
    // The same with a character right under the bar. Notes go for an answer, a character doesn't.
    try withDoodles { _ in
      stage.clear()
      let guest = CGRect(x: usual.midX - 30, y: usual.midY - 30, width: 60, height: 60)
      stage.notes.render(
        try scene(#"{"kind":"sketch","id":"guest","name":"frog","anchor":\#(at(guest))}"#), context: stage.context)
      _ = try stage.fill()
      _ = try ask()
      try require(stage.notes.characters.count == 1)
    }
  }

  /// The two questions about a call hang under the bar. Each takes a free place when it opens, and
  /// whatever comes later goes around it, because it has buttons.
  @MainActor private static func questionsOfACall(_ stage: CallStage) throws {
    let free = stage.free
    let bar = CGRect(x: free.midX - 110, y: free.minY, width: 220, height: 34)
    let open = CGRect(x: free.midX - 170, y: free.minY, width: 340, height: 64)
    stage.calls.card.bar = { flip(bar) }
    for question in CallStage.Question.allCases {
      func ask(_ what: String) throws -> CGRect {
        stage.closeQuestions()
        stage.ask(question, under: bar)
        stage.look("\(question) opens, \(what)")
        guard let place = stage.place(question) else { throw Stop.noTarget }
        return place
      }
      stage.clear()
      let usual = try ask("alone")
      try require(abs(usual.midX - bar.midX) < 1 && (0...20).contains(usual.minY - bar.maxY))
      // At the bottom of the screen it goes above the bar.
      let low = CGRect(x: bar.minX, y: free.maxY - 40, width: 220, height: 34)
      stage.closeQuestions()
      stage.ask(question, under: low)
      try require(stage.place(question).map { $0.maxY < low.minY && $0.maxY > low.minY - 20 } == true)

      // The bar was on a screen that is gone.
      for (x, y) in [(0.0, 9_000.0), (0, -9_000), (9_000, 0)] {
        stage.closeQuestions()
        stage.ask(question, under: bar.offsetBy(dx: x, dy: y))
        guard let place = stage.place(question) else { throw Stop.noTarget }
        try require(VisionAnchors.screens.contains { $0.usable.contains(place) })
      }
      // A spotlight darkens the notes on the screen, and not the question.
      stage.notes.render(
        try scene(#"{"kind":"spotlight","id":"light","target":\#(at(low))}"#), context: stage.context)
      guard let light = stage.notes.panel(for: "light"), let panel = stage.seat(question).panel else {
        throw Stop.noTarget
      }
      try require(panel.level > light.level)

      let spot = CGRect(x: usual.midX - 20, y: usual.midY - 10, width: 40, height: 20)
      let step = #"{"kind":"callout","id":"n","step":1,"title":"Step","body":"Here.","anchor":\#(at(spot))}"#
      for kind in [sticky("n", spot), bubble("n", "bottom", spot), bubble("n", "top", spot), step, pointing] {
        // A note that is there stays, and the question opens beside it.
        stage.clear()
        stage.notes.render(try scene(kind), context: stage.context)
        if kind == pointing { _ = try point(at: spot, stage.notes) }
        let there = stage.notes.papers.map(\.box)
        let beside = try ask("a note is there")
        try require(there.count == 1 && stage.notes.papers.map(\.box) == there)
        // Somebody may be about to click, so it doesn't go back when the note leaves.
        stage.notes.clear(wipe: false)
        stage.calls.makeWay()
        try require(stage.place(question) == beside)
        // The note comes later.
        stage.clear()
        let first = try ask("alone")
        stage.notes.render(try scene(kind), context: stage.context)
        if kind == pointing {
          let pointer = try point(at: spot, stage.notes)
          for step in 1...12 {
            pointer.slide(to: spot.offsetBy(dx: 0, dy: CGFloat(step) * 9))
            stage.calls.makeWay()
            stage.look("\(question), scrolling a word under it, step \(step)")
          }
        }
        _ = stage.notes.updateBubble(id: "n", text: String(repeating: "word ", count: 30))
        stage.calls.makeWay()
        stage.look("\(question), a note comes later")
        try require(stage.place(question) == first && stage.notes.papers.count == 1)
      }

      // A caption and an answer, before the question and after it.
      let face = CGRect(x: usual.midX - 60, y: max(free.minY, usual.minY - 150), width: 120, height: 120)
      for questionFirst in [false, true] {
        stage.clear()
        var place = questionFirst ? try ask("alone") : nil
        stage.say(1, two: true)
        stage.calls.screen.move(to: .face(face), on: free)
        let caption = stage.caption
        if place == nil { place = try ask("a caption is there") }
        try require(caption != nil && stage.caption == caption)
        let hops = stage.talk("\(question) and a caption", two: true)
        if hops > 0 { stage.faults.append("\(question) and a caption: \(hops) hops") }
        try require(stage.place(question) == place)

        stage.clear()
        place = questionFirst ? try ask("alone") : nil
        stage.calls.card.show("They want the slides by Friday.")
        let answer = stage.answer
        if place == nil { place = try ask("an answer is there") }
        stage.calls.makeWay()
        stage.look("\(question) and an answer")
        try require(answer != nil && stage.answer == answer && stage.place(question) == place)
      }

      // Saga's bar opens, and an answer of its own comes under it. Those stay, so the question goes.
      stage.clear()
      var place = try ask("alone")
      stage.own = [open, CGRect(x: usual.minX, y: open.maxY, width: usual.width, height: 90)]
      stage.calls.makeWay()
      stage.look("\(question), Saga answers")
      try require(stage.place(question) != nil && stage.place(question) != place)
      // Something that only comes close doesn't move it.
      stage.clear()
      place = try ask("alone")
      stage.own = [CGRect(x: place.minX, y: place.maxY + 4, width: 200, height: 40)]
      stage.calls.makeWay()
      try require(stage.place(question) == place)
      // Its screen is gone.
      try require(stage.seat(question).rests(on: [free]))
      try require(!stage.seat(question).rests(on: [free.offsetBy(dx: free.width, dy: 0)]))

      try withDoodles { _ in
        // A character comes where it is: a character has to touch its thing. The question goes once.
        stage.clear()
        place = try ask("alone")
        let guest =
          #"{"kind":"sketch","id":"guest","name":"frog","anchor":{"kind":"face","fallbackRect":\#(part(of: free, place))}}"#
        stage.notes.render(try scene(guest), context: stage.context)
        stage.look("\(question), a character comes")
        guard let aside = stage.place(question) else { throw Stop.noTarget }
        try require(aside != place && stage.notes.characters.count == 1)
        // It walks along with a face. The buttons keep still, and it is out of sight behind them.
        var (behind, seen) = (0, 0)
        for x in stride(from: -440.0, through: 440, by: 20) {
          let face = CGRect(x: aside.midX + x - 45, y: aside.midY - 45, width: 90, height: 90)
          for _ in 0..<12 { stage.notes.follow("guest", to: face, within: free) }
          stage.calls.makeWay()
          stage.look("\(question), a character at \(x)")
          if stage.notes.characters.isEmpty { behind += 1 } else { seen += 1 }
        }
        guard stage.place(question) == aside, behind > 3, seen > 3, stage.notes.characters.count == 1 else {
          fatalError(
            "\(question): a character was behind it \(behind) times and beside it \(seen) times, it went from \(aside) to \(stage.questions)")
        }
        // One is there first.
        stage.clear()
        stage.notes.render(try scene(guest), context: stage.context)
        try require(try ask("a character is there") != place && stage.notes.characters.count == 1)
      }

      // Notes all over the screen. The question is shown, and only the notes under it go.
      stage.clear()
      let full = try stage.fill()
      _ = try ask("a full screen")
      let left = stage.notes.papers.count
      guard full > 12, left < full, left > full / 2 else {
        fatalError("On a full screen \(left) of \(full) notes are left beside the question")
      }
      // Also with a caption and an answer, which find another place or wait for one.
      stage.clear()
      stage.say(1, two: true)
      stage.calls.screen.move(to: .face(face), on: free)
      stage.calls.card.show("They want the slides by Friday.")
      _ = try stage.fill()
      _ = try ask("a full screen in a call")
      place = stage.place(question) ?? .null
      for _ in 0..<5 {
        stage.calls.makeWay()
        stage.look("\(question), a full screen in a call")
        try require(stage.place(question) == place)
      }
      // Nothing is free at all: it waits out of sight, and then it is there.
      stage.clear()
      _ = try ask("alone")
      stage.own = [free]
      stage.calls.makeWay()
      try require(stage.place(question) == nil && stage.calls.taken.all.isEmpty)
      stage.press(question)
      try require(stage.seat(question).panel != nil)
      stage.own = []
      stage.calls.makeWay()
      try require(stage.place(question) == usual)
    }

    // Both at once, in either order.
    for order in [CallStage.Question.allCases, CallStage.Question.allCases.reversed()] {
      stage.clear()
      for question in order { stage.ask(question, under: bar) }
      stage.look("both questions")
      let places = stage.questions
      stage.calls.makeWay()
      try require(places.count == 2 && stage.questions == places)
    }
    stage.clear()
    try require(stage.questions.isEmpty)
  }

  /// The questions among everything else that a call can bring, while notes grow and the page scrolls.
  @MainActor private static func questionsInACrowd(_ stage: CallStage) throws {
    let free = stage.free
    let bar = CGRect(x: free.midX - 110, y: free.minY, width: 220, height: 34)
    var seed: UInt64 = 20_261_224
    func random(_ range: ClosedRange<Double>) -> Double {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return range.lowerBound + Double(seed >> 33) / Double(UInt32.max >> 1) * (range.upperBound - range.lowerBound)
    }
    func near(_ width: Double, _ height: Double) -> CGRect {
      CGRect(x: bar.midX + random(-330...270), y: free.minY + random(60...330), width: width, height: height)
    }
    for round in 0..<24 {
      stage.clear()
      stage.own = [CGRect(x: free.midX - 170, y: free.minY, width: 340, height: 64)]
      let notes = (0..<[2, 4, 7][round % 3]).map { i in
        i % 3 < 2
          ? bubble("n\(i)", sides[Int(random(0...3.99))], near(random(20...90), random(2...30)))
          : sticky("n\(i)", near(40, 20))
      }.joined(separator: ",")
      var (word, face) = (near(40, 16), near(130, 150))
      let steps: [() throws -> Void] = [
        { stage.notes.render(try scene(notes + "," + pointing), context: stage.context) },
        { stage.ask(.language, under: bar) }, { stage.ask(.wasThat, under: bar) },
        { stage.say(1, two: true) }, { stage.calls.card.show("They want the slides by Friday.") },
      ]
      for i in steps.indices {
        try steps[(i + round) % steps.count]()
        stage.look("round \(round), step \(i)")
      }
      let pointer = try point(at: word, stage.notes)
      let places = stage.questions
      for step in 0..<10 {
        let what = "questions, round \(round), step \(step)"
        stage.say(1 + step * 3, two: true)
        face = face.offsetBy(dx: random(-30...30), dy: random(-20...20))
        stage.calls.screen.move(to: .face(face), on: free)
        stage.look(what + ", the face")
        _ = stage.notes.updateBubble(id: "n0", text: String(repeating: "word ", count: Int(random(1...30))))
        stage.look(what + ", a note that grows")
        word = word.offsetBy(dx: 0, dy: random(-24...24))
        pointer.slide(to: word)
        stage.calls.makeWay()
        stage.look(what + ", scrolled")
        try require(places.count == 2 && stage.questions == places)
      }
      stage.calls.makeWay()
      pointer.comeBack()
      let still = (stage.notes.papers.map(\.box), stage.caption, stage.answer)
      for _ in 0..<5 {
        stage.calls.makeWay()
        pointer.stepAside()
        guard stage.notes.papers.map(\.box) == still.0, stage.caption == still.1, stage.answer == still.2 else {
          fatalError("Round \(round): the notes and the questions keep pushing each other away")
        }
      }
    }
    stage.clear()
  }

  /// A click that was on its way when a question moved doesn't press the button that is there now. And a
  /// question looks for itself when nobody says that something came.
  @MainActor private static func questionsKeepStill(_ free: CGRect) async throws {
    let stage = CallStage(free, settle: 1)
    defer { stage.clear() }
    func ready(_ question: CallStage.Question) async throws {
      for _ in 0..<300 where !stage.seat(question).takesClicks { try await Task.sleep(for: .milliseconds(10)) }
      try require(stage.seat(question).takesClicks)
    }
    let bar = CGRect(x: free.midX - 110, y: free.minY, width: 220, height: 34)
    for (question, reply) in [(CallStage.Question.language, "French"), (.wasThat, "open my notes")] {
      stage.clear()
      stage.replies = []
      stage.ask(question, under: bar)
      guard let first = stage.place(question) else { throw Stop.noTarget }
      try await ready(question)
      let seat = stage.seat(question)
      guard let panel = seat.panel, let paper = panel.contentView else { throw Stop.noTarget }
      let probe = Pressed(frame: paper.bounds)
      func pressDown(at time: TimeInterval = 0) {
        NSEvent.mouseEvent(
          with: .leftMouseDown, location: NSPoint(x: 40, y: 40), modifierFlags: [], timestamp: time,
          windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ).map(panel.sendEvent)
      }
      // It is pressed in the moment it moves. Later would be too late on a Mac that is busy: once the
      // question has been still for a second, a click counts.
      var (there, hasty, early) = (NSRect.zero, TimeInterval(0), 0)
      let taken = seat.onTaken
      seat.onTaken = {
        taken?()
        seat.onTaken = taken
        stage.press(question)
        early = stage.replies.count
        // Nor does a button that goes down now and comes up later.
        paper.addSubview(probe)
        // Only a window that is on the screen gets mouse events. Nobody sees this one.
        there = panel.frame
        panel.alphaValue = 0
        panel.setFrameOrigin(CGPoint(x: -9_000, y: -9_000))
        panel.orderFrontRegardless()
        pressDown()
        hasty = ProcessInfo.processInfo.systemUptime
      }
      stage.own = [first]
      for _ in 0..<40 where stage.place(question) == first { try await Task.sleep(for: .milliseconds(10)) }
      stage.look("\(question) looks for itself")
      try require(stage.place(question) != nil && stage.place(question) != first)
      try require(hasty > 0 && early == 0 && stage.replies.isEmpty && probe.times == 0)
      try await ready(question)
      // It went down before the question was ready, and only got here now.
      pressDown(at: hasty)
      try require(probe.times == 0)
      pressDown()
      try require(probe.times == 1)
      probe.removeFromSuperview()
      panel.orderOut(nil)
      panel.setFrame(there, display: false)
      stage.press(question)
      try require(stage.replies == [reply] && stage.questions.isEmpty)
    }
    // A click on a card that is gone doesn't answer the question that took its place.
    stage.replies = []
    stage.ask(.language, under: bar)
    let old = stage.language.panel?.contentView as? CallCardPaper
    stage.ask(.language, under: bar)
    try await ready(.language)
    old?.buttons[0].performClick(nil)
    try require(old != nil && stage.replies.isEmpty && stage.place(.language) != nil)
    try stage.done()
  }

  private final class Pressed: NSView {
    var times = 0
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { times += 1 }
  }

  /// A place on the screen as a part of it.
  private static func part(of screen: CGRect, _ r: CGRect) -> String {
    let side = 90.0
    return #"{"x":\#((r.midX - side / 2 - screen.minX) / screen.width),"y":\#((r.midY - side / 2 - screen.minY) / screen.height),"width":\#(side / screen.width),"height":\#(side / screen.height)}"#
  }

  @MainActor private static func body(_ controller: OverlayController) throws -> CGRect {
    guard let panel = controller.panel(for: "d") else { throw Stop.noTarget }
    return flip(panel.frame).insetBy(dx: DoodleView.padding, dy: DoodleView.padding)
  }

  /// The face the Mac finds in two photos, and how far hair and beard really go.
  @MainActor private static func besideFaces() throws {
    let photos: [(face: CGRect, head: CGRect)] = [
      (CGRect(x: 417, y: 124, width: 230, height: 231), CGRect(x: 328, y: 35, width: 322, height: 468)),
      (CGRect(x: 415, y: 138, width: 141, height: 141), CGRect(x: 413, y: 72, width: 199, height: 230)),
    ]
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    for (face, head) in photos.map({ ($0.face.offsetBy(dx: 0, dy: 200), $0.head.offsetBy(dx: 0, dy: 200)) }) {
      let context = AnchorResolutionContext(screenFrame: free, injectedFaces: [face])
      func draw(_ name: String, _ place: String?) throws -> CGRect {
        let asked = place.map { #","placement":"\#($0)""# } ?? ""
        controller.render(
          try scene(#"{"kind":"sketch","id":"d","name":"\#(name)","anchor":{"kind":"face"\#(asked)}}"#),
          context: context)
        return try body(controller)
      }
      // A model that names the place under or on the face means the face, not the beard.
      for name in ["owl", "mouse", "dog", "snail"] {
        for place in [nil, "bottom", "center", "topRight", "left", "right"] {
          let box = try draw(name, place)
          try require(!box.intersects(head) && box.midY > head.minY && box.midY < head.maxY)
          try require(place != "right" || box.minX > head.maxX)
          try require(place == "right" || box.maxX < head.minX + 1)
        }
      }
      // Next to her is next to her, also when nobody said where. On her head only when asked.
      for (place, side) in [("left", -1.0), ("right", 1.0), (nil, -1.0), ("bottom", -1.0)] as [(String?, Double)] {
        let box = try draw("cat", place)
        try require(!box.intersects(head) && (box.midX - head.midX) * side > 0)
        try require(box.midY > head.minY && box.midY < head.maxY)
      }
      let on = try draw("cat", "top")
      try require(on.maxY < face.minY && on.maxY > head.minY - 30 && abs(on.midX - face.midX) < 2)
      // Eyes still go on the face itself.
      try require(abs(try draw("eyes", nil).midX - face.midX) < 1)

      // It stays just as far away while the face moves.
      for (name, place) in [("owl", nil), ("cat", nil), ("cat", "top")] as [(String, String?)] {
        let start = try draw(name, place)
        for _ in 0..<30 { controller.follow("d", to: face.offsetBy(dx: 60, dy: 40), within: free) }
        let end = try body(controller)
        try require(abs(end.minX - start.minX - 60) < 1.5 && abs(end.minY - start.minY - 40) < 1.5)
      }
    }
    // A small face right at the top: still beside it, a little lower.
    let high = CGRect(x: 700, y: 44, width: 40, height: 40)
    for (name, place) in [("owl", ""), ("cat", #","placement":"right""#)] {
      controller.render(
        try scene(#"{"kind":"sketch","id":"d","name":"\#(name)","anchor":{"kind":"face"\#(place)}}"#),
        context: AnchorResolutionContext(screenFrame: free, injectedFaces: [high]))
      let box = try body(controller)
      try require(!box.intersects(high) && (name == "owl" ? box.maxX < 700 : box.minX > 740))
    }
    // A face that moves to the edge gets the owl on its other side, and back again.
    controller.render(
      try scene(#"{"kind":"sketch","id":"d","name":"owl","anchor":{"kind":"face"}}"#),
      context: AnchorResolutionContext(
        screenFrame: free, injectedFaces: [CGRect(x: 700, y: 400, width: 120, height: 120)]))
    for x in [600.0, 300, 60, 20, 400, 1000, 1340, 1380, 700] {
      let face = CGRect(x: x, y: 400, width: 120, height: 120)
      for _ in 0..<30 { controller.follow("d", to: face, within: free) }
      try require(!(try body(controller).intersects(face.insetBy(dx: -20, dy: -20))))
    }
    // One that sits on the head goes beside it when the head reaches the top of the screen.
    controller.render(
      try scene(#"{"kind":"sketch","id":"d","name":"cat","anchor":{"kind":"face","placement":"top"}}"#),
      context: AnchorResolutionContext(
        screenFrame: free, injectedFaces: [CGRect(x: 700, y: 500, width: 120, height: 120)]))
    try require(try body(controller).maxY < 500)
    for y in [400.0, 200, 60, 40, 300] {
      let face = CGRect(x: 700, y: y, width: 120, height: 120)
      for _ in 0..<30 { controller.follow("d", to: face, within: free) }
      try require(!(try body(controller).intersects(face)))
    }
    // A close-up leaves little room: over some hair, not under the chin and not on the face.
    let small = CGRect(x: 0, y: 38, width: 1280, height: 986)
    let near = CGRect(x: 360, y: 40, width: 560, height: 480)
    for (place, left) in [("left", true), ("right", false)] {
      controller.render(
        try scene(#"{"kind":"sketch","id":"d","name":"owl","anchor":{"kind":"face","placement":"\#(place)"}}"#),
        context: AnchorResolutionContext(screenFrame: small, injectedFaces: [near]))
      let box = try body(controller)
      try require(!box.intersects(near) && box.midY < near.maxY && (box.midX < near.minX) == left)
    }
    // No room on the side that was asked for: the other side, not the head.
    let edge = AnchorResolutionContext(
      screenFrame: free, injectedFaces: [CGRect(x: 60, y: 400, width: 120, height: 120)])
    controller.render(
      try scene(#"{"kind":"sketch","id":"d","name":"cat","anchor":{"kind":"face","placement":"left"}}"#),
      context: edge)
    try require(try body(controller).minX > 220)
  }

  /// The hand the Mac finds in a photo of an open left hand.
  @MainActor private static func onPalms() throws {
    let palm = CGPoint(x: 541, y: 498)
    let hand = HandAnchorDetection(
      point: palm, bounds: CGRect(x: 310, y: 143, width: 375, height: 477), landmark: .palm,
      confidence: 0.7)
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    for landmark in ["anyTip", "thumbTip", "palm", "wrist"] {
      for (place, words) in [("top", ""), ("left", ""), ("top", #","caption":"High five!""#)] {
        let json =
          #"{"kind":"sketch","id":"d","name":"hand"\#(words),"anchor":{"kind":"hand","landmark":"\#(landmark)","handIndex":0,"placement":"\#(place)"}}"#
        let asked = try scene(json)
        guard case let .sketch(s)? = asked.primitives.first, case let .hand(found, index, _, _) = s.anchor
        else { throw Stop.model }
        try require(found == .palm && index == 0)
        try require(try OverlayScene.decode(from: JSONEncoder().encode(asked)) == asked)
        controller.render(
          asked, context: AnchorResolutionContext(screenFrame: free, injectedHands: [hand]))
        let start = try body(controller)
        try require(abs(start.midX - palm.x) < 1 && abs(start.midY - palm.y) < 1)
        for _ in 0..<30 {
          controller.follow(
            "d", to: CGRect(x: palm.x + 99, y: palm.y - 41, width: 2, height: 2), within: free)
        }
        let end = try body(controller)
        try require(abs(end.midX - palm.x - 100) < 1.5 && abs(end.midY - palm.y + 40) < 1.5)
      }
    }
    // At the edge of the screen as well, as far as all of it fits on the screen.
    controller.render(
      try scene(#"{"kind":"sketch","id":"d","name":"hand","anchor":{"kind":"hand"}}"#),
      context: AnchorResolutionContext(
        screenFrame: free,
        injectedHands: [
          HandAnchorDetection(
            point: CGPoint(x: 66, y: 400), bounds: CGRect(x: 0, y: 200, width: 160, height: 300),
            landmark: .palm, confidence: 0.8)
        ]))
    try require(abs(try body(controller).midX - 66) < 1)
    // Every other drawing keeps the part of the hand it was given.
    guard case let .sketch(cat)? = try scene(
      #"{"kind":"sketch","id":"d","name":"cat","anchor":{"kind":"hand","landmark":"indexTip","placement":"top"}}"#
    ).primitives.first, case let .hand(tip, _, _, place) = cat.anchor else { throw Stop.model }
    try require(tip == .indexTip && place == .top)
  }

  @MainActor private static func inTheMenuBar() throws {
    let external = (frame: CGRect(x: 1512, y: -98, width: 1920, height: 1080), bar: CGFloat(24))
    let dock = CGRect(x: 700, y: 916, width: 52, height: 52)
    var places: [(display: CGRect, free: CGRect, target: CGRect)] = []
    for (x, wide) in [(16.0, 18.0), (700, 24), (640, 160), (1470, 34)] {
      places.append((laptop, free, CGRect(x: x, y: 9, width: wide, height: 20)))
      places.append((
        external.frame,
        CGRect(x: 1512, y: -98 + external.bar, width: 1920, height: 1080 - external.bar),
        CGRect(x: 1512 + x, y: -98 + 4, width: wide, height: 16)
      ))
    }
    places.append((laptop, free, CGRect(x: 800, y: 9, width: 14, height: 4)))
    places.append((laptop, free, CGRect(x: 700, y: 2, width: 18, height: 8)))
    places.append((laptop, free, CGRect(x: 286, y: 0, width: 52, height: 33)))
    places.append((laptop, CGRect(x: 0, y: 38, width: 1512, height: 864), dock))
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    for (display, free, target) in places {
      try require(
        VisionAnchors.display(of: free, screens: [(display.offsetBy(dx: 9_000, dy: 0), .zero), (display, free)])
          == display)
      try require(VisionAnchors.display(of: free.insetBy(dx: 18, dy: 18), screens: [(display, free)]) == display)
      try require(VisionAnchors.display(of: free, screens: []) == free)
      let context = AnchorResolutionContext(screenFrame: free, display: display)
      for shape in ["circle", "roundedRect"] {
        for label in ["", #","label":"Click here""#] {
          controller.render(
            try scene(#"{"kind":"highlight","id":"d","target":\#(at(target)),"shape":"\#(shape)"\#(label)}"#),
            context: context)
          guard let view = controller.panel(for: "d")?.contentView as? HighlightOverlayView,
            let ink = view.strokes.first, let frame = controller.panel(for: "d").map({ flip($0.frame) })
          else { throw Stop.noTarget }
          try require(display.contains(frame))
          // All of the line is on the screen, its full width, and the target is inside it.
          let half = ink.width / 2
          guard ink.points.allSatisfy(view.bounds.insetBy(dx: half, dy: half).contains) else {
            fatalError("The \(shape) around \(target) is cut off at \(frame)")
          }
          let ring = CGMutablePath()
          ring.addLines(between: ink.points)
          let middle = target.offsetBy(dx: -frame.minX, dy: -frame.minY)
          for p in [
            CGPoint(x: middle.midX, y: middle.midY), CGPoint(x: middle.minX + 3, y: middle.midY),
            CGPoint(x: middle.maxX - 3, y: middle.midY),
          ] { try require(ring.contains(p)) }
          // It goes around the letters, not over them, unless they are right at the edge.
          // The Mac gives a menu as its whole place in the bar, with room around the word.
          let whole = target.minY == display.minY
          let letters = middle.insetBy(dx: whole ? 10 : 0, dy: target.height * (whole ? 0.26 : 0.2))
          let over = ink.points.filter { p in
            hypot(
              max(letters.minX - p.x, 0, p.x - letters.maxX), max(letters.minY - p.y, 0, p.y - letters.maxY)
            ) < half - 0.1
          }
          let above = letters.minY + frame.minY - display.minY
          guard over.isEmpty || above < ink.width + 2 else {
            fatalError("The \(shape) runs over the words \(letters) at \(over)")
          }
          // Words stay out of the menu bar and the Dock.
          try require(controller.papers.count == (label.isEmpty ? 0 : 1))
          try require(controller.papers.allSatisfy { free.contains($0.box) })
        }
      }
      // An arrow gets all the way there.
      controller.render(
        try scene(
          #"{"kind":"arrow","id":"d","label":"This one","from":\#(at(CGRect(x: free.midX, y: free.midY, width: 4, height: 4))),"to":\#(at(target))}"#),
        context: context)
      guard let arrow = controller.panel(for: "d"), let view = arrow.contentView as? ArrowOverlayView
      else { throw Stop.noTarget }
      try require(display.contains(flip(arrow.frame)))
      try require(view.strokes.flatMap(\.points).allSatisfy(view.bounds.contains))
      // The light covers the menu bar only when it is on something in it.
      func lit(_ target: CGRect) throws -> CGRect {
        controller.render(
          try scene(#"{"kind":"spotlight","id":"d","label":"Here","target":\#(at(target))}"#), context: context)
        guard let panel = controller.panel(for: "d"), let seen = controller.pointedAt else { throw Stop.noTarget }
        try require(abs(seen.midX - target.midX) < 1 && abs(seen.midY - target.midY) < 1)
        try require(controller.papers.allSatisfy { free.contains($0.box) })
        return flip(panel.frame)
      }
      try require(try lit(target) == display)
      try require(try lit(CGRect(x: free.midX, y: free.midY, width: 80, height: 30)) == free)
    }
  }

  private struct Thing {
    var role = "AXGroup"
    var box: CGRect?
    var inside: [Thing] = []
  }

  @MainActor private static func besideOtherChoices() throws {
    // Auto, Light and Dark, side by side with their names under them, like in System Settings.
    let choices = (0..<3).map { CGRect(x: 640 + CGFloat($0) * 92, y: 300, width: 72, height: 52) }
    let names = choices.map { CGRect(x: $0.minX + 16, y: $0.maxY + 5, width: 40, height: 16) }
    let dark = choices[2]
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    let kinds = [
      #"{"kind":"callout","id":"d","step":1,"title":"Select Dark","body":"Everything turns dark at once.","anchor":\#(at(dark))}"#,
      #"{"kind":"bubble","id":"d","text":"Select Dark","anchor":\#(at(dark))}"#,
      #"{"kind":"highlight","id":"d","label":"Select Dark","shape":"circle","target":\#(at(dark))}"#,
      #"{"kind":"spotlight","id":"d","label":"Select Dark","target":\#(at(dark))}"#,
      #"{"kind":"arrow","id":"d","label":"Select Dark","from":\#(at(choices[1])),"to":\#(at(dark))}"#,
    ]
    var better = 0
    for kind in kinds {
      for place in ["", "left", "right", "top", "bottom"] {
        let json =
          place.isEmpty
          ? kind : kind.replacingOccurrences(of: #""rect":{"#, with: #""placement":"\#(place)","rect":{"#)
        func note(_ options: [CGRect]) throws -> CGRect {
          controller.render(
            try scene(json), context: AnchorResolutionContext(screenFrame: free, options: options))
          guard let box = controller.papers.first?.box else { throw Stop.noTarget }
          return box
        }
        let all = choices + names
        if all.dropLast(0).contains(where: { OverlaySeats.covers(try! note([]), $0) }) { better += 1 }
        let box = try note(all)
        guard !all.contains(where: { OverlaySeats.covers(box, $0) }) else {
          fatalError("The note at \(box) covers a choice: \(json)")
        }
        // A card that had to move still has its line to the right one.
        if let card = controller.panel(for: "d")?.contentView as? CalloutCardView {
          guard let tie = card.strokes.first(where: { $0.points.count > 1 }),
            let frame = controller.panel(for: "d").map({ flip($0.frame) })
          else { throw Stop.noTarget }
          let line = tie.points.map { CGPoint(x: $0.x + frame.minX, y: $0.y + frame.minY) }
          try require(!all.contains { $0 != dark && line.contains(where: $0.contains) })
        }
        // Near enough to belong to it.
        try require(box.insetBy(dx: -170, dy: -170).intersects(dark))
      }
    }
    try require(better > 3)

    // In a window that is one big field of buttons, the note stays beside its own.
    let grid = (0..<54).map {
      CGRect(x: 300 + CGFloat($0 % 9) * 90, y: 200 + CGFloat($0 / 9) * 80, width: 84, height: 74)
    }
    let wanted = CGRect(x: 780, y: 380, width: 240, height: 90)
    guard
      let seat = OverlaySeats.seat(wanted, about: grid[22], taken: [], options: grid, within: free)
    else { throw Stop.noTarget }
    try require(hypot(seat.midX - wanted.midX, seat.midY - wanted.midY) <= 280)
    // A wide button that is only touched at its edge still counts, when right below is free.
    let button = CGRect(x: 300, y: 330, width: 440, height: 72)
    let small = CGRect(x: 500, y: 400, width: 40, height: 28)
    if let box = OverlaySeats.seat(
      CGRect(x: 470, y: 354, width: 100, height: 30), about: small, taken: [], options: [button],
      within: free)
    {
      try require(!OverlaySeats.covers(box, button) && !OverlaySeats.covers(box, small))
    } else {
      throw Stop.noTarget
    }
    // The line is a little bent, and that is the line that may not go through a name.
    let (dot, word) = (CGRect(x: 500, y: 40, width: 20, height: 20), CGRect(x: 532, y: 54, width: 24, height: 16))
    if let box = OverlaySeats.seat(
      CGRect(x: 566, y: 54, width: 180, height: 56), about: dot, taken: [], options: [word], within: free)
    {
      let tie = CalloutCardView.plan(card: box, about: dot, within: free).tie
      try require(!OverlaySeats.covers(box, word) && !tie.contains(where: word.contains))
    } else {
      throw Stop.noTarget
    }
    // A crowded window takes no time to think about.
    let crowd = (0..<100).map {
      CGRect(x: 300 + CGFloat($0 % 10) * 83, y: 200 + CGFloat($0 / 10) * 57, width: 60, height: 22)
    }
    let start = ContinuousClock.now
    for _ in 0..<6 { _ = OverlaySeats.seat(wanted, about: grid[22], taken: [], options: crowd, within: free) }
    print("Six places in a crowded window took \(ContinuousClock.now - start)")
    // And another note is still worse than a button.
    let other = [wanted.insetBy(dx: -40, dy: -40)]
    guard
      let kept = OverlaySeats.seat(wanted, about: grid[22], taken: other, options: grid, within: free)
    else { throw Stop.noTarget }
    try require(!OverlaySeats.covers(kept, other[0]))

    // What counts as a choice, and where to look for it.
    let near = [CGRect(x: 500, y: 200, width: 500, height: 300)]
    var read = 0
    func find(_ things: [Thing], limit: Int = 600, stop: Int = .max) -> [CGRect] {
      read = 0
      return VisionAnchors.options(
        near: near, from: Thing(role: "AXWindow", box: CGRect(x: 100, y: 100, width: 1000, height: 700), inside: things),
        limit: limit
      ) { thing in
        read += 1
        return read > stop ? nil : .init(role: thing.role, box: thing.box, children: thing.inside)
      }
    }
    let radio = Thing(role: "AXRadioButton", box: choices[0])
    let name = Thing(role: "AXStaticText", box: names[0])
    let text = Thing(role: "AXStaticText", box: CGRect(x: 520, y: 400, width: 460, height: 90))
    let page = Thing(role: "AXTextArea", box: CGRect(x: 520, y: 400, width: 460, height: 90))
    try require(find([Thing(inside: [radio, name]), text, page]) == [choices[0], names[0]])
    // Far away: not even looked into.
    let far = Thing(box: CGRect(x: 110, y: 600, width: 200, height: 100), inside: [radio, radio, radio])
    try require(find([far]).isEmpty && read == 2)
    // Scrolled out of its list, or outside the window.
    let list = Thing(role: "AXScrollArea", box: CGRect(x: 520, y: 210, width: 300, height: 60), inside: [radio])
    let out = Thing(role: "AXButton", box: CGRect(x: 520, y: 90, width: 60, height: 14))
    try require(find([list, out]).isEmpty)
    // The menu that hangs open under its button.
    let item = CGRect(x: 640, y: 330, width: 120, height: 22)
    let menu = Thing(
      role: "AXPopUpButton", box: CGRect(x: 640, y: 300, width: 120, height: 24),
      inside: [Thing(role: "AXMenu", box: CGRect(x: 640, y: 326, width: 120, height: 80), inside: [Thing(role: "AXMenuItem", box: item)])])
    try require(find([menu]) == [menu.box!, item])
    // A slow or endless window ends the search, with what was found so far.
    try require(find([radio, name], stop: 2) == [choices[0]])
    _ = find((0..<900).map { _ in Thing(inside: [radio]) }, limit: 100)
    try require(read <= 101)
  }
}

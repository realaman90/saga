import AppKit
import Carbon

// "Translate what I point at." Saga watches the mouse, or a pointing finger in the front window's
// video, circles the word it comes to rest on and puts the answer beside it.
//
//   PointFocus    decides when a point has come to rest, and whose point it is
//   PointLoop     notices when the point draws a circle around several things
//   PointReader   reads the words at a point        (PointReader.swift)
//   PointAnswer   asks the task model about them    (PointAnswer.swift)
//   PointStage    draws the circle and the card     (PointStage.swift)

/// Something on screen that can be pointed at: a word, a button, or several words circled at once.
struct PointTarget: Equatable {
  let text: String
  /// The rest of the line, so "bank" beside a river is not a place to keep money.
  var line: String?
  /// Quartz points, origin top left.
  var box: CGRect
  /// Set when the app itself says where the words are, so the circle can follow them exactly.
  var live: LiveWord?

  struct LiveWord: Equatable {
    let element: AXUIElement
    let range: CFRange

    static func == (a: Self, b: Self) -> Bool {
      a.range.location == b.range.location && a.range.length == b.range.length
        && CFEqual(a.element, b.element)
    }
  }

  static func == (a: Self, b: Self) -> Bool { a.text == b.text && a.box == b.box && a.live == b.live }

  /// Short enough to sit above the answer.
  var caption: String {
    let flat = text.split(whereSeparator: \.isNewline).joined(separator: " · ")
    return flat.count <= 90 ? flat : flat.prefix(88).trimmingCharacters(in: .whitespaces) + "…"
  }
}

func pointDistance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
func pointDistance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
  hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
}

// MARK: - When a point counts

struct PointFocus {
  enum Source: Equatable { case mouse, finger }
  enum Step: Equatable {
    case none
    /// The point has just come to rest here.
    case look(CGPoint, Source)
    /// The hand that picked the last word has gone.
    case left
  }

  // Passing over a word does not count. A finger in the air needs longer than a mouse on a desk.
  static let mouseHold: TimeInterval = 0.13
  static let fingerHold: TimeInterval = 0.35
  static let mouseSlack: CGFloat = 5
  static let fingerSlack: CGFloat = 16
  /// A moving mouse beats a finger until it has been still for this long.
  static let mouseRest: TimeInterval = 1
  /// A hand can go missing from a frame or two without being gone.
  static let handLost: TimeInterval = 0.5
  /// A real hand is never perfectly still. A hand in a photo or a drawing is.
  static let alive = 3
  static let reach: CGFloat = 46
  /// The word you are on keeps the circle until another is this much closer.
  static let stick: CGFloat = 14

  private struct Track {
    let id: Int
    var at: CGPoint
    var rest: CGPoint
    var since: TimeInterval
    var seen: TimeInterval
    var looked = false
    /// Where the camera last saw it, and how many looks in which it had moved at all.
    var raw = CGPoint.zero
    var stirs = 0

    mutating func move(to p: CGPoint, slack: CGFloat, now: TimeInterval) {
      at = p
      seen = now
      guard pointDistance(p, rest) > slack else { return }
      rest = p
      since = now
      looked = false
    }
  }

  let allows: PointOverlay.Source
  private var mouse: Track?
  private var mouseMoved: TimeInterval = -.infinity
  private var fingers: [Track] = []
  private var owner: Int?
  private var count = 0
  private var gone = false

  init(_ allows: PointOverlay.Source) { self.allows = allows }

  /// Where the finger that counts is now.
  var finger: CGPoint? {
    (fingers.first { $0.id == owner } ?? fingers.first(where: counts))?.at
  }

  /// Someone who asks for their finger may hold it against a table. Otherwise it has to be alive.
  private func counts(_ finger: Track) -> Bool {
    allows == .finger || finger.id == owner || finger.stirs >= Self.alive
  }

  /// The page scrolled, so a picture of a hand may have moved without being one.
  mutating func pageMoved() {
    for i in fingers.indices { fingers[i].stirs = 0 }
  }

  func mouseIsMoving(_ now: TimeInterval) -> Bool { now - mouseMoved < Self.mouseRest }

  mutating func moveMouse(to p: CGPoint, now: TimeInterval) {
    guard allows != .finger else { return }
    guard var track = mouse else {
      mouse = Track(id: 0, at: p, rest: p, since: now, seen: now)
      mouseMoved = now
      return
    }
    if pointDistance(p, track.at) > 1.5 { mouseMoved = now }
    track.move(to: p, slack: Self.mouseSlack, now: now)
    mouse = track
  }

  mutating func moveFingers(to tips: [CGPoint], now: TimeInterval) {
    guard allows != .mouse else { return }
    var before = fingers
    var after: [Track] = []
    for tip in tips {
      if let near = before.indices.min(by: {
        pointDistance(before[$0].at, tip) < pointDistance(before[$1].at, tip)
      }), pointDistance(before[near].at, tip) < 110 {
        var track = before.remove(at: near)
        // Two looks are averaged a little, so a trembling finger does not shake the dot.
        let eased = CGPoint(
          x: track.at.x + (tip.x - track.at.x) * 0.7, y: track.at.y + (tip.y - track.at.y) * 0.7)
        track.move(to: eased, slack: Self.fingerSlack, now: now)
        if pointDistance(track.raw, tip) > 0.4 { track.stirs += 1 }
        track.raw = tip
        after.append(track)
      } else {
        count += 1
        after.append(Track(id: count, at: tip, rest: tip, since: now, seen: now, raw: tip))
      }
    }
    fingers = after + before.filter { now - $0.seen < Self.handLost }
    if let owner, !fingers.contains(where: { $0.id == owner }) {
      self.owner = nil
      gone = true
    }
  }

  mutating func step(now: TimeInterval) -> Step {
    if gone {
      gone = false
      return .left
    }
    if var track = mouse, mouseIsMoving(now) || !fingers.contains(where: counts) {
      guard !track.looked, now - track.since >= Self.mouseHold else { return .none }
      track.looked = true
      mouse = track
      owner = nil
      // A finger that is still there gets its turn back once the mouse has rested.
      for i in fingers.indices { fingers[i].looked = false }
      return .look(track.at, .mouse)
    }
    // The first finger to hold still keeps it.
    for i in fingers.indices where owner == nil ? counts(fingers[i]) : fingers[i].id == owner {
      let track = fingers[i]
      guard !track.looked, now - track.since >= Self.fingerHold, now - track.seen < 0.3 else {
        continue
      }
      fingers[i].looked = true
      owner = track.id
      return .look(track.at, .finger)
    }
    return .none
  }

  /// Look again at the same spot, because what is under it has changed.
  mutating func lookAgain() {
    mouse?.looked = false
    for i in fingers.indices { fingers[i].looked = false }
  }

  /// The word this point means, or nil when nothing is close enough.
  static func pick(_ words: [PointTarget], at p: CGPoint, holding held: PointTarget?)
    -> PointTarget?
  {
    let near = words.min {
      let (a, b) = (pointDistance(p, $0.box), pointDistance(p, $1.box))
      return a == b ? $0.box.width * $0.box.height < $1.box.width * $1.box.height : a < b
    }
    guard let near, pointDistance(p, near.box) <= reach else { return nil }
    if let held, pointDistance(p, held.box) <= reach,
      let same = words.first(where: { $0.text == held.text && $0.box.intersects(held.box) }),
      pointDistance(p, same.box) - pointDistance(p, near.box) < stick
    {
      return same
    }
    return near
  }
}

// MARK: - Circling several things

struct PointLoop {
  /// A pause this long means a new movement. A camera sees a finger less often than a mouse moves.
  var pause: TimeInterval = 0.35
  private var path: [(p: CGPoint, t: TimeInterval)] = []

  mutating func reset() { path.removeAll() }

  /// Returns the shape once the point has gone all the way around something.
  mutating func add(_ p: CGPoint, now: TimeInterval) -> [CGPoint]? {
    if let last = path.last {
      if pointDistance(last.p, p) < 6 { return nil }
      // A circle is one movement. How the point got here is not part of it.
      if now - last.t > pause { path.removeAll() }
    }
    path.append((p, now))
    path.removeAll { now - $0.t > 3 }
    guard path.count > 7 else { return nil }
    var length: CGFloat = 0
    var turn: CGFloat = 0
    var wobble: CGFloat = 0
    for i in stride(from: path.count - 2, through: 0, by: -1) {
      let (a, b) = (path[i].p, path[i + 1].p)
      length += pointDistance(a, b)
      if i + 2 < path.count {
        let c = path[i + 2].p
        var bend = atan2(c.y - b.y, c.x - b.x) - atan2(b.y - a.y, b.x - a.x)
        if bend > .pi { bend -= 2 * .pi }
        if bend < -.pi { bend += 2 * .pi }
        turn += bend
        wobble += abs(bend)
      }
      guard length > 170, abs(turn) > 5.1, abs(turn) > wobble * 0.75,
        pointDistance(a, p) < max(24, length * 0.1)
      else { continue }
      let shape = path[i...].map(\.p)
      let (xs, ys) = (shape.map(\.x), shape.map(\.y))
      let (w, h) = (xs.max()! - xs.min()!, ys.max()! - ys.min()!)
      guard w >= 30, h >= 24, Self.area(shape) > w * h * 0.5 else { continue }
      path.removeAll()
      return shape
    }
    return nil
  }

  private static func area(_ shape: [CGPoint]) -> CGFloat {
    var sum: CGFloat = 0
    for (i, a) in shape.enumerated() {
      let b = shape[(i + 1) % shape.count]
      sum += a.x * b.y - b.x * a.y
    }
    return abs(sum) / 2
  }
}

// MARK: - The tracker

enum PointRead {
  case found([PointTarget])
  case nothing
  /// Saga must not, or cannot, read here. The words say what would help, if anything would.
  case blocked(String?)
}

struct PointPlace: Equatable {
  let pid: pid_t
  let box: CGRect
  var window: AXUIElement?
  /// Not part of which window this is. A new title means the page inside it may have changed.
  var title = ""

  /// Two windows of one app can have the same size in the same spot, so the box alone is not enough.
  static func == (a: Self, b: Self) -> Bool {
    guard a.pid == b.pid, a.box == b.box else { return false }
    switch (a.window, b.window) {
    case (nil, nil): return true
    case (let a?, let b?): return CFEqual(a, b)
    default: return false
    }
  }
}

@MainActor
protocol PointReading: AnyObject {
  /// The person's Share screen switch. Turning it off ends pointing.
  var mayLook: Bool { get }
  func read(at p: CGPoint, by source: PointFocus.Source) async -> PointRead
  func read(inside shape: [CGPoint]) async -> PointRead
  /// Pointing fingers in the front window. Nil when Saga may not look.
  func fingers() async -> [CGPoint]?
  /// Where the word is now. Nil when it is gone, or when other text took its place.
  func follow(_ target: PointTarget) async -> CGRect?
  /// The window being pointed at. Nil when Saga may not read it.
  func place() -> PointPlace?
  func forget()
  /// The hand itself, so the answer does not land on top of it.
  var hand: CGRect? { get }
}

@MainActor
protocol PointAnswering: AnyObject {
  func known(_ ask: String, about target: PointTarget) -> String?
  /// `allowed` is asked again before anything is sent a second time.
  func answer(_ ask: String, about target: PointTarget, while allowed: () -> Bool) async throws
    -> String
  /// Pointing is over.
  func close()
}

@MainActor
final class PointTracker {
  /// Pointing nobody uses stops by itself.
  static let idle: TimeInterval = 300
  static let linger: TimeInterval = 2
  /// After a scroll the word keeps its circle until the mouse really moves.
  static let leave: CGFloat = 16

  let overlay: PointOverlay
  let stage: PointStage
  /// Esc, a finished single answer, or a long time without use.
  var onEnd: (() -> Void)?

  private let reader: PointReading
  private let answers: PointAnswering
  private var focus: PointFocus
  private var mouseLoop = PointLoop()
  private var fingerLoop = PointLoop(pause: 0.8)
  private(set) var held: PointTarget?
  private var heldBy = PointFocus.Source.mouse
  /// The circle someone drew, when several things are held at once.
  private var drawn: CGRect?
  private var heldPlace: PointPlace?
  private var lingerUntil: TimeInterval?
  private var endAt: TimeInterval?
  private var lastUse: TimeInterval
  private var nextCheck: TimeInterval = 0
  private var scrolledAt: TimeInterval?
  /// How often the page has scrolled. A read from before the last scroll is about the wrong words.
  private var scrolls = 0
  /// A new spot is being read, so there is no need to look for the last word again.
  private var looking = false
  /// The window has a new title, so what is in it may be a new page.
  private var turned = false
  private var hintAt: TimeInterval?
  private var pinned: CGPoint?
  private var mouseAt = CGPoint.zero
  private var once: Bool { !overlay.follow }
  private var stopped = false
  var isStopped: Bool { stopped }

  private var ticking: Task<Void, Never>?
  private var watching: Task<Void, Never>?
  private(set) var reading: Task<Void, Never>?
  private(set) var asking: Task<Void, Never>?
  private(set) var following: Task<Void, Never>?
  private(set) var monitors: [Any] = []

  init(
    _ overlay: PointOverlay, stage: PointStage, reader: PointReading, answers: PointAnswering,
    now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) {
    self.overlay = overlay
    self.stage = stage
    self.reader = reader
    self.answers = answers
    self.focus = PointFocus(overlay.source)
    self.lastUse = now
  }

  private static var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
  private static var mouse: CGPoint {
    let p = NSEvent.mouseLocation
    return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
  }

  /// `asked` is where the mouse was when the request was made, for "what is this?".
  func start(asked: CGPoint?) {
    listen()
    if once {
      reading = Task { [weak self] in await self?.answerOnce(asked ?? Self.mouse) }
    } else {
      hintAt = Self.clock + 1.2
      if overlay.source != .mouse {
        watching = Task { [weak self] in await self?.watchForFingers() }
      }
    }
    ticking = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, !self.stopped else { return }
        self.step(now: Self.clock, mouse: Self.mouse)
        try? await Task.sleep(nanoseconds: 33_000_000)
      }
    }
  }

  func stop() {
    stopped = true
    [ticking, watching, reading, asking, following].forEach { $0?.cancel() }
    monitors.forEach(NSEvent.removeMonitor)
    monitors.removeAll()
    answers.close()
    onEnd = nil
  }

  private func listen() {
    let ended: (NSEvent) -> Void = { [weak self] event in
      let (isEsc, move) = (event.type == .keyDown && event.keyCode == 53, event.scrollMove)
      MainActor.assumeIsolated {
        guard let self else { return }
        if isEsc { self.onEnd?() }
        if let move { self.scrolled(by: move.dy, across: move.dx, now: Self.clock) }
      }
    }
    if let m = NSEvent.addGlobalMonitorForEvents(
      matching: MacAccess.heard([.keyDown, .scrollWheel]), handler: ended)
    {
      monitors.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown],
      handler: { event in
        ended(event)
        return event
      })
    {
      monitors.append(m)
    }
  }

  // MARK: Every tick

  func step(now: TimeInterval, mouse: CGPoint) {
    guard !stopped else { return }
    mouseAt = mouse
    if !reader.mayLook { return end() }
    if let endAt, now >= endAt { return end() }
    if endAt == nil, now - lastUse > Self.idle { return end() }
    if let lingerUntil, now >= lingerUntil {
      self.lingerUntil = nil
      stage.wipe()
    }
    if let hintAt, now >= hintAt {
      self.hintAt = nil
      // Nothing picked yet: say how it works, and show that Saga is watching.
      if held == nil, !stage.isShowing {
        tell(translated("Point at a word, or circle a few. Esc stops."), at: mouse, in: reader.place(), for: 4)
      }
    }
    keepUp(now)
    guard !once else { return }

    if let pinned, pointDistance(mouse, pinned) <= Self.leave {
      // The page moved, not the mouse. Whatever slid under it was not pointed at.
    } else {
      pinned = nil
      focus.moveMouse(to: mouse, now: now)
      if overlay.source != .finger, let shape = mouseLoop.add(mouse, now: now) {
        return gather(shape, by: .mouse)
      }
    }
    // The dot shows that the finger is seen. On a circled word it would only hide the letters.
    let tip = focus.mouseIsMoving(now) ? nil : focus.finger
    let onWord = held.map { h in tip.map(h.box.insetBy(dx: -8, dy: -10).contains) ?? false } ?? false
    stage.finger(at: onWord ? nil : tip)
    switch focus.step(now: now) {
    case .none: break
    case .left: letGo(now)
    case .look(let p, let source): look(at: p, by: source)
    }
  }

  func fingers(at tips: [CGPoint], now: TimeInterval) {
    focus.moveFingers(to: tips, now: now)
    guard !focus.mouseIsMoving(now), let tip = focus.finger else { return fingerLoop.reset() }
    if let shape = fingerLoop.add(tip, now: now) { gather(shape, by: .finger) }
  }

  func scrolled(by dy: CGFloat, across dx: CGFloat = 0, now: TimeInterval) {
    guard dx != 0 || dy != 0 else { return }
    focus.pageMoved()
    scrolls += 1
    reader.forget()
    guard let held else { return }
    scrolledAt = now
    pinned = mouseAt
    if held.live == nil { slide(to: held.box.offsetBy(dx: dx, dy: dy)) }
  }

  /// Keeps the circle on its word while the page, the window or the app moves underneath.
  private func keepUp(_ now: TimeInterval) {
    if let at = scrolledAt, now - at > 0.18 {
      scrolledAt = nil
      if held?.live == nil { findAgain() }
    }
    guard now >= nextCheck else { return }
    nextCheck = now + 0.25
    guard held != nil || stage.isShowing else { return }
    let began = Self.clock
    let place = reader.place()
    // An app that is slow to answer is asked less often, so it cannot make the drawing stutter.
    nextCheck = now + min(2, max(scrolledAt == nil ? 0.25 : 0.1, (Self.clock - began) * 8))
    if place == heldPlace, held == nil || place != nil {
      if let place { turnPage(place) }
      // Saga's bar opened over the card, or an answer that was in its way is gone.
      stage.stepAside()
      stage.comeBack()
      return followWord()
    }
    // Another window, another app, or something private. Nothing here belongs to it.
    drop()
    heldPlace = place
    focus.lookAgain()
  }

  /// Asks the app where the word is now. Only right after the window has been checked.
  private func followWord() {
    guard let target = held, target.live != nil, following == nil else { return }
    following = Task { [weak self] in
      let box = await self?.reader.follow(target)
      guard let self, !Task.isCancelled else { return }
      self.following = nil
      guard !self.stopped, self.held == target else { return }
      guard let box, self.heldPlace?.box.intersects(box) != false else {
        self.scrolledAt = nil
        return self.lose()
      }
      self.turned = false
      if box != target.box { self.slide(to: box) }
    }
  }

  /// Asked right before the words are sent, and again before the answer is shown: is this still the
  /// same window, still allowed, and is the word still there?
  private func confirmed(_ target: PointTarget) async -> Bool {
    guard stillHere() else { return false }
    if target.live != nil {
      guard await reader.follow(target) != nil else {
        if !Task.isCancelled, !stopped, held?.text == target.text { lose() }
        return false
      }
    } else {
      // A new title or a scroll has just started a search for the word. Wait for what it finds.
      await reading?.value
      // A scroll on the new page starts the search over. Give it a moment, then let the word go.
      for _ in 0..<6 where turned && !Task.isCancelled && !stopped && held?.text == target.text {
        try? await Task.sleep(nanoseconds: 100_000_000)
        await reading?.value
      }
      if turned, !Task.isCancelled, !stopped, held?.text == target.text { lose() }
    }
    return !Task.isCancelled && !stopped && held?.text == target.text && stillHere()
  }

  /// The same window with a new title may hold a new page. Words the app reports are checked by
  /// following them. Words read from the picture have to be found again.
  private func turnPage(_ place: PointPlace) {
    guard place.title != heldPlace?.title else { return heldPlace = place }
    guard held != nil else {
      // An answer that is on its way out belongs to the old page.
      if lingerUntil != nil { drop() }
      return heldPlace = place
    }
    // The spot being read right now decides. If it does not, this comes round again.
    guard !looking else { return }
    heldPlace = place
    turned = true
    if held?.live == nil { findAgain() }
  }

  /// The word is not where it was. On a new page its answer has nothing to do any more. On the same
  /// page it stays a moment, so it can be read to the end.
  private func lose() {
    if turned { drop() } else { letGo(Self.clock) }
    if pinned == nil { focus.lookAgain() }
  }

  /// Still the same window, and still allowed? If not, everything goes.
  private func stillHere() -> Bool {
    if let place = reader.place(), place == heldPlace {
      turnPage(place)
      return true
    }
    drop()
    focus.lookAgain()
    return false
  }

  /// Reads, and throws the result away when the window, the page or the permission changed
  /// while reading.
  private func checked(_ source: PointFocus.Source, _ read: () async -> PointRead) async
    -> (found: PointRead, place: PointPlace?)?
  {
    let (place, before) = (reader.place(), scrolls)
    let found = await read()
    guard !Task.isCancelled, !stopped else { return nil }
    looking = false
    // The window first: a scroll at the same moment must not hide that it is another one now.
    let after = reader.place()
    guard after == place else {
      drop()
      focus.lookAgain()
      return nil
    }
    guard after?.title == place?.title else {
      // The page turned while it was being read. Read the new one.
      focus.lookAgain()
      return nil
    }
    guard before == scrolls else {
      if source == .finger { focus.lookAgain() }
      return nil
    }
    return (place == nil ? .blocked(nil) : found, place)
  }

  private func watchForFingers() async {
    var last: TimeInterval = -.infinity
    while !Task.isCancelled, !stopped {
      let now = Self.clock
      // Look often only while there is a hand to follow, and never while the mouse is busy.
      let wait: UInt64 = now - last < 2 ? 90_000_000 : 420_000_000
      try? await Task.sleep(nanoseconds: wait)
      guard !Task.isCancelled, !focus.mouseIsMoving(Self.clock) else { continue }
      let tips = await reader.fingers()
      guard !Task.isCancelled else { return }
      let then = Self.clock
      if tips?.isEmpty == false { last = then }
      fingers(at: tips ?? [], now: then)
    }
  }

  // MARK: Words

  private func look(at p: CGPoint, by source: PointFocus.Source) {
    reading?.cancel()
    looking = true
    reading = Task { [weak self] in
      guard let self,
        let (found, place) = await self.checked(
          source, { await self.reader.read(at: p, by: source) })
      else { return }
      self.settle(found, at: p, by: source, in: place)
    }
  }

  /// Something to say that is not an answer.
  private func tell(_ words: String, at p: CGPoint, in place: PointPlace?, for time: TimeInterval) {
    heldPlace = place
    stage.circle(nil, near: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
    stage.say(words, about: nil)
    lingerUntil = Self.clock + time
  }

  private func settle(
    _ found: PointRead, at p: CGPoint, by source: PointFocus.Source, in place: PointPlace?
  ) {
    // Resting on or in the circle someone just drew does not break it up.
    if let drawn, drawn.insetBy(dx: -14, dy: -14).contains(p) {
      if case .blocked = found {} else { return turned ? findAgain() : () }
    }
    switch found {
    case .blocked(let why):
      drop()
      if let why { tell(why, at: p, in: place, for: 5) }
    case .nothing: turned ? lose() : letGo(Self.clock)
    case .found(let words):
      guard let target = PointFocus.pick(words, at: p, holding: held) else {
        return turned ? lose() : letGo(Self.clock)
      }
      if let held, held.text == target.text, held.box.intersects(target.box), stage.isCircling,
        Self.sameLine(held, target)
      {
        lingerUntil = nil
        turned = false
        return
      }
      hold(target, by: source, in: place)
    }
  }

  private func gather(_ shape: [CGPoint], by source: PointFocus.Source) {
    reading?.cancel()
    looking = true
    reading = Task { [weak self] in
      guard let self,
        let (found, place) = await self.checked(
          source, { await self.reader.read(inside: shape) })
      else { return }
      guard case .found(let words) = found, let all = words.first else {
        return self.turned ? self.findAgain() : ()
      }
      let first = CGRect(origin: shape[0], size: .zero)
      let drawn = shape.reduce(first) { $0.union(CGRect(origin: $1, size: .zero)) }
      self.hold(all, by: source, in: place, drawn: drawn)
    }
  }

  private func answerOnce(_ asked: CGPoint) async {
    var spot = asked
    var source = PointFocus.Source.mouse
    let asking = reader.place()
    if overlay.source != .mouse {
      // Someone holding a page up to the camera means their finger, not a mouse left somewhere.
      for _ in 0..<(overlay.source == .finger ? 20 : 1) {
        if let tip = await reader.fingers()?.first {
          (spot, source) = (tip, .finger)
          break
        }
        try? await Task.sleep(nanoseconds: 120_000_000)
        guard !Task.isCancelled else { return }
      }
    }
    // A fingertip seen in one window means nothing in the next.
    guard asking == nil || reader.place() == asking else { return drop() }
    if overlay.source == .finger, source == .mouse {
      // The finger was asked for. A mouse left lying somewhere is not an answer to that.
      tell(translated("I can't see a finger pointing at anything."), at: spot, in: reader.place(), for: 5)
      endAt = Self.clock + 5
      return
    }
    for _ in 0..<3 where endAt == nil {
      guard let (found, place) = await checked(source, { await reader.read(at: spot, by: source) })
      else {
        guard !Task.isCancelled, !stopped else { return }
        continue
      }
      settle(found, at: spot, by: source, in: place)
      if held == nil, !stage.isShowing {
        tell(translated("I can't read anything there."), at: spot, in: place, for: 5)
      }
      if held == nil { endAt = Self.clock + 5 }
      return
    }
    if endAt == nil { endAt = Self.clock }
  }

  private func hold(
    _ target: PointTarget, by source: PointFocus.Source, in place: PointPlace?,
    drawn: CGRect? = nil
  ) {
    held = target
    heldBy = source
    self.drawn = drawn
    heldPlace = place
    turned = false
    hintAt = nil
    lingerUntil = nil
    lastUse = Self.clock
    stage.hand = reader.hand
    stage.circle(target.box, near: target.box)
    asking?.cancel()
    if let known = answers.known(overlay.ask, about: target) {
      stage.say(known, about: target.caption)
      return finishOnce(known)
    }
    stage.wait(about: target.caption)
    asking = Task { [weak self] in
      // Someone sweeping across a page does not ask about every word they pass.
      try? await Task.sleep(nanoseconds: 140_000_000)
      guard let self, !Task.isCancelled, !self.stopped, await self.confirmed(target) else { return }
      let text: String
      do {
        text = try await self.answers.answer(
          self.overlay.ask, about: target, while: { !self.stopped && self.stillHere() && !self.turned })
      } catch is CancellationError {
        // Not sent again, because the page turned. Then there is nothing to wait for either.
        if !Task.isCancelled, !self.stopped, self.held?.text == target.text { self.lose() }
        return
      } catch {
        let why = error as? Stop
        text =
          why.flatMap { Preferences.shared.planNote(for: $0) }
          ?? why?.explanation ?? translated("That did not work. Point at it again.")
      }
      guard !Task.isCancelled, !self.stopped, self.held?.text == target.text,
        await self.confirmed(target)
      else { return }
      self.stage.say(text, about: target.caption)
      self.finishOnce(text)
    }
  }

  private func finishOnce(_ text: String) {
    guard once else { return }
    endAt = Self.clock + min(20, max(8, Double(text.count) / 12))
  }

  private func slide(to box: CGRect) {
    if let old = held?.box {
      drawn = drawn?.offsetBy(dx: box.midX - old.midX, dy: box.midY - old.midY)
    }
    guard stage.area.contains(CGPoint(x: box.midX, y: box.midY)) else {
      // Scrolled off this screen.
      return drop()
    }
    held?.box = box
    stage.slide(to: box)
  }

  /// The page moved or changed. Is the word still where the circle is?
  private func findAgain() {
    guard let target = held else { return }
    let source = heldBy
    reading?.cancel()
    looking = false
    reader.forget()
    reading = Task { [weak self] in
      let spot = CGPoint(x: target.box.midX, y: target.box.midY)
      guard let self,
        let (found, _) = await self.checked(
          source, { await self.reader.read(at: spot, by: source) }),
        self.held?.text == target.text
      else { return }
      guard case .found(let words) = found else { return self.lose() }
      if self.drawn != nil {
        // Most of what stands inside the circle has to be what stood there before.
        let inside = words.filter { $0.box.intersects(target.box) }
        let known = inside.filter { target.text.contains($0.text) }
        guard !inside.isEmpty, known.count * 10 >= inside.count * 7 else { return self.lose() }
        self.turned = false
        return
      }
      let near = words.filter { $0.text == target.text && Self.sameLine($0, target) }.min {
        pointDistance(spot, $0.box) < pointDistance(spot, $1.box)
      }
      // The same word further away is another one.
      guard let near, pointDistance(spot, near.box) < 40 else { return self.lose() }
      self.turned = false
      self.slide(to: near.box)
    }
  }

  /// Is this word still in the company it was in? The far ends of a line may be cut off
  /// differently each time it is read, so only the words right beside it count.
  static func sameLine(_ a: PointTarget, _ b: PointTarget) -> Bool {
    guard let x = a.line, let y = b.line, x != y else { return true }
    func beside(_ line: String, _ word: String) -> [String?] {
      let all = PointReader.words(in: line).map { (line as NSString).substring(with: $0) }
      guard let i = all.firstIndex(of: word) else { return [nil, nil] }
      return [i > 0 ? all[i - 1] : nil, i + 1 < all.count ? all[i + 1] : nil]
    }
    let (p, q) = (beside(x, a.text), beside(y, b.text))
    return zip(p, q).contains { $0 != nil && $0 == $1 } || (p + q).allSatisfy { $0 == nil }
  }

  /// The circle goes now. The answer stays long enough to finish reading it.
  private func letGo(_ now: TimeInterval) {
    guard held != nil else { return }
    // A single answer ends with its word.
    guard !once else { return drop() }
    held = nil
    drawn = nil
    stage.letGo()
    // A question nobody is pointing at any more does not need an answer.
    if stage.isWaiting {
      asking?.cancel()
      stage.wipe()
    } else {
      lingerUntil = now + Self.linger
    }
  }

  private func drop() {
    reading?.cancel()
    asking?.cancel()
    following?.cancel()
    following = nil
    looking = false
    held = nil
    drawn = nil
    turned = false
    lingerUntil = nil
    scrolledAt = nil
    reader.forget()
    stage.wipe()
    if once { endAt = Self.clock }
  }

  private func end() {
    let done = onEnd
    stop()
    done?()
  }
}

extension NSEvent {
  fileprivate var scrollMove: CGVector? {
    guard type == .scrollWheel else { return nil }
    let step: CGFloat = hasPreciseScrollingDeltas ? 1 : 10
    return CGVector(dx: scrollingDeltaX * step, dy: scrollingDeltaY * step)
  }
}

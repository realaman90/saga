import AppKit
import ApplicationServices
import Carbon
import Vision

/// Reads what is at a point in the front window: first by asking the app, then by reading a small
/// crop of that one window on this Mac. The picture never leaves the reader.
@MainActor
final class PointReader: PointReading {
  private static let crop = CGSize(width: 460, height: 230)
  /// Words a hand has just covered are still the words being pointed at.
  private static let remembered: TimeInterval = 8

  private let eyes = Eyes()
  private let allowed: () -> Bool
  private var before: [(word: PointTarget, at: TimeInterval)] = []
  private var checked: (key: String, at: TimeInterval, ok: Bool)?
  /// The window all of the above is about.
  private var window: AXUIElement?
  private var busyUntil: TimeInterval = 0
  /// The Mac's own text reader failed. Once that happens it keeps failing until the app restarts.
  private var broken = false
  private(set) var hand: CGRect?

  /// `allowed` is the person's Share screen switch.
  init(allowed: @escaping () -> Bool) { self.allowed = allowed }
  var mayLook: Bool { allowed() }

  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

  // MARK: May Saga read here?

  /// The front window, when every privacy rule allows reading it.
  private func open() -> (app: NSRunningApplication, view: Viewport)? {
    let began = now
    guard began >= busyUntil else { return nil }
    // An app that hangs is left alone for a second, so it cannot make Saga stutter over and over.
    defer { if now - began > 0.35 { busyUntil = now + 1 } }
    let excluded = Preferences.shared.excludedBundleIDs
    guard allowed(), !Sharing.secureTyping, let app = NSWorkspace.shared.frontmostApplication,
      app != .current, !Sharing.protectedApp(app.bundleIdentifier ?? ""),
      !PrivacyFilter.isExcludedBundle(app.bundleIdentifier ?? "", customExcluded: excluded),
      let view = try? Viewport.read(app)
    else { return nil }
    if window.map({ CFEqual($0, view.window) }) != true {
      // Nothing seen or decided about one window counts for another, even at the same spot.
      window = view.window
      checked = nil
      forget()
    }
    AXUIElementSetMessagingTimeout(view.window, 0.2)
    guard (try? Sharing.check(app, view)) != nil else { return nil }
    let title = axValueOf(view.window, kAXTitleAttribute) as? String ?? ""
    // Looking for a private-browsing badge walks the toolbar, so remember it for a second.
    let key = "\(app.processIdentifier)|\(title)|\(view.box)|\(excluded.count)"
    if let checked, checked.key == key, now - checked.at < 1 { return checked.ok ? (app, view) : nil }
    let ok = PrivacyFilter.shouldCaptureForeground(
      app: app, window: view.window, windowTitle: title, excludedBundleIDs: excluded, forTask: true)
    checked = (key, now, ok)
    return ok ? (app, view) : nil
  }

  func place() -> PointPlace? {
    open().map {
      PointPlace(
        pid: $0.app.processIdentifier, box: $0.view.box, window: $0.view.window,
        title: axValueOf($0.view.window, kAXTitleAttribute) as? String ?? "")
    }
  }

  func forget() { before.removeAll() }

  enum Owner { case front, saga, other, nobody }

  /// Is the window on top at this point the one that was checked? Another window of the same app
  /// may be a private one, so belonging to the app is not enough.
  nonisolated static func owner(of p: CGPoint, front: pid_t, box view: CGRect, in rows: [[String: Any]])
    -> Owner
  {
    for row in rows {
      guard let layer = row[kCGWindowLayer as String] as? Int, (0...8).contains(layer),
        (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0.05,
        let raw = row[kCGWindowBounds as String] as? NSDictionary,
        let box = CGRect(dictionaryRepresentation: raw), box.contains(p),
        let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
      else { continue }
      if pid == ProcessInfo.processInfo.processIdentifier { return .saga }
      let same = abs(box.minX - view.minX) < 3 && abs(box.minY - view.minY) < 3
        && abs(box.width - view.width) < 3 && abs(box.height - view.height) < 3
      return pid == front && same ? .front : .other
    }
    return .nobody
  }

  // MARK: Reading

  func read(at p: CGPoint, by source: PointFocus.Source) async -> PointRead {
    guard let (app, view) = open() else { return .blocked(nil) }
    if source == .mouse {
      let rows =
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
      switch Self.owner(of: p, front: app.processIdentifier, box: view.box, in: rows) {
      case .front: break
      case .other: return .blocked(translated("Click that window first, then I can read it."))
      case .saga, .nobody: return .nothing
      }
      let root = AXUIElementCreateApplication(app.processIdentifier)
      switch await Self.ask(root, at: p, pid: app.processIdentifier, in: view.window) {
      case .word(let word): return .found([word])
      case .secret: return .blocked(nil)
      case .control(let control):
        // Words painted on the control say more than its name, when there are any.
        let words = await shown(await words(around: p, by: source, app, view), near: p, app)
        if let near = PointFocus.pick(words, at: p, holding: nil), pointDistance(p, near.box) < 6 {
          return .found(words)
        }
        return .found([control])
      case .nothing: break
      }
    }
    ReaderPreparation.shared.tryAgainWithRoom()
    guard !ReaderPreparation.shared.preparing else {
      return .blocked(translated("I'm still getting ready to read. Point again in a moment."))
    }
    let words = await shown(await words(around: p, by: source, app, view), near: p, app)
    // Pointing at a word and getting no answer at all is worse than hearing why.
    if words.isEmpty, broken {
      return .blocked(
        ReaderPreparation.full
          ? ReaderPreparation.fullMessage : translated("I can't read right now. Quit Saga and open it again."))
    }
    return words.isEmpty ? .nothing : .found(words)
  }

  /// The words close enough to be meant. A word is read together with its line, so the whole line
  /// has to be free of password fields.
  private func shown(_ words: [PointTarget], near p: CGPoint, _ app: NSRunningApplication) async
    -> [PointTarget]
  {
    let near = words.filter { pointDistance(p, $0.box) <= PointFocus.reach }
    let lines = Set(near.compactMap(\.line))
    let whole = words.filter { word in word.line.map(lines.contains) ?? near.contains(word) }
    return await Self.withoutSecrets(whole, in: app.processIdentifier).filter {
      pointDistance(p, $0.box) <= PointFocus.reach
    }
  }

  /// Drops every line that touches a password field. Off the main thread. An app that
  /// says nothing about its fields still shows passwords as dots. One that is too slow to ask
  /// gets nothing read, rather than half of it.
  nonisolated static func withoutSecrets(_ words: [PointTarget], in pid: pid_t) async
    -> [PointTarget]
  {
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.1)
    let start = ProcessInfo.processInfo.systemUptime
    func name(_ word: PointTarget) -> String { word.line ?? word.text }
    func isSecret(_ box: CGRect) -> Bool {
      var hit: AXUIElement?
      guard
        AXUIElementCopyElementAtPosition(root, Float(box.midX), Float(box.midY), &hit) == .success,
        let hit
      else { return false }
      AXUIElementSetMessagingTimeout(hit, 0.1)
      return axValueOf(hit, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
    }
    var secret: Set<String> = []
    for (line, group) in Dictionary(grouping: words, by: name) {
      guard ProcessInfo.processInfo.systemUptime - start < 0.6, !Task.isCancelled else { return [] }
      var spots = group.map(\.box).sorted { $0.minX < $1.minX }
      // A long passage is sampled: the start, the middle and the end of every line.
      if words.count > 60, spots.count > 3 {
        spots = [spots[0], spots[spots.count / 2], spots[spots.count - 1]]
      }
      if spots.contains(where: isSecret) { secret.insert(line) }
    }
    return words.filter { !secret.contains(name($0)) }
  }

  private func words(
    around p: CGPoint, by source: PointFocus.Source, _ app: NSRunningApplication, _ view: Viewport
  ) async -> [PointTarget] {
    let region = CGRect(
      x: p.x - Self.crop.width / 2, y: p.y - Self.crop.height / 2, width: Self.crop.width,
      height: Self.crop.height
    ).intersection(view.box)
    guard let words = await read(region, app, view, mirrored: source == .finger),
      // Another window may have come to the front meanwhile. Its memory starts empty.
      let window, CFEqual(window, view.window)
    else { return [] }
    guard source == .finger else { return words }
    // A finger covers the word it means. If the word was readable a moment ago, it still counts.
    before.removeAll { now - $0.at > Self.remembered }
    let hidden = before.filter { old in
      (hand?.intersects(old.word.box) ?? false)
        && !words.contains { $0.box.intersects(old.word.box) }
    }
    before.removeAll { old in words.contains { $0.box.intersects(old.word.box) } }
    before += words.map { ($0, now) }
    return words + hidden.map(\.word)
  }

  private func read(
    _ region: CGRect, _ app: NSRunningApplication, _ view: Viewport, mirrored: Bool
  ) async -> [PointTarget]? {
    guard region.width > 20, region.height > 12 else { return nil }
    let revision: Int?
    do { revision = try ReaderPreparation.shared.revisionForFrame() } catch {
      broken = true
      return nil
    }
    guard
      let frame = try? await eyes.isolated(app, view: view), !frame.protectedBackground,
      !frame.isPrivateOrExcluded, !Task.isCancelled,
      let crop = Self.crop(frame.pixels, to: region, of: frame.bounds)
    else { return nil }
    do {
      let words = try await Self.words(in: crop, at: region, mirrored: mirrored, revision: revision)
      broken = false
      return words
    } catch {
      if !(error is CancellationError) { broken = true }
      return nil
    }
  }

  func read(inside shape: [CGPoint]) async -> PointRead {
    guard let (app, view) = open() else { return .blocked(nil) }
    let ring = CGMutablePath()
    ring.addLines(between: shape)
    ring.closeSubpath()
    let region = ring.boundingBoxOfPath.insetBy(dx: -12, dy: -8).intersection(view.box)
    guard !region.isNull,
      let words = await read(region, app, view, mirrored: focusIsFinger)
    else { return .nothing }
    let inside = words.filter { ring.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
    let safe = await Self.withoutSecrets(inside, in: app.processIdentifier)
    return Self.together(safe, inside: ring).map { .found([$0]) } ?? .nothing
  }

  private var focusIsFinger: Bool { hand != nil }

  /// Everything inside the circle as one thing, line by line.
  nonisolated static func together(_ words: [PointTarget], inside ring: CGPath) -> PointTarget? {
    let inside = words.filter { ring.contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
    guard let first = inside.first else { return nil }
    var lines: [[PointTarget]] = []
    for word in inside {
      if let i = lines.firstIndex(where: {
        abs($0[0].box.midY - word.box.midY) < max($0[0].box.height, word.box.height) * 0.6
      }) {
        lines[i].append(word)
      } else {
        lines.append([word])
      }
    }
    lines.sort { $0[0].box.midY < $1[0].box.midY }
    let text = lines.prefix(14).map { line -> String in
      // A whole line keeps its commas and question marks.
      if let whole = line[0].line, line.allSatisfy({ $0.line == whole }),
        Self.words(in: whole).count == line.count
      {
        return whole
      }
      return line.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
    }.joined(separator: "\n")
    // Part of one line keeps that line as its context. So does part of a line that looks private,
    // because it is the line that gives it away.
    var around: [String] = []
    for line in inside.compactMap(\.line) where !around.contains(line) { around.append(line) }
    let context = around.count == 1 ? around.first { $0 != text } : around.first(where: Sharing.sensitive)
    return PointTarget(
      text: text, line: context, box: inside.reduce(first.box) { $0.union($1.box) }, live: nil)
  }

  func follow(_ target: PointTarget) async -> CGRect? {
    guard let live = target.live else { return nil }
    return await Self.follow(live, saying: target.text)
  }

  /// Off the main thread, because it runs often while a page scrolls.
  nonisolated static func follow(_ live: PointTarget.LiveWord, saying text: String) async -> CGRect? {
    var range = live.range
    guard !Task.isCancelled, let input = AXValueCreate(.cfRange, &range),
      value(live.element, kAXStringForRangeParameterizedAttribute, input) as? String == text
    else { return nil }
    return box(of: live.range, in: live.element)
  }

  // MARK: Asking the app

  enum Hit {
    case word(PointTarget)
    case control(PointTarget)
    /// A password field. Not read, not circled.
    case secret
    case nothing
  }

  /// Off the main thread, so an app that is slow to answer never makes Saga stutter.
  nonisolated static func ask(
    _ root: AXUIElement, at p: CGPoint, pid: pid_t, in window: AXUIElement? = nil
  ) async -> Hit {
    AXUIElementSetMessagingTimeout(root, 0.2)
    var hit: AXUIElement?
    var owner: pid_t = 0
    guard AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &hit) == .success,
      let hit, AXUIElementGetPid(hit, &owner) == .success, owner == pid
    else { return .nothing }
    AXUIElementSetMessagingTimeout(hit, 0.2)
    if axValueOf(hit, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return .secret }
    let role = axValueOf(hit, kAXRoleAttribute) as? String ?? ""
    if let window, role != kAXMenuItemRole, role != kAXMenuBarItemRole {
      // Something that will not say which window it is in may be in another one.
      guard let home = child(hit, kAXWindowAttribute), CFEqual(home, window) else { return .nothing }
    }
    if let word = word(in: hit, at: p) { return .word(word) }
    let named: Set<String> = [
      kAXButtonRole, kAXPopUpButtonRole, kAXMenuButtonRole, kAXMenuItemRole, kAXMenuBarItemRole,
      kAXCheckBoxRole, kAXRadioButtonRole, kAXImageRole, kAXDisclosureTriangleRole, "AXLink",
    ]
    guard named.contains(role), let box = rect(hit), box.contains(p), box.width < 420,
      box.height < 200,
      let name = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].lazy
        .compactMap({ axValueOf(hit, $0) as? String })
        .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty })
    else { return .nothing }
    let kind = axValueOf(hit, kAXRoleDescriptionAttribute) as? String
    return .control(
      PointTarget(
        text: String(name.prefix(200)), line: kind.map { "A " + $0 + " in the app" }, box: box,
        live: nil))
  }

  private nonisolated static func value(_ element: AXUIElement, _ name: String, _ input: CFTypeRef)
    -> CFTypeRef?
  {
    var out: CFTypeRef?
    guard
      AXUIElementCopyParameterizedAttributeValue(element, name as CFString, input, &out) == .success
    else { return nil }
    return out
  }

  private nonisolated static func range(_ value: CFTypeRef?) -> CFRange? {
    guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var out = CFRange()
    return AXValueGetValue(value as! AXValue, .cfRange, &out) && out.location >= 0 && out.length >= 0
      ? out : nil
  }

  private nonisolated static func box(of range: CFRange, in element: AXUIElement) -> CGRect? {
    var range = range
    guard let input = AXValueCreate(.cfRange, &range),
      let out = value(element, kAXBoundsForRangeParameterizedAttribute, input),
      CFGetTypeID(out) == AXValueGetTypeID()
    else { return nil }
    var box = CGRect.zero
    guard AXValueGetValue(out as! AXValue, .cgRect, &box), box.width > 1, box.height > 3,
      box.width < 4000, box.height < 600
    else { return nil }
    return box
  }

  private nonisolated static func word(in element: AXUIElement, at p: CGPoint) -> PointTarget? {
    var spot = p
    guard let at = AXValueCreate(.cgPoint, &spot),
      let here = range(value(element, kAXRangeForPositionParameterizedAttribute, at))
    else { return nil }
    var around = CFRange(location: max(0, here.location - 120), length: 0)
    if let line = value(element, kAXLineForIndexParameterizedAttribute, here.location as CFNumber),
      let whole = range(value(element, kAXRangeForLineParameterizedAttribute, line)),
      whole.length > 0, whole.length <= 600
    {
      around = whole
    } else {
      let total = (axValueOf(element, kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue ?? 0
      around.length = min(240, total - around.location)
    }
    guard around.length > 0, let input = AXValueCreate(.cfRange, &around),
      var line = value(element, kAXStringForRangeParameterizedAttribute, input) as? String
    else { return nil }
    // Only the line itself. What stands above and below it is nobody's business.
    let all = line as NSString
    let own = all.lineRange(
      for: NSRange(location: min(max(0, here.location - around.location), max(0, all.length - 1)), length: 0))
    line = all.substring(with: own)
    around.location += own.location
    guard let found = words(in: line).min(by: {
      gap(from: here.location - around.location, to: $0)
        < gap(from: here.location - around.location, to: $1)
    }) else { return nil }
    let range = CFRange(location: around.location + found.location, length: found.length)
    // Past the end of a line the app still names the last letter. Only what is close counts.
    guard let box = box(of: range, in: element), pointDistance(p, box) <= PointFocus.reach else {
      return nil
    }
    return PointTarget(
      text: (line as NSString).substring(with: found),
      line: line.trimmingCharacters(in: .whitespacesAndNewlines), box: box,
      live: .init(element: element, range: range))
  }

  private nonisolated static func gap(from index: Int, to range: NSRange) -> Int {
    max(range.location - index, 0, index - NSMaxRange(range) + 1)
  }

  /// Words in any language, including those written without spaces.
  nonisolated static func words(in line: String) -> [NSRange] {
    var out: [NSRange] = []
    let all = line as NSString
    all.enumerateSubstrings(
      in: NSRange(location: 0, length: all.length), options: [.byWords, .substringNotRequired]
    ) { _, range, _, _ in out.append(range) }
    return out
  }

  // MARK: Reading a picture

  nonisolated static func crop(_ image: CGImage, to region: CGRect, of window: CGRect) -> CGImage? {
    guard window.width > 0, window.height > 0 else { return nil }
    let (sx, sy) = (CGFloat(image.width) / window.width, CGFloat(image.height) / window.height)
    return image.cropping(
      to: CGRect(
        x: (region.minX - window.minX) * sx, y: (region.minY - window.minY) * sy,
        width: region.width * sx, height: region.height * sy
      ).integral)
  }

  /// `mirrored` also tries the picture the other way round, because a camera shows you yourself
  /// in a mirror, with the words back to front.
  nonisolated static func words(
    in image: CGImage, at region: CGRect, mirrored: Bool = false, revision: Int? = nil
  ) async throws -> [PointTarget] {
    let work = VisionWork()
    return try await withTaskCancellationHandler {
      try read(image, at: region, mirrored: mirrored, revision, work)
    } onCancel: {
      work.stop()
    }
  }

  private nonisolated static func read(
    _ image: CGImage, at region: CGRect, mirrored: Bool, _ revision: Int?, _ work: VisionWork
  ) throws -> [PointTarget] {
    let straight = try recognise(image, at: region, flipped: false, revision, work)
    guard mirrored, straight.trust < 0.75 else { return straight.words }
    try Task.checkCancellation()
    let turned = try recognise(image, at: region, flipped: true, revision, work)
    return turned.trust > straight.trust ? turned.words : straight.words
  }

  private nonisolated static func recognise(
    _ image: CGImage, at region: CGRect, flipped: Bool, _ revision: Int?, _ work: VisionWork
  ) throws -> (words: [PointTarget], trust: Float) {
    let request = VNRecognizeTextRequest()
    // The reader that passed this Mac's own test at launch.
    if let revision { request.revision = revision }
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    request.automaticallyDetectsLanguage = true
    try work.run(
      request, on: VNImageRequestHandler(cgImage: image, orientation: flipped ? .upMirrored : .up))
    var words: [PointTarget] = []
    var trust: Float = 0
    var letters: Float = 0
    for line in request.results ?? [] {
      guard let best = line.topCandidates(1).first, best.confidence >= 0.3 else { continue }
      let text = best.string
      let count = Float(text.count)
      trust += best.confidence * count
      letters += count
      for range in Self.words(in: text) {
        guard let part = Range(range, in: text),
          let box = try? best.boundingBox(for: part)?.boundingBox
        else { continue }
        var unit = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        if flipped { unit.origin.x = 1 - unit.maxX }
        words.append(
          PointTarget(
            text: String(text[part]), line: text,
            box: CGRect(
              x: region.minX + unit.minX * region.width, y: region.minY + unit.minY * region.height,
              width: unit.width * region.width, height: unit.height * region.height), live: nil))
      }
    }
    return (words, letters > 0 ? trust / letters : 0)
  }

  // MARK: Fingers

  func fingers() async -> [CGPoint]? {
    guard CGPreflightScreenCaptureAccess(), let (app, view) = open(),
      let frame = try? await eyes.isolated(app, view: view, maxDimension: 900),
      !frame.protectedBackground, !frame.isPrivateOrExcluded,
      let found = try? await VisionAnchors.pointingFingers(in: frame.pixels, at: frame.bounds)
    else {
      hand = nil
      return nil
    }
    hand = found.first?.hand
    return found.map(\.tip)
  }
}

struct PointingFinger: Equatable, Sendable {
  /// A little past the fingertip, where the finger is aiming.
  let tip: CGPoint
  let hand: CGRect
}

extension VisionAnchors {
  /// Hands that point: the first finger is out and the other three are curled. An open hand, a fist
  /// or a hand around a cup is not pointing at anything.
  nonisolated static func pointingFingers(in image: CGImage, at bounds: CGRect) async throws
    -> [PointingFinger]
  {
    try await handPoses(in: image).compactMap { hand in
      var joints: [VNHumanHandPoseObservation.JointName: CGPoint] = [:]
      for (name, point) in (try? hand.recognizedPoints(.all)) ?? [:] where point.confidence >= 0.3 {
        joints[name] = CGPoint(
          x: bounds.minX + point.location.x * bounds.width,
          y: bounds.minY + (1 - point.location.y) * bounds.height)
      }
      return pointingFinger(joints)
    }
  }

  nonisolated static func pointingFinger(_ joints: [VNHumanHandPoseObservation.JointName: CGPoint])
    -> PointingFinger?
  {
    guard let wrist = joints[.wrist], let tip = joints[.indexTip], let middle = joints[.indexPIP],
      let base = joints[.indexMCP]
    else { return nil }
    let palm = pointDistance(wrist, base)
    guard palm > 6, pointDistance(wrist, tip) > pointDistance(wrist, middle) * 1.15,
      pointDistance(base, tip) > palm * 0.45
    else { return nil }
    let others: [(VNHumanHandPoseObservation.JointName, VNHumanHandPoseObservation.JointName)] = [
      (.middleTip, .middlePIP), (.ringTip, .ringPIP), (.littleTip, .littlePIP),
    ]
    // A finger the camera cannot see is folded behind the hand.
    for (end, knuckle) in others {
      guard let end = joints[end], let knuckle = joints[knuckle] else { continue }
      if pointDistance(wrist, end) > pointDistance(wrist, knuckle) * 1.12 { return nil }
    }
    let first = CGRect(origin: wrist, size: .zero)
    let hand = joints.values.reduce(first) { $0.union(CGRect(origin: $1, size: .zero)) }
    let nudge = min(12, pointDistance(middle, tip) * 0.25)
    let length = max(1, pointDistance(middle, tip))
    return PointingFinger(
      tip: CGPoint(
        x: tip.x + (tip.x - middle.x) / length * nudge,
        y: tip.y + (tip.y - middle.y) / length * nudge),
      hand: hand.insetBy(dx: -palm * 0.18, dy: -palm * 0.18))
  }
}

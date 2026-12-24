import AppKit
import ApplicationServices

struct Split {
  let left: CGRect
  let right: CGRect
  init(left: CGRect, right: CGRect) {
    self.left = left
    self.right = right
  }
  init(in visible: CGRect) throws {
    let area = visible.insetBy(dx: 18, dy: 18)
    let w = floor((area.width - 16) / 2)
    guard w >= 380, area.height >= 380 else { throw Stop.unsupported }
    left = CGRect(x: area.minX, y: area.minY, width: w, height: area.height)
    right = CGRect(x: area.maxX - w, y: area.minY, width: w, height: area.height)
  }
}

struct Meeting {
  let minutes: Int
  let box: CGRect
  static func read(_ words: [Reading]) throws -> Meeting {
    let times = words.compactMap { r -> Meeting? in
      guard let match = normalized(r.text).wholeMatch(of: /^([01]?[0-9]|2[0-3])[:.]([0-5][0-9])$/),
        let h = Int(match.1), let m = Int(match.2)
      else { return nil }
      return Meeting(minutes: 60 * h + m, box: r.box)
    }
    guard times.count == 1, let time = times.first else { throw Stop.noTarget }
    return time
  }
  static func earlier(_ a: Meeting, _ b: Meeting) throws -> Meeting {
    guard a.minutes != b.minutes else { throw Stop.noTarget }
    return a.minutes < b.minutes ? a : b
  }
}

@MainActor
struct WindowTarget {
  let app: NSRunningApplication
  let element: AXUIElement
  let document: URL?
  let original: CGRect
  init(app: NSRunningApplication, document: URL? = nil) throws {
    let view = try Viewport.read(app)
    self.app = app
    self.element = view.window
    self.original = view.box
    self.document = document
    _ = try checked()
  }
  func checked() throws -> CGRect {
    var pid: pid_t = 0
    guard !app.isTerminated, AXUIElementGetPid(element, &pid) == .success,
      pid == app.processIdentifier,
      axValueOf(element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
      axValueOf(element, "AXFullScreen") as? Bool != true,
      axValueOf(element, kAXMinimizedAttribute) as? Bool == false,
      !(axValueOf(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).contains(where: {
        axValueOf($0, kAXRoleAttribute) as? String == kAXSheetRole
      }),
      let current = rect(element)
    else { throw Stop.changed }
    if let document {
      guard let raw = axValueOf(element, kAXDocumentAttribute) as? String,
        let url = URL(string: raw), url.isFileURL,
        url.resolvingSymlinksInPath().path == document.resolvingSymlinksInPath().path
      else { throw Stop.focus }
    }
    return current
  }
  func move(_ goal: CGRect) async throws {
    let before = try checked()
    guard before == original || document != nil else { throw Stop.changed }
    var point = goal.origin
    var size = goal.size
    guard let p = AXValueCreate(.cgPoint, &point), let s = AXValueCreate(.cgSize, &size) else {
      throw Stop.unsupported
    }
    // TextEdit can coalesce a resize, move and resize into just the resize.
    // Wait for each AX transition to settle, and only correct the missing axis.
    for _ in 0..<4 {
      try Task.checkCancellation()
      let r = try checked()
      let resize = abs(r.width - goal.width) > 6 || abs(r.height - goal.height) > 36
      if !resize && abs(r.minX - goal.minX) <= 6 && abs(r.minY - goal.minY) <= 30 { return }
      let attribute = resize ? kAXSizeAttribute : kAXPositionAttribute
      let value = resize ? s : p
      guard AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success else {
        throw Stop.uncertain
      }
      try await Task.sleep(nanoseconds: 220_000_000)
    }
    for _ in 0..<4 {
      try await Task.sleep(nanoseconds: 100_000_000)
      let measured = try checked()
      if abs(measured.minX - goal.minX) <= 6, abs(measured.minY - goal.minY) <= 30,
        abs(measured.width - goal.width) <= 6, abs(measured.height - goal.height) <= 36
      {
        return
      }
    }
    throw Stop.changed
  }
  func verify(_ goal: CGRect) throws {
    let r = try checked()
    guard goal.insetBy(dx: -4, dy: -4).contains(r), r.insetBy(dx: -4, dy: -4).contains(goal) else {
      throw Stop.changed
    }
  }
}

extension Operator {
  func layout(_ one: WindowTarget, _ two: WindowTarget, in area: CGRect) async throws
    -> Split
  {
    guard !CFEqual(one.element, two.element), two.app.isActive else { throw Stop.focus }
    let split = try Split(in: area)
    try tick("tilingLeft")
    try await one.move(split.left)
    steps += 1
    try tick("tilingRight")
    guard two.app.isActive else { throw Stop.focus }
    try await two.move(split.right)
    steps += 1
    let actual = try Split(left: one.checked(), right: two.checked())
    guard !actual.left.intersects(actual.right), actual.left.midX < actual.right.midX,
      area.insetBy(dx: -1, dy: -1).contains(actual.left),
      area.insetBy(dx: -1, dy: -1).contains(actual.right)
    else { throw Stop.changed }
    try tick("tiled")
    return actual
  }

  // The test only acts on file URLs created by this invocation. The comparison
  // is computed from the two on-screen crops before checking the answer key.
  func compare(
    _ one: WindowTarget, _ two: WindowTarget, split: Split, area: CGRect, earlier: Bool,
    answerKey: (Int, Int)? = nil
  ) async throws -> (Meeting, Frame) {
    try await Task.sleep(nanoseconds: 380_000_000)
    try one.verify(split.left)
    try two.verify(split.right)
    try tick("readingSchedules")
    let frame = try await eyes.take(containing: area)
    func read(_ box: CGRect) async throws -> Meeting {
      let words = try await frame.read(in: box.insetBy(dx: 1, dy: 1))
      let value = try Meeting.read(words)
      steps += 1
      return value
    }
    let a = try await read(split.left)
    let b = try await read(split.right)
    let first = try Meeting.earlier(a, b)
    let winner = earlier ? first : (a.minutes == first.minutes ? b : a)
    if let key = answerKey {
      guard a.minutes == key.0, b.minutes == key.1 else { throw Stop.uncertain }
    }
    try tick("comparing")
    try await pointer.move(to: winner.box)
    try one.verify(split.left)
    try two.verify(split.right)
    guard two.app.isActive else { throw Stop.focus }
    return (winner, frame)
  }
}

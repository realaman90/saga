import AppKit
import ApplicationServices

extension NativeChecks {
  @MainActor static func scrolling() async throws {
    let win = CGRect(x: 40, y: 70, width: 600, height: 360)
    let split = ScrollLayout(
      window: win,
      boxes: [
        CGRect(x: 40, y: 100, width: 295, height: 330),
        CGRect(x: 345, y: 100, width: 295, height: 330),
      ])
    func reject(_ reason: Stop, _ check: () throws -> Void) throws {
      do {
        try check()
        preconditionFailure("Accepted an unavailable scroll")
      } catch let error as Stop { precondition(error == reason) }
    }
    try reject(.scrollArea) { _ = try ScrollLayout(window: win, boxes: []).choose("") }
    try reject(.scrollAmbiguous) { _ = try split.choose("") }
    try reject(.scrollArea) { _ = try split.choose("area-3") }
    try reject(.scrollArea) { _ = try split.choose("area-02") }
    try reject(.scrollArea) { _ = try split.choose("280, 100") }
    try require(try split.choose("area-2") == 1)
    try require(try split.choose("area-1") == 0)
    precondition(split.position(split.boxes[0]) == "left")
    precondition(split.position(split.boxes[1]) == "right")
    precondition(split.position(win) == "main")
    precondition(split.position(CGRect(x: 40, y: 70, width: 600, height: 125)) == "top")
    precondition(split.position(CGRect(x: 40, y: 330, width: 600, height: 100)) == "bottom")
    let sidebar = CGRect(x: 40, y: 110, width: 140, height: 300)
    let content = CGRect(x: 180, y: 110, width: 460, height: 300)
    let wide = ScrollLayout(window: win, boxes: [sidebar, content])
    try require(try wide.choose("") == 1)
    try reject(.scrollArea) { _ = try ScrollLayout(window: win, boxes: [sidebar]).choose("") }
    for role in [
      kAXSliderRole, kAXMenuRole, kAXTextFieldRole, kAXComboBoxRole,
      kAXIncrementorRole, kAXToolbarRole, kAXSheetRole, kAXScrollBarRole,
    ] {
      precondition(!ScrollPane.permits(role, ""))
    }
    for role in [kAXScrollAreaRole, "AXWebArea", "AXList", "AXTable", "AXDocument", kAXGroupRole] {
      precondition(ScrollPane.permits(role, ""))
      precondition(!ScrollPane.permits(role, kAXSecureTextFieldSubrole))
      precondition(!ScrollPane.permits(role, kAXDialogSubrole))
    }
    let old = SliderRange(-100, 400, 150)!
    precondition(!old.atScrollLimit(up: false) && !old.atScrollLimit(up: true))
    precondition(SliderRange(0, 1, 1)!.atScrollLimit(up: false))
    precondition(SliderRange(0, 1, 0)!.atScrollLimit(up: true))
    precondition(!SliderRange(0, 1, 0.96)!.atScrollLimit(up: false))
    precondition(!old.scrolled(to: old, up: true))
    precondition(!old.scrolled(to: SliderRange(0, 400, 149)!, up: true))
    precondition(!old.scrolled(to: SliderRange(-100, 400, 155)!, up: true))
    precondition(old.scrolled(to: SliderRange(-100, 400, 155)!, up: false))
    let doc = CGRect(x: 40, y: 70, width: 590, height: 1310)
    let shifted = doc.offsetBy(dx: 0, dy: -318)
    precondition(ScrollMotion.moved(doc, shifted, in: win, up: false))
    precondition(ScrollMotion.moved(shifted, doc, in: win, up: true))
    precondition(!ScrollMotion.moved(doc, shifted, in: win, up: true))
    precondition(!ScrollMotion.moved(doc, doc, in: win, up: false))
    precondition(!ScrollMotion.moved(doc, shifted.offsetBy(dx: 1, dy: 0), in: win, up: false))
    precondition(!ScrollMotion.moved(doc, shifted.insetBy(dx: 0, dy: 3), in: win, up: false))
    precondition(!ScrollMotion.moved(doc, doc.offsetBy(dx: 0, dy: -500), in: win, up: false))
    precondition(!ScrollMotion.isDocument(win, in: win))
    // Use a real cropped CGImage and the same sampling code as the compositor.
    let width = 512
    let height = 780
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for row in 0..<90 {
      ctx.setFillColor(gray: CGFloat((row * 29) % 70) / 100, alpha: 1)
      ctx.fill(
        CGRect(
          x: 12 + row * 37 % 155, y: row * 9, width: 150 + row * 23 % 190,
          height: row % 5 + 2))
    }
    let frame = Frame(
      pixels: ctx.makeImage()!, bounds: CGRect(x: 0, y: 0, width: width, height: height),
      display: 0, protectedBackground: false)
    func sample(_ top: Int) throws -> [UInt8] {
      try frame.samples(in: CGRect(x: 0, y: top, width: width, height: 256), scrolling: true)
    }
    let base = try sample(0)
    let stationary = ScrollMotion.offset(base, base, up: true)
    precondition(stationary == nil && ScrollMotion.offset([], base, up: false) == nil)
    for shift in [4, 17, 72, 122, 128, 144, 156] {
      let next = try sample(shift)
      for up in [false, true] {
        let start = up ? next : base
        let end = up ? base : next
        let actual = ScrollMotion.offset(start, end, up: up)
        try require(abs((actual ?? -10) - shift) <= 2)
        try require(ScrollMotion.offset(start, end, up: !up) == nil)
      }
    }
    var animated = base
    for i in 0..<animated.count where i % 64 > 42 && (80...128).contains(i / 64) {
      animated[i] = UInt8((i * 13) % 256)
    }
    let periodic = (0..<16384).map { UInt8($0 / 64 % 8 < 3 ? 0 : 250) }
    let repeated = Array(periodic.dropFirst(256)) + Array(periodic.prefix(256))
    for up in [false, true] {
      try require(ScrollMotion.offset(base, animated, up: up) == nil)
      try require(ScrollMotion.offset(periodic, repeated, up: up) == nil)
    }
    for code: Stop in [.scrollArea, .scrollRequest, .scrollUnverified] {
      precondition(Stop.policy(code.rawValue) == code && !code.explanation.isEmpty)
    }
    let hidden = NSWindow(contentRect: win, styleMask: [.titled], backing: .buffered, defer: false)
    let local = CGPoint(x: 180, y: 120)
    for pixels: Int32 in [-142, 142, 640, -640, 1, -1, 0, 641, -641] {
      guard
        let native = NSEvent.mouseEvent(
          with: .mouseMoved, location: local, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: hidden.windowNumber,
          context: nil, eventNumber: 0, clickCount: 0, pressure: 0),
        let event = native.cgEvent?.copy()
      else { throw Stop.unsupported }
      if pixels == 0 || abs(pixels) > 640 {
        try reject(.unsupported) { try ComputerEvent.verticalWheel(event, pixels: pixels) }
        continue
      }
      try ComputerEvent.verticalWheel(event, pixels: pixels)
      guard let actual = NSEvent(cgEvent: event) else { throw Stop.unsupported }
      try require(actual.type == .scrollWheel && actual.window == hidden)
      try require(actual.hasPreciseScrollingDeltas && actual.scrollingDeltaY == CGFloat(pixels))
      try require(actual.scrollingDeltaX == 0 && actual.locationInWindow == local)
      try require(event.flags.isEmpty && !hidden.isVisible)
    }
    let defaults = UserDefaults.forTest()
    let prefs = Preferences.forTest(defaults: defaults, vault: TestVault())
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    for up in [false, true] {
      let op = up ? "scrollUp" : "scrollDown"
      let net = FixtureTransport()
      net.replies = [message(#"{"op":"\#(op)"}"#)]
      let brain = try Brain(preferences: prefs, transport: net, bundle: policy)
      let step = try await brain.ask([
        "mode": "live", "input": "voice", "text": up ? "Scroll up" : "Go down",
        "sharing": "map", "quick": false,
      ])
      precondition(step["op"] == op && step["deferScreen"] == "true")
      let end = try await brain.ask([
        "turn": 1, "result": "changed", "controls": [String](),
        "scrolled": ["op": op, "area": "area-1"],
      ])
      brain.close()
      precondition(end["type"] == "complete" && net.calls.count == 1 && prefs.latest?.frames == 0)
    }
    var usage = prefs.beginUsage()
    usage.finish(
      phase: "scrolling", steps: 0, failure: .scrollUnverified, hint: nil,
      scrolls: StepCounts(requested: 2, sent: 1, verified: 0))
    precondition(usage.detail.contains("Scrolling: 2 wanted, 1 done, 0 checked."))
    precondition(usage.code == "scroll-unverified" && usage.frames == 0)
    precondition(!prefs.beginUsage().detail.contains("Scrolling"))
    print(
      "Pane selection, directed movement, animation rejection and one-call local scroll passed.")
  }
}

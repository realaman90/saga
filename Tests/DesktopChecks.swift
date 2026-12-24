import AppKit

extension NativeChecks {
  @MainActor static func desktop() async throws {
    try barTracking()
    toolDecoration()
    try await applicationNames()
    var transition = FocusTransition(origin: 11, expected: 42)
    try require(try !transition.check(11))
    try require(try !transition.check(nil))
    try require(try transition.check(42))
    try require(try transition.check(42))
    precondition((try? transition.check(11)) == nil)
    var interrupted = FocusTransition(origin: 11, expected: 42)
    precondition((try? interrupted.check(99)) == nil)
    var startup = FocusStability<String>(expected: 42)
    try require(try !startup.confirm(front: nil, window: nil, same: ==))
    try require(try !startup.confirm(front: 42, window: "splash", same: ==))
    try require(try !startup.confirm(front: 42, window: nil, same: ==))
    try require(try !startup.confirm(front: 42, window: "primary", same: ==))
    try require(try !startup.confirm(front: 42, window: "document", same: ==))
    try require(try startup.confirm(front: 42, window: "document", same: ==))
    do {
      _ = try startup.confirm(front: 79, window: "document", same: ==)
      preconditionFailure("An unrelated foreground process counted as the requested app")
    } catch Stop.focus {}
    print("New apps wait for stable window evidence and reject unrelated focus changes.")
    for entry in ["Q", "Command+Q", "Shift+A", "Command+Command+D", "Option+X+Z", "Command+Space"] {
      precondition(SagaChord(entry) == nil)
    }
    precondition(SagaChord("Control+Option+S") != nil && SagaChord("Command+Shift+7") != nil)
    var speech = SpeechTurn()
    let turn = speech.begin()
    let initial = speech.update("Open", version: turn)!
    let update = speech.update("Open Calculator", version: turn)!
    precondition(!speech.end(version: turn, after: initial))
    precondition(speech.end(version: turn, after: update))
    precondition(speech.final("  Open Calculator ", version: turn) == "Open Calculator")
    precondition(speech.final("Open Calculator", version: turn) == nil)
    let next = speech.begin()
    precondition(speech.final("Open\nCalculator", version: next) == nil)
    // The Mac wrote down "how long do" and then nothing new for 1.4 s, while the person went on.
    var pause = SpeechPause()
    precondition(pause.left(sinceWords: 0, now: 1.1) == nil)
    for i in 0...30 { pause.hear(i % 4 == 0 ? 0.01 : 0.2, seconds: 0.046, at: Double(i) * 0.046) }
    let more = pause.left(sinceWords: 0, now: 1.1)!
    precondition(more > 0.7 && more < 0.9)
    for i in 31...60 { pause.hear(0.004, seconds: 0.046, at: Double(i) * 0.046) }
    precondition(pause.left(sinceWords: 0, now: 2) == nil)
    // A fan is not a voice, and loud music doesn't hold a request back forever.
    pause = SpeechPause()
    for i in 0...20 { pause.hear(0.2, seconds: 0.046, at: Double(i) * 0.046) }
    for i in 21...50 { pause.hear(0.02, seconds: 0.046, at: Double(i) * 0.046) }
    precondition(pause.left(sinceWords: 0.9, now: 2) == nil)
    for i in 0...100 { pause.hear(0.2, seconds: 0.046, at: 2 + Double(i) * 0.046) }
    precondition(pause.left(sinceWords: 3.9, now: 5) != nil && pause.left(sinceWords: 3.9, now: 6.5) == nil)
    print("A sentence ends when it is quiet, not when the Mac is slow to write it down.")
    let displays = [
      CGRect(x: 0, y: 0, width: 1512, height: 939),
      CGRect(x: -1200, y: -170, width: 1200, height: 940),
      CGRect(x: 0, y: 939, width: 1920, height: 1080),
    ]
    var placement = BarPosition()
    let size = CGSize(width: 262, height: 52)
    let desired = CGRect(origin: CGPoint(x: 320, y: 445), size: size)
    placement.save(desired, in: displays[0])
    for (index, display) in displays.enumerated() {
      let initial = placement.frame(size: size, in: display)
      precondition(display.contains(initial))
      precondition(BarPosition.display(for: initial, in: displays) == index)
      placement.obstacle = initial.insetBy(dx: 4, dy: 4)
      let moved = placement.frame(size: size, in: display)
      precondition(display.contains(moved) && !moved.intersects(initial))
      placement.obstacle = nil
      precondition(placement.frame(size: size, in: display) == initial)
    }
    precondition(placement.frame(size: size, in: displays[0]) == desired)
    // On the screen with the notch it sits in the notch, whatever place it has on another screen.
    let notched = NotchGeometry(
      screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
      visibleFrame: CGRect(x: 0, y: 67, width: 1512, height: 882),
      auxLeft: CGRect(x: 0, y: 950, width: 663, height: 32),
      auxRight: CGRect(x: 849, y: 950, width: 663, height: 32))
    precondition(notched.hasHardwareNotch && placement.isDockedToHardwareNotch(geometry: notched))
    precondition(
      placement.notchFrame(size: size, geometry: notched, expanded: true).maxY == notched.screenFrame.maxY)
    placement.leftNotch = true
    precondition(!placement.isDockedToHardwareNotch(geometry: notched))
    precondition(
      placement.notchFrame(size: size, geometry: notched, expanded: true).maxY
        <= notched.visibleFrame.maxY)
    // It waits at the notch, on the main screen without one, or where they put it.
    precondition(BarPosition.home(notches: [false, true], chosen: nil) == 1)
    precondition(BarPosition.home(notches: [false, false], chosen: nil) == 0)
    precondition(BarPosition.home(notches: [true, false], chosen: 1) == 1)
    precondition(BarPosition.home(notches: [true], chosen: 1) == 0)
    // It comes to the window they type in, or to the mouse when that moved last.
    precondition(BarPosition.looksAtWindow(typed: 1, mouse: 20))
    precondition(!BarPosition.looksAtWindow(typed: 20, mouse: 1))
    precondition(!BarPosition.looksAtWindow(typed: nil, mouse: 300))
    let gesture = try DraftGesture.decode(
      #"{"start":[500,500],"text":"Morning"}"#, labels: ["Morning"])
    let region = DraftPolicy.editorBox(CGRect(x: 100, y: 140, width: 900, height: 600))
    let point = try gesture.points(in: region)
    precondition(point.0 == CGPoint(x: region.midX, y: region.midY) && point.1 == nil)
    for payload in [
      #"{"start":[0,1001]}"#, #"{"start":[200,441],"end":[200,441]}"#,
      #"{"start":[500,500],"text":"Unapproved"}"#, #"{"start":[500,500],"shortcut":"enter"}"#,
    ] {
      precondition((try? DraftGesture.decode(payload, labels: ["Morning"])) == nil)
    }
    precondition(!Sharing.sensitive("API key") && Sharing.personal("API key"))
    precondition(Sharing.protectedApp("com.apple.KeychainAccess"))
    precondition(!DraftPolicy.tool("Share") && !DraftPolicy.tool("Delete"))
    precondition(
      DraftPolicy.safeCaption("Access token") && !DraftPolicy.safeCaption("PIN 48213"))
    // Permission changes must take effect on the next step, even with no
    // floating bar to capture or an earlier failed screen read.
    for (control, screen, expected) in [
      (false, true, Stop.control), (true, false, Stop.screen), (true, true, nil),
      (false, false, Stop.control), (true, true, nil),
    ] as [(Bool, Bool, Stop?)] {
      let access = MacAccess(control: control, screen: screen)
      do {
        try access.requireDesktop()
        precondition(expected == nil)
      } catch {
        precondition(error as? Stop == expected)
      }
    }
    print(
      "Hotkeys, speech turns, active display, gesture constraints, privacy and permission probes passed."
    )
  }

  // Dispatch AppKit's selectors to the actual tracking owner. A direct
  // Swift call would miss a mismatched Objective-C method name.
  @MainActor static func barTracking() throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let writer = Writer()
    writer.configureBar()
    let areas = writer.win.contentView!.trackingAreas.filter {
      ($0.owner as? Writer) === writer && $0.options.contains(.mouseEnteredAndExited)
    }
    precondition(areas.count == 1 && !writer.win.isVisible)
    let enter = #selector(NSResponder.mouseEntered(with:))
    let leave = #selector(NSResponder.mouseExited(with:))
    precondition(writer.responds(to: enter) && writer.responds(to: leave))
    for compact in [false, true, false] {
      writer.compact = compact
      for entering in [true, false] {
        guard let event = NSEvent.enterExitEvent(
          with: entering ? .mouseEntered : .mouseExited, location: .zero,
          modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
          eventNumber: 0, trackingNumber: 0, userData: nil)
        else { throw Stop.unconfirmed }
        let delivered = app.sendAction(entering ? enter : leave, to: areas[0].owner, from: event)
        precondition(delivered && writer.hovering == entering)
        precondition(writer.closeButton.isHidden == (compact || !entering))
        precondition(!writer.win.isVisible && !writer.sessionActive)
      }
    }
    print("Command bar tracking received AppKit enter and exit events in both sizes.")
  }

  static func toolDecoration() {
    typealias Node = ToolDecoration.Node
    let box = CGRect(x: 125, y: 34, width: 18, height: 19)
    let cell = CGRect(x: 121, y: 30, width: 34, height: 34)
    let point = CGPoint(x: 134, y: 43)
    let radio = Node(kind: .radio, box: box, hit: false, text: [], children: [])
    let symbol = Node(kind: .icon, box: cell, hit: true, text: [], children: [])
    let shortcut = Node(kind: .caption, box: box, hit: true, text: ["7"], children: [])
    func test(_ parts: [Node], _ bounds: CGRect? = nil, hit: Bool = false) -> Bool {
      let root = Node(kind: .wrapper, box: bounds ?? cell, hit: hit, text: [], children: parts)
      return ToolDecoration.owns(root, target: box, point: point, name: "polygon")
    }
    precondition(test([radio, symbol]) && test([shortcut, radio]))
    precondition(
      test([radio, Node(kind: .wrapper, box: cell, hit: false, text: [], children: [symbol])]))
    precondition(!test([radio, radio, symbol]) && !test([symbol]) && !test([radio], hit: true))
    precondition(
      !test([radio, symbol, shortcut]) && !test([radio, symbol], cell.insetBy(dx: -10, dy: -10)))
    precondition(
      !test([radio, Node(kind: .caption, box: cell, hit: true, text: ["other"], children: [])]))
    precondition(
      !test([
        radio,
        Node(kind: .icon, box: box.offsetBy(dx: 10, dy: 0), hit: true, text: [], children: []),
      ]))
    precondition(
      !test([Node(kind: .wrapper, box: cell, hit: false, text: [], children: [radio, symbol])]))
    precondition(
      !test(
        [radio]
          + Array(
            repeating: Node(kind: .icon, box: box, hit: false, text: [], children: []), count: 11)
          + [symbol]))
    precondition(!DraftTool.Proof.decoration.canRetry)
    print("Exclusive radio decoration, conflicting hits, ambiguous and unrelated controls passed.")
  }
}

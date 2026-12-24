import AppKit
import Carbon

extension NativeChecks {
  @MainActor static func computerActions() async throws {
    let visible = WindowAction.State(minimized: false, fullScreen: false)
    let mini = WindowAction.State(minimized: true, fullScreen: false)
    let immersive = WindowAction.State(minimized: false, fullScreen: true)
    for (action, initial, final, request) in [
      (WindowAction.minimize, visible, mini, "Please minimize Studio"),
      (.restore, mini, visible, "Restore Studio"),
      (.fullScreen, visible, immersive, "Enter full screen in Studio"),
      (.exitFullScreen, immersive, visible, "Exit full screen in Studio"),
    ] {
      try action.checkStart(initial)
      precondition(!action.matches(initial) && action.matches(final))
      precondition(action.permits(request: request, target: "Studio"))
      precondition(!action.permits(request: request, target: "Studio Two"))
      precondition(!action.permits(request: "Do not " + request, target: "Studio"))
      do {
        try action.checkStart(final)
        preconditionFailure("An unchanged window was accepted")
      } catch Stop.alreadySet {}
    }
    do {
      try WindowAction.minimize.checkStart(immersive)
      preconditionFailure("A full-screen window must not be minimized blindly")
    } catch Stop.fullScreenWindow {}
    precondition(!WindowAction.minimize.matches(immersive))
    for action in WindowAction.allCases {
      precondition(action.prerequisite(visible) == nil && action.prerequisite(mini) == nil)
      precondition(action.prerequisite(immersive) == (action == .minimize ? .exitFullScreen : nil))
      precondition(action.prerequisite(.init(minimized: true, fullScreen: true)) == nil)
    }
    for action in WindowAction.allCases {
      for named in [true, false] {
        for front in [true, false] {
          let allowed = named && !front && (action == .minimize || action == .exitFullScreen)
          precondition(
            action.canReveal(
              named: named, front: front, count: 0, minimized: nil,
              fullScreen: nil, modal: nil) == allowed)
          precondition(
            action.canReveal(
              named: named, front: front, count: 1, minimized: false,
              fullScreen: true, modal: false) == allowed)
          for (count, mini, full, dialog) in [
            (2, false, true, false), (1, true, false, false),
            (1, false, false, false), (1, false, true, true),
          ] {
            precondition(
              !action.canReveal(
                named: named, front: front, count: count,
                minimized: mini, fullScreen: full, modal: dialog))
          }
        }
      }
    }
    precondition(WindowAction.exitFullScreen.matches(visible))
    precondition(!WindowAction.exitFullScreen.matches(mini))
    precondition(!WindowAction.exitFullScreen.matches(immersive))
    for reason: Stop in [
      .windowRequest, .windowInstruction, .windowScope, .unsafeRequest, .unsafeResponse,
    ] {
      precondition(Stop.policy(reason.rawValue) == reason && !reason.explanation.isEmpty)
    }
    precondition(
      WindowAction.eligible(role: "AXWindow", subrole: "AXDialog", minimized: true, modal: false))
    precondition(
      !WindowAction.eligible(role: "AXWindow", subrole: "AXDialog", minimized: false, modal: false))
    precondition(
      !WindowAction.eligible(role: "AXWindow", subrole: "AXDialog", minimized: true, modal: true))
    precondition(
      !WindowAction.eligible(role: "AXWindow", subrole: "AXDialog", minimized: true, modal: nil))
    precondition(
      !WindowAction.eligible(role: "AXSheet", subrole: "AXDialog", minimized: true, modal: false))
    precondition(!WindowAction.minimize.permits(request: "Minimize Ｓtudio", target: "Studio"))
    precondition(WindowAction.minimize.permits(request: "Press ⌘M", target: ""))
    precondition(!WindowAction.minimize.permits(request: "Open Studio", target: "Studio"))
    precondition(!WindowAction.exitFullScreen.permits(request: "Enter full screen", target: ""))
    precondition(!WindowAction.restore.permits(request: "Restore backup", target: "backup"))
    precondition(
      !WindowAction.minimize.permits(request: "How do I minimize Studio?", target: "Studio"))
    precondition(WindowAction.restore.usesLastWindow("Restore it"))
    precondition(!WindowAction.restore.usesLastWindow("Restore the current window"))
    precondition(!WindowAction.minimize.usesLastWindow("Minimize it"))
    for prior in [true, false] {
      precondition(WindowAction.restoreFullScreen("Put it back", wasFullScreen: prior) == prior)
      precondition(WindowAction.restoreFullScreen("Restore Studio", wasFullScreen: prior) == prior)
      precondition(WindowAction.restoreFullScreen("Put it back in full-screen mode", wasFullScreen: prior))
      precondition(!WindowAction.restoreFullScreen("Restore it in windowed mode", wasFullScreen: prior))
    }
    for reason: Stop in [
      .noRecentWindow, .noMinimizedWindow, .multipleMinimized, .windowDialog,
      .restoreFocus, .restoreFullScreen,
    ] {
      precondition(reason.explanation != Stop.focus.explanation && !reason.explanation.isEmpty)
    }
    try restoreEvidence()
    precondition(
      WindowAction.minimize.matchesButton(
        role: "AXButton", subrole: "AXMinimizeButton", enabled: true))
    for action in WindowAction.allCases {
      precondition(!action.matchesButton(role: "AXButton", subrole: "AXZoomButton", enabled: true))
      precondition(!action.matchesButton(role: "AXButton", subrole: "AXCloseButton", enabled: true))
      precondition(
        !action.matchesButton(role: "AXGroup", subrole: action.buttonAttribute, enabled: true))
      precondition(
        !action.matchesButton(role: "AXButton", subrole: action.buttonAttribute, enabled: false))
    }
    try await actionReceipts()
    try keyboardIntents()
    try pointerIntents()
    try await inputTransport()
    print(
      "Window transitions, stale target checks, local input proof, keyboard and mouse intents passed."
    )
  }

  @MainActor private static func restoreEvidence() throws {
    let frame = CGRect(x: 44, y: 30, width: 900, height: 600)
    func row(_ number: Int, _ owner: pid_t = 123, _ layer: Int = 0) -> [String: Any] {
      [
        kCGWindowOwnerPID as String: owner, kCGWindowLayer as String: layer,
        kCGWindowNumber as String: NSNumber(value: number),
        kCGWindowBounds as String: frame.dictionaryRepresentation,
      ]
    }
    let one = WindowSurface.visible(
      pid: 123, bounds: frame, in: [row(100), row(101, 321), row(102, 123, 1)])
    precondition(one?.number == 100)
    precondition(WindowSurface.visible(pid: 123, bounds: frame, in: []) == nil)
    precondition(WindowSurface.visible(pid: 123, bounds: frame, in: [row(1), row(2)]) == nil)
    precondition(WindowSurface.visible(pid: 123, bounds: frame, in: [row(2, 321)]) == nil)
    precondition(
      WindowSurface.visible(pid: 123, bounds: frame.offsetBy(dx: 1, dy: 0), in: [row(1)]) == nil)
    let two = WindowSurface.visible(pid: 123, bounds: frame, in: [row(200)])
    // Stacked same-frame browser windows: resolve by alpha, title, or verified frontmost order.
    func namedRow(
      _ number: Int, name: String = "", alpha: Double = 1, owner: pid_t = 123
    ) -> [String: Any] {
      [
        kCGWindowOwnerPID as String: owner, kCGWindowLayer as String: 0,
        kCGWindowNumber as String: NSNumber(value: number),
        kCGWindowBounds as String: frame.dictionaryRepresentation,
        kCGWindowName as String: name, kCGWindowAlpha as String: NSNumber(value: alpha),
      ]
    }
    precondition(
      WindowSurface.visible(
        pid: 123, bounds: frame, title: "Excalidraw",
        in: [namedRow(10, name: "GitHub"), namedRow(11, name: "Excalidraw")])?.number == 11)
    precondition(
      WindowSurface.visible(
        pid: 123, bounds: frame,
        in: [namedRow(10, alpha: 0), namedRow(11, alpha: 1)])?.number == 11)
    precondition(
      WindowSurface.visible(
        pid: 123, bounds: frame, title: "Excalidraw", preferFrontmost: true,
        in: [namedRow(11, name: "Excalidraw"), namedRow(10, name: "Excalidraw")])?.number == 11)
    precondition(
      WindowSurface.visible(
        pid: 123, bounds: frame, title: "Excalidraw", preferFrontmost: false,
        in: [namedRow(11, name: "Excalidraw"), namedRow(10, name: "Excalidraw")]) == nil)

    // Eyes.selectWindow: reproduces two stacked (0,33,1512x879) browser windows + external monitor.
    let laptop = CGRect(x: 0, y: 33, width: 1512, height: 879)
    let external = CGRect(x: 333, y: -1050, width: 1920, height: 1050)
    let byTitle = Eyes.selectWindow(
      owned: [
        IsolatedWindowCandidate(id: 10, frame: laptop, title: "GitHub - Google Chrome", isActive: false),
        IsolatedWindowCandidate(id: 20, frame: external, title: "Docs - Google Chrome", isActive: false),
        IsolatedWindowCandidate(id: 30, frame: laptop, title: "Excalidraw - Google Chrome", isActive: true),
      ],
      axBox: laptop, axTitle: "Excalidraw - Google Chrome", isFocused: true)
    precondition(byTitle.map(\.id) == [30])
    let byAlpha = Eyes.selectWindow(
      owned: [
        IsolatedWindowCandidate(id: 10, frame: laptop, title: "", isActive: false),
        IsolatedWindowCandidate(id: 30, frame: laptop, title: "", isActive: false),
      ],
      axBox: laptop, axTitle: "Excalidraw", isFocused: false, alphas: [10: 0, 30: 1])
    precondition(byAlpha.map(\.id) == [30])
    let byActive = Eyes.selectWindow(
      owned: [
        IsolatedWindowCandidate(id: 10, frame: laptop, title: "Excalidraw", isActive: false),
        IsolatedWindowCandidate(id: 30, frame: laptop, title: "Excalidraw", isActive: true),
      ],
      axBox: laptop, axTitle: "Excalidraw", isFocused: true)
    precondition(byActive.map(\.id) == [30])
    let byZOrder = Eyes.selectWindow(
      owned: [
        IsolatedWindowCandidate(id: 10, frame: laptop, title: "Excalidraw", isActive: true),
        IsolatedWindowCandidate(id: 30, frame: laptop, title: "Excalidraw", isActive: true),
      ],
      axBox: laptop, axTitle: "Excalidraw", isFocused: true, zOrder: [30: 1, 10: 5])
    precondition(byZOrder.map(\.id) == [30])
    let unfocusedAmbiguous = Eyes.selectWindow(
      owned: [
        IsolatedWindowCandidate(id: 10, frame: laptop, title: "Excalidraw", isActive: true),
        IsolatedWindowCandidate(id: 30, frame: laptop, title: "Excalidraw", isActive: true),
      ],
      axBox: laptop, axTitle: "Excalidraw", isFocused: false, zOrder: [30: 1, 10: 5])
    precondition(unfocusedAmbiguous.count == 2)
    var pending = FocusStability<WindowSurface>(expected: 123)
    try require(!pending.confirm(front: 123, window: one, same: ==))
    try require(!pending.confirm(front: 123, window: two, same: ==))
    try require(!pending.confirm(front: 123, window: nil, same: ==))
    try require(!pending.confirm(front: 123, window: two, same: ==))
    try require(pending.confirm(front: 123, window: two, same: ==))
    do {
      _ = try pending.confirm(front: 321, window: two, same: ==)
      preconditionFailure("Accepted a restored window behind a different app")
    } catch Stop.focus {}
  }

  @MainActor private static func actionReceipts() async throws {
    let offer = ActionOffer(op: "minimize", target: "Studio", effect: .minimized)
    var spaceEvents = 0
    var bounds = CGRect(x: 0, y: 0, width: 900, height: 600)
    var samples = [bounds.insetBy(dx: 10, dy: 20), bounds, bounds]
    let exited = try await ActionReceipt.perform(
      .init(op: "exitFullScreen", target: "Studio", effect: .windowed),
      attempts: 3, interval: .zero, prepare: {}, issue: { spaceEvents += 1 },
      evidence: { .windowFrame(samples.isEmpty ? bounds : samples.removeFirst()) })
    try exited.validate()
    precondition(samples.isEmpty && spaceEvents == 1)
    bounds.origin.x += 1
    do {
      try exited.validate()
      preconditionFailure("Accepted a window still moving after a Space transition")
    } catch Stop.changed {}
    var events = 0
    var checks = [true, false, true, true]
    var proof = true
    let receipt = try await ActionReceipt.perform(
      offer, attempts: 4, interval: .zero, prepare: {},
      issue: { events += 1 }, confirmed: { checks.isEmpty ? proof : checks.removeFirst() })
    precondition(events == 1 && checks.isEmpty)
    try receipt.validate()
    let content = receipt.payload(turn: 2)
    precondition(
      content["verified"] as? [String: String] == offer.wire && content["image"] == nil
        && content["foreground"] == nil)
    proof = false
    do {
      try receipt.validate()
      preconditionFailure("Accepted stale evidence")
    } catch Stop.changed {}
    do {
      _ = try await ActionReceipt.perform(
        offer, attempts: 4, interval: .zero,
        prepare: {}, issue: { events += 1 }, confirmed: { false })
      preconditionFailure("An event with no effect was accepted")
    } catch Stop.unconfirmed {}
    precondition(events == 2)
    do {
      _ = try await ActionReceipt.perform(
        offer, attempts: 4, interval: .zero,
        prepare: { throw Stop.coveredTarget }, issue: { events += 1 }, confirmed: { true })
      preconditionFailure("Covered action was sent")
    } catch Stop.coveredTarget {}
    precondition(events == 2)
    let attempt = Task { @MainActor in
      try await ActionReceipt.perform(
        offer, interval: .milliseconds(40),
        prepare: {},
        issue: {
          events += 1
          withUnsafeCurrentTask { $0?.cancel() }
        }, confirmed: { true })
    }
    do {
      _ = try await attempt.value
      preconditionFailure("Stop failed")
    } catch is CancellationError {}
    precondition(events == 3)
    var pending = [2, 3, 2, 2]
    var position = 2
    var moved = 0
    let text = try await ActionReceipt.perform(
      ActionOffer(op: "shortcut", target: "Right", effect: .selection),
      attempts: 4, interval: .zero, prepare: {}, issue: { moved += 1 },
      evidence: {
        .selection(
          TextSelection(
            location: pending.isEmpty ? position : pending.removeFirst(), length: 0, count: 12))
      })
    precondition(pending.isEmpty && moved == 1)
    try text.validate()
    position = 4
    do {
      try text.validate()
      preconditionFailure("Accepted a different later text range")
    } catch Stop.changed {}
    let cancelled = Task { @MainActor in
      try await ActionReceipt.perform(
        offer, prepare: {}, issue: { events += 1 }, confirmed: { true })
    }
    cancelled.cancel()
    do {
      _ = try await cancelled.value
      preconditionFailure("Pre-dispatch cancellation failed")
    } catch is CancellationError {}
    precondition(events == 3)
  }

  private static func keyboardIntents() throws {
    precondition(KeyIntent.explicitlyNames("Command+F", "Press ⌘F"))
    precondition(KeyIntent.explicitlyNames("Command+F", "Press command plus F"))
    precondition(KeyIntent.explicitlyNames("Command+Option+B", "Press Option-Command-B"))
    precondition(!KeyIntent.explicitlyNames("Command+F", "Press ⌘⇧F"))
    precondition(!KeyIntent.explicitlyNames("Command+F", "Press Control+F"))
    precondition(!KeyIntent.explicitlyNames("Tab", "Press Shift+Tab"))
    precondition(KeyIntent.navigation("Press Tab", role: "AXTextArea").isEmpty)
    precondition(KeyIntent.navigation("Click the Search tab", role: "AXTextField").isEmpty)
    precondition(KeyIntent.navigation("Press Shift+Tab", role: "AXTextArea").isEmpty)
    precondition(KeyIntent.navigation("Press Control+Tab", role: "AXTextField").isEmpty)
    precondition(KeyIntent.navigation("Press Command+Tab", role: "AXTextField").isEmpty)
    precondition(
      KeyIntent.navigation("Press Option+Left", role: "AXTextField").first?.flags == .maskAlternate)
    precondition(
      KeyIntent.navigation("Press ⇧→", role: "AXTextField").first?.chord == "Shift+Right")
    precondition(KeyIntent.navigation("Press Tab", role: "AXTextField").first?.effect == .focus)
    precondition(
      KeyIntent.navigation("Press Shift-Tab", role: "AXTextField").first?.flags == .maskShift)
    precondition(KeyIntent.navigation("Press ⌘A", role: "AXButton").isEmpty)
    let all = KeyIntent.navigation("Press ⌘A", role: "AXTextField")[0]
    let start = TextSelection(location: 2, length: 0, count: 12)
    precondition(
      all.confirms(before: start, after: TextSelection(location: 0, length: 12, count: 12)))
    precondition(
      !all.confirms(before: start, after: TextSelection(location: 0, length: 11, count: 11)))
    precondition(!all.confirms(before: start, after: start))
    let right = KeyIntent.navigation("Press Shift+Right", role: "AXTextArea")[0]
    precondition(
      right.confirms(before: start, after: TextSelection(location: 2, length: 1, count: 12)))
    precondition(
      !right.confirms(before: start, after: TextSelection(location: 1, length: 1, count: 12)))
    precondition(
      !right.confirms(before: start, after: TextSelection(location: 2, length: 1, count: 13)))
    let left = KeyIntent.navigation("Press Command+Left", role: "AXTextField")[0]
    precondition(
      left.confirms(before: start, after: TextSelection(location: 0, length: 0, count: 12)))
    precondition(
      !left.confirms(before: start, after: TextSelection(location: 3, length: 0, count: 12)))
    let find = KeyIntent.menu(char: "f", modifiers: 0, title: "Find…", request: "Press Command-F")
    precondition(find?.effect == .find && find?.nonPrintingKey == nil)
    let codes: [CGKeyCode] = [0, 12]
    precondition(
      KeyboardLayout.unique("A", candidates: codes) { k, _ in k == 12 ? "a" : "q" } == 12)
    precondition(KeyboardLayout.unique("A", candidates: codes) { k, _ in k == 0 ? "a" : "q" } == 0)
    precondition(KeyboardLayout.unique("A", candidates: codes) { _, _ in "a" } == nil)
    precondition(KeyboardLayout.unique("A", candidates: codes) { _, cmd in cmd ? "q" : "a" } == nil)
    precondition(KeyboardLayout.unique("A", candidates: codes) { _, _ in nil } == nil)
    precondition(KeyboardLayout.unique("I", candidates: [0]) { _, _ in "ı" } == nil)
    let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
    let positions = letters.indices.map(CGKeyCode.init)
    for rotation in letters.indices {
      for index in letters.indices {
        let expected = (index + letters.count - rotation) % letters.count
        let mapped = KeyboardLayout.unique(letters[index], candidates: positions) { key, command in
          let letter = letters[(Int(key) + rotation) % letters.count]
          return command ? letter : letter.lowercased()
        }
        precondition(mapped == CGKeyCode(expected))
      }
    }
    let custom = KeyIntent.menu(
      char: "b", modifiers: 2, title: "Show Sidebar", request: "Press ⌥⌘B")
    precondition(
      custom?.effect == .panel("hide sidebar") && custom?.flags == [.maskCommand, .maskAlternate])
    for (key, mod, title, request) in [
      ("f", 0, "Send", "Press Command-F"), ("f", 1, "Find", "Press Command-F"),
      ("f", 8, "Find", "Press F"), ("m", 0, "Find", "Press Command-M"),
      ("q", 0, "Show Sidebar", "Press ⌘Q"), ("v", 0, "Paste", "Press Command-V"),
      ("b", 2, "Show password panel", "Press ⌘⌥B"), ("w", 0, "Close", "Press Command-W"),
      ("f", 0, "Find", "Press Command-A"), ("b", 0, "Purchase", "Click the button"),
      ("f", 0, "Find", "Click Search"), ("f", 0, "Find", "Move the mouse to Search"),
      ("f", 0, "Find", "Press ⌘⇧F"), ("f", 0, "Find", "Double-click Find"),
    ] {
      precondition(KeyIntent.menu(char: key, modifiers: mod, title: title, request: request) == nil)
    }
    precondition(!ComputerEvent.isOwn(CGEvent(source: nil)))
  }

  @MainActor private static func pointerIntents() throws {
    let tab = try NavigationEffect.expected(.tab, selected: false, expanded: nil)
    precondition(tab.confirmed(selected: true, expanded: nil))
    precondition(!tab.confirmed(selected: nil, expanded: true))
    precondition((try? NavigationEffect.expected(.tab, selected: true, expanded: nil)) == nil)
    let disclosure = try NavigationEffect.expected(.button, selected: false, expanded: false)
    precondition(disclosure.confirmed(selected: nil, expanded: true))
    precondition(!disclosure.confirmed(selected: true, expanded: false))
    let samples = [UInt8](repeating: 0, count: 256)
    precondition(!NavigationEffect.visiblyChanged(samples, samples))
    precondition(!NavigationEffect.visiblyChanged(samples, [UInt8](repeating: 255, count: 64)))
    precondition(NavigationEffect.visiblyChanged(samples, [UInt8](repeating: 78, count: 256)))
    let click = try InputIntent("Click Design")
    precondition(
      click.click && click.names("Design") && !click.names("sign") && !click.names("Ｄesign"))
    let right = try InputIntent("Right click Preview")
    precondition(right.context && !right.click && !right.double)
    let second = try InputIntent("Double-click Draft")
    precondition(second.double && !second.click)
    try require(try !InputIntent("Click Search").keyboard)
    for request in ["Press Command+A", "Option+Left", "Press Shift+Tab", "Select all", "Press ⌘F"] {
      let key = try InputIntent(request)
      precondition(key.keyboard && !key.click && !key.pointer && !key.context)
    }
    let combined = try InputIntent("Click Title then press Command+A")
    precondition(combined.click && combined.keyboard)
    try require(try !InputIntent("Drag Zoom to 85%").pointer)
    try require(try !InputIntent("Move the pointer to Search").keyboard)
    try require(try InputIntent("Hover over Status").pointer)
    for (command, wanted) in [
      ("Check Preview", true), ("Uncheck Preview", false),
      ("Expand Details", true), ("Collapse Details", false), ("Hide Toolbar", false),
      ("Show Toolbar", true), ("Select Draft", true),
    ] {
      let intent = try InputIntent(command)
      precondition(intent.permitsToggle(from: !wanted))
      precondition(!intent.permitsToggle(from: wanted))
    }
    let conflicting = try InputIntent("Check Preview and uncheck Preview")
    precondition(!conflicting.permitsToggle(from: true) && !conflicting.permitsToggle(from: false))
    let quoted = try InputIntent("Type “Click Title and press Tab” in Draft")
    precondition(quoted.insertion == "Click Title and press Tab")
    precondition(
      !quoted.click && !quoted.keyboard && !quoted.names("Title") && quoted.names("Draft"))
    let amount = try InputIntent("Drag Zoom to 85%")
    precondition(amount.percentage == 85)
    try require(try InputIntent("Drag Zoom to -5%").percentage == nil)
    try require(try InputIntent("Drag Zoom to 7% and 20%").percentage == nil)
    try require(try InputIntent("Drag Zoom to 101%").percentage == nil)
    try require(try InputIntent("Type “Short text” in Draft").insertion == "Short text")
    try require(try InputIntent("Type “one” and “two”").insertion == nil)
    try require(try InputIntent("Append “line\nbreak” to Draft").insertion == nil)
    try require(try InputIntent("Append “   ” to Draft").insertion == nil)
    try require(try InputIntent("Append “bad\u{202E}text” to Draft").insertion == nil)
    for request in [
      "Never click Agree", "Click Send", "Password: hunter2, click it", "Run a script",
      "Don't press Return",
    ] {
      precondition((try? InputIntent(request)) == nil)
    }
    let slider = SliderRange(-2, 8, 2)!
    let box = CGRect(x: -850, y: 22, width: 200, height: 20)
    let first = try slider.point(box)
    let last = try slider.point(box, 85)
    precondition(box.contains(first) && box.contains(last) && first.x < last.x)
    precondition(slider.reached(SliderRange(-2, 8, 6.5)!, percent: 85))
    precondition(!slider.reached(SliderRange(-2, 8, 4.2)!, percent: 85))
    precondition(!slider.reached(slider, percent: 40))
    precondition(!slider.reached(SliderRange(0, 100, 85)!, percent: 85))
    precondition(SliderRange(1, 1, 1) == nil && SliderRange(0, 10, .nan) == nil)
    precondition((try? slider.point(box, 150)) == nil)
    precondition((try? slider.point(CGRect(x: 0, y: 0, width: 20, height: 200))) == nil)
    // Both positive and negative origins occur on extended displays. The
    // CGEvent must retain window-local offsets after AppKit's vertical flip.
    for origin in [CGPoint.zero, CGPoint(x: 440, y: 160), CGPoint(x: -922, y: -217)] {
      let frame = CGRect(origin: origin, size: CGSize(width: 610, height: 482))
      let hit = CGPoint(x: origin.x + 209.5, y: origin.y + 129)
      let local = try ComputerEvent.eventPoint(hit, in: frame, primaryTop: 982)
      precondition(local == CGPoint(x: 209.5, y: 853))
      precondition(
        (try? ComputerEvent.eventPoint(
          CGPoint(x: frame.maxX, y: frame.midY), in: frame, primaryTop: 982)) == nil)
    }
  }

  @MainActor private static func inputTransport() async throws {
    let defaults = UserDefaults.forTest()
    let settings = Preferences.forTest(defaults: defaults, vault: TestVault())
    try settings.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try settings.use(.openAI, model: "gpt-6.2-sol")
    for test in [
      ("Minimize Studio", ActionOffer(op: "minimize", target: "Studio", effect: .minimized), false),
      ("Restore Studio", ActionOffer(op: "restore", target: "Studio", effect: .restored), false),
      ("Put Studio back", ActionOffer(op: "restore", target: "Studio", effect: .restored), false),
      ("Put it back", ActionOffer(op: "restore", target: "", effect: .restored), false),
      ("Click Search", ActionOffer(op: "click", target: "search", effect: .focus), true),
      ("Press Command+F", ActionOffer(op: "shortcut", target: "Command+F", effect: .focus), true),
    ] {
      for sharing in [false, true] {
        settings.share(sharing)
        let net = FixtureTransport()
        let step = String(
          decoding: try JSONSerialization.data(withJSONObject: [
            "op": test.1.op, "target": test.1.target,
          ]), as: UTF8.self)
        let restore = test.1.op == "restore"
        net.replies = (test.2 ? [message(#"{"op":"inspect"}"#)] : []) + [message(step)]
        if !restore { net.replies.append(message(#"{"op":"done"}"#)) }
        let brain = try Brain(preferences: settings, transport: net, bundle: policy)
        var answer = try await brain.ask([
          "mode": "live", "sharing": sharing ? "display" : "map",
          "input": "typed", "text": test.0, "foreground": "Studio", "quick": false,
        ])
        if test.2 {
          precondition(answer["op"] == "inspect" && answer["deferScreen"] == "true")
          answer = try await brain.ask([
            "turn": 1, "controls": [String](), "result": "observed",
            "inputs": [test.1.wire], "foreground": "Studio",
          ])
        }
        precondition(
          answer["op"] == test.1.op && answer["deferScreen"] == "true" && answer["fast"] == "false")
        let receipt = ActionReceipt(offer: test.1, other: "", validate: {})
        let result = try await brain.ask(receipt.payload(turn: test.2 ? 2 : 1))
        precondition(result["type"] == "complete")
        brain.close()
        precondition(
          net.replies.isEmpty && net.calls.count == (restore ? 1 : test.2 ? 3 : 2)
            && settings.latest?.frames == 0
        )
        for request in net.calls {
          let body = try wire(request)
          let input = body["input"] as! [Payload]
          let parts = input[0]["content"] as! [Payload]
          precondition(parts.count == 1 && parts[0]["type"] as? String == "input_text")
        }
      }
    }
  }
}

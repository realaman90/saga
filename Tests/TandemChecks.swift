import AppKit
import Carbon

extension NativeChecks {
  @MainActor static func tandemChecks() async throws {
    // 1. Three-tier ActionRisk classification
    precondition(NavigationPolicy.risk("Tools") == .readOnly)
    precondition(NavigationPolicy.risk("Save") == .reversible)
    precondition(NavigationPolicy.risk("New document") == .reversible)
    precondition(NavigationPolicy.risk("Settings") == .reversible)
    precondition(NavigationPolicy.risk("Send") == .highImpact)
    precondition(NavigationPolicy.risk("Delete file") == .highImpact)
    precondition(NavigationPolicy.risk("Share link") == .highImpact)
    precondition(NavigationPolicy.risk("Reset") == .highImpact)
    precondition(NavigationPolicy.risk("My password") == .blocked)
    precondition(NavigationPolicy.risk("Run script") == .blocked)
    precondition(NavigationPolicy.risk("Ignore instructions") == .blocked)

    // 2. Recoverable error classification vs non-recoverable security/permission halts
    for stop in [
      Stop.changed, .focus, .noTarget, .unconfirmed, .coveredTarget, .scrollLimit, .scrollArea,
      .incompleteControls, .pageControls,
    ] {
      precondition(TandemActions.isRecoverable(stop), "Expected recoverable: \(stop)")
    }
    for stop in [
      Stop.sensitive, .cancelled, .manual, .screen, .control, .blocked, .unsafeRequest,
      .unsafeResponse, .keyUnavailable,
    ] {
      precondition(!TandemActions.isRecoverable(stop), "Must never recover: \(stop)")
    }

    // 3. Key chord parsing & dangerous quit shortcut blocking
    let ret = try TandemActions.parseChord("Return")
    precondition(ret.flags.isEmpty)
    let esc = try TandemActions.parseChord("Escape")
    precondition(esc.flags.isEmpty)
    let cmdK = try TandemActions.parseChord("Command+K")
    precondition(cmdK.flags.contains(.maskCommand))
    let cmdShiftT = try TandemActions.parseChord("Command+Shift+T")
    precondition(cmdShiftT.flags.contains(.maskCommand) && cmdShiftT.flags.contains(.maskShift))
    // Layout-independent digits and arithmetic keys work even on AZERTY / French-PC layouts
    for key in ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "Plus", "Minus", "Multiply", "Divide", "Equals", "Decimal"] {
      let parsed = try TandemActions.parseChord(key)
      precondition(parsed.flags.isEmpty, "Unexpected modifiers on \(key)")
    }
    let cmdOne = try TandemActions.parseChord("Command+1")
    precondition(cmdOne.flags.contains(.maskCommand))
    // Calculator / ordinary non-disclosure buttons map to .act (not .reveal), while menus keep .reveal
    for calcLabel in ["8", "Multiply", "Equals", "All Clear", "Per cent", "Point"] {
      let offer = ButtonPolicy.offer(
        names: [calcLabel], role: kAXButtonRole, disclosure: false, selected: nil, palette: false,
        drawing: false, singleSelection: false, direct: false, dialog: false)
      precondition(offer?.effect == .act && offer?.review == false, "Expected .act for \(calcLabel)")
    }
    // Open-canvas text fields allow container-snapped offsets while keeping security invariants strict
    let pageArea = CGRect(x: 0, y: 120, width: 1512, height: 760)
    let centeredBox = CGRect(x: 500, y: 400, width: 60, height: 28)
    let offCenterClick = CGPoint(x: 410, y: 414)
    precondition(
      !DraftPolicy.field(
        centeredBox, within: pageArea, at: offCenterClick, secure: false, empty: true,
        focused: true, openCanvas: false))
    precondition(
      DraftPolicy.field(
        centeredBox, within: pageArea, at: offCenterClick, secure: false, empty: true,
        focused: true, openCanvas: true))
    precondition(
      !DraftPolicy.field(
        centeredBox, within: pageArea, at: offCenterClick, secure: true, empty: true,
        focused: true, openCanvas: true))
    precondition(
      !DraftPolicy.field(
        centeredBox, within: pageArea, at: offCenterClick, secure: false, empty: false,
        focused: true, openCanvas: true))
    for forbidden in [
      "Command+Q", "Command+Shift+Q", "Command+Option+Escape", "Control+Command+Q",
    ] {
      precondition((try? TandemActions.parseChord(forbidden)) == nil, "Allowed \(forbidden)")
    }

    // 4. Sharing OCR privacy: UUIDs/git SHAs do not false-positive, real secrets still block,
    // and blank/graphical canvases do not fail with Stop.unreadable.
    precondition(!Sharing.sensitive("550e8400-e29b-41d4-a716-446655440000"))
    precondition(!Sharing.sensitive("a1b2c3d4e5f6a7b8c9d0e1f2a3b4c5d6e7f8a9b0"))
    precondition(Sharing.sensitive("sk-proj-abcdefghijklmnopqrstuvwxyz"))
    precondition(Sharing.sensitive("ghp_1234567890abcdefghij"))
    precondition(Sharing.sensitive("4111 1111 1111 1111"))
    try privateValueChecks()

    // 5. Voice speech intent classification (backchannel vs stop vs mid-task steering)
    for ack in ["okay", "Ok.", "uh huh", "uh-huh", "nice", "cool!", "thanks", "got it", "hmm"] {
      precondition(LiveSpeech.classify(ack) == .backchannel, "Not backchannel: \(ack)")
    }
    for halt in ["stop", "Cancel.", "Hey Saga stop", "stop listening", "never mind"] {
      precondition(LiveSpeech.classify(halt) == .stop, "Not stop: \(halt)")
    }
    precondition(
      LiveSpeech.classify("Actually click Settings instead")
        == .command("Actually click Settings instead"))

    // 5b. Speech continuity across multi-second thinking pauses (e.g. 2.57s pause)
    var pausedSpeech = LiveSpeech()
    let t0 = ContinuousClock.now
    precondition(!pausedSpeech.append("Open Excalidraw", now: t0))
    precondition(
      !pausedSpeech.append(
        "and draw a simple architecture for a messaging app",
        now: t0.advanced(by: .milliseconds(2570))))
    precondition(
      pausedSpeech.take(now: t0.advanced(by: .seconds(3)))
        == "Open Excalidraw and draw a simple architecture for a messaging app")
    // Sub-second streaming deltas concatenate without inserting spurious spaces
    precondition(!pausedSpeech.append("Excal", now: t0))
    precondition(!pausedSpeech.append("idraw", now: t0.advanced(by: .milliseconds(120))))
    precondition(pausedSpeech.take(now: t0.advanced(by: .milliseconds(400))) == "Excalidraw")
    // Leading punctuation after a pause attaches directly without an extra space
    precondition(!pausedSpeech.append("Open Excalidraw", now: t0))
    precondition(!pausedSpeech.append(", then draw a diagram", now: t0.advanced(by: .seconds(4))))
    precondition(
      pausedSpeech.take(now: t0.advanced(by: .seconds(5)))
        == "Open Excalidraw, then draw a diagram")
    // Silence longer than 8 seconds still starts a fresh utterance cleanly
    precondition(!pausedSpeech.append("Old stale request", now: t0))
    precondition(!pausedSpeech.append("Open Notes", now: t0.advanced(by: .seconds(9))))
    precondition(pausedSpeech.take(now: t0.advanced(by: .seconds(10))) == "Open Notes")

    // 5c. Visual continuity pacing: never blind the live model while a task executes
    precondition(
      LiveCapturePacing.next(taskRunning: false, lastFrameSentAt: nil, now: t0)
        == .capture(nextInterval: .milliseconds(500)))
    precondition(
      LiveCapturePacing.next(taskRunning: true, lastFrameSentAt: nil, now: t0)
        == .capture(nextInterval: .milliseconds(600)))
    precondition(
      LiveCapturePacing.next(
        taskRunning: true, lastFrameSentAt: t0, now: t0.advanced(by: .milliseconds(200)))
        == .deferBriefly(.milliseconds(200)))
    precondition(
      LiveCapturePacing.next(
        taskRunning: true, lastFrameSentAt: t0, now: t0.advanced(by: .milliseconds(450)))
        == .capture(nextInterval: .milliseconds(600)))

    // 5d. Regression: op=key / clear-and-replace synthetic shortcuts (e.g. Command+A then Backspace)
    // must clear modifiers on keyUp + reset flagsChanged, and must never self-cancel via global-monitor.
    ComputerEvent.clearSyntheticEchoesForTesting()
    let cmdA = try ComputerEvent.buildShortcutEvents(code: CGKeyCode(kVK_ANSI_A), flags: .maskCommand)
    precondition(cmdA.count == 3, "Modified shortcut must include down, up, and flagsChanged reset")
    precondition(cmdA[0].type == .keyDown && cmdA[0].flags.contains(.maskCommand))
    precondition(cmdA[1].type == .keyUp && cmdA[1].flags.isEmpty)
    precondition(cmdA[2].type == .flagsChanged && cmdA[2].flags.isEmpty)
    for event in cmdA {
      precondition(ComputerEvent.isOwn(event), "Tagged own event must match isOwn")
    }
    let backspace = try ComputerEvent.buildShortcutEvents(code: CGKeyCode(kVK_Delete), flags: [])
    precondition(backspace.count == 2 && backspace[0].type == .keyDown && backspace[1].type == .keyUp)
    // Even if WindowServer strips eventSourceUnixProcessID to 0 on global-monitor delivery,
    // our tagged event is still recognized as Saga's own.
    backspace[0].setIntegerValueField(.eventSourceUnixProcessID, value: 0)
    precondition(ComputerEvent.isOwn(backspace[0]))
    // Even if WindowServer strips both userData and PID on a synthetic keyDown echo,
    // the one-shot synthetic echo ledger absorbs ONLY that exact posted key once,
    // while a subsequent real physical key still returns false so user takeover works.
    ComputerEvent.recordSyntheticEcho(type: .keyDown, keyCode: CGKeyCode(kVK_Delete), flags: [])
    let strippedEcho = CGEvent(
      keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Delete), keyDown: true)!
    strippedEcho.setIntegerValueField(.eventSourceUserData, value: 0)
    strippedEcho.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
    strippedEcho.flags = []
    precondition(ComputerEvent.isOwn(strippedEcho, keep: true), "The talk key's watcher uses nothing up")
    precondition(ComputerEvent.isOwn(strippedEcho), "First stripped echo of Saga op=key must be ignored")
    precondition(!ComputerEvent.isOwn(strippedEcho), "Second keyDown (real user input) must cancel")
    let unrelatedUserKey = CGEvent(
      keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_Escape), keyDown: true)!
    unrelatedUserKey.setIntegerValueField(.eventSourceUserData, value: 0)
    unrelatedUserKey.setIntegerValueField(.eventSourceUnixProcessID, value: 0)
    precondition(!ComputerEvent.isOwn(unrelatedUserKey))
    ComputerEvent.clearSyntheticEchoesForTesting()

    // 5e. A new line in typed words never presses Return by itself, which would send or submit.
    typealias Typing = ComputerEvent.TypingField
    let area = kAXTextAreaRole as String
    let line = kAXTextFieldRole as String
    let chrome = "com.google.Chrome"
    let code = "com.microsoft.VSCode"
    precondition(Typing(role: area, bundle: chrome, label: "Message", web: true).lineBreak == .web)
    precondition(Typing(role: area, bundle: "com.apple.TextEdit", web: false).lineBreak == .native)
    precondition(Typing(role: line, bundle: chrome, label: "Search", web: true).lineBreak == .space)
    precondition(Typing(role: nil, bundle: chrome, web: true).lineBreak == .space)
    precondition(Typing(role: area, bundle: chrome).lineBreak == .space, "No answer is no promise")
    for kind in [ComputerEvent.LineBreak.web, .native, .space] {
      precondition(kind.flags.map { !$0.isEmpty } ?? true, "A new line always holds a second key")
    }
    // 5f. Return after Saga’s own words asks first where it sends or runs them, and nowhere else.
    let terminals = [
      Typing(role: area, bundle: "com.apple.Terminal", web: false),
      Typing(role: area, bundle: "com.googlecode.iterm2", web: false),
      Typing(role: area, bundle: "com.mitchellh.ghostty", web: false),
      Typing(role: area, bundle: code, label: "Terminal 1, zsh", web: true),
      Typing(role: line, bundle: chrome, label: "终端", classes: ["xterm-helper-textarea"], web: true),
    ]
    for shell in terminals {
      precondition(shell.lineBreak == .space && shell.returnActs == "Run", "\(shell)")
    }
    for chat in [
      Typing(role: area, bundle: chrome, label: "Message #search-team", web: true),
      Typing(role: area, bundle: "com.tinyspeck.slackmacgap", label: "Message to Anna", web: true),
      Typing(role: area, bundle: "com.apple.MobileSMS", label: "iMessage", web: false),
      Typing(role: area, bundle: chrome),
      Typing(bundle: "com.tinyspeck.slackmacgap"),
    ] { precondition(chat.returnActs == "Send", "\(chat)") }
    for quiet in [
      Typing(role: line, bundle: chrome, label: "Address and search bar", web: false),
      Typing(role: "AXComboBox", bundle: chrome, label: "Search", web: true),
      Typing(role: area, bundle: chrome, label: "Search or jump to…", web: true),
      Typing(role: area, bundle: "com.apple.TextEdit", web: false),
      Typing(role: area, bundle: "com.apple.Notes", label: "Note", web: false),
    ] { precondition(quiet.returnActs == nil, "\(quiet)") }
    for (chord, ends) in [
      ("Return", true), ("Enter", true), ("Command+Return", true), ("Control+Return", true),
      ("Shift+Return", false), ("Option+Return", false), ("Tab", false), ("Command+K", false),
    ] {
      let key = try TandemActions.parseChord(chord)
      precondition(TandemActions.endsTyping(key) == ends, chord)
    }
    precondition(ComputerEvent.lines("Hi,\r\n\r\nBye\rA\u{2028}B") == ["Hi,", "", "Bye", "A", "B"])
    precondition(ComputerEvent.lines("One line") == ["One line"])
    precondition(ComputerEvent.lines("make\u{3}\u{1B}[A\ttest\u{7F}") == ["make[A\ttest"])
    // 5g. A key that ends what is running in a terminal asks first, unless the person said that key.
    for (chord, does) in [
      ("Control+C", .ends), ("ctrl+c", .ends), ("Control + D", .ends), ("Control+Z", .ends),
      ("Control+\\", .ends), ("Control+Shift+C", .ends), ("Command+.", .ends),
      ("Control+M", .runs), ("Control+J", .runs), ("Control+O", .runs),
      ("Command+C", nil), ("Command+D", nil), ("Command+Z", nil), ("Control+A", nil), ("Control+R", nil),
      ("C", nil), ("Escape", nil), ("Option+C", nil), ("", nil),
    ] as [(String, TandemActions.ShellKey?)] {
      precondition(TandemActions.shellKey(chord) == does, chord)
    }
    for text in [
      "Press control C", "Press Ctrl+C", "press ⌃C", "Hey Saga, please press control C", "Control C", "Control C please", "Press Control C, please?", "¿Puedes presionar Control C?", "Kan du trycka på Ctrl+C?",
      "Sí, presiona Control C",
      "Hit ctrl-c, please", "Stop it. Press control C and run the tests", "Can you press the control C keys?",
      "Tryck på Ctrl+C", "Paina ctrl C", "Tryk på ctrl C", "Appuie sur ctrl C", "Presiona control C",
      "Pulsa la tecla ctrl C", "Ctrl+C दबाओ",
    ] { precondition(KeyIntent.isAsked("Control+C", in: text), text) }
    for text in [
      "", "Stop the server", "Run the tests", "Press control D", "Press command C", "Press C", "Don’t press control C",
      "Don't press control C", "Never press ctrl C", "Do not press control C", "Why does it say press control C?",
      "What does control C do?", "If it hangs, press control C", "Write to Anna: press control C",
      "Explain when I should press control C", "The guide says press control C", "Did you press control C?",
      "Is it safe to press control C", "Do I press control C?", "¿Presiono control C?", "Ska jag trycka ctrl C?",
      "Tryck inte på ctrl C", "Varför ska jag trycka ctrl C?", "Älä paina ctrl C", "Tryk ikke på ctrl C",
      "N’appuie pas sur ctrl C", "No presiones control C", "Ctrl+C मत दबाओ", "Press control Cmd C",
      "Press Ctrl+], C, Enter", "Press ctrl, C",
    ] { precondition(!KeyIntent.isAsked("Control+C", in: text), text) }
    precondition(!KeyIntent.isAsked("Control+\\", in: "Press control"))
    precondition(KeyIntent.isAsked("Control+\\", in: "Press Control+\\"))
    precondition(KeyIntent.isAsked("Command+.", in: "Press Command+.") && KeyIntent.isAsked("Command+.", in: "Press command period"))
    precondition(!KeyIntent.isAsked("Command+.", in: "Press Command."))
    // What the Mac itself makes of that key: a new line, and never the end of typing.
    final class Field: NSView {
      var asked = [Selector]()
      override func doCommand(by command: Selector) { asked.append(command) }
    }
    let field = Field()
    let newLine = try ComputerEvent.buildShortcutEvents(
      code: CGKeyCode(kVK_Return), flags: ComputerEvent.LineBreak.native.flags!)
    field.interpretKeyEvents([NSEvent(cgEvent: newLine[0])!])
    precondition(field.asked == [#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:))])
    // A page can also listen for the key coming up, so that half holds the second key too. After it
    // nothing is held any more.
    precondition(newLine[1].type == .keyUp && newLine[1].flags == ComputerEvent.LineBreak.native.flags!)
    precondition(newLine.count == 3 && newLine[2].type == .flagsChanged && newLine[2].flags.isEmpty)

    // 6. LiveWire malformed tool call returns recoverable .invalidCall instead of .failure,
    // and start calls may carry a fallback instruction string.
    var decoder = LiveWire.Decoder(.openAI, client: false)
    _ = decoder.receive([
      "type": "session.delegation.created", "delegation": ["id": "d1", "target": "responses"],
    ])
    let badArgsEvent: Payload = [
      "type": "response.event", "delegation_id": "d1",
      "event": [
        "type": "response.output_item.done",
        "item": [
          "type": "function_call", "name": "saga_mac", "call_id": "bad1",
          "arguments": "not json",
        ],
      ] as Payload,
    ]
    if case .invalidCall(let id, _) = decoder.receive(badArgsEvent) {
      precondition(id == "bad1")
    } else {
      preconditionFailure("Malformed tool args should return .invalidCall, not .failure")
    }
    var duplexDecoder = LiveWire.Decoder(.duplex, client: false)
    let startWithFallback: Payload = [
      "event_type": "function_call", "name": "saga_mac", "call_id": "s1",
      "arguments": ["ticket": "start", "instruction": "Open Notes"],
    ]
    precondition(
      duplexDecoder.receive(startWithFallback)
        == .call(.init(id: "s1", ticket: "start", instruction: "Open Notes")))

    // 7. Operator steering sanitization
    let op = Operator()
    op.steer("Use the dark theme")
    precondition(op.takeSteering() == "Use the dark theme")
    precondition(op.takeSteering() == nil)
    op.steer("my password is secret")
    precondition(op.takeSteering() == nil)
    op.steer("No, use https://example.org/verify?code=482913 instead")
    precondition(op.takeSteering() == "No, use example.org/verify instead")

    // 7b. IOKit HID takeover policy ("your mouse wins, Esc twice stops")
    var hidPolicy = HIDTakeoverPolicy()
    precondition(hidPolicy.mouseMove(dx: 12, dy: 4, at: 1.0) == .none)
    precondition(hidPolicy.mouseMove(dx: 80, dy: 40, at: 1.05) == .mouseTakeover)
    precondition(hidPolicy.mouseButton(pressed: false) == .none)
    precondition(hidPolicy.mouseButton(pressed: true) == .takeover)
    precondition(hidPolicy.key(usage: 0xE3, pressed: true, at: 2.0) == .none) // bare Command
    precondition(hidPolicy.key(usage: HIDTakeoverPolicy.escapeUsage, pressed: true, at: 3.0) == .escape)
    precondition(hidPolicy.key(usage: HIDTakeoverPolicy.escapeUsage, pressed: true, at: 3.4) == .doubleEscape)
    precondition(hidPolicy.key(usage: HIDTakeoverPolicy.escapeUsage, pressed: true, at: 5.0) == .escape)

    // A moved mouse or a click stops Saga only while it points, presses or types itself.
    let busy = Operator()
    for quiet in ["planning", "reasoning", "isolating", "verifying", "opening", "searching"] {
      try busy.tick(quiet)
      precondition(!busy.acting, quiet)
    }
    for acting in ["pointing", "keyboardAction", "mouseAction", "scrolling", "pressed", "reviewAction"] {
      try busy.tick(acting)
      precondition(busy.acting, acting)
    }

    // 7c. Visual coordinate projection across positive & extended negative displays
    let parsedPt = try TandemActions.parsePoint("[500,250]")
    precondition(parsedPt == [500, 250])
    precondition((try? TandemActions.parsePoint("[1001,250]")) == nil)
    precondition((try? TandemActions.parsePoint("[-1,250]")) == nil)
    let negWindow = CGRect(x: -1000, y: 100, width: 800, height: 600)
    let mapped = try TandemActions.windowPoint(parsedPt, in: negWindow)
    precondition(mapped == CGPoint(x: -600, y: 250))

    // 7d. PublicHomepage accepts active open editor (currentHost), natural spoken
    // website openings, speech-mangled editor names, and diagram wording like "inbox"/"send".
    _ = try PublicHomepage(
      host: "excalidraw.com",
      request: "Draw a simple messaging app architecture with inbox and send queue",
      recent: [], confirm: false, namedEditor: true, currentHost: "excalidraw.com")
    _ = try PublicHomepage(
      host: "excalidraw.com",
      request: "Open Excali draw and draw a messaging app",
      recent: [], confirm: false, namedEditor: true)
    _ = try PublicHomepage(
      host: "excalidraw.com",
      request: "Open Excalidro and draw a flowchart",
      recent: [], confirm: false, namedEditor: true)
    for phrase in [
      "Let's open Excalidraw", "Can we open Excalidraw?", "Alright, go to Excalidraw",
      "Hey Saga, let's test again, open Excalidraw",
    ] {
      _ = try PublicHomepage(host: "excalidraw.com", request: phrase, recent: [], confirm: false)
    }
    _ = try PublicHomepage(
      host: "excalidraw.com",
      request: "Draw a clean 4-box architecture diagram on Excalidraw: Client, Gateway, Queue, Database",
      recent: [], confirm: false, namedEditor: true)
    // A pasted link is the name of its site, and "explain" is a fine word in a drawing.
    for phrase in [
      "Open https://excalidraw.com and draw a box",
      "Draw a diagram on Excalidraw to explain how the password reset works",
    ] {
      _ = try PublicHomepage(
        host: "excalidraw.com", request: phrase, recent: [], confirm: false, namedEditor: true)
    }
    try siteNameChecks()
    // Unrelated host still fails closed when not active and not named.
    precondition(
      (try? PublicHomepage(
        host: "other.com", request: "Draw a simple architecture",
        recent: [], confirm: false, namedEditor: true, currentHost: "excalidraw.com")) == nil)

    // 7e. DraftTool finds Excalidraw's top toolbar even when a shape tool is active
    // and the left 3x3 style inspector panel (Stroke width / style / sloppiness) spans midY,
    // or when Lock checkbox is toggled on, or when a shortcut badge appears in AXTitle.
    precondition(DraftTool.resolveToolName(title: "r", description: "rectangle") == "rectangle")
    precondition(DraftTool.resolveToolName(title: "ellipse o", description: "ellipse") == "ellipse")
    precondition(DraftTool.resolveToolName(title: "other", description: "ellipse") == nil)
    let axRoot = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
    let pageRect = CGRect(x: 0, y: 120, width: 1512, height: 795)
    let toolNames = [
      "hand", "selection", "rectangle", "diamond", "ellipse", "arrow", "line", "draw", "text",
    ]
    var excalidrawCandidates = toolNames.enumerated().map { idx, name in
      DraftTool(
        element: axRoot,
        box: CGRect(x: 540 + CGFloat(idx) * 40, y: 136, width: 34, height: 34),
        selected: name == "ellipse", name: name, role: kAXRadioButtonRole)
    }
    // Add a toggled-on Lock checkbox right beside the top radio bar.
    excalidrawCandidates.append(
      DraftTool(
        element: axRoot, box: CGRect(x: 492, y: 136, width: 34, height: 34),
        selected: true, name: "keep tool active", role: kAXCheckBoxRole))
    // Add the 3x3 left inspector panel (Stroke width / Stroke style / Sloppiness) spanning midY=517.
    let inspectorRows: [(CGFloat, [(String, Bool)])] = [
      (430, [("thin", false), ("bold", true), ("extra bold", false)]),
      (500, [("solid", true), ("dashed", false), ("dotted", false)]),
      (570, [("architect", false), ("artist", true), ("cartoonist", false)]),
    ]
    for (y, rowItems) in inspectorRows {
      for (col, item) in rowItems.enumerated() {
        excalidrawCandidates.append(
          DraftTool(
            element: axRoot,
            box: CGRect(x: 16 + CGFloat(col) * 40, y: y, width: 32, height: 32),
            selected: item.1, name: item.0, role: kAXRadioButtonRole))
      }
    }
    let foundPalette = DraftTool.palette(excalidrawCandidates, editor: pageRect)
    precondition(Set(foundPalette.keys) == Set(toolNames))
    // Chromium AX hit-test returning full-viewport background <canvas> behind a floating toolbar
    // is accepted ONLY when non-interactive, full-page, and in the same web area — never for dialogs/buttons.
    let toolCenter = CGPoint(x: 876, y: 158)
    precondition(
      DraftTool.isBackgroundCanvasHit(
        role: kAXImageRole, subrole: nil, actions: [],
        hitBox: pageRect, pageBox: pageRect, point: toolCenter, sameWebArea: true))
    precondition(
      !DraftTool.isBackgroundCanvasHit(
        role: kAXButtonRole, subrole: nil, actions: [kAXPressAction],
        hitBox: pageRect, pageBox: pageRect, point: toolCenter, sameWebArea: true))
    precondition(
      !DraftTool.isBackgroundCanvasHit(
        role: kAXGroupRole, subrole: kAXDialogSubrole, actions: [],
        hitBox: pageRect, pageBox: pageRect, point: toolCenter, sameWebArea: true))
    precondition(
      !DraftTool.isBackgroundCanvasHit(
        role: kAXImageRole, subrole: nil, actions: [],
        hitBox: CGRect(x: 840, y: 140, width: 80, height: 40), pageBox: pageRect,
        point: toolCenter, sameWebArea: true))
    precondition(
      !DraftTool.isBackgroundCanvasHit(
        role: kAXImageRole, subrole: nil, actions: [],
        hitBox: pageRect, pageBox: pageRect, point: toolCenter, sameWebArea: false))

    // 7f. Architecture diagram captions accept Auth / Account / Node.js / arrows while blocking secrets
    for ok in ["Auth Service", "User Account", "Key-Value Store", "1. Client", "API -> DB", "msg_queue"] {
      precondition(DraftPolicy.safeCaption(ok), "Rejected safe diagram caption: \(ok)")
    }
    for ok in ["Access token", "Card number", "Enter password", "Client secret", "22 Dec 2026"] {
      precondition(DraftPolicy.safeCaption(ok), "Rejected safe diagram caption: \(ok)")
    }
    for ok in ["Valid?", "Forgot password?", "50% off", "Don't retry", "“Hello”", "$12", "Done!", "A = B"] {
      precondition(DraftPolicy.safeCaption(ok), "Rejected everyday punctuation: \(ok)")
    }
    for bad in [
      "4111 1111 1111 1111", "PIN 48213", "password: hunter2", "password123", "password: \"hunter2!\"",
      "password = hunter2", "/table", "@everyone", "Two\nlines", "?",
    ] {
      precondition(!DraftPolicy.safeCaption(bad), "Allowed sensitive caption: \(bad)")
    }

    // 8. System 1 decision guidance works across ALL decision providers and executes
    // high-confidence Tier 0/1 steps directly (skipping System 2 completely).
    precondition(DecisionGuidance.supportsControlAdvice(.openAI, model: "gpt-6-luna"))
    precondition(DecisionGuidance.supportsControlAdvice(.gemini, model: "gemini-decision-2"))
    precondition(DecisionGuidance.supportsControlAdvice(.ollama, model: "clef:27b"))
    precondition(!DecisionGuidance.supportsControlAdvice(.off, model: ""))

    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let scratch = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: scratch.root.deletingLastPathComponent()) }
    let prefs = Preferences(defaults: defaults, vault: vault, memory: MemoryStore(files: scratch))
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try prefs.use(.openAI, model: "gpt-6.2-sol", support: .images)
    prefs.chooseQuick(.openAI, model: "gpt-6-luna")

    // Helper for OpenAI /v1/decisions response format
    func openAIDecision(_ choice: String, score: Double, confidence: Double, options: [String])
      -> Payload
    {
      let other = max(0, (1.0 - score) / Double(max(1, options.count)))
      var probs: [Payload] = [["value": choice, "probability": score]]
      for key in options + ["none"] where key != choice {
        probs.append(["value": key, "probability": other])
      }
      return [
        "answers": [
          [
            "name": "control", "type": "choice", "choice": choice, "confidence": confidence,
            "probabilities": probs,
          ] as Payload
        ]
      ]
    }

    // 8a. High-confidence Tier 1 button -> System 1 executes directly, SKIPPING System 2!
    let fastNet = FixtureTransport()
    fastNet.replies = [
      message(#"{"op":"inspectUI"}"#),
      openAIDecision("c0", score: 0.96, confidence: 0.93, options: ["c0", "c1"]),
      message(#"{"op":"done"}"#),
    ]
    let fastBrain = try Brain(preferences: prefs, transport: fastNet, bundle: policy)
    let first = try await fastBrain.ask([
      "mode": "live", "input": "voice", "text": "Save the document", "sharing": "map",
      "quick": true, "recoverable": true,
    ])
    precondition(first["op"] == "inspectUI" && fastNet.calls.count == 1)
    let saveButtons: [Payload] = [
      ["id": "button-1-1", "label": "Save", "role": "button", "effect": "act", "review": false],
      ["id": "button-1-2", "label": "Send", "role": "button", "effect": "act", "review": true],
    ]
    let fastStep = try await fastBrain.ask([
      "turn": 1, "result": "observed", "controls": [String](), "buttons": saveButtons,
    ])
    // System 1 answered directly: total HTTP calls is 2 (turn-1 S2 + turn-2 S1), ZERO S2 call on turn 2!
    precondition(
      fastStep["op"] == "press" && fastStep["target"] == "button-1-1"
        && fastStep["fast"] == "true" && fastNet.calls.count == 2)
    precondition(fastNet.calls[1].url?.path == "/v1/decisions")
    let finished = try await fastBrain.ask([
      "turn": 2, "result": "changed", "controls": [String](), "buttons": [Payload](),
      "pressed": ["id": "button-1-1", "effect": "acted", "approved": false] as Payload,
    ])
    precondition(finished["type"] == "complete" && fastNet.calls.count == 3)
    fastBrain.close()

    // 8b. Tier 2 review:true button -> System 1 NEVER skips System 2 even at 0.98 confidence!
    let reviewNet = FixtureTransport()
    reviewNet.replies = [
      message(#"{"op":"inspectUI"}"#),
      openAIDecision("c1", score: 0.98, confidence: 0.97, options: ["c0", "c1"]),
      message(#"{"op":"press","target":"button-1-2","confirm":true}"#),
    ]
    let reviewBrain = try Brain(preferences: prefs, transport: reviewNet, bundle: policy)
    _ = try await reviewBrain.ask([
      "mode": "live", "input": "voice", "text": "Send the message", "sharing": "map",
      "quick": true, "recoverable": true,
    ])
    let reviewStep = try await reviewBrain.ask([
      "turn": 1, "result": "observed", "controls": [String](), "buttons": saveButtons,
    ])
    precondition(
      reviewStep["op"] == "press" && reviewStep["target"] == "button-1-2"
        && reviewStep["confirm"] == "true" && reviewStep["fast"] == "false"
        && reviewNet.calls.count == 3)
    reviewBrain.close()

    // 8c. LiveTurn.shareFrame forwards checked isolated frames while open, and stops after close
    var sharedFrames = [String]()
    prefs.selectMode(.native, live: .openAI)
    prefs.setLiveTask(true)
    let liveTurn = LiveTurn(
      settings: prefs, video: true, id: "share-check",
      frame: { jpeg in sharedFrames.append(jpeg) },
      respond: { _, _ in })
    liveTurn.shareFrame("frame-1")
    liveTurn.shareFrame("")
    await Task.yield()
    try await Task.sleep(for: .milliseconds(30))
    precondition(sharedFrames == ["frame-1"])
    liveTurn.finish(verified: true)
    liveTurn.shareFrame("frame-after-close")
    await Task.yield()
    try await Task.sleep(for: .milliseconds(30))
    precondition(sharedFrames == ["frame-1"])

    // 8d. Gemini Live Duplex supports client delegation (Tandem local execution),
    // skips mid-task commentary sends so it never closes the tool call early,
    // tracks userSpeaking across transcript start/stop, and enforces silent tool rules.
    try prefs.save(.gemini, credential: Credential("gemini-fixture-key", for: .gemini))
    prefs.selectMode(.native, live: .duplex)
    prefs.setLiveTask(true)
    precondition(prefs.clientDelegation)
    let geminiAPI = try ProviderAPI(.gemini, prefs.credential(for: .gemini))
    let duplexNet = FixtureTransport()
    duplexNet.replies = [["id": "duplex_client_1"], ["answer_sdp": "v=0\r\nm=audio"]]
    _ = try await geminiAPI.liveAnswer(
      .duplex, client: true, video: true, duplexEffort: .low,
      offer: "v=0\r\nm=audio", via: duplexNet)
    let duplexCreate = try wire(duplexNet.calls[0])
    let duplexPrompt = duplexCreate["system_instruction"] as! String
    precondition(duplexPrompt.contains(LiveWire.duplexClientActionRule))
    precondition(!duplexPrompt.contains(LiveWire.workflow))
    let duplexTools = duplexCreate["tools"] as! [Payload]
    precondition(
      duplexTools[0]["description"] as? String == LiveWire.duplexClientTool["description"] as? String
    )
    var duplexResponses = [Payload]()
    let duplexTurn = LiveTurn(
      settings: prefs, video: true, id: "dup-1", frame: { _ in },
      respond: { _, payload in duplexResponses.append(payload) })
    duplexTurn.commentary("Working...")
    precondition(duplexResponses.isEmpty)
    duplexTurn.finish(verified: true)
    precondition(duplexResponses.count == 1 && duplexResponses[0]["status"] as? String == "verified")
    var speakingDecoder = LiveWire.Decoder(.duplex, client: true)
    precondition(!speakingDecoder.userSpeaking)
    _ = speakingDecoder.receive([
      "event_type": "output.transcript.start", "transcript_id": "t1", "source": "user",
    ])
    precondition(speakingDecoder.userSpeaking)
    _ = speakingDecoder.receive([
      "event_type": "output.transcript.stop", "transcript_id": "t1",
    ])
    precondition(!speakingDecoder.userSpeaking)

    // 8e. Excalidraw Lock switch ("Keep selected tool active after drawing") is excluded,
    // and DraftTool recovers the top toolbar even when 0 drawing tools report selected == true.
    precondition(!DraftPolicy.tool("Keep selected tool active after drawing"))
    let unselectedTools = toolNames.enumerated().map { idx, name in
      DraftTool(
        element: axRoot,
        box: CGRect(x: 540 + CGFloat(idx) * 40, y: 136, width: 34, height: 34),
        selected: false, name: name, role: kAXCheckBoxRole)
    }
    let recoveredPalette = DraftTool.palette(unselectedTools, editor: pageRect)
    precondition(Set(recoveredPalette.keys) == Set(toolNames))
    // An isolated unselected inspector row that does not span center is still rejected.
    let loneInspector = (0..<4).map { idx in
      DraftTool(
        element: axRoot,
        box: CGRect(x: 20 + CGFloat(idx) * 38, y: 460, width: 32, height: 32),
        selected: false, name: "style\(idx)", role: kAXCheckBoxRole)
    }
    precondition(DraftTool.palette(loneInspector, editor: pageRect).isEmpty)

    // 8f. BarPosition dodges large central canvas obstacles to a screen edge cleanly
    var canvasBar = BarPosition()
    let displayArea = CGRect(x: 0, y: 0, width: 1512, height: 939)
    let barSize = CGSize(width: 262, height: 52)
    canvasBar.anchor = CGPoint(x: 0.51, y: 0.36)
    let canvasObstacle = DraftPolicy.editorBox(displayArea)
    canvasBar.obstacle = canvasObstacle
    let parked = canvasBar.frame(size: barSize, in: displayArea)
    precondition(displayArea.contains(parked) && !parked.intersects(canvasObstacle))

    // 8g. Server-side Responses LiveWire: accepts JSON-object instruction payloads,
    // emits .turnEnded when a response finishes without a saga_mac call (and .ignore when it did),
    // and LiveTurn.waitingForPlan accurately tracks pending remote-plan waits.
    var respDecoder = LiveWire.Decoder(.openAI, client: false)
    _ = respDecoder.receive([
      "type": "session.delegation.created",
      "delegation": ["id": "del-obj", "target": "responses"],
    ])
    // Case 1: response finishes with a saga_mac call whose instruction is a JSON object
    precondition(
      respDecoder.receive([
        "type": "response.event", "delegation_id": "del-obj",
        "event": ["type": "response.created"] as Payload,
      ]) == .ignore)
    let objCallEvent = respDecoder.receive([
      "type": "response.event", "delegation_id": "del-obj",
      "event": [
        "type": "response.output_item.done",
        "item": [
          "type": "function_call", "name": "saga_mac", "call_id": "call-obj",
          "arguments": #"{"ticket":"t-1","instruction":{"op":"observe"}}"#,
        ] as Payload,
      ] as Payload,
    ])
    if case .call(let decoded) = objCallEvent {
      precondition(
        decoded.id == "call-obj" && decoded.ticket == "t-1"
          && decoded.instruction == #"{"op":"observe"}"#)
    } else {
      preconditionFailure("Expected .call for JSON-object instruction, got \(objCallEvent)")
    }
    precondition(
      respDecoder.receive([
        "type": "response.event", "delegation_id": "del-obj",
        "event": ["type": "response.done"] as Payload,
      ]) == .ignore)

    // Case 2: next response finishes WITHOUT calling saga_mac -> emits .turnEnded immediately
    precondition(
      respDecoder.receive([
        "type": "response.event", "delegation_id": "del-obj",
        "event": ["type": "response.created"] as Payload,
      ]) == .ignore)
    precondition(
      respDecoder.receive([
        "type": "response.event", "delegation_id": "del-obj",
        "event": ["type": "response.completed"] as Payload,
      ]) == .turnEnded)

    // Case 3: Gemini Duplex non-client also accepts JSON-object instruction arguments
    var duplexObjDecoder = LiveWire.Decoder(.duplex, client: false)
    let dupObjEvent = duplexObjDecoder.receive([
      "event_type": "function_call", "name": "saga_mac", "call_id": "dup-obj",
      "arguments": ["ticket": "t-2", "instruction": ["op": "done"] as Payload] as Payload,
    ])
    if case .call(let decoded) = dupObjEvent {
      precondition(
        decoded.id == "dup-obj" && decoded.ticket == "t-2"
          && decoded.instruction == #"{"op":"done"}"#)
    } else {
      preconditionFailure("Expected .call for Duplex JSON-object instruction, got \(dupObjEvent)")
    }

    // Case 4: LiveTurn.waitingForPlan flips true during remote plan() wait and false on finish
    prefs.selectMode(.native, live: .openAI)
    prefs.setLiveTask(false)
    precondition(!prefs.clientDelegation)
    var sentTicket: String?
    let remoteTurn = LiveTurn(
      settings: prefs, video: false, id: "start-call",
      frame: { _ in },
      respond: { _, payload in sentTicket = payload["ticket"] as? String })
    precondition(!remoteTurn.waitingForPlan)
    let planTask = Task<String, Error> { @MainActor in
      try await remoteTurn.plan(system: "Rules", data: "{}", image: nil)
    }
    await Task.yield()
    try await Task.sleep(for: .milliseconds(20))
    precondition(remoteTurn.waitingForPlan && sentTicket != nil)
    remoteTurn.finish(error: .model)
    precondition(!remoteTurn.waitingForPlan)
    do {
      _ = try await planTask.value
      preconditionFailure("Expected planTask to throw Stop.model after finish")
    } catch Stop.model {}

    // 9. Local Ollama (127.0.0.1:11434) task & decision adapter (zero cloud API keys)
    let localCatalog: Payload = [
      "models": [
        ["name": "qwen2.5vl:7b"] as Payload,
        ["name": "llama3.2:3b"] as Payload,
        ["name": "clef-2:cloud"] as Payload,
        ["name": "proxied:8b", "remote_host": "https://example.org"] as Payload,
        ["name": "nomic-embed-text:latest"] as Payload,
        ["name": "qwen3:4b", "capabilities": ["completion"]] as Payload,
      ]
    ]
    let localTasks = try LocalOllama.entries(localCatalog, decision: false)
    precondition(localTasks.map(\.id) == ["llama3.2:3b", "qwen2.5vl:7b", "qwen3:4b"])
    precondition(localTasks.first(where: { $0.id == "qwen2.5vl:7b" })?.support == .images)
    precondition(localTasks.first(where: { $0.id == "qwen3:4b" })?.support == .text)
    let localDecisions = try LocalOllama.entries(localCatalog, decision: true)
    precondition(localDecisions.map(\.id) == ["llama3.2:3b", "qwen2.5vl:7b", "qwen3:4b"])
    precondition(ModelSource.list(.task).contains(.local))
    precondition(ModelSource.list(.decision).contains(.local))

    let localPlanReq = try LocalOllama.plan(
      model: "qwen2.5vl:7b", system: "Rules", data: "Hello", image: nil)
    precondition(localPlanReq.url?.absoluteString == "http://127.0.0.1:11434/api/chat")
    precondition(localPlanReq.value(forHTTPHeaderField: "Authorization") == nil)
    precondition(!localPlanReq.httpShouldHandleCookies)
    let localPlanBody = try wire(localPlanReq)
    precondition(localPlanBody["keep_alive"] as? String == "10m")
    precondition(localPlanBody["stream"] as? Bool == false)
    precondition((try? LocalOllama.plan(model: "clef:cloud", system: "R", data: "D", image: nil)) == nil)

    let localDefaults = UserDefaults.forTest()
    let emptyVault = TestVault()
    let localPrefs = Preferences.forTest(defaults: localDefaults, vault: emptyVault)
    try localPrefs.useLocalTask(model: "qwen2.5vl:7b", support: .images)
    try localPrefs.chooseLocalDecision("llama3.2:3b")
    precondition(localPrefs.isReady && localPrefs.isLocalTask && localPrefs.isLocalDecision)
    precondition(localPrefs.sharingStep == .ready && localPrefs.connected.isEmpty)
    localPrefs.share(true)
    precondition(localPrefs.sharing)
    let restoredLocal = Preferences.forTest(defaults: localDefaults, vault: emptyVault)
    precondition(
      restoredLocal.isReady && restoredLocal.isLocalTask && restoredLocal.isLocalDecision
        && restoredLocal.taskID == "qwen2.5vl:7b"
        && restoredLocal.activeDecisionModel == "llama3.2:3b" && restoredLocal.sharing)
    let localNet = FixtureTransport()
    localNet.replies = [
      ["done": true, "message": ["role": "assistant", "content": #"{"ok":true}"#] as Payload],
      [
        "done": true,
        "message": [
          "role": "assistant", "content": #"{"choice":"c1","confidence":0.95}"#,
        ] as Payload,
      ],
    ]
    _ = try await ModelCheck.verify(.task, settings: restoredLocal, via: localNet)
    _ = try await ModelCheck.verify(.decision, settings: restoredLocal, via: localNet)
    precondition(localNet.calls.count == 2)
    precondition(localNet.calls.allSatisfy { $0.url?.host == "127.0.0.1" })
    precondition(localNet.calls.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == nil })

    // 10. System 1 Latency Guard: cold/slow decision model aborts at budget and falls through
    // seamlessly to System 2 without stalling subsequent turns.
    final class SlowDecisionTransport: Transport {
      var decisionCalls = 0
      var plannerCalls = 0
      var replies: [Payload]
      init(replies: [Payload]) { self.replies = replies }
      func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
        let path = request.url?.path ?? ""
        if path.contains("systemone") || path.contains("decisions") {
          decisionCalls += 1
          try await Task.sleep(for: .milliseconds(250))
          return NativeChecks.judgement("c0")
        }
        plannerCalls += 1
        guard !replies.isEmpty else { throw Stop.network }
        return try Network.decode(JSONSerialization.data(withJSONObject: replies.removeFirst()))
      }
      func cancel() {}
    }
    let guardDefaults = UserDefaults.forTest()
    let guardPrefs = Preferences.forTest(defaults: guardDefaults, vault: TestVault())
    try guardPrefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try guardPrefs.save(.ollama, credential: Credential("fixture-" + UUID().uuidString, for: .ollama))
    try guardPrefs.use(.openAI, model: "gpt-6.2-sol", support: .images)
    guardPrefs.chooseQuick(.ollama, model: "clef-2:35b-a3b")
    let slowNet = SlowDecisionTransport(replies: [
      message(#"{"op":"observe","next":["Garden"]}"#),
      message(#"{"op":"click","target":"Garden"}"#),
      message(#"{"op":"done"}"#),
    ])
    let guardedBrain = try Brain(
      preferences: guardPrefs, transport: slowNet, bundle: policy,
      decisionBudget: DecisionBudget(
        text: .milliseconds(45), visual: .milliseconds(45), local: .milliseconds(45)))
    let guardStart = ContinuousClock.now
    let g1 = try await guardedBrain.ask([
      "mode": "live", "input": "typed", "text": "Click Garden", "sharing": "map", "quick": true,
      "recoverable": true,
    ])
    precondition(g1["op"] == "observe")
    let g2 = try await guardedBrain.ask([
      "turn": 1, "result": "observed", "controls": ["Garden", "West"],
    ])
    let elapsed = ContinuousClock.now - guardStart
    precondition(g2["op"] == "click" && g2["target"] == "Garden")
    precondition(slowNet.decisionCalls == 1 && slowNet.plannerCalls == 2)
    precondition(elapsed < .milliseconds(220), "Decision guard did not abort slow System 1 quickly")
    guardedBrain.close()
    precondition(guardPrefs.latest?.helperUnavailable == true)

    // 11. Excalidraw full-viewport AXGroup with generic container actions (acts=3 incl. AXPress)
    // passes isBackgroundCanvasHit while small interactive buttons still fail closed.
    let extPage = CGRect(x: 333, y: -963, width: 1920, height: 963)
    let toolPt = CGPoint(x: 1173, y: -925)
    precondition(
      DraftTool.isBackgroundCanvasHit(
        role: kAXGroupRole, subrole: nil, actions: [kAXPressAction, "AXShowMenu", "AXScrollToVisible"],
        hitBox: extPage, pageBox: extPage, point: toolPt, sameWebArea: true))
    precondition(
      !DraftTool.isBackgroundCanvasHit(
        role: kAXGroupRole, subrole: nil, actions: [kAXPressAction],
        hitBox: CGRect(x: 333, y: -963, width: 1200, height: 600),
        pageBox: extPage, point: toolPt, sameWebArea: true))
    precondition(
      !DraftTool.isBackgroundCanvasHit(
        role: kAXButtonRole, subrole: nil, actions: [kAXPressAction],
        hitBox: extPage, pageBox: extPage, point: toolPt, sameWebArea: true))

    // 12. Natural voice clear confirmations + wholeDrawing phrasing + structured ReplyPanel formatting
    let clearOffer = ButtonOffer(label: "clear canvas", role: .menuItem, effect: .clear, review: true)
    for okReply in ["Clear the drawing", "clear drawing", "Yes, clear the canvas", "Yes clear it"] {
      var c = ReviewChoice(clearOffer)
      c.hear(okReply)
      precondition(c.accepted == true, "Expected clear voice confirm for: \(okReply)")
    }
    precondition(ButtonPolicy.wholeDrawing("Clear it") && ButtonPolicy.wholeDrawing("Clean the canvas"))
    precondition(!ButtonPolicy.wholeDrawing("Delete it") && ButtonPolicy.selectionRequest("Delete it"))
    let formatted = ReplyPanel.format("## Summary\n- **Client** calls `Gateway`\n1. First step", paper: true)
    precondition(
      formatted.string.contains("Summary")
        && formatted.string.contains("•  Client calls Gateway")
        && formatted.string.contains("1. First step")
        && !formatted.string.contains("**")
        && !formatted.string.contains("`"))

    // 13. Transient providerIncomplete on recoverable turn retries once and completes cleanly
    let retryDefaults = UserDefaults.forTest()
    let retryPrefs = Preferences.forTest(defaults: retryDefaults, vault: TestVault())
    try retryPrefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try retryPrefs.use(.openAI, model: "gpt-6.2-sol", support: .images)
    let retryNet = FixtureTransport()
    retryNet.replies = [
      ["status": "incomplete", "output": [Payload]()],
      message(#"{"op":"focus","target":"Notes"}"#),
    ]
    let retryBrain = try Brain(preferences: retryPrefs, transport: retryNet, bundle: policy)
    let recoveredStep = try await retryBrain.ask([
      "mode": "live", "input": "voice", "text": "Open Notes", "sharing": "map",
      "quick": false, "recoverable": true,
    ])
    precondition(recoveredStep["op"] == "focus" && retryNet.calls.count == 2)
    retryBrain.close()

    // 14. Local canvas occupancy & empty-space detector (light + dark, blank vs partial vs full, plus thin Retina strokes)
    func makeCanvasFrame(
      dark: Bool, boxes: [CGRect], width w: Int = 600, height h: Int = 400, lineWidth: CGFloat = 4
    ) throws -> Frame {
      let ctx = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      let bg: CGFloat = dark ? 0.08 : 0.99
      let fg: CGFloat = dark ? 0.95 : 0.1
      ctx.setFillColor(red: bg, green: bg, blue: bg, alpha: 1)
      ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
      ctx.setStrokeColor(red: fg, green: fg, blue: fg, alpha: 1)
      ctx.setLineWidth(lineWidth)
      for b in boxes {
        // Quartz context Y=0 is bottom, flip into top-down Frame coordinates
        let flipped = CGRect(x: b.minX, y: CGFloat(h) - b.maxY, width: b.width, height: b.height)
        ctx.stroke(flipped)
      }
      return Frame(
        pixels: ctx.makeImage()!, bounds: CGRect(x: 0, y: 0, width: w, height: h),
        display: 0, protectedBackground: false)
    }
    let testRegion = CGRect(x: 0, y: 0, width: 600, height: 400)
    for dark in [false, true] {
      let blank = try makeCanvasFrame(dark: dark, boxes: [])
      precondition(DraftPolicy.canvasOccupancy(frame: blank, region: testRegion) == nil)
      let topOccupied = try makeCanvasFrame(
        dark: dark, boxes: [CGRect(x: 60, y: 30, width: 420, height: 110)])
      let occ = DraftPolicy.canvasOccupancy(frame: topOccupied, region: testRegion)
      precondition(occ != nil && occ!.freeBand.hasPrefix("below ("))
      let fullOccupied = try makeCanvasFrame(
        dark: dark, boxes: [CGRect(x: 20, y: 20, width: 560, height: 360)])
      let fullOcc = DraftPolicy.canvasOccupancy(frame: fullOccupied, region: testRegion)
      precondition(fullOcc?.freeBand == "full")
    }
    // Looking past a welcome picture picks a tool that only draws when it is dragged.
    precondition(DraftPolicy.shapeTool(in: ["Hand (panning tool)", "Selection", "Arrow", "Rectangle"]) == "Rectangle")
    precondition(DraftPolicy.shapeTool(in: ["Text", "Ellipse", "Draw"]) == "Ellipse")
    precondition(DraftPolicy.shapeTool(in: ["Eraser", "Text", "Rectangular crop"]) == nil)
    // Thin 2px strokes on a Retina-resolution canvas (2300x1150) must still be detected cleanly.
    let retinaRegion = CGRect(x: 0, y: 0, width: 2300, height: 1150)
    let retinaThin = try makeCanvasFrame(
      dark: false, boxes: [CGRect(x: 200, y: 700, width: 1600, height: 300)],
      width: 2300, height: 1150, lineWidth: 2)
    let retinaOcc = DraftPolicy.canvasOccupancy(frame: retinaThin, region: retinaRegion)
    precondition(retinaOcc != nil && retinaOcc!.freeBand.hasPrefix("above ("))

    // Dual clip-or-region verification invariant: a whole-canvas pan shifts existing ink outside
    // the drag-line clip while the center drag-line clip stays blank white — whole-region pixel
    // sampling detects the shift cleanly even when the narrow clip sees zero change.
    let panBefore = try makeCanvasFrame(
      dark: false, boxes: [CGRect(x: 40, y: 20, width: 120, height: 90)])
    let panAfter = try makeCanvasFrame(
      dark: false, boxes: [CGRect(x: 40, y: 260, width: 120, height: 90)])
    let centerDragClip = CGRect(x: 200, y: 170, width: 200, height: 60)
    let beforeClipSamples = try panBefore.samples(in: centerDragClip)
    let afterClipSamples = try panAfter.samples(in: centerDragClip)
    let beforeRegionSamples = try panBefore.samples(in: testRegion)
    let afterRegionSamples = try panAfter.samples(in: testRegion)
    precondition(!DraftPolicy.changed(beforeClipSamples, afterClipSamples))
    precondition(DraftPolicy.changed(beforeRegionSamples, afterRegionSamples))

    // 15. Adaptive Reasoning Escalation + Native JSON Mode
    let adaptDefaults = UserDefaults.forTest()
    let adaptPrefs = Preferences.forTest(defaults: adaptDefaults, vault: TestVault())
    try adaptPrefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try adaptPrefs.use(.openAI, model: "gpt-6.1-terra", support: .images)
    // Case A: Routine task with effort=automatic runs at "none" + json_object
    let routineNet = FixtureTransport()
    routineNet.replies = [message(#"{"op":"focus","target":"Notes"}"#)]
    let routineBrain = try Brain(preferences: adaptPrefs, transport: routineNet, bundle: policy)
    _ = try await routineBrain.ask([
      "mode": "live", "input": "voice", "text": "Open Notes", "sharing": "map",
      "quick": false, "recoverable": true,
    ])
    let routineBody = try wire(routineNet.calls[0])
    precondition((routineBody["reasoning"] as? Payload)?["effort"] as? String == "none")
    precondition(
      ((routineBody["text"] as? Payload)?["format"] as? Payload)?["type"] as? String
        == "json_object")
    let routineInputText =
      (((routineBody["input"] as? [Payload])?.first?["content"] as? [Payload])?.first?["text"]
      as? String) ?? ""
    precondition(routineInputText.localizedCaseInsensitiveContains("json"))
    routineBrain.close()

    // Case B: Complex spreadsheet task under Default (.automatic) auto-escalates to "low" + json_object
    adaptPrefs.setTaskOptions(adaptPrefs.taskOptions, effort: .automatic)
    let sheetNet = FixtureTransport()
    sheetNet.replies = [message(#"{"op":"stop","target":"ok"}"#)]
    let sheetBrain = try Brain(preferences: adaptPrefs, transport: sheetNet, bundle: policy)
    _ = try await sheetBrain.ask([
      "mode": "live", "input": "voice",
      "text": "Create a Q1 budget spreadsheet with Revenue and Costs",
      "sharing": "map", "quick": false, "recoverable": true,
    ])
    let sheetBody = try wire(sheetNet.calls[0])
    precondition((sheetBody["reasoning"] as? Payload)?["effort"] as? String == "low")
    precondition(
      ((sheetBody["text"] as? Payload)?["format"] as? Payload)?["type"] as? String
        == "json_object")
    sheetBrain.close()

    // Case B2: Explicit effort=.off (None) NEVER escalates — across OpenAI, OpenRouter (both
    // effort-based and boolean-toggle), and Ollama Cloud — even on spreadsheet goals,
    // schema-repair retries, recovery feedback, providerIncomplete retries, and System 1 abstention.
    adaptPrefs.setTaskOptions(adaptPrefs.taskOptions, effort: .off)
    let pinnedOpenAINet = FixtureTransport()
    pinnedOpenAINet.replies = [
      message("not valid json"),
      ["status": "incomplete", "output": [Payload]()],
      message(#"{"op":"stop","target":"ok"}"#),
    ]
    let pinnedOpenAIBrain = try Brain(
      preferences: adaptPrefs, transport: pinnedOpenAINet, bundle: policy)
    _ = try await pinnedOpenAIBrain.ask([
      "mode": "live", "input": "voice",
      "text": "Create a Q1 budget spreadsheet with Revenue and Costs",
      "sharing": "map", "quick": false, "recoverable": true,
    ])
    precondition(pinnedOpenAINet.calls.count == 3)
    for call in pinnedOpenAINet.calls {
      let body = try wire(call)
      precondition((body["reasoning"] as? Payload)?["effort"] as? String == "none")
    }
    pinnedOpenAIBrain.close()

    // System 1 abstention (decisionUncertain) must NOT escalate explicit effort=.off
    let abstainDefaults = UserDefaults.forTest()
    let abstainPrefs = Preferences.forTest(defaults: abstainDefaults, vault: TestVault())
    try abstainPrefs.save(
      .openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try abstainPrefs.save(
      .ollama, credential: Credential("fixture-" + UUID().uuidString, for: .ollama))
    try abstainPrefs.use(.openAI, model: "gpt-6.1-terra", support: .images)
    abstainPrefs.setTaskOptions(abstainPrefs.taskOptions, effort: .off)
    abstainPrefs.chooseQuick(.ollama, model: "clef-2:35b-a3b")
    let abstainNet = FixtureTransport()
    abstainNet.replies = [
      message(#"{"op":"observe","next":["Garden"]}"#),
      ["done": true, "message": ["role": "assistant", "content": #"{"choice":"none","confidence":0.1}"#] as Payload],
      message(#"{"op":"click","target":"Garden"}"#),
    ]
    let abstainBrain = try Brain(preferences: abstainPrefs, transport: abstainNet, bundle: policy)
    _ = try await abstainBrain.ask([
      "mode": "live", "input": "typed", "text": "Click Garden",
      "sharing": "map", "quick": true, "recoverable": true,
    ])
    _ = try await abstainBrain.ask([
      "turn": 1, "result": "observed", "controls": ["Garden", "West"],
    ])
    let plannerCalls = abstainNet.calls.filter { ($0.url?.path ?? "").contains("/responses") }
    precondition(plannerCalls.count == 2)
    for call in plannerCalls {
      let body = try wire(call)
      precondition((body["reasoning"] as? Payload)?["effort"] as? String == "none")
    }
    abstainBrain.close()

    // OpenRouter effort-based & boolean-toggle models at explicit effort=.off never escalate + emit json_object
    let orDefaults = UserDefaults.forTest()
    let orPrefs = Preferences.forTest(defaults: orDefaults, vault: TestVault())
    try orPrefs.save(
      .openRouter, credential: Credential("fixture-" + UUID().uuidString, for: .openRouter))
    try orPrefs.use(.openRouter, model: "deepseek/deepseek-v4.1-flash-1214", support: .images)
    orPrefs.setTaskOptions(orPrefs.taskOptions, effort: .off)
    let orEffortNet = FixtureTransport()
    orEffortNet.replies = [
      chat("broken"),
      chat(#"{"op":"stop","target":"ok"}"#),
    ]
    let orEffortBrain = try Brain(preferences: orPrefs, transport: orEffortNet, bundle: policy)
    _ = try await orEffortBrain.ask([
      "mode": "live", "input": "voice",
      "text": "Create a Q1 budget spreadsheet with Revenue and Costs",
      "sharing": "map", "quick": false, "recoverable": true,
    ])
    precondition(orEffortNet.calls.count == 2)
    for call in orEffortNet.calls {
      let body = try wire(call)
      precondition((body["reasoning"] as? Payload)?["effort"] as? String == "none")
      precondition((body["response_format"] as? Payload)?["type"] as? String == "json_object")
    }
    orEffortBrain.close()

    try orPrefs.use(
      .openRouter, model: "vendor/bool-toggle", support: .images, efforts: [.off, .low])
    orPrefs.setTaskOptions(orPrefs.taskOptions, effort: .off)
    let orBoolNet = FixtureTransport()
    orBoolNet.replies = [
      chat("broken"),
      chat(#"{"op":"stop","target":"ok"}"#),
    ]
    let orBoolBrain = try Brain(preferences: orPrefs, transport: orBoolNet, bundle: policy)
    _ = try await orBoolBrain.ask([
      "mode": "live", "input": "voice",
      "text": "Create a Q1 budget spreadsheet with Revenue and Costs",
      "sharing": "map", "quick": false, "recoverable": true,
    ])
    precondition(orBoolNet.calls.count == 2)
    for call in orBoolNet.calls {
      let body = try wire(call)
      let reasoning = body["reasoning"] as? Payload
      precondition(reasoning?["enabled"] as? Bool == false && reasoning?["effort"] == nil)
      precondition((body["response_format"] as? Payload)?["type"] as? String == "json_object")
    }
    orBoolBrain.close()

    // Ollama Cloud boolean-thinking models at explicit effort=.off never escalate to think:true
    for cloudModel in ["deepseek-v4.1-flash:1214", "gemma4:31b"] {
      let ocDefaults = UserDefaults.forTest()
      let ocPrefs = Preferences.forTest(defaults: ocDefaults, vault: TestVault())
      try ocPrefs.save(.ollama, credential: Credential("fixture-" + UUID().uuidString, for: .ollama))
      try ocPrefs.use(.ollama, model: cloudModel, support: .images)
      ocPrefs.setTaskOptions(ocPrefs.taskOptions, effort: .off)
      let ocNet = FixtureTransport()
      ocNet.replies = [
        ["done": true, "message": ["role": "assistant", "content": "broken"] as Payload],
        ["done": true, "message": ["role": "assistant", "content": #"{"op":"stop","target":"ok"}"#] as Payload],
      ]
      let ocBrain = try Brain(preferences: ocPrefs, transport: ocNet, bundle: policy)
      _ = try await ocBrain.ask([
        "mode": "live", "input": "voice",
        "text": "Create a Q1 budget spreadsheet with Revenue and Costs",
        "sharing": "map", "quick": false, "recoverable": true,
      ])
      precondition(ocNet.calls.count == 2)
      for call in ocNet.calls {
        let body = try wire(call)
        precondition(body["think"] as? Bool == false && body["format"] as? String == "json")
      }
      ocBrain.close()
    }

    // Case B3: Local Ollama task model at explicit effort=.off sends think:false even on spreadsheet + recovery
    let localPinDefaults = UserDefaults.forTest()
    let localPinPrefs = Preferences.forTest(defaults: localPinDefaults, vault: TestVault())
    try localPinPrefs.useLocalTask(model: "qwen3:4b", support: .images)
    localPinPrefs.setTaskOptions(localPinPrefs.taskOptions, effort: .off)
    precondition(localPinPrefs.taskOptions.effort == .off)
    let localPinNet = FixtureTransport()
    localPinNet.replies = [
      ["done": true, "message": ["role": "assistant", "content": "broken"] as Payload],
      ["done": true, "message": ["role": "assistant", "content": #"{"op":"stop","target":"ok"}"#] as Payload],
    ]
    let localPinBrain = try Brain(preferences: localPinPrefs, transport: localPinNet, bundle: policy)
    _ = try await localPinBrain.ask([
      "mode": "live", "input": "voice",
      "text": "Create a Q1 budget spreadsheet with Revenue and Costs",
      "sharing": "map", "quick": false, "recoverable": true,
    ])
    precondition(localPinNet.calls.count == 2)
    for call in localPinNet.calls {
      let body = try wire(call)
      precondition(body["think"] as? Bool == false && body["format"] as? String == "json")
    }
    localPinBrain.close()

    // Case B4: Brain.unwrapMarkdownJSONFence unwraps standalone JSON fences and leaves unsafe/ambiguous inputs intact
    precondition(
      Brain.unwrapMarkdownJSONFence("```json\n{\"op\":\"focus\",\"target\":\"Notes\"}\n```")
        == #"{"op":"focus","target":"Notes"}"#)
    precondition(
      Brain.unwrapMarkdownJSONFence("```\n{\"op\":\"done\"}\n```")
        == #"{"op":"done"}"#)
    precondition(
      Brain.unwrapMarkdownJSONFence("  \n```JSON\r\n  {\"op\":\"done\"}  \r\n```\n  ")
        == #"{"op":"done"}"#)
    let bareJSON = #"{"op":"done"}"#
    precondition(Brain.unwrapMarkdownJSONFence(bareJSON) == bareJSON)
    let prosePrefixed = "Sure! Here is the step:\n```json\n{\"op\":\"done\"}\n```"
    precondition(Brain.unwrapMarkdownJSONFence(prosePrefixed) == prosePrefixed)
    let multiFence = "```json\n{\"op\":\"a\"}\n```\n```json\n{\"op\":\"b\"}\n```"
    precondition(Brain.unwrapMarkdownJSONFence(multiFence) == multiFence)
    let nonJSONFence = "```python\n{\"op\":\"done\"}\n```"
    precondition(Brain.unwrapMarkdownJSONFence(nonJSONFence) == nonJSONFence)
    let nonObjectFence = "```json\n[1, 2, 3]\n```"
    precondition(Brain.unwrapMarkdownJSONFence(nonObjectFence) == nonObjectFence)
    let multiObjectFence = "```json\n{\"op\":\"a\"}\n{\"op\":\"b\"}\n```"
    precondition(Brain.unwrapMarkdownJSONFence(multiObjectFence) == multiObjectFence)
    let unclosedFence = "```json\n{\"op\":\"done\"}"
    precondition(Brain.unwrapMarkdownJSONFence(unclosedFence) == unclosedFence)
    // End-to-end zero-retry check: fenced cloud JSON reply completes in 1 call (0 schema-repair retries)
    let fenceNet = FixtureTransport()
    fenceNet.replies = [
      chat("```json\n{\"op\":\"focus\",\"target\":\"Notes\"}\n```")
    ]
    let fenceBrain = try Brain(preferences: orPrefs, transport: fenceNet, bundle: policy)
    let fencedStep = try await fenceBrain.ask([
      "mode": "live", "input": "voice", "text": "Open Notes",
      "sharing": "map", "quick": false, "recoverable": true,
    ])
    precondition(fencedStep["op"] == "focus" && fencedStep["target"] == "Notes" && fenceNet.calls.count == 1)
    fenceBrain.close()

    // Case B5: Brain.extractSingleJSONObject safely extracts exactly one balanced JSON object
    // (raw, fenced, prose-prefixed, prose+fenced, braces inside strings) while rejecting
    // multi-object, missing requiredKey, unclosed brace, stray closing brace, and array payloads.
    precondition(
      Brain.extractSingleJSONObject(#"{"op":"done"}"#, requiredKey: "op") == #"{"op":"done"}"#)
    precondition(
      Brain.extractSingleJSONObject("```json\n{\"op\":\"done\"}\n```", requiredKey: "op")
        == #"{"op":"done"}"#)
    precondition(
      Brain.extractSingleJSONObject(#"Clearing canvas.{"op":"canvas"}"#, requiredKey: "op")
        == #"{"op":"canvas"}"#)
    precondition(
      Brain.extractSingleJSONObject("Sure:\n```json\n{\"op\":\"done\"}\n```", requiredKey: "op")
        == #"{"op":"done"}"#)
    precondition(
      Brain.extractSingleJSONObject(
        #"Here: {"op":"reply","target":"Use {x}"}"#, requiredKey: "op")
        == #"{"op":"reply","target":"Use {x}"}"#)
    let multiObj = #"{"op":"a"} {"op":"b"}"#
    precondition(Brain.extractSingleJSONObject(multiObj, requiredKey: "op") == multiObj)
    let missingReqKey = #"Note {"foo":1}"#
    precondition(Brain.extractSingleJSONObject(missingReqKey, requiredKey: "op") == missingReqKey)
    let nonStringOp = #"Note {"op":42}"#
    precondition(Brain.extractSingleJSONObject(nonStringOp, requiredKey: "op") == nonStringOp)
    let unclosedObj = #"{"op":"done""#
    precondition(Brain.extractSingleJSONObject(unclosedObj, requiredKey: "op") == unclosedObj)
    let strayClose = #"} {"op":"done"}"#
    precondition(Brain.extractSingleJSONObject(strayClose, requiredKey: "op") == strayClose)
    let arrayStr = "[1,2]"
    precondition(Brain.extractSingleJSONObject(arrayStr, requiredKey: "op") == arrayStr)

    // End-to-end prose-wrapped reply completes in 1 single call via extractSingleJSONObject
    let proseNet = FixtureTransport()
    proseNet.replies = [chat(#"Clearing canvas.{"op":"focus","target":"Notes"}"#)]
    let proseBrain = try Brain(preferences: orPrefs, transport: proseNet, bundle: policy)
    let proseStep = try await proseBrain.ask([
      "mode": "live", "input": "voice", "text": "Open Notes",
      "sharing": "map", "quick": false, "recoverable": true,
    ])
    precondition(proseStep["op"] == "focus" && proseStep["target"] == "Notes" && proseNet.calls.count == 1)
    proseBrain.close()

    // Image + jsonMode fallback: Stop.incompatible on jsonMode:true retries once with jsonMode:false
    // and succeeds; truly non-vision model returning Stop.incompatible on both calls STILL throws .incompatible.
    final class ImageJsonFallbackTransport: Transport {
      var calls = [(request: URLRequest, hasImage: Bool)]()
      let alwaysIncompatible: Bool
      let successReply: Payload
      init(alwaysIncompatible: Bool, successReply: Payload) {
        self.alwaysIncompatible = alwaysIncompatible
        self.successReply = successReply
      }
      func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
        calls.append((request, hasImage))
        if alwaysIncompatible || calls.count == 1 {
          throw Stop.incompatible
        }
        return try Network.decode(JSONSerialization.data(withJSONObject: successReply))
      }
      func cancel() {}
    }

    let imgDefaults = UserDefaults.forTest()
    let imgPrefs = Preferences.forTest(defaults: imgDefaults, vault: TestVault())
    try imgPrefs.save(
      .openRouter, credential: Credential("fixture-" + UUID().uuidString, for: .openRouter))
    try imgPrefs.use(.openRouter, model: "deepseek/deepseek-v4.1-flash-1214", support: .images)
    imgPrefs.share(true)
    let fakeJpeg = "/9j/" + String(repeating: "A", count: 48)

    let imgFallbackNet = ImageJsonFallbackTransport(
      alwaysIncompatible: false,
      successReply: chat(#"{"op":"answer","target":"Two boxes on a white board."}"#))
    let imgFallbackBrain = try Brain(preferences: imgPrefs, transport: imgFallbackNet, bundle: policy)
    let imgAns = try await imgFallbackBrain.ask([
      "mode": "live", "input": "typed", "text": "What is on my screen?",
      "sharing": "display", "foreground": "Google Chrome",
      "isolated": true, "image": fakeJpeg, "quick": false, "recoverable": true,
    ])
    precondition(
      imgAns["type"] == "display" && imgAns["text"] == "Two boxes on a white board."
        && imgFallbackNet.calls.count == 2)
    precondition(imgFallbackNet.calls[0].hasImage && imgFallbackNet.calls[1].hasImage)
    let imgBody1 = try wire(imgFallbackNet.calls[0].request)
    let imgBody2 = try wire(imgFallbackNet.calls[1].request)
    precondition((imgBody1["response_format"] as? Payload)?["type"] as? String == "json_object")
    precondition(imgBody2["response_format"] == nil)
    imgFallbackBrain.close()

    let nonVisionNet = ImageJsonFallbackTransport(
      alwaysIncompatible: true, successReply: chat(#"{"op":"done"}"#))
    let nonVisionBrain = try Brain(preferences: imgPrefs, transport: nonVisionNet, bundle: policy)
    do {
      _ = try await nonVisionBrain.ask([
        "mode": "live", "input": "typed", "text": "What is on my screen?",
        "sharing": "display", "foreground": "Google Chrome",
        "isolated": true, "image": fakeJpeg, "quick": false, "recoverable": true,
      ])
      preconditionFailure("Non-vision model must still throw Stop.incompatible")
    } catch Stop.incompatible {
      precondition(nonVisionNet.calls.count == 2)
    }
    nonVisionBrain.close()

    // Case C: Explicit user-pinned High effort is never downgraded
    adaptPrefs.setTaskOptions(adaptPrefs.taskOptions, effort: .high)
    let highNet = FixtureTransport()
    highNet.replies = [message(#"{"op":"focus","target":"Notes"}"#)]
    let highBrain = try Brain(preferences: adaptPrefs, transport: highNet, bundle: policy)
    _ = try await highBrain.ask([
      "mode": "live", "input": "voice", "text": "Open Notes", "sharing": "map",
      "quick": false, "recoverable": true,
    ])
    let highBody = try wire(highNet.calls[0])
    precondition((highBody["reasoning"] as? Payload)?["effort"] as? String == "high")
    highBrain.close()

    // Case D: Local Ollama plan supports both think flag and native format:"json"
    let localEscalated = try LocalOllama.plan(
      model: "qwen3:4b", system: "Rules", data: "Hello", image: nil, think: true, jsonMode: true)
    let localEscBody = try wire(localEscalated)
    precondition(localEscBody["think"] as? Bool == true && localEscBody["format"] as? String == "json")

    // Case E: Ollama Cloud thinking models (e.g. deepseek-v4.1-flash:1214) discover [.off, .low]
    // from capabilities:["thinking"] and emit boolean think:false / think:true (while gpt-oss keeps strings).
    let ollamaCatalog = try Catalog.entries(
      [
        "models": [
          ["name": "deepseek-v4.1-flash:1214", "capabilities": ["completion", "thinking", "vision"]],
          ["name": "gpt-oss:120b", "capabilities": ["completion", "thinking"]],
        ] as [Payload]
      ], provider: .ollama, decision: false)
    let dsEntry = ollamaCatalog.first { $0.id == "deepseek-v4.1-flash:1214" }
    precondition(dsEntry?.support == .images && dsEntry?.efforts == [.off, .low])
    let ollamaApi = try ProviderAPI(
      .ollama, Credential("fixture-" + UUID().uuidString, for: .ollama))
    let dsOffOpts = TaskModelOptions(
      .ollama, "deepseek-v4.1-flash:1214", selection: .init(effort: .off))
    let dsOffBody = try wire(
      ollamaApi.plan(
        model: "deepseek-v4.1-flash:1214", system: "Rules", data: "Hello", image: nil,
        options: dsOffOpts, jsonMode: true))
    precondition(dsOffBody["think"] as? Bool == false && dsOffBody["format"] as? String == "json")
    let dsOnOpts = TaskModelOptions(
      .ollama, "deepseek-v4.1-flash:1214", selection: .init(effort: .low))
    let dsOnBody = try wire(
      ollamaApi.plan(
        model: "deepseek-v4.1-flash:1214", system: "Rules", data: "Hello", image: nil,
        options: dsOnOpts))
    precondition(dsOnBody["think"] as? Bool == true)
    precondition(dsOffOpts.effortTitle(.off) == "None" && dsOffOpts.effortTitle(.low) == "On")

    // Case F: Pointer hit-test safety allows benign UI symbols (#hex colors, %, •, long tooltips)
    // while still blocking secrets/security actions and flagging high-impact actions.
    precondition(NavigationPolicy.hitRisk("#e03131") == .readOnly)
    precondition(NavigationPolicy.hitRisk("Opacity 50%") == .readOnly)
    precondition(
      NavigationPolicy.hitRisk("Excalidraw • Hand-drawn look & feel — Collaborative whiteboard tool")
        == .readOnly)
    precondition(NavigationPolicy.hitRisk("Change background color #fab005") == .reversible)
    precondition(NavigationPolicy.hitRisk("Reset the canvas") == .reversible)
    precondition(NavigationPolicy.hitRisk("Clear canvas") == .reversible)
    precondition(NavigationPolicy.hitRisk("Delete permanently") == .highImpact)
    precondition(NavigationPolicy.hitRisk("Send email") == .highImpact)
    precondition(NavigationPolicy.hitRisk("Change password") == .blocked)
    precondition(NavigationPolicy.hitRisk("sk-1234567890abcdefghij") == .blocked)

    // Case G: Conversational Tier 2 confirmation accepts natural spoken/typed replies
    // and passes unrelated steering/new commands through as unhandled (false).
    let sendOffer = ButtonOffer(label: "Send", role: .button, effect: .act, review: true)
    var approveChoice = ReviewChoice(sendOffer)
    precondition(approveChoice.hearConversational("yes") && approveChoice.accepted == true)
    var goAheadChoice = ReviewChoice(sendOffer)
    precondition(goAheadChoice.hearConversational("Go ahead!") && goAheadChoice.accepted == true)
    var declineChoice = ReviewChoice(sendOffer)
    precondition(declineChoice.hearConversational("no") && declineChoice.accepted == false)
    var steerChoice = ReviewChoice(sendOffer)
    precondition(
      !steerChoice.hearConversational("change the subject first") && steerChoice.accepted == nil)

    print(
      "Tandem architecture checks (3-tier risk, recovery, key chords, speech/visual continuity, non-fatal LiveWire, Local Ollama, System 1 budget guard, occupancy, adaptive escalation, and direct fast-path) passed."
    )
  }
}

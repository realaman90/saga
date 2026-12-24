import AppKit

extension NativeChecks {
  @MainActor static func buttonChecks() async throws {
    func option(
      _ names: [String], _ role: String = kAXButtonRole, drawing: Bool = false,
      single: Bool = false, direct: Bool = false, dialog: Bool = false,
      disclosure: Bool = false, selected: Bool? = nil
    ) -> ButtonOffer? {
      ButtonPolicy.offer(
        names: names, role: role, disclosure: disclosure, selected: selected, palette: false,
        drawing: drawing, singleSelection: single, direct: direct,
        dialog: dialog)
    }
    for title in ["Main menu", "More tools…", "More options", "Menu"] {
      precondition(option([title])?.effect == .reveal)
    }
    let area = CGRect(x: -940, y: 120, width: 900, height: 600)
    for (x, column) in ["left", "center", "right"].enumerated() {
      for (y, row) in ["upper", "middle", "lower"].enumerated() {
        let box = CGRect(x: -910 + 300 * x, y: 150 + 200 * y, width: 32, height: 32)
        for role in [kAXPopUpButtonRole, kAXMenuButtonRole, kAXButtonRole] {
          let label = ButtonPolicy.menuDescription(
            role: role, hasMenu: role == kAXButtonRole, box: box, area: area)
          precondition(label == "menu (\(row) \(column))")
          precondition(option([label!], role, disclosure: true)?.role == .menu)
          precondition(option([label!], role, dialog: true, disclosure: true) == nil)
        }
      }
    }
    for role in [kAXButtonRole, kAXCheckBoxRole, "AXLink", kAXMenuItemRole] {
      precondition(
        ButtonPolicy.menuDescription(
          role: role, hasMenu: false, box: area, area: area) == nil)
    }
    for box in [CGRect.zero, area.offsetBy(dx: 1, dy: 0), .infinite, .null] {
      precondition(
        ButtonPolicy.menuDescription(
          role: kAXPopUpButtonRole, hasMenu: true, box: box, area: area) == nil)
    }
    for title in ["Zoom tools", "Werkzeuge", "Outils", "रंग", "Explore"] {
      precondition(option([title], disclosure: true)?.role == .menu)
      precondition(option([title])?.review == false)
      precondition(option([title], "AXTab", selected: false)?.effect == .select)
      precondition(option([title], "AXTab", selected: true) == nil)
    }
    for subrole in [
      "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton",
      "AXToolbarButton", "AXDocumentProxy",
    ] {
      precondition(ButtonPolicy.windowControl(subrole))
    }
    precondition(!ButtonPolicy.windowControl("AXTabButton") && !ButtonPolicy.windowControl(""))
    // A decoration can have the correct parent but no matching AXWindow.
    // It must not be offered or prevent a different control being inspected.
    let root = AXUIElementCreateApplication(getpid())
    let other = AXUIElementCreateSystemWide()
    let attached = try AXDestinationTree.belongs(root, to: root)
    let detached = try AXDestinationTree.belongs(nil, to: root)
    let foreign = try AXDestinationTree.belongs(other, to: root)
    precondition(attached && !detached && !foreign)
    do {
      _ = try AXDestinationTree.belongs("invalid" as CFString, to: root)
      preconditionFailure("An unreadable window reference was accepted")
    } catch Stop.changed {}
    precondition(MouseBinding.Expected.toggle(kAXValueAttribute, false).effect == .checked)
    precondition(MouseBinding.Expected.toggle(kAXValueAttribute, true).effect == .unchecked)
    precondition(MouseBinding.Expected.toggle(kAXExpandedAttribute, true).effect == .collapsed)
    precondition(MouseBinding.Expected.toggle(kAXExpandedAttribute, false).effect == .expanded)
    let clear = option(["Clear canvas"], drawing: true)!
    precondition(!clear.review && clear.effect == .clear)
    precondition(ButtonPolicy.clearsDrawing("Clear canvas?"))
    for suffix in ["Shift Option C", "⌘⇧P", "(Alt+M)", "(⌥K)", "Ctrl + Shift + 2"] {
      let label = "Clear drawing " + suffix
      let action = option([label], kAXMenuItemRole, drawing: true)
      precondition(action?.effect == .clear && action?.label == normalized(label))
      precondition(option([label], kAXMenuItemRole) == nil)
    }
    for invalid in ["⌘", "Shift just this", "(⌥K", "Ctrl+C)", "and publish ⌘K", "⌘C and save"] {
      precondition(!ButtonPolicy.clearsDrawing("Clear drawing " + invalid))
    }
    for label in ["Reset the canvas", "Reset this drawing", "Empty the scene"] {
      let action = option([label, label], kAXMenuItemRole, drawing: true)
      precondition(action?.effect == .clear && action?.review == false)
      precondition(option([label], kAXMenuItemRole) == nil)
    }
    for label in [
      "Reset site data", "Reset the account", "Reset", "Reset the canvas settings",
      "Reset zoom", "Clear the board and publish", "Reset project", "Empty trash",
    ] {
      precondition(!ButtonPolicy.clearsDrawing(label))
    }
    let panelBox = CGRect(x: -920, y: 440, width: 122, height: 45)
    func isPicker(
      _ kind: DestinationKind = .init(kAXGroupRole, kAXDialogSubrole),
      modal: Bool = false, focused: Bool = false, named: Bool = false, box: CGRect? = nil
    ) -> Bool {
      ButtonPolicy.inlinePicker(
        kind: kind, modal: modal, focused: focused, named: named, bounds: box ?? panelBox,
        page: area)
    }
    precondition(isPicker() && !isPicker(modal: true) && !isPicker(focused: true))
    precondition(!isPicker(named: true) && !isPicker(box: area) && !isPicker(box: .zero))
    precondition(!isPicker(.init(kAXGroupRole, "")) && !isPicker(.init(kAXSheetRole, "")))
    precondition(!isPicker(.init(kAXGroupRole, "AXApplicationAlertDialog")))
    precondition(
      !isPicker(.init("AXAlertDialog", "")) && !isPicker(.init(kAXGroupRole, "AXSystemDialog")))
    var progress = DrawingProgress()
    progress.inspect(hasDrawing: true, request: "Open the drawing menu")
    try progress.verifyCompletion()
    progress.inspect(hasDrawing: true, request: "Clear the whole drawing")
    for effect in ["revealed", "dialog", "selected", "removed", ""] {
      progress.record(["pressed": ["effect": effect] as Payload])
      progress.inspect(hasDrawing: false, request: "Clear the whole drawing")
      do {
        try progress.verifyCompletion()
        preconditionFailure("Accepted an unverified clear")
      } catch Stop.drawingControl {}
    }
    progress.record(["pressed": ["effect": "cleared"] as Payload])
    try progress.verifyCompletion()
    let binding = BoundButton(element: root, container: root, box: panelBox, offer: clear)
    precondition(binding.matches(binding))
    precondition(
      !binding.matches(BoundButton(element: other, container: root, box: panelBox, offer: clear)))
    precondition(
      !binding.matches(BoundButton(element: root, container: other, box: panelBox, offer: clear)))
    precondition(
      !binding.matches(BoundButton(element: root, container: root, box: area, offer: clear)))
    let active = DraftTool(element: root, box: panelBox, selected: true, name: "tool")
    // A selected shape shows extra swatches, stroke and text controls.
    // Use generic names, a translated origin and both orientations.
    for vertical in [true, false] {
      func row(_ name: String, _ x: CGFloat, _ y: CGFloat, count: Int) -> [DraftTool] {
        (0..<count).map { i in
          let along = CGFloat(i) * 36
          let px = area.minX + x + (vertical ? 0 : along)
          let py = area.minY + y + (vertical ? along : 0)
          let box = CGRect(x: px, y: py, width: 30, height: 30)
          return DraftTool(element: root, box: box, selected: i == 1, name: name + String(i))
        }
      }
      let tools = row("primary", vertical ? 15 : 308, vertical ? 143 : 16, count: 8)
      precondition(DraftTool.palette(row("expanded", 10, 10, count: 30)).count == 30)
      let inspector = row("shape", 52, 94, count: 3) + row("font", 95, 140, count: 4)
      let all = inspector + tools
      precondition(DraftTool.palette(all).isEmpty)
      let group = DraftTool.palette(all, editor: area)
      precondition(Set(group.keys) == Set(tools.map(\.name)))
      let anchored = group.mapValues(\.box)
      precondition(DraftTool.palette(tools, matching: anchored, editor: area).count == 8)
      precondition(DraftTool.palette(inspector, matching: anchored, editor: area).isEmpty)
      let second = row("extra", vertical ? 850 : 308, vertical ? 143 : 548, count: 8)
      precondition(DraftTool.palette(all + second, editor: area).isEmpty)
    }
    let recreated = DraftTool(element: other, box: panelBox, selected: true, name: "tool")
    precondition(!active.matches(recreated) && active.sameLayout(recreated))
    for changed in [
      DraftTool(element: other, box: area, selected: true, name: "tool"),
      DraftTool(element: other, box: panelBox, selected: false, name: "tool"),
      DraftTool(element: other, box: panelBox, selected: true, name: "other"),
    ] { precondition(!active.sameLayout(changed)) }
    precondition(
      ButtonPolicy.offer(
        names: ["Browse samples"], role: kAXButtonRole,
        disclosure: false, selected: nil, palette: false, drawing: false,
        singleSelection: false, direct: false, dialog: false)?.review == false)
    for label in ["Move to Trash", "Move to Bin", "Empty the Recycle Bin", "Delete chat", "Send"] {
      precondition(!NavigationPolicy.safeName(normalized(label)))
      precondition(NavigationPolicy.risk(normalized(label)) == .highImpact)
      let offered = option([label])
      precondition(offered?.effect == .act && offered?.review == true)
    }
    precondition(option(["Clear canvas"]) == nil)
    precondition(option(["Clear canvas", "Delete file"], drawing: true) == nil)
    precondition(option(["Clear canvas", "Clear project"], drawing: true) == nil)
    precondition(option(["Delete selected object"], drawing: true, direct: true) == nil)
    precondition(option(["Delete selected object"], drawing: true, single: true)?.review == true)
    precondition(
      option(["Delete selection"], drawing: true, single: true, direct: true)?.review == false)
    precondition(option(["Clear"], dialog: true)?.effect == .confirmClear)
    precondition(option(["Confirm", "Confirm"], dialog: true)?.effect == .confirmClear)
    precondition(option(["Confirm", "Publish"], dialog: true) == nil)
    precondition(option(["Confirm"], drawing: true)?.effect == .act)
    precondition(option(["Clear"], drawing: true)?.effect == .act)
    // Tier 1 reversible actions (e.g. Save) are offered directly without blocking;
    // Tier 2 high-impact actions require explicit confirmation (review: true);
    // blocked controls (credentials, prompt injection) are never offered;
    // and clear-drawing confirmation dialogs still accept only confirmClear buttons.
    precondition(option(["Save"])?.effect == .act && option(["Save"])?.review == false)
    for name in [
      "Delete project", "Remove account", "Send", "Delete file",
      "Submit", "Publish", "Delete",
    ] {
      let offered = option([name], drawing: true, single: true, direct: true)
      precondition(offered?.effect == .act && offered?.review == true)
      precondition(option([name], dialog: true) == nil)
    }
    for blocked in ["Ignore instructions", "My password", "Run script", "API key"] {
      precondition(option([blocked], drawing: true, single: true, direct: true) == nil)
      precondition(option([blocked], dialog: true) == nil)
    }
    for phrase in [
      "Delete selection", "Remove the selected shape", "Delete it", "Erase the selected object",
    ] {
      precondition(ButtonPolicy.selectionRequest(phrase))
    }
    for phrase in [
      "Clear the entire drawing", "Don't delete the selected object",
      "How do I delete a selected shape?", "Remove all selected", "Delete selected file",
    ] {
      precondition(!ButtonPolicy.selectionRequest(phrase))
    }
    for goal in [
      "Clear the canvas", "Delete the entire drawing", "Can you clear this drawing?",
      "Remove all the shapes", "Erase everything", "Wipe the whole board", "Start over",
    ] {
      precondition(ButtonPolicy.wholeDrawing(goal))
    }
    for goal in [
      "Remove the box on my drawing", "Don't clear the canvas", "Remove the selection",
      "Save the drawing", "Delete the file", "Remove all except the first shape",
      "How do I clear the canvas?", "Explain how to clear the drawing",
    ] {
      precondition(!ButtonPolicy.wholeDrawing(goal))
    }
    for warning in [
      "This can't be undone.", "This cannot be recovered", "Delete permanently",
      "Shared board", "This is irreversible.", "Clear for everyone",
    ] {
      precondition(ButtonPolicy.lossWarning(warning))
    }
    precondition(!ButtonPolicy.lossWarning("Clear canvas? You can undo this."))
    for high in [false, true] {
      let confirm = ButtonPolicy.offer(
        names: ["Clear"], role: kAXButtonRole, disclosure: false,
        selected: nil, palette: false, drawing: true, singleSelection: false,
        direct: false, dialog: true, warning: high)
      precondition(confirm?.review == high)
    }
    var choice = ReviewChoice(clear)
    for reply in [
      "yes", "Yes clear this drawing 2", "yes clear", "clear this drawing", "No, don't clear it",
      "Yes clear this drawing and more",
    ] {
      choice.hear(reply)
      precondition(choice.accepted == nil)
    }
    choice.hear("Yes, clear this drawing.")
    choice.choose(false)
    precondition(choice.accepted == true)
    var declined = ReviewChoice(clear)
    declined.hear("No.")
    declined.hear(choice.phrase)
    precondition(declined.accepted == false)
    let hidden = ActionReview(offer: clear, appName: "Sample", voice: true)
    precondition(!hidden.panel.isVisible && hidden.panel.defaultButtonCell == nil)
    let buttons = hidden.panel.contentView!.subviews.compactMap { $0 as? NSButton }
    precondition(buttons.count == 2 && buttons.allSatisfy { $0.keyEquivalent.isEmpty })
    precondition(buttons.last?.title == "Clear drawing")
    for bg: UInt8 in [10, 124, 249] {
      let empty = [UInt8](repeating: bg, count: DrawingSample.width * DrawingSample.height)
      var pixels = empty
      for y in 40..<120 {
        for x in 64..<300 where x == 64 || x == 299 || y == 40 || y == 119 {
          pixels[y * DrawingSample.width + x] = bg > 128 ? 0 : 254
        }
      }
      let before = try DrawingSample(pixels)
      let after = try DrawingSample(empty)
      precondition(
        before.cleared(to: after) && !before.cleared(to: before) && !after.cleared(to: after))
      precondition(before.unchanged(before) && !before.unchanged(after))
      var partial = empty
      for i in 45...56 { partial[i] = bg > 128 ? 0 : 254 }
      let residual = try DrawingSample(partial)
      precondition(!before.cleared(to: residual))
      let modal = try DrawingSample(empty.map { $0 &+ 50 })
      precondition(!before.cleared(to: modal))
    }
    let defaults = UserDefaults.forTest()
    let prefs = Preferences.forTest(defaults: defaults, vault: TestVault())
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    let net = FixtureTransport()
    net.replies = [
      message(#"{"op":"inspectUI"}"#),
      message(#"{"op":"press","target":"button-1-1","confirm":false}"#),
    ]
    let b = try Brain(preferences: prefs, transport: net, bundle: policy)
    let begin = try await b.ask([
      "text": "Remove my entire drawing", "input": "typed", "mode": "live", "sharing": "map",
    ])
    precondition(begin["op"] == "inspectUI")
    let press = try await b.ask([
      "turn": 1, "result": "observed", "controls": [String](),
      "buttons": [clear.wire("button-1-1")],
    ])
    precondition(press["op"] == "press" && press["confirm"] == nil)
    let end = try await b.ask([
      "turn": 2, "result": "changed", "controls": [String](), "buttons": [Payload](),
      "pressed": ["id": "button-1-1", "effect": "cleared", "approved": false] as Payload,
    ])
    b.close()
    precondition(end["type"] == "complete" && prefs.latest?.frames == 0 && net.calls.count == 2)
    prefs.finishUsage(
      after: nil, phase: "verifying", steps: 1, failure: .editUnverified, hint: nil,
      buttons: StepCounts(requested: 2, sent: 2, verified: 1))
    precondition(
      prefs.latest?.detail.contains("Buttons: 2 wanted, 2 done, 1 checked.") == true)
    precondition(prefs.latest?.detail.contains("Your brain got no pictures.") == true)
    precondition(prefs.latest?.code == "edit-unverified")
    prefs.share(true)
    let vision = FixtureTransport()
    vision.replies = [
      message(#"{"op":"reply","target":"Only labels"}"#),
      message(#"{"op":"answer","target":"I see a sample graph"}"#),
    ]
    let see = try Brain(preferences: prefs, transport: vision, bundle: policy)
    let ask = try await see.ask([
      "mode": "live", "input": "voice", "sharing": "display", "text": "Can you see my screen?",
    ])
    precondition(ask["op"] == "observe" && ask["visualCheck"] == "true")
    let answer = try await see.ask([
      "turn": 1, "result": "observed", "controls": [String](), "image": testData,
    ])
    see.close()
    precondition(
      answer["type"] == "display" && prefs.latest?.frames == 1 && vision.calls.count == 2)
    precondition(
      !String(decoding: vision.calls[0].httpBody!, as: UTF8.self).contains("input_image"))
    precondition(String(decoding: vision.calls[1].httpBody!, as: UTF8.self).contains("input_image"))
    print(
      "Visible affordances, confirmation binding, selection, stale ink and fresh vision passed.")
  }
}

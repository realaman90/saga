import AppKit

extension NativeChecks {
  @MainActor static func decisionFirstChecks(_ prefs: Preferences) async throws {
    let command = "Draw a circle in Excalidraw"
    let circle =
      #"{"op":"gesture","target":"ellipse","gesture":{"start":[300,300],"end":[700,700],"equalSides":true}}"#
    let offer: Payload = [
      "tools": ["selection", "ellipse", "rectangle"], "captions": [String](),
      "width": 840, "height": 390,
    ]
    let page = try PublicHomepage(
      host: "excalidraw.com", request: command, recent: [], confirm: false, namedEditor: true)
    precondition(page.containsEditor(URL(string: "https://excalidraw.com/#board")!))
    precondition(!page.containsEditor(URL(string: "https://excalidraw.com.elsewhere.org/")!))
    precondition(!page.containsEditor(URL(string: "https://excalidraw.com@elsewhere.org/")!))
    precondition(
      (try? PublicHomepage(
        host: "elsewhere.org", request: command, recent: [], confirm: false, namedEditor: true))
        == nil)
    for mode in ["voice", "typed", "live", "absent", "failed", "weak", "wrong", "off"] {
      let shared = mode != "voice" && mode != "off"
      let native = mode == "live"
      prefs.selectMode(native ? .native : .standard, live: .openAI)
      prefs.setLiveTask(native)
      prefs.chooseQuick(mode == "off" ? .off : .ollama, model: "clef:27b")
      prefs.share(shared)
      let transport = FixtureTransport()
      let live =
        native
        ? LiveTurn(
          settings: prefs, video: shared, id: "initial",
          frame: { _ in preconditionFailure() }, respond: { _, _ in preconditionFailure() }) : nil
      let brain = try Brain(
        preferences: prefs, transport: transport, bundle: policy, liveTurn: live)
      let fallback = ["absent", "failed", "weak", "wrong", "off"].contains(mode)
      if mode != "off" {
        transport.replies.append(
          mode == "failed"
            ? ["error": "failed"]
            : judgement(mode == "wrong" ? "c0" : "c1", score: mode == "weak" ? 0.1 : 0.97))
      }
      if fallback {
        transport.replies.append(message(#"{"op":"canvas","target":"excalidraw.com"}"#))
        if mode != "off" && mode != "failed" { transport.replies.append(judgement("c1")) }
      }
      transport.replies += [message(circle), message(#"{"op":"done"}"#)]
      let first = try await brain.ask(
        [
          "text": command, "input": mode == "typed" ? "typed" : "voice",
          "mode": "live", "quick": brain.quick, "sharing": shared ? "display" : "map",
          "previous": "unrelated private history", "foreground": "Browser",
        ], prepare: { op in mode != "absent" && op == "canvas" })
      precondition(first["op"] == "canvas" && first["target"] == (fallback ? page.host : ""), mode)
      if mode != "off" {
        let wire = String(decoding: transport.calls[0].httpBody!, as: UTF8.self)
        precondition(wire.contains(command) && wire.contains("clef:27b"))
        precondition(!wire.contains("unrelated private history") && !wire.contains("images"))
      }
      var frame: Payload = [
        "turn": 1, "result": "observed", "controls": [String](), "draft": offer,
      ]
      if shared {
        frame["image"] = testData
        frame["isolated"] = true
      }
      let step = try await brain.ask(frame)
      precondition(step["op"] == "gesture" && step["target"] == "ellipse", mode)
      if !fallback {
        precondition(transport.calls.count == 2)
        let task = String(decoding: transport.calls[1].httpBody!, as: UTF8.self)
        precondition(task.contains("gpt-6.2-sol") && task.contains("ellipse"))
      }
      if ["absent", "weak", "wrong"].contains(mode) {
        try require(try taskAdvice(transport.calls[3]) == ["op": "gesture", "target": "ellipse"])
      }
      let gesture = try DraftGesture.decode(step["gesture"]!, labels: [])
      let area = CGRect(x: -930, y: 80, width: 840, height: 390)
      let (a, end) = try gesture.points(in: area)
      let b = end!
      precondition(b.x - a.x == b.y - a.y && b.x - a.x == 156)
      precondition(a.x + b.x == 2 * area.midX && a.y + b.y == 2 * area.midY)
      // Draw the projected bounds offscreen. The same local samples used by
      // DraftSession must distinguish a real stroke from an unchanged canvas.
      let context = CGContext(
        data: nil, width: 840, height: 390, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      context.translateBy(x: -area.minX, y: -area.minY)
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(area)
      let bounds = CGRect(origin: a, size: .zero).union(CGRect(origin: b, size: .zero))
      func sample() throws -> [UInt8] {
        try Frame(
          pixels: context.makeImage()!, bounds: area, display: 0, protectedBackground: false
        )
        .samples(in: bounds.insetBy(dx: -16, dy: -16))
      }
      let before = try sample()
      try require(!DraftPolicy.changed(before, try sample()))
      context.setStrokeColor(gray: 0, alpha: 1)
      context.setLineWidth(2)
      context.strokeEllipse(in: bounds)
      try require(DraftPolicy.changed(before, try sample()))
      frame["turn"] = 2
      frame["result"] = "changed"
      let complete = try await brain.ask(frame)
      precondition(complete["type"] == "complete" && transport.replies.isEmpty)
      brain.close()
      if !fallback {
        precondition(prefs.latest?.plannerCount == 2 && prefs.latest?.decisionCount == 1)
      }
    }
    prefs.selectMode(.standard, live: .openAI)
    prefs.chooseQuick(.ollama, model: "clef:27b")
    prefs.share(false)
    for keyboard in [false, true] {
      let transport = FixtureTransport()
      let brain = try Brain(preferences: prefs, transport: transport, bundle: policy)
      let action =
        keyboard
        ? #"{"op":"shortcut","target":"Command+F","finish":true}"#
        : #"{"op":"press","target":"button-1-1"}"#
      transport.replies = [judgement("c0"), message(action)]
      let operation = keyboard ? "inspect" : "inspectUI"
      let initial = try await brain.ask(
        [
          "mode": "live", "quick": true, "input": "voice", "sharing": "map",
          "text": keyboard ? "Press Command+F" : "Show the tools menu",
        ], prepare: { $0 == operation })
      precondition(initial["op"] == operation && transport.calls.count == 1)
      let shortcut = ["op": "shortcut", "target": "Command+F", "effect": "focus"]
      var first: Payload = ["turn": 1, "result": "observed", "controls": [String]()]
      if keyboard {
        first["inputs"] = [shortcut]
      } else {
        first["buttons"] = [
          [
            "id": "button-1-1", "role": "menu", "label": "tools", "effect": "reveal",
            "review": false,
          ] as Payload
        ]
      }
      let step = try await brain.ask(first)
      precondition(step["op"] == (keyboard ? "shortcut" : "press") && transport.calls.count == 2)
      var result: Payload = ["turn": 2, "result": "changed", "controls": [String]()]
      if keyboard {
        result["verified"] = shortcut
      } else {
        result["buttons"] = [Payload]()
        result["pressed"] =
          ["id": "button-1-1", "effect": "revealed", "approved": false] as Payload
        transport.replies.append(message(#"{"op":"done"}"#))
      }
      let complete = try await brain.ask(result)
      precondition(complete["type"] == "complete" && transport.replies.isEmpty)
      brain.close()
    }
    prefs.share(true)
    print(
      "Decision-first voice, typed and delegated drawing, menus, shortcuts, fallback, circle projection and offscreen pixel checks passed."
    )
  }
}

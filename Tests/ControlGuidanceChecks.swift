import AppKit
import ImageIO

extension NativeChecks {
  // Inspect the structured user payload, not a mention in system instructions.
  static func taskAdvice(_ request: URLRequest) throws -> [String: String]? {
    func find(_ value: Any) -> Payload? {
      if let row = value as? Payload {
        return row.values.compactMap(find).first
      }
      if let rows = value as? [Any] { return rows.compactMap(find).first }
      guard let string = value as? String, string.hasPrefix("{"),
        let body = try? JSONSerialization.jsonObject(with: Data(string.utf8)) as? Payload,
        body["request"] != nil
      else { return nil }
      return body
    }
    guard let body = find(try wire(request)) else { throw Stop.providerEnvelope }
    return body["suggestedAction"] as? [String: String]
  }

  @MainActor static func controlGuidanceChecks() async throws {
    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let scratch = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: scratch.root.deletingLastPathComponent()) }
    let prefs = Preferences(defaults: defaults, vault: vault, memory: MemoryStore(files: scratch))
    for provider in [Provider.openAI, .ollama] {
      try prefs.save(
        provider, credential: Credential("fixture-" + UUID().uuidString, for: provider))
    }
    try prefs.use(.openAI, model: "gpt-6.2-sol", support: .images)
    prefs.chooseQuick(.ollama, model: "clef:27b")
    prefs.share(true)
    precondition(prefs.usesVisualDecision && prefs.taskSharing)
    try await decisionFirstChecks(prefs)
    for name in ["clef:27b", "clef-2:35b-a3b", "clef-flash:9b"] {
      precondition(DecisionGuidance.acceptsImages(.ollama, model: name))
    }
    for name in ["not-clef", "clef-fake:1", "unknown", "prefix/clef"] {
      precondition(!DecisionGuidance.acceptsImages(.ollama, model: name))
    }
    for text in [
      "Open a private tab", "Remember that I like green",
      "Look at www.invalid.example", "my password is hunter2", "send to a@b.com",
      "Append \"confidential note\" to Draft",
    ] {
      precondition(!DecisionGuidance.eligible(text, recent: []), "Ineligible guidance was enabled")
    }

    let a: Payload = [
      "id": "button-1-1", "role": "menu", "label": "tools",
      "effect": "reveal", "review": false,
    ]
    let b: Payload = [
      "id": "button-1-2", "role": "tool", "label": "rectangle",
      "effect": "select", "review": false,
    ]
    let packet: Payload = [
      "turn": 1, "result": "observed", "buttons": [a, b], "controls": [String](),
    ]
    let boxes = ControlGeometry(buttons: [
      "button-1-1": CGRect(x: -320, y: 48, width: 64, height: 32),
      "button-1-2": CGRect(x: -160, y: 48, width: 64, height: 32),
    ])
    let scene = ControlAdvice(packet, geometry: boxes)!
    var window = boxes
    window.application = "Studio"
    precondition(ControlAdvice(packet, geometry: window)?.application == "Studio")
    window.application = "Private key"
    precondition(ControlAdvice(packet, geometry: window)?.application == nil)
    window.application = "Studio"
    window.window = CGRect(x: -340, y: 30, width: 265, height: 190)
    let positioned = ControlAdvice(packet, geometry: window)!
    precondition(positioned.choices[0].title.hasSuffix("upper left"))
    precondition(positioned.choices[1].title.hasSuffix("upper right"))
    let encoded = scene.layout()!
    let bytes = Data(base64Encoded: encoded)!
    let source = CGImageSourceCreateWithData(bytes as CFData, nil)!
    let pixels = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    precondition(pixels.width == 704 && pixels.height == 128)
    precondition(scene.recommendation("c1")?["target"] == "button-1-2")
    for bad in ["none", "c-1", "c99", "button-1-2"] {
      precondition(scene.recommendation(bad) == nil)
    }
    var shifted = boxes
    shifted.buttons = shifted.buttons.mapValues { $0.offsetBy(dx: 720, dy: -45) }
    precondition(ControlAdvice(packet, geometry: shifted)?.layout() == encoded)
    shifted.buttons["button-1-1"] = shifted.buttons["button-1-2"]
    precondition(ControlAdvice(packet, geometry: shifted)?.layout() == nil)
    var stale = packet
    stale["turn"] = 2
    precondition(ControlAdvice(stale, geometry: boxes) == nil)
    let generic: Payload = [
      "turn": 2, "controls": ["Library", "Private conversation"],
      "navigation": [
        ["label": "Library", "role": "tab"],
        ["label": "Private conversation", "role": "destination"],
      ],
      "inputs": [
        ["op": "shortcut", "target": "command minus"], ["op": "append", "target": "private note"],
      ],
      "scrollAreas": [["id": "area-1", "kind": "list", "position": "right"]],
    ]
    let mixed = ControlAdvice(generic, geometry: .init())!
    precondition(mixed.choices.map(\.action) == ["click", "shortcut", "scrollDown", "scrollUp"])
    // However sure the helper is, anything that clears or removes goes to the task model.
    precondition(mixed.fastAction(for: "c0", score: 0.99, confidence: 0.99)?["target"] == "Library")
    let wiping: Payload = [
      "turn": 1, "controls": ["Clear canvas", "Library"],
      "buttons": [
        ["id": "button-1-1", "role": "button", "label": "canvas", "effect": "clear", "review": false],
        ["id": "button-1-2", "role": "button", "label": "bold", "effect": "act", "review": false],
      ],
      "navigation": [["label": "Clear canvas", "role": "button"], ["label": "Library", "role": "tab"]],
      "inputs": [["op": "click", "target": "Reset zoom"]],
    ]
    let guarded = ControlAdvice(wiping, geometry: .init())!
    let direct = guarded.choices.indices.compactMap {
      guarded.fastAction(for: "c\($0)", score: 0.99, confidence: 0.99)?["target"]
    }
    precondition(guarded.choices.count == 5 && direct == ["button-1-2", "Library"])
    precondition(!String(describing: mixed.options).lowercased().contains("private"))
    let mouse: Payload = [
      "turn": 1,
      "inputs": [
        ["op": "click", "target": "Meeting notes"], ["op": "click", "target": "Toggle bar"],
        ["op": "moveMouse", "target": "View"],
      ],
    ]
    let pointer = ControlGeometry(
      pointerTargets: [
        "click\nToggle bar": boxes.buttons["button-1-1"]!,
        "moveMouse\nView": boxes.buttons["button-1-2"]!,
      ], destinations: ["Meeting notes"])
    let mouseOffers = ControlAdvice(mouse, geometry: pointer)!
    precondition(mouseOffers.layout() == encoded && mouseOffers.choices.count == 2)
    precondition(mouseOffers.recommendation("c1") == ["op": "moveMouse", "target": "View"])
    let wide: Payload = [
      "turn": 1,
      "buttons": (1...48).map { index -> Payload in
        ["id": "button-1-\(index)", "role": "tool", "label": "Item \(index)", "effect": "select"]
      },
    ]
    let all = ControlAdvice(wide, geometry: .init())!
    let api = try ProviderAPI(.ollama, vault.read(.ollama))
    let grouped = try wire(
      api.advise(
        model: prefs.decisionModel, goal: "Use the final tool", scene: all, images: [encoded]))
    let questions = grouped["questions"] as! [String: Payload]
    precondition(questions.count == 2 && grouped["images"] as? [String] == [encoded])
    let sizes = questions.values.map { ($0["criteria"] as! [String: String]).count }.sorted()
    precondition(sizes == [24, 26])
    func groupResult(_ first: String, _ last: String) -> String? {
      func pick(_ key: String) -> Payload {
        (judgement(key)["answers"] as! [String: Payload])["control"]!
      }
      return ProviderAPI.adviceChoice(
        ["answers": ["control": pick(first), "control1": pick(last)]], scene: all)
    }
    precondition(groupResult("none", "c47") == "c47")
    precondition(all.recommendation("c47")?["target"] == "button-1-48")
    precondition(groupResult("none", "none") == nil && groupResult("c0", "c47") == nil)
    precondition(groupResult("c47", "none") == nil && groupResult("none", "c48") == nil)
    precondition(ProviderAPI.adviceChoice(judgement("c0"), scene: all) == nil)
    // Simulate the real bridge. Sol may disagree with the helper. No suggestion
    // can trigger a press, bypass approval or authorize a later stale ID.
    for variant in [
      "map", "window", "display", "no-image", "wrong", "weak", "absent", "failed", "changed",
    ] {
      prefs.share(variant != "map")
      let transport = FixtureTransport()
      let pick =
        variant == "failed"
        ? ["error": "ignored"]
        : judgement(
          variant == "absent" ? "none" : variant == "wrong" ? "c1" : "c0",
          score: variant == "weak" ? 0.4 : 0.96)
      transport.replies = [
        message(#"{"op":"observe"}"#), pick, message(#"{"op":"press","target":"button-1-1"}"#),
      ]
      let brain = try Brain(preferences: prefs, transport: transport, bundle: policy)
      let step = try await brain.ask([
        "mode": "live", "text": "Open the tools menu", "quick": true, "input": "typed",
        "previous": "private-history-token", "sharing": prefs.taskSharing ? "display" : "map",
      ])
      precondition(step["op"] == "observe")
      var input = packet
      if variant != "no-image" && variant != "map" {
        input["image"] = testData
        if variant != "display" { input["isolated"] = true }
      }
      var validation = 0
      do {
        let reply = try await brain.ask(
          input, geometry: boxes,
          validateView: {
            validation += 1
            if variant == "changed", validation == 2 { throw Stop.focus }
          })
        precondition(
          variant != "changed" && reply["op"] == "press" && reply["target"] == "button-1-1")
      } catch Stop.focus { precondition(variant == "changed") }
      brain.close()
      precondition(transport.calls.count == (variant == "changed" ? 2 : 3))
      let helper = try wire(transport.calls[1])
      let helperJSON = String(decoding: transport.calls[1].httpBody!, as: UTF8.self)
      precondition(
        !helperJSON.contains("private-history-token") && helperJSON.contains("Open the tools menu"))
      let withImage = !["map", "display", "no-image"].contains(variant)
      let images = helper["images"] as? [String]
      precondition(images == (withImage ? [encoded, testData] : [encoded]))
      precondition(prefs.latest?.decisionWindows == (withImage ? 1 : 0))
      if variant != "changed" {
        let final = String(decoding: transport.calls[2].httpBody!, as: UTF8.self)
        let suggested = !["weak", "absent", "failed"].contains(variant)
        let actual = try taskAdvice(transport.calls[2])
        let expected = ["op": "press", "target": variant == "wrong" ? "button-1-2" : "button-1-1"]
        precondition(actual == (suggested ? expected : nil) && !final.contains("iVBOR"), variant)
        precondition(prefs.latest?.suggestions == (suggested ? 1 : 0))
      }
    }
    let restored = Preferences(
      defaults: defaults, vault: vault, memory: MemoryStore(files: scratch))
    precondition(restored.usesVisualDecision && restored.taskSharing)
    prefs.share(false)
    precondition(prefs.usesVisualDecision && !prefs.taskSharing)
    for task in Provider.taskProviders {
      if !prefs.connected.contains(task) {
        try prefs.save(
          task,
          credential: Credential(
            "fixture-" + UUID().uuidString, account: account, for: task))
      }
      try prefs.use(task, model: task.examples[0])
      let net = FixtureTransport()
      net.replies = [
        response(for: task, value: #"{"op":"inspectUI"}"#), judgement("c0"),
        response(for: task, value: #"{"op":"press","target":"button-1-1"}"#),
      ]
      let brain = try Brain(preferences: prefs, transport: net, bundle: policy)
      let start = try await brain.ask([
        "mode": "live", "text": "Show more tools", "input": "typed", "sharing": "map",
        "quick": true,
      ])
      precondition(start["op"] == "inspectUI")
      let chosen = try await brain.ask(packet, geometry: boxes)
      brain.close()
      precondition(chosen["op"] == "press" && net.calls.count == 3)
      let advised = try taskAdvice(net.calls[2])
      precondition(advised == ["op": "press", "target": "button-1-1"])
      precondition(prefs.latest?.decisionMaps == 1 && prefs.latest?.decisionWindows == 0)
    }
    prefs.chooseQuick(.ollama, model: "clef-flash:9b")
    precondition(prefs.usesVisualDecision)
    try prefs.use(.openAI, model: "test-model", support: .text)
    prefs.share(true)
    precondition(prefs.usesVisualDecision && !prefs.taskSharing)
    try prefs.save(.ollama, credential: Credential("fixture-" + UUID().uuidString, for: .ollama))
    precondition(!prefs.usesVisualDecision && prefs.quick == .off)
    print(
      "Paired guidance for all six task providers, scoped maps, image consent, stale focus, failure, disagreement and revocation passed."
    )
  }

  @MainActor static func observationRecoveryChecks() async throws {
    var revalidated = 0
    for visual in [true, false] {
      let checked = try await ScreenCheck.observation(
        until: .now.advanced(by: .seconds(1)), closeUp: true, observing: true,
        visualQuestion: visual, hasControls: true, preparing: true,
        display: { preconditionFailure() },
        isolate: {
          precondition(visual)
          return { testData }
        }, validateControls: { revalidated += 1 })
      precondition((checked != nil) == visual)
    }
    precondition(revalidated == 1)
    for close in [true, false] {
      for error in [
        Stop.sensitive, .changed, .focus, .screen, .control, .cancelled, .screenTimeout,
        .unreadable,
      ] {
        for visual in [true, false] {
          for observing in [true, false] {
            for available in [true, false] {
              let ok =
                available && observing && !visual
                && (error == .unreadable || error == .screenTimeout)
              var checked = 0
              do {
                let proof = try await ScreenCheck.observation(
                  until: .now.advanced(by: .seconds(1)), closeUp: close, observing: observing,
                  visualQuestion: visual, hasControls: available,
                  display: { { throw error } }, isolate: { { throw error } },
                  validateControls: { checked += 1 })
                precondition(ok && proof == nil && checked == 1)
              } catch let reason as Stop { precondition(!ok && reason == error && checked == 0) }
            }
          }
        }
      }
      do {
        _ = try await ScreenCheck.observation(
          until: .now.advanced(by: .seconds(1)), closeUp: close, observing: true,
          visualQuestion: false, hasControls: true, display: { { throw Stop.unreadable } },
          isolate: { { throw Stop.unreadable } }, validateControls: { throw Stop.changed })
        preconditionFailure("A changed target reached the model")
      } catch Stop.changed {}
    }
    do {
      _ = try await ScreenCheck.observation(
        until: .now.advanced(by: .seconds(1)), closeUp: false, observing: true,
        visualQuestion: false,
        hasControls: true, display: { { throw Stop.sensitive } },
        isolate: { { throw Stop.unreadable } },
        validateControls: { preconditionFailure() })
      preconditionFailure()
    } catch Stop.sensitive {}
    print("128 observation recovery cases and three stale or protected target checks passed.")
  }
}

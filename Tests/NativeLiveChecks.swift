import Foundation

extension NativeChecks {
  @MainActor static func nativeLiveChecks() async throws {
    try liveAudioChecks()
    for (reason, expected) in [(Stop.control, LiveViewStatus.access), (.screen, .access),
      (.changed, .focus), (.focus, .focus), (.sensitive, .protected),
      (.screenTimeout, .timedOut), (.unreadable, .unavailable), (.cancelled, .unavailable)]
    {
      precondition(LiveViewStatus.paused(reason) == expected)
      for observation in [false, true] {
        for visual in [false, true] {
          for buttons in [false, true] {
            let allowed = ScreenCheck.canUseControls(
              after: reason, observation: observation, visualQuestion: visual, hasButtons: buttons)
            precondition(allowed == (observation && buttons && !visual
              && (reason == .unreadable || reason == .screenTimeout)))
          }
        }
      }
    }
    let defaults = UserDefaults.forTest()
    let scratch = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: scratch.root.deletingLastPathComponent()) }
    let store = MemoryStore(files: scratch)
    let vault = TestVault()
    let prefs = Preferences(defaults: defaults, vault: vault, memory: store)
    let secret = "fixture-" + UUID().uuidString
    precondition(DuplexEffort.allCases.map(\.rawValue) == ["low", "medium", "high"])
    precondition(prefs.duplexEffort == .low)
    defaults.set("minimal", forKey: "duplexEffort")
    precondition(Preferences(defaults: defaults, vault: vault, memory: store).duplexEffort == .low)
    defaults.removeObject(forKey: "duplexEffort")
    prefs.setDuplexEffort(.high)
    precondition(prefs.duplexEffort == .low)
    prefs.selectMode(.native, live: .duplex)
    prefs.setDuplexEffort(.medium)
    try prefs.save(.gemini, credential: Credential(secret, for: .gemini))
    precondition(prefs.duplexEffort == .medium)
    prefs.selectMode(.standard)
    precondition(prefs.mode == .standard && !prefs.configured)
    prefs.selectMode(.native, live: .duplex)
    precondition(
      prefs.configured && !prefs.isReady && !prefs.taskSharing && prefs.taskDecision == .off)
    let api = try ProviderAPI(.gemini, prefs.credential(for: .gemini))
    let fixture = FixtureTransport()
    fixture.replies = [
      [
        "models": [
          ["name": "models/gemini-decision-2"], ["name": "models/gemini-live-duplex-1"],
          ["name": "models/gemini-4-neon"], ["name": "models/gemini-4-argon"],
        ], "nextPageToken": "abc==",
      ],
      [
        "models": [
          ["name": "models/gemini-3.5-flash", "supportedGenerationMethods": ["generateContent"]]
            as Payload
        ]
      ],
    ]
    let models = try await Catalog.load(
      source: .gemini, decision: false, settings: prefs, client: fixture)
    precondition(models.map(\.id) == Catalog.geminiTasks + ["gemini-3.5-flash"])
    precondition(fixture.calls.last?.url?.query == "pageSize=100&pageToken=abc==")
    let decisions = try await Catalog.load(
      source: .gemini, decision: true, settings: prefs, client: fixture)
    precondition(decisions.map(\.id) == Catalog.geminiDecisions)
    precondition(!QuickRoute.gemini.allows("gemini-4-neon"))
    precondition(!Provider.gemini.allows("gemini-decision-2"))
    precondition(!Provider.gemini.allows("gemini-live-duplex-1"))
    precondition(!ModelSource.list(.speech).contains(.provider(.gemini)))
    precondition(
      TaskModelOptions(.gemini, "gemini-4-hydrogen").efforts == [.low, .medium, .high, .xhigh])
    let gemini = TaskModelOptions(.gemini, "gemini-4-neon", selection: .init(effort: .high))
    let body = try wire(
      api.plan(model: gemini.model, system: "Rules", data: "Test", image: nil, options: gemini))
    precondition((body["generation_config"] as? Payload)?["thinking_level"] as? String == "high")
    var mixed = response(for: .gemini, value: "{}")
    let output = mixed["steps"] as! [Payload]
    mixed["steps"] = output + [["type": "function_call"]]
    precondition((try? api.reply(mixed)) == nil)
    mixed["steps"] = output + output
    precondition((try? api.reply(mixed)) == nil)
    mixed["steps"] = output
    mixed["status"] = "in_progress"
    precondition((try? api.reply(mixed)) == nil)

    let sdp = "v=0\r\nm=audio"
    for level in DuplexEffort.allCases {
      let revision = prefs.revision
      prefs.setDuplexEffort(level)
      prefs.setDuplexEffort(level)
      precondition(prefs.revision == revision + 1)
      let saved = Preferences(defaults: defaults, vault: vault, memory: store)
      precondition(saved.duplexEffort == level)
      let start = fixture.calls.count
      fixture.replies = [["id": "test_123"], ["answer_sdp": sdp]]
      let result = try await api.liveAnswer(
        .duplex, client: false, video: level == .high, duplexEffort: saved.duplexEffort,
        offer: sdp, via: fixture)
      precondition(result == sdp && fixture.calls.count == start + 2)
      let first = try wire(fixture.calls[start])
      precondition(
        first["model"] as? String == "gemini-live-duplex-1" && first["store"] as? Bool == false)
      precondition(
        first["generation_config"] as? [String: String] == ["thinking_level": level.rawValue])
      let tools = first["tools"] as! [Payload]
      precondition(tools.count == 1 && tools[0]["name"] as? String == "saga_mac")
      precondition(
        tools[0]["description"] as? String == LiveWire.duplexTool["description"] as? String)
      precondition((tools[0]["parameters"] as! NSDictionary).isEqual(LiveWire.tool["parameters"]))
      let prompt = first["system_instruction"] as! String
      precondition(prompt.hasPrefix(LiveWire.instructions(video: level == .high)))
      precondition(
        prompt.contains(LiveWire.duplexActionRule) && prompt.hasSuffix(LiveWire.workflow))
      precondition(prompt.contains("Call saga_mac on the first request"))
      precondition(prompt.contains("Use the Saga Mac tool now"))
      precondition(prompt.contains("without calling a tool"))
      precondition(fixture.calls[start + 1].url?.path == "/v1beta/interactions/test_123:webrtc")
      let exchange = try wire(fixture.calls[start + 1])
      precondition(exchange.count == 1 && exchange["offer_sdp"] as? String == sdp)
    }
    for request in fixture.calls {
      precondition(request.value(forHTTPHeaderField: "x-goog-api-key") == secret)
      precondition(!request.url!.absoluteString.contains(secret))
      precondition(!String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains(secret))
    }
    // A session that starts in the middle of a conversation knows what was said, as data.
    let before = [["request": "Open Slack", "outcome": "completed"]]
    for client in [false, true] {
      fixture.replies = [["id": "test_124"], ["answer_sdp": sdp]]
      _ = try await api.liveAnswer(
        .duplex, client: client, video: true, duplexEffort: .low, offer: sdp, via: fixture,
        earlier: before)
      let prompt =
        try wire(fixture.calls[fixture.calls.count - 2])["system_instruction"] as! String
      precondition(prompt.hasSuffix(#"[{"outcome":"completed","request":"Open Slack"}]"#))
      precondition(prompt.contains("asks for nothing"))
      precondition(prompt.contains("Never say you have no tools") && prompt.contains("show me how"))
    }
    precondition(LiveWire.history([]).isEmpty)
    for tool in [LiveWire.duplexTool, LiveWire.duplexClientTool] {
      precondition((tool["description"] as! String).contains("draw arrows, circles and labels"))
    }
    let resumed = LiveWire.openAISession(client: true, video: false, earlier: before)
    precondition((resumed["instructions"] as! String).contains("Open Slack"))

    fixture.replies = [["id": "../wrong"]]
    do {
      _ = try await api.liveAnswer(
        .duplex, client: false, video: true, duplexEffort: .low, offer: sdp, via: fixture)
      preconditionFailure("Accepted an invalid interaction ID")
    } catch Stop.providerEnvelope {}

    try prefs.save(.openAI, credential: Credential("open-fixture", for: .openAI))
    prefs.selectMode(.native, live: .openAI)
    prefs.setDuplexEffort(.low)
    precondition(prefs.duplexEffort == .high)
    let open = try ProviderAPI(.openAI, prefs.credential(for: .openAI))
    for client in [false, true] {
      fixture.replies = [["transport": ["sdp": sdp]]]
      _ = try await open.liveAnswer(
        .openAI, client: client, video: true, duplexEffort: prefs.duplexEffort,
        offer: sdp, via: fixture)
      let request = fixture.calls.last!
      precondition(!String(decoding: request.httpBody!, as: UTF8.self).contains("thinking_level"))
      let session = try wire(request)["session"] as! Payload
      precondition(!(session["instructions"] as! String).contains(LiveWire.duplexActionRule))
      precondition((session["instructions"] as! String).contains(LiveWire.openAIActionRule))
      let route = session["delegation"] as! Payload
      if !client {
        let backendTools = (route["responses"] as! Payload)["tools"] as! [Payload]
        precondition((backendTools[0] as NSDictionary).isEqual(LiveWire.tool))
        precondition(
          (route["responses"] as? Payload)?["instructions"] as? String == LiveWire.workflow)
      }
      precondition(request.url?.absoluteString == "https://api.openai.com/v1/live/sessions")
      precondition(session["model"] as? String == "gpt-live-1.2")
      precondition(route["type"] as? String == (client ? "client" : "responses"))
      precondition(
        (route["responses"] as? Payload)?["model"] as? String == (client ? nil : "gpt-6-luna"))
    }

    // What the voice says is kept as talk. It never turns into the person's words.
    var aloud = LiveWire.Decoder(.duplex, client: true)
    precondition(
      aloud.receive([
        "event_type": "output.transcript.start", "transcript_id": "m", "source": "model",
      ]) == .ignore)
    precondition(
      aloud.receive([
        "event_type": "output.transcript.delta", "transcript_id": "m", "text": "open Notes",
      ]) == .saidAloud("open Notes"))
    precondition(
      aloud.receive(["event_type": "output.transcript.stop", "transcript_id": "m"]) == .ignore)

    var google = LiveWire.Decoder(.duplex, client: false)
    precondition(google.receive(["event_type": "interaction.connected"]) == .ready)
    var delta: Payload = [
      "event_type": "output.transcript.delta", "transcript_id": "u", "text": "open Notes",
    ]
    precondition(google.receive(delta) == .ignore)
    precondition(
      google.receive([
        "event_type": "output.transcript.start", "transcript_id": "u", "source": "user",
      ]) == .interrupted)
    precondition(google.receive(delta) == .words("open Notes"))
    delta["transcription_type"] = "interim"
    precondition(google.receive(delta) == .ignore)
    let call: Payload = [
      "event_type": "function_call", "name": "saga_mac", "call_id": "g",
      "arguments": ["ticket": "start", "instruction": ""],
    ]
    precondition(google.receive(call) == .call(.init(id: "g", ticket: "start", instruction: "")))
    precondition(google.receive(call) == .ignore)
    let returned = try LiveWire.results(
      model: .duplex, client: false, id: "g", output: ["status": "verified"])
    precondition(returned[0]["event_type"] as? String == "function_result")

    var responses = LiveWire.Decoder(.openAI, client: false)
    let event: Payload = [
      "type": "response.event", "delegation_id": "item",
      "event": [
        "type": "response.output_item.done",
        "item": [
          "type": "function_call", "name": "saga_mac", "call_id": "a",
          "arguments": #"{"ticket":"start","instruction":""}"#,
        ],
      ] as Payload,
    ]
    precondition(responses.receive(event) == .ignore)
    _ = responses.receive([
      "type": "session.delegation.created", "delegation": ["id": "item", "target": "responses"],
    ])
    precondition(
      responses.receive(event) == .call(.init(id: "a", ticket: "start", instruction: "")))
    precondition(responses.receive(event) == .ignore)
    precondition(
      responses.receive(["type": "session.output_transcript.delta", "delta": "click"])
        == .saidAloud("click"))
    precondition(
      responses.receive(["type": "response.output_text.delta", "delta": "click"]) == .ignore)
    // In silent (text-only) live mode, assistant transcripts surface as display-only text events
    // (never user commands) for both OpenAI Live and Gemini Duplex, and instructions mute narration.
    var silentOpen = LiveWire.Decoder(.openAI, client: true, silent: true)
    precondition(
      silentOpen.receive(["type": "session.output_transcript.delta", "delta": "Total is 24,563."])
        == .assistantText("Total is 24,563."))
    precondition(silentOpen.receive(["type": "session.output_transcript.done"]) == .assistantDone)
    var silentDuplex = LiveWire.Decoder(.duplex, client: true, silent: true)
    precondition(
      silentDuplex.receive([
        "event_type": "output.transcript.start", "transcript_id": "m1", "source": "model",
      ]) == .ignore)
    precondition(
      silentDuplex.receive([
        "event_type": "output.transcript.delta", "transcript_id": "m1", "text": "Here is the answer.",
      ]) == .assistantText("Here is the answer."))
    precondition(
      silentDuplex.receive(["event_type": "output.transcript.stop", "transcript_id": "m1"])
        == .assistantDone)
    precondition(LiveWire.instructions(video: true, silent: true).contains("Voice playback is muted"))
    precondition(!LiveWire.instructions(video: true, silent: false).contains("Voice playback is muted"))
    prefs.setLiveTextOnly(true)
    precondition(prefs.liveTextOnly && Preferences(defaults: defaults, vault: vault, memory: store).liveTextOnly)
    prefs.setLiveTextOnly(false)
    precondition(!prefs.liveTextOnly)

    // Universal Text-Only Live works with ANY task provider (e.g. Anthropic-only or Local Ollama)
    // without requiring OpenAI or Gemini Realtime keys, and Brain enforces sharingOverride safely.
    let uniDefaults = UserDefaults.forTest()
    let uniVault = TestVault()
    let uniPrefs = Preferences(defaults: uniDefaults, vault: uniVault, memory: store)
    try uniPrefs.save(.anthropic, credential: Credential("fixture-" + UUID().uuidString, for: .anthropic))
    try uniPrefs.use(.anthropic, model: "claude-sonnet-5-5", support: .images)
    uniPrefs.selectUniversalLive()
    precondition(
      uniPrefs.mode == .native && uniPrefs.isUniversalLive && uniPrefs.configured
        && !uniPrefs.nativePreset && !uniPrefs.clientDelegation && uniPrefs.taskProvider == .anthropic)
    let uniRestored = Preferences(defaults: uniDefaults, vault: uniVault, memory: store)
    precondition(uniRestored.isUniversalLive && uniRestored.configured)
    let uniNet = FixtureTransport()
    uniNet.replies = [response(for: .anthropic, value: #"{"op":"focus","target":"Notes"}"#)]
    let uniBrain = try Brain(
      preferences: uniRestored, transport: uniNet, bundle: policy, sharingOverride: true)
    let uniStep = try await uniBrain.ask([
      "mode": "live", "text": "Open Notes", "input": "voice", "sharing": "display", "quick": false,
    ])
    precondition(uniStep["op"] == "focus" && uniNet.calls.first?.url?.host == "api.anthropic.com")
    uniBrain.close()
    // Text-only task model cannot accept display sharing even when sharingOverride is requested
    try uniRestored.use(.anthropic, model: "claude-sonnet-5-5", support: .text)
    let textOnlyBrain = try Brain(
      preferences: uniRestored, transport: FixtureTransport(), bundle: policy, sharingOverride: true)
    do {
      _ = try await textOnlyBrain.ask([
        "mode": "live", "text": "Open Notes", "input": "voice", "sharing": "display", "quick": false,
      ])
      preconditionFailure("Text-only model accepted display sharing override")
    } catch Stop.sensitive {}
    textOnlyBrain.close()
    // Zero-key Local Ollama also works in Universal Text-Only Live
    try uniRestored.remove(.anthropic)
    precondition(!uniRestored.configured)
    try uniRestored.useLocalTask(model: "qwen2.5vl:7b", support: .images)
    precondition(uniRestored.isUniversalLive && uniRestored.configured && uniRestored.isLocalTask)
    // Switching explicitly to a Native Realtime model clears liveUniversal
    uniRestored.selectMode(.native, live: .openAI)
    precondition(!uniRestored.isUniversalLive && !uniRestored.liveUniversal)
    var client = LiveWire.Decoder(.openAI, client: true)
    precondition(
      client.receive([
        "type": "session.delegation.created", "delegation": ["id": "item", "target": "client"],
      ]) == .call(.init(id: "item", ticket: "start", instruction: "")))
    precondition(client.receive(event) == .ignore)
    for isClient in [true, false] {
      let messages = try LiveWire.results(
        model: .openAI, client: isClient, id: "a", output: ["status": "verified"])
      precondition(
        messages.compactMap { $0["type"] as? String }
          == (isClient
            ? ["session.commentary.append"] : ["response.item.create", "response.create"]))
    }
    var speech = LiveSpeech()
    let now = ContinuousClock.now
    precondition(speech.settlement == .seconds(2))
    _ = speech.append("  ")
    precondition(speech.settlement == .seconds(2))
    _ = speech.append("Zoom out")
    precondition(speech.settlement < .seconds(1))
    precondition(speech.take() == "Zoom out")
    precondition(speech.settlement == .seconds(2) && speech.take() == nil)
    precondition(
      !speech.append("open") && !speech.append(" Notes") && speech.take() == "open Notes")
    precondition(speech.take() == nil && speech.append("stop"))
    _ = speech.take()
    _ = speech.append("open Mail", now: now)
    precondition(speech.take(now: now.advanced(by: .seconds(15))) == nil)
    _ = speech.append("my password is hunter2")
    precondition(speech.take() == nil)

    prefs.selectMode(.standard)
    try prefs.use(.gemini, model: "gemini-4-neon", support: .images)
    prefs.setTaskOptions(prefs.taskOptions, effort: .medium)
    prefs.chooseQuick(.gemini, model: "gemini-decision-2")
    prefs.share(true)
    prefs.useMemory(true)
    prefs.useTaskMemory(true)
    precondition(prefs.taskMemoryAllowed)
    for model in LiveModel.allCases {
      prefs.selectMode(.native, live: model)
      precondition(prefs.taskDecision == .off && !prefs.taskSharing)
      let restored = Preferences(defaults: defaults, vault: vault, memory: store)
      precondition(restored.liveModel == model && restored.mode == .native)
      precondition(restored.memoryEnabled && !restored.taskMemoryAllowed)
      precondition(restored.duplexEffort == .high && restored.taskOptions.effort == .medium)
      try await livePolicy(restored, cancel: false)
      try await livePolicy(restored, cancel: true)
    }
    prefs.setLiveTask(true)
    let restored = Preferences(defaults: defaults, vault: vault, memory: store)
    precondition(
      restored.taskProvider == .gemini && restored.clientDelegation && !restored.taskSharing)
    precondition(restored.taskMemoryAllowed && restored.taskDecision == .gemini)
    restored.useMemory(false)
    let turn = LiveTurn(
      settings: restored, video: false, id: "abc", frame: { _ in preconditionFailure() },
      respond: { _, _ in })
    let network = FixtureTransport()
    network.replies = [response(for: .gemini, value: #"{"op":"focus","target":"Notes"}"#)]
    let brain = try Brain(preferences: restored, transport: network, bundle: policy, liveTurn: turn)
    let step = try await brain.ask([
      "mode": "live", "text": "Open Notes", "input": "voice", "sharing": "map", "quick": false,
    ])
    precondition(brain.quick && step["op"] == "focus" && network.calls.count == 1)
    precondition(network.calls[0].url?.host == "generativelanguage.googleapis.com")
    brain.close()
    try restored.remove(.openAI)
    precondition(!restored.configured)
    restored.selectMode(.standard)
    precondition(restored.isReady && restored.sharing && restored.quick == .gemini)
    precondition(restored.duplexEffort == .high)
    try restored.save(.gemini, credential: Credential("replacement-fixture", for: .gemini))
    precondition(restored.duplexEffort == .low)
    restored.selectMode(.native, live: .duplex)
    restored.setDuplexEffort(.high)
    try restored.remove(.gemini)
    precondition(restored.duplexEffort == .low && defaults.object(forKey: "duplexEffort") == nil)
    print(
      "Gemini catalogs and roles, Duplex effort, both Live handshakes, delegation, transcripts, cancellation and session consent passed."
    )
  }

  @MainActor static func livePolicy(_ settings: Preferences, cancel: Bool) async throws {
    var output = [Payload]()
    let network = FixtureTransport()
    let turn = LiveTurn(
      settings: settings, video: false, id: "first", frame: { _ in preconditionFailure() },
      respond: { _, result in output.append(result) })
    let brain = try Brain(preferences: settings, transport: network, bundle: policy, liveTurn: turn)
    defer { brain.close() }
    let task = Task { @MainActor in
      try await brain.ask([
        "mode": "live", "text": "Open Notes", "input": "voice", "sharing": "map", "quick": false,
      ])
    }
    for _ in 0..<150 where output.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
    guard let ticket = output.first?["ticket"] as? String else { throw Stop.timeout }
    precondition(!brain.quick && !turn.accept(.init(id: "old", ticket: "stale", instruction: "{}")))
    let call = LiveWire.Call(
      id: "second", ticket: ticket, instruction: #"{"op":"focus","target":"Notes"}"#)
    precondition(turn.accept(call) && !turn.accept(call))
    let step = try await task.value
    precondition(step["op"] == "focus" && step["target"] == "Notes" && network.calls.isEmpty)
    let next = Task { @MainActor in
      try await brain.ask([
        "turn": 1, "result": "opened", "controls": [String](), "foreground": "Notes",
      ])
    }
    for _ in 0..<150 where output.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
    guard let pending = output.last?["ticket"] as? String, pending != ticket else {
      throw Stop.timeout
    }
    if cancel {
      turn.finish(error: .cancelled)
      do {
        _ = try await next.value
        preconditionFailure("A cancelled turn finished")
      } catch Stop.cancelled {}
    } else {
      precondition(turn.accept(.init(id: "last", ticket: pending, instruction: #"{"op":"done"}"#)))
      let verified = try await next.value
      precondition(verified["type"] == "complete" && network.calls.isEmpty)
      turn.finish(verified: true)
      precondition(output.last?["status"] as? String == "verified")
      let count = output.count
      turn.finish(error: .cancelled)
      precondition(output.count == count)
    }
    precondition(!turn.accept(.init(id: "late", ticket: pending, instruction: #"{"op":"done"}"#)))
    turn.updateView(.sharing)
    brain.close()
    precondition(settings.latest?.viewStatus == .off && settings.latest?.livePlans == 2)
    precondition(settings.latest?.liveModel == settings.liveModel && settings.latest?.frames == 0)
  }
}

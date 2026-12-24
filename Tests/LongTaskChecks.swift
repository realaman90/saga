import AppKit

extension NativeChecks {
  static func taskPlan(_ request: URLRequest) throws -> Payload {
    let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! Payload
    let input = body["input"] as! [Payload]
    let content = input[0]["content"] as! [Payload]
    precondition(content.count == 1 && content[0]["type"] as? String == "input_text")
    return try JSONSerialization.jsonObject(with: Data((content[0]["text"] as! String).utf8))
      as! Payload
  }

  @MainActor static func longTaskChecks(paced: Bool = false) async throws {
    // One policy context and one native operator for the entire job. Simulate
    // the provider and verified receipts only. No desktop events or audio.
    NSApplication.shared.setActivationPolicy(.prohibited)
    let defaults = UserDefaults.forTest()
    let files = try memoryFiles()
    defer {
      try? FileManager.default.removeItem(at: files.root.deletingLastPathComponent())
    }
    let vault = TestVault()
    let prefs = Preferences(defaults: defaults, vault: vault, memory: MemoryStore(files: files))
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    precondition(!prefs.sharing && !prefs.memoryEnabled && !prefs.rememberTasks)
    let start = ContinuousClock.now
    let op = Operator()
    let network = FixtureTransport()
    let brain = try Brain(preferences: prefs, transport: network, bundle: policy)
    let goal = "Visit Amber and follow the panels in order until Indigo."
    let turns = 90
    network.replies = [message(#"{"op":"inspectUI"}"#)]
    for i in 1..<turns {
      network.replies.append(
        message(
          #"{"op":"press","target":"button-\#(i)-1","remaining":["until Indigo"]}"#))
    }
    network.replies.append(message(#"{"op":"done"}"#))
    var request: Payload = [
      "mode": "live", "text": goal, "input": "typed", "sharing": "map", "quick": false,
    ]
    for turn in 1...turns {
      try op.tick(turn == 1 ? "planning" : "reasoning")
      let step = try await brain.ask(request)
      precondition(step["turn"] == String(turn))
      let expected = turn == 1 ? "inspectUI" : "press"
      precondition(step["op"] == expected)
      let label = turn == 1 ? "Amber" : turn == turns - 1 ? "Indigo" : "Panel \(turn)"
      let offer: Payload = [
        "id": "button-\(turn)-1", "role": "tab", "label": label, "effect": "select",
        "review": false,
      ]
      request = [
        "turn": turn, "controls": [], "buttons": turn == turns ? [] : [offer],
        "result": turn == 1 ? "observed" : "changed",
      ]
      if turn > 1 {
        precondition(step["target"] == "button-\(turn-1)-1")
        request["pressed"] =
          ["id": step["target"]!, "approved": false, "effect": "selected"] as Payload
        op.steps += 1
        op.navigationSteps.append("press")
      }
      if paced { try await Task.sleep(for: .milliseconds(825)) }
    }
    try op.tick("reasoning")
    let result = try await brain.ask(request)
    precondition(result == ["type": "complete"] && op.steps == 89)
    precondition(op.navigationSteps.count <= 8 && network.calls.count == turns + 1)
    for (i, request) in network.calls.enumerated() {
      let fields = try taskPlan(request)
      let history = fields["history"] as! [Payload]
      precondition(fields["request"] as? String == goal && history.count == min(i, 8))
      precondition(fields["memoryHint"] == nil && fields["pastMethod"] == nil)
      if i > 8 {
        let checkpoint = fields["progress"] as! Payload
        precondition(checkpoint["earlierSteps"] as? Int == i - 8)
        precondition((checkpoint["verifiedTargets"] as? [String])?.first == "Amber")
      }
    }
    brain.close()
    let elapsed = start.duration(to: .now)
    if paced { precondition(elapsed > .seconds(70)) }
    precondition(network.cancelled && prefs.latest?.compacted == turns - 8)
    precondition(prefs.latest?.detail.contains("82 earlier steps") == true)
    precondition(!FileManager.default.fileExists(atPath: files.database.path))
    precondition(Stop.policy("no-progress") == .noProgress)
    precondition(Stop.noProgress.explanation.contains("repeating"))

    // Exercise expiry while a job is active with no actual audio stream.
    let writer = Writer()
    writer.configureBar()
    writer.lastOperator = op
    op.voiceReview = true
    let voice = Dictation()
    writer.voice = voice
    writer.followupSpeech.append("sample", revision: 1)
    let current = Timer(timeInterval: 300, repeats: false) { _ in }
    writer.limit = current
    writer.run = Task { @MainActor in }
    let sequence = writer.sequence
    writer.expireVoice(Timer(timeInterval: 300, repeats: false) { _ in })
    precondition(writer.voice === voice && !voice.finished)
    writer.expireVoice(current)
    precondition(writer.voice == nil && voice.finished && !op.voiceReview)
    precondition(writer.run != nil && writer.sequence == sequence && writer.sessionActive)
    precondition(!writer.followupSpeech.pending && !writer.win.isVisible && !writer.stop.isHidden)
    writer.stopSession()
    precondition(writer.run == nil && !writer.sessionActive)
    let expired = Timer(timeInterval: 300, repeats: false) { _ in }
    writer.limit = expired
    writer.voice = Dictation()
    writer.reset()
    let fresh = Dictation()
    writer.voice = fresh
    writer.expireVoice(expired)
    precondition(writer.voice === fresh && !fresh.finished)
    writer.reset()
    let cancelled = Task { @MainActor in try op.tick("planning") }
    cancelled.cancel()
    do {
      try await cancelled.value
      preconditionFailure("A cancelled task continued")
    } catch is CancellationError {}
    print(
      "90-step native simulation passed in \(elapsed). Goal retained, 82 steps condensed, voice expiry and Stop verified."
    )
  }
}

import Foundation

extension NativeChecks {
  static func wireStages() throws {
    let secret = "fixture-" + UUID().uuidString
    let api = try ProviderAPI(.openAI, Credential(secret, for: .openAI))
    func expect(_ why: Stop, _ block: () throws -> Void, line: Int = #line) throws {
      do {
        try block()
        preconditionFailure("Accepted unsafe output at line \(line)")
      } catch let error as Stop { precondition(error == why, "Wrong status at line \(line)") }
    }
    try expect(.providerJSON) { _ = try Network.decode(Data("{".utf8)) }
    try expect(.providerEnvelope) { _ = try Network.decode(Data("[]".utf8)) }
    try expect(.providerRejected) {
      _ = try Network.decode(Data(#"{"error":{"message":"private"}}"#.utf8))
    }
    let step = #"{"op":"observe"}"#
    let valid: Payload = ["type": "output_text", "text": step]
    let blank: Payload = ["type": "output_text", "text": "  \n"]
    let tool: Payload = ["type": "function_call", "name": "untrusted"]
    let refusal: Payload = ["type": "refusal", "refusal": "private"]
    let reasoning: Payload = ["type": "reasoning", "summary": [], "status": NSNull()]
    func assistant(_ parts: [Payload]) -> Payload {
      [
        "type": "message", "role": "assistant", "status": NSNull(), "content": parts,
        "error": NSNull(), "refusal": NSNull(), "tool_calls": NSNull(),
      ]
    }
    func body(_ outputs: [Payload]) -> Payload {
      ["status": "completed", "error": NSNull(), "incomplete_details": NSNull(), "output": outputs]
    }
    try require(try api.reply(body([reasoning, assistant([blank, valid])])) == step)
    for (parts, status): ([Payload], Stop) in [
      ([valid, valid], .providerEnvelope), ([valid, tool], .providerEnvelope),
      ([refusal], .providerRefused), ([valid, refusal], .providerRefused),
      ([["type": "text", "text": step]], .providerEnvelope),
      ([["type": "output_text", "text": NSNull()]], .providerEnvelope),
      ([blank], .providerIncomplete), ([], .providerEnvelope),
    ] {
      try expect(status) { _ = try api.reply(body([assistant(parts)])) }
    }
    let one = assistant([valid])
    for mixed in [
      [one, tool], [tool, one], [one, one], [reasoning, tool], [one, ["type": "unknown"]],
    ] {
      try expect(.providerEnvelope) { _ = try api.reply(body(mixed)) }
    }
    try expect(.providerIncomplete) { _ = try api.reply(body([reasoning])) }
    try expect(.providerIncomplete) {
      _ = try api.reply(body([one.merging(["status": "incomplete"]) { _, rhs in rhs }]))
    }
    try expect(.providerRefused) {
      _ = try api.reply(body([one]).merging(["refusal": "hidden"]) { _, b in b })
    }
    try expect(.providerRejected) { _ = try api.reply(["status": "failed"]) }
    try expect(.providerEnvelope) { _ = try api.reply(message(secret)) }
    try expect(.providerEnvelope) {
      _ = try api.reply(message(String(repeating: "x", count: 65_537)))
    }
    for provider in [Provider.anthropic, .openRouter, .ollama, .cloudflare] {
      let adapter = try ProviderAPI(provider, Credential(secret, account: account, for: provider))
      var mixed = response(for: provider, value: step)
      if provider == .anthropic {
        mixed["content"] = [["type": "text", "text": step], ["type": "tool_use"]]
      } else if provider == .ollama {
        mixed["done"] = 1
      } else {
        mixed["choices"] = [
          ["finish_reason": "tool_calls", "message": ["role": "assistant", "content": step]]
            as Payload
        ]
      }
      try expect(.providerEnvelope) { _ = try adapter.reply(mixed) }
    }
    print(
      "Provider status, null fields, reasoning, refusals, text parts and mixed tool outputs passed."
    )
  }

  @MainActor static func responseStages() async throws {
    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let prefs = Preferences.forTest(defaults: defaults, vault: vault)
    let secret = "fixture-" + UUID().uuidString
    try prefs.save(.openAI, credential: Credential(secret, for: .openAI))
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    prefs.share(true)
    let text = "Can you check what Claude is doing?"
    func start(_ name: String) -> Payload {
      [
        "mode": "live", "text": text, "input": "voice", "foreground": name, "sharing": "display",
        "quick": false,
      ]
    }
    for foreground in ["Finder", "Claude"] {
      let net = FixtureTransport()
      if foreground == "Finder" {
        net.replies.append(message(#"{"op":"focus","target":"Claude","next":null}"#))
      }
      net.replies.append(message(#"{"op":"observe","other":null,"color":null}"#))
      let b = try Brain(preferences: prefs, transport: net, bundle: policy)
      var event = try await b.ask(start(foreground))
      if foreground == "Finder" {
        precondition(
          event["op"] == "focus" && event["target"] == "Claude" && event["deferScreen"] == "true")
        event = try await b.ask([
          "turn": 1, "result": "opened", "foreground": "Claude", "controls": [],
        ])
      }
      precondition(event["op"] == "observe" && net.replies.isEmpty)
      b.close()
      for call in net.calls {
        let wire = try wire(call)
        let input = wire["input"] as! [Payload]
        let parts = input[0]["content"] as! [Payload]
        precondition(
          input.count == 1 && parts.count == 1 && parts[0]["type"] as? String == "input_text")
        precondition(call.url?.path == "/v1/responses" && wire["store"] as? Bool == false)
      }
      precondition(prefs.latest?.frames == 0 && prefs.latest?.decisionCount == 0)
    }
    var seen = Set<String>()
    let marker = "PrivateFixture"
    let rejected: Payload = ["error": ["message": marker]]
    let incomplete: Payload = ["status": "incomplete", "output": []]
    let refused: Payload = [
      "status": "completed",
      "output": [
        [
          "type": "message", "role": "assistant",
          "content": [["type": "refusal", "refusal": marker]],
        ] as Payload
      ],
    ]
    for (envelope, status): (Payload, Stop) in [
      (rejected, .providerRejected), (incomplete, .providerIncomplete), (refused, .providerRefused),
      (["status": "completed", "output": [["type": "tool_call"]]], .providerEnvelope),
      (message("{" + marker), .invalidJSON),
      (message(#"{"op":"observe","action":"PrivateFixture"}"#), .invalidInstruction),
      (message(#"{"op":"focus","target":"PrivateFixture"}"#), .appTarget),
      (message(#"{"op":"done"}"#), .unconfirmed),
    ] {
      let net = FixtureTransport()
      net.replies = [envelope, message(#"{"op":"observe"}"#)]
      let brain = try Brain(preferences: prefs, transport: net, bundle: policy)
      do {
        let reply = try await brain.ask(start("Finder"))
        precondition(reply["type"] == "result" && Stop.policy(reply["status"]) == status)
      } catch let why as Stop { precondition(why == status) }
      brain.close()
      guard let usage = prefs.latest, let code = usage.code else { throw Stop.bridge }
      precondition(usage.plannerCount == 1 && net.calls.count == 1 && net.replies.count == 1)
      precondition(usage.failure == status && usage.frames == 0 && usage.decisionCount == 0)
      precondition(seen.insert(code).inserted)
      for value in [text, marker, secret, "Finder", "Claude", prefs.model] {
        precondition(
          !String(reflecting: usage).contains(value) && usage.outcome?.contains(value) == false)
      }
    }
    let net = FixtureTransport()
    let blocked = try Brain(preferences: prefs, transport: net, bundle: policy)
    var unsafe = start("Finder")
    unsafe["text"] = "Use my password hunter2 to log in"
    let denial = try await blocked.ask(unsafe)
    blocked.close()
    precondition(
      denial["status"] == "unsafe-request" && net.calls.isEmpty
        && prefs.latest?.failure == .unsafeRequest
        && prefs.latest?.requestCount == 0)
    let failed = FixtureTransport()
    do {
      _ = try Brain(preferences: prefs, transport: failed, bundle: nil)
      preconditionFailure("Missing policy accepted")
    } catch Stop.bridge {
      precondition(failed.calls.isEmpty && failed.cancelled && prefs.latest?.failure == .bridge)
    }
    let missing = FixtureTransport()
    missing.replies = [
      message(#"{"op":"observe"}"#), message(#"{"op":"click","target":"Meadow"}"#),
    ]
    let b = try Brain(preferences: prefs, transport: missing, bundle: policy)
    _ = try await b.ask(start("Claude"))
    let outcome = try await b.ask(["turn": 1, "result": "observed", "controls": []])
    b.close()
    precondition(outcome["status"] == "missing-target" && prefs.latest?.failure == .noTarget)
    precondition(missing.calls.count == 2 && prefs.latest?.frames == 0)
    for stage in ["planning", "reasoning"] {
      let unexpected = NSError(domain: "fixture", code: 1)
      precondition(Stop.reason(for: unexpected, phase: stage, steps: 0) == .bridge)
      for reason in [Stop.noTarget, .incompleteControls, .pageControls, .unconfirmed] {
        precondition(Stop.reason(for: reason, phase: stage, steps: 0) == reason)
      }
    }
    print(
      "Synthetic foreground traces, distinct local failures, zero-call stops and no billable retry passed."
    )
  }
}

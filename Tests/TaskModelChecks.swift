import Foundation

extension NativeChecks {
  static func taskCapabilities() throws {
    let active = TaskModelOptions.Selection(effort: .high, fast: true)
    for (model, profile) in OpenRouterFast.models {
      let choice = TaskModelOptions(.openRouter, model, selection: active)
      precondition(
        Provider.openRouter.allows(model) && choice.fast && choice.fastRate == profile.rate)
      precondition(choice.efforts == profile.efforts && !choice.efforts.contains(.automatic))
      precondition(profile.efforts != [.off, .low])
      precondition(!TaskModelOptions(.openRouter, model + ":free", selection: active).fast)
    }
    for (provider, id) in [
      (Provider.openAI, "gpt-6.2-sol-test"), (.openRouter, "other/gpt-6.2-sol"),
      (.openRouter, "anthropic/claude-mythos-5.2"), (.openRouter, "anything/model-fast"),
      (.openRouter, "openai/gpt-6.2-sol:nitro"), (.ollama, "gpt-6.2-sol"),
      (.cloudflare, "@cf/demo/fast"), (.anthropic, "claude-opus-5-5-alt"),
    ] {
      precondition(!TaskModelOptions(provider, id, selection: active).fast)
    }
    precondition(TaskModelOptions(.openRouter, "openai/gpt-6.2-sol").fastRate == .double)
    precondition(TaskModelOptions(.openAI, "gpt-5.5").fastRate == .twoAndHalf)
    precondition(
      TaskModelOptions(.openAI, "gpt-5-mini").efforts == [.minimal, .low, .medium, .high])
    precondition(TaskModelOptions(.openAI, "gpt-5.3-codex", selection: active).fast == false)
    precondition(TaskModelOptions(.openRouter, "openai/gpt-5.3-codex", selection: active).fast)
    precondition(!TaskModelOptions(.anthropic, "claude-sonnet-4-6").efforts.contains(.xhigh))
    precondition(TaskModelOptions(.openAI, "gpt-4.1", selection: active).effort == .automatic)
    precondition(TaskModelOptions(.anthropic, "claude-mythos-5-2").fastRate == .double)
    let deepseek = TaskModelOptions(.openRouter, "deepseek/deepseek-v4.1-flash-1214")
    precondition(deepseek.efforts == [.off, .low, .high, .max] && deepseek.fastRate == .routed)

    func row(_ levels: Any, mandatory: Any) -> Payload {
      [
        "id": "test/new", "reasoning": ["supported_efforts": levels, "mandatory": mandatory],
        "architecture": ["input_modalities": ["text"], "output_modalities": ["text"]],
      ]
    }
    let rows = [
      row(["none", "low", "high", "unsupported"], mandatory: false),
      row(["none", "low", "medium"], mandatory: true),
    ]
    let entries = try Catalog.entries(["data": rows], provider: .openRouter, decision: false)
    precondition(entries.count == 1 && entries[0].efforts == [.low])
    let all = ThinkingEffort.advertised(by: .openRouter, in: row(NSNull(), mandatory: false))
    precondition(all == Array(ThinkingEffort.allCases.dropFirst()))
    precondition(ThinkingEffort.advertised(by: .openRouter, in: row(["none"], mandatory: 0)) == [])
    let caps: Payload = [
      "effort": [
        "supported": true, "low": ["supported": false], "high": ["supported": true],
        "max": ["supported": 1],
      ] as Payload
    ]
    let anthropic: Payload = ["data": [["id": "next", "capabilities": caps] as Payload]]
    let list = try Catalog.entries(anthropic, provider: .anthropic, decision: false)
    precondition(list.first?.efforts == [.high])
    let limited = TaskModelOptions.Selection(effort: .high, fast: true, advertisedEfforts: [])
    let restricted = TaskModelOptions(.openRouter, "openai/gpt-6.2-sol", selection: limited)
    precondition(restricted.fast && restricted.effort == .automatic && restricted.efforts.isEmpty)

    // OpenRouter boolean-toggle reasoning catalog (no supported_efforts, mandatory: false -> [.off, .low])
    let boolOptionalRow: Payload = [
      "id": "vendor/bool-optional",
      "reasoning": ["mandatory": false, "default_enabled": true],
      "architecture": ["input_modalities": ["text", "image"], "output_modalities": ["text"]],
    ]
    let boolMandatoryRow: Payload = [
      "id": "vendor/bool-mandatory",
      "reasoning": ["mandatory": true, "default_enabled": true],
      "architecture": ["input_modalities": ["text"], "output_modalities": ["text"]],
    ]
    let boolNonBoolRow: Payload = [
      "id": "vendor/bool-bad-flag",
      "reasoning": ["mandatory": 0],
      "architecture": ["input_modalities": ["text"], "output_modalities": ["text"]],
    ]
    precondition(
      ThinkingEffort.advertised(by: .openRouter, in: boolOptionalRow) == [.off, .low])
    precondition(
      ThinkingEffort.advertised(by: .openRouter, in: boolMandatoryRow) == [])
    precondition(
      ThinkingEffort.advertised(by: .openRouter, in: boolNonBoolRow) == [])
    let boolEntries = try Catalog.entries(
      ["data": [boolOptionalRow, boolMandatoryRow]], provider: .openRouter, decision: false)
    let optEntry = boolEntries.first { $0.id == "vendor/bool-optional" }
    let mandEntry = boolEntries.first { $0.id == "vendor/bool-mandatory" }
    precondition(optEntry?.efforts == [.off, .low] && mandEntry?.efforts == [])
    let boolOpts = TaskModelOptions(
      .openRouter, "vendor/bool-optional",
      selection: .init(effort: .off, advertisedEfforts: optEntry?.efforts))
    precondition(boolOpts.usesBooleanOpenRouterReasoning && boolOpts.usesBooleanThinking)
    precondition(boolOpts.effortTitle(.off) == "None" && boolOpts.effortTitle(.low) == "On")
    precondition(boolOpts.effortTitle(.automatic) == "Default")
  }

  static func taskRequests() throws {
    for (provider, model, level) in [
      (Provider.openAI, "gpt-6.2-sol", ThinkingEffort.max),
      (.anthropic, "claude-opus-5-5", .xhigh), (.anthropic, "claude-opus-5", .high),
      (.anthropic, "claude-sonnet-5-5", .medium), (.ollama, "gpt-oss:120b", .medium),
      (.cloudflare, "@cf/zai-org/glm-5.3", .low), (.openRouter, "openai/gpt-6.2-sol", .high),
      (.openRouter, "deepseek/deepseek-v4.1-flash-1214", .off),
      (.openRouter, "anthropic/claude-opus-5", .medium),
    ] {
      let credential = try Credential(
        "fixture-" + UUID().uuidString, account: account, for: provider)
      let api = try ProviderAPI(provider, credential)
      func make(_ prefs: TaskModelOptions?) throws -> URLRequest {
        try api.plan(
          model: model, system: "planner", data: "sample", image: nil, options: prefs)
      }
      let standard = try make(TaskModelOptions(provider, model))
      var defaultBody = try wire(make(nil))
      if provider == .openAI || provider == .openRouter { defaultBody["service_tier"] = "default" }
      try require(try NSDictionary(dictionary: wire(standard)).isEqual(to: defaultBody))
      precondition(standard.value(forHTTPHeaderField: "anthropic-beta") == nil)
      let choice = TaskModelOptions(provider, model, selection: .init(effort: level, fast: true))
      let request = try make(choice)
      let payload = try wire(request)
      var expected = try wire(standard)
      switch provider {
      case .openAI, .openRouter:
        expected["reasoning"] = ["effort": level.rawValue]
        expected["service_tier"] = "fast"
      case .anthropic:
        expected["output_config"] = ["effort": level.rawValue]
        if model != "claude-sonnet-5-5" { expected["speed"] = "fast" }
      case .ollama: expected["think"] = level.rawValue
      case .cloudflare: expected["reasoning_effort"] = level.rawValue
      default: preconditionFailure()
      }
      precondition(NSDictionary(dictionary: payload).isEqual(to: expected))
      let beta = request.value(forHTTPHeaderField: "anthropic-beta")
      precondition(beta == (model == "claude-opus-5" ? "fast-mode-2026-02-01" : nil))
      precondition((try? make(TaskModelOptions(provider, model + "-other"))) == nil)
      precondition((try? make(TaskModelOptions(.fish, model))) == nil)
    }
    precondition(ReportedSpeed(.anthropic, ["usage": ["speed": "fast"]]) == .fast)
    precondition(ReportedSpeed(.anthropic, ["service_tier": "fast"]) == .unknown)
    precondition(ReportedSpeed(.openAI, ["service_tier": "default"]) == .standard)
    precondition(ReportedSpeed(.openRouter, ["service_tier": NSNull()]) == .unknown)
    precondition(ReportedSpeed(.openRouter, ["service_tier": "untrusted"]) == .unknown)
    let api = try ProviderAPI(
      .openRouter, Credential("fixture-" + UUID().uuidString, for: .openRouter))
    let unknown = TaskModelOptions(
      .openRouter, "other/fast", selection: .init(effort: .high, fast: true))
    let original = try api.plan(model: unknown.model, system: "sample", data: "", image: nil)
    let unchanged = try api.plan(
      model: unknown.model, system: "sample", data: "", image: nil, options: unknown)
    try require(try NSDictionary(dictionary: wire(original)).isEqual(to: wire(unchanged)))

    // OpenRouter boolean-toggle wire payload + jsonMode response_format
    let boolOffOpts = TaskModelOptions(
      .openRouter, "vendor/bool-optional",
      selection: .init(effort: .off, advertisedEfforts: [.off, .low]))
    let boolOnOpts = TaskModelOptions(
      .openRouter, "vendor/bool-optional",
      selection: .init(effort: .low, advertisedEfforts: [.off, .low]))
    let boolOffJson = try wire(
      api.plan(
        model: boolOffOpts.model, system: "planner", data: "sample", image: nil,
        options: boolOffOpts, jsonMode: true))
    let offReasoning = boolOffJson["reasoning"] as? Payload
    precondition(offReasoning?["enabled"] as? Bool == false && offReasoning?["effort"] == nil)
    precondition(
      (boolOffJson["response_format"] as? Payload)?["type"] as? String == "json_object")

    let boolOnNoJson = try wire(
      api.plan(
        model: boolOnOpts.model, system: "planner", data: "sample", image: nil,
        options: boolOnOpts, jsonMode: false))
    let onReasoning = boolOnNoJson["reasoning"] as? Payload
    precondition(onReasoning?["enabled"] as? Bool == true && onReasoning?["effort"] == nil)
    precondition(boolOnNoJson["response_format"] == nil)
  }

  @MainActor static func taskModelOptions() async throws {
    try taskCapabilities()
    try taskRequests()
    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let prefs = Preferences.forTest(defaults: defaults, vault: vault)
    let model = "openai/gpt-6.2-sol"
    for provider in [Provider.openAI, .openRouter] {
      try prefs.save(
        provider, credential: Credential("fixture-" + UUID().uuidString, for: provider))
    }
    try prefs.use(.openRouter, model: model, support: .images)
    let original = prefs.taskOptions
    precondition(!original.fast && original.effort == .automatic)
    let revision = prefs.revision, talk = prefs.talkRevision
    prefs.setTaskOptions(original, effort: .off)
    precondition(prefs.revision == revision)
    prefs.setTaskOptions(original, effort: .xhigh, fast: true)
    let enabled = prefs.taskOptions
    precondition(enabled.fast && enabled.effort == .xhigh && prefs.revision == revision + 1)
    // The same model thinks a little longer. It still knows what was said.
    precondition(prefs.talkRevision == talk)
    prefs.setTaskOptions(original, fast: false)
    precondition(prefs.taskOptions == enabled)
    precondition(Preferences.forTest(defaults: defaults, vault: vault).taskOptions == enabled)
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    precondition(!prefs.taskOptions.fast && prefs.taskOptions.effort == .automatic)
    try prefs.use(.openRouter, model: "openai/gpt-6.2-astra")
    precondition(!prefs.taskOptions.fast)
    try prefs.use(.openRouter, model: model)
    precondition(prefs.taskOptions == enabled)
    prefs.chooseQuick(.openRouter, model: "cloudflare/clef-2")
    let probe = FixtureTransport()
    var fastReply = chat(#"{"ok":true}"#)
    fastReply["service_tier"] = "priority"
    probe.replies = [fastReply, judgement("c1")]
    let speed = try await ModelCheck.verify(.task, settings: prefs, via: probe)
    let decision = try await ModelCheck.verify(.decision, settings: prefs, via: probe)
    precondition(speed == .fast && decision == nil && probe.calls.count == 2)
    let check = try wire(probe.calls[0])
    precondition(check["service_tier"] as? String == "fast" && check["max_tokens"] as? Int == 256)
    precondition((check["reasoning"] as? Payload)?["effort"] as? String == "xhigh")
    precondition((check["response_format"] as? Payload)?["type"] as? String == "json_object")
    let quick = try wire(probe.calls[1])
    precondition(quick["service_tier"] == nil && quick["reasoning"] == nil)

    // ModelCheck.verify(.task) unwraps fenced & prose-prefixed JSON, falls back on HTTP 400
    // (Stop.providerRejected) for jsonMode:true, and uses format:"json" on Local Ollama.
    final class RejectJsonModeOnceTransport: Transport {
      var calls = [URLRequest]()
      var reply: Payload
      init(reply: Payload) { self.reply = reply }
      func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
        calls.append(request)
        if calls.count == 1 { throw Stop.providerRejected }
        return try Network.decode(JSONSerialization.data(withJSONObject: reply))
      }
      func cancel() {}
    }

    let fencedProbe = FixtureTransport()
    fencedProbe.replies = [
      chat("```json\n{\"ok\":true}\n```"),
      chat("Sure! {\"ok\": true}"),
    ]
    _ = try await ModelCheck.verify(.task, settings: prefs, via: fencedProbe)
    _ = try await ModelCheck.verify(.task, settings: prefs, via: fencedProbe)
    precondition(fencedProbe.calls.count == 2)
    for req in fencedProbe.calls {
      let body = try wire(req)
      precondition(body["max_tokens"] as? Int == 256)
      precondition((body["response_format"] as? Payload)?["type"] as? String == "json_object")
    }

    let fallbackProbe = RejectJsonModeOnceTransport(reply: chat(#"{"ok":true}"#))
    _ = try await ModelCheck.verify(.task, settings: prefs, via: fallbackProbe)
    precondition(fallbackProbe.calls.count == 2)
    let fbCall1 = try wire(fallbackProbe.calls[0])
    let fbCall2 = try wire(fallbackProbe.calls[1])
    precondition((fbCall1["response_format"] as? Payload)?["type"] as? String == "json_object")
    precondition(fbCall2["response_format"] == nil && fbCall2["max_tokens"] as? Int == 256)

    let localCheckDefaults = UserDefaults.forTest()
    let localCheckPrefs = Preferences.forTest(defaults: localCheckDefaults, vault: TestVault())
    try localCheckPrefs.useLocalTask(model: "qwen3:4b", support: .images)
    localCheckPrefs.setTaskOptions(localCheckPrefs.taskOptions, effort: .off)
    let localFallbackProbe = RejectJsonModeOnceTransport(
      reply: ["done": true, "message": ["role": "assistant", "content": #"Sure! {"ok": true}"#] as Payload])
    _ = try await ModelCheck.verify(.task, settings: localCheckPrefs, via: localFallbackProbe)
    precondition(localFallbackProbe.calls.count == 2)
    let lfb1 = try wire(localFallbackProbe.calls[0])
    let lfb2 = try wire(localFallbackProbe.calls[1])
    precondition(lfb1["format"] as? String == "json" && lfb1["think"] as? Bool == false)
    precondition(lfb2["format"] == nil && lfb2["think"] as? Bool == false)
    let goal: Payload = [
      "mode": "live", "input": "typed", "text": "Open Notes", "sharing": "map", "quick": true,
    ]
    let net = FixtureTransport()
    var first = chat(#"{"op":"focus","target":"Notes"}"#)
    first["service_tier"] = "default"
    net.replies = [first, chat(#"{"op":"done"}"#)]
    let brain = try Brain(preferences: prefs, transport: net, bundle: policy)
    _ = try await brain.ask(goal)
    _ = try await brain.ask(["turn": 1, "result": "opened", "controls": [], "foreground": "Notes"])
    brain.close()
    precondition(net.calls.count == 2 && prefs.latest?.fastRequests == 2)
    precondition(prefs.latest?.standardConfirmed == 1 && prefs.latest?.fastConfirmed == 0)
    for request in net.calls {
      let payload = try wire(request)
      precondition(payload["service_tier"] as? String == "fast")
      precondition((payload["provider"] as? Payload)?["allow_fallbacks"] as? Bool == false)
      precondition((payload["reasoning"] as? Payload)?["effort"] as? String == "xhigh")
    }
    let unused = FixtureTransport()
    let stale = try Brain(preferences: prefs, transport: unused, bundle: policy)
    prefs.setTaskOptions(enabled, fast: false)
    do {
      _ = try await stale.ask(goal)
      preconditionFailure("Reused a stale billing selection")
    } catch Stop.cancelled {}
    stale.close()
    precondition(unused.calls.isEmpty)
    try prefs.use(.openRouter, model: model, efforts: [.low, .medium])
    precondition(prefs.taskOptions.effort == .automatic && !prefs.taskOptions.fast)
    prefs.setTaskOptions(prefs.taskOptions, effort: .medium, fast: true)
    try prefs.save(
      .openRouter, credential: Credential("new-fixture-" + UUID().uuidString, for: .openRouter))
    precondition(!prefs.taskOptions.fast && prefs.taskOptions.effort == .automatic)
    prefs.setTaskOptions(prefs.taskOptions, fast: true)
    try prefs.remove(.openRouter)
    precondition(!prefs.isReady && !prefs.fastEnabled(.openRouter, model: model))
    print(
      "Task effort, Fast tiers, scoped preferences, probe, receipts and live planner fixtures passed."
    )
  }
}

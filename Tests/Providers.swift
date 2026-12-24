import Foundation

extension NativeChecks {
  static let options = [
    ["key": "c0", "description": "Garden"], ["key": "c1", "description": "Archive view"],
  ]
  static let testData = "/9j/" + String(repeating: "A", count: 88)
  static let account = String(repeating: "a", count: 32)
  static func wire(_ request: URLRequest) throws -> Payload {
    try JSONSerialization.jsonObject(with: request.httpBody!) as! Payload
  }
  static func judgement(_ key: String, score: Any = 0.96, confidence: Any = 0.89) -> Payload {
    let answer: Payload = [
      "type": "choice", "choice": key, "confidence": confidence, "probabilities": [key: score],
    ]
    return ["answers": ["control": answer]]
  }
  static func chat(_ text: String) -> Payload {
    [
      "choices": [
        ["finish_reason": "stop", "message": ["role": "assistant", "content": text]] as Payload
      ]
    ]
  }

  static func response(for provider: Provider, value: String) -> Payload {
    switch provider {
    case .fish, .soniox: preconditionFailure("Speech cannot route tasks")
    case .gemini:
      let step: Payload = [
        "type": "model_output", "status": "done", "content": [["type": "text", "text": value]],
      ]
      return ["status": "completed", "steps": [step]]
    case .openAI: return message(value)
    case .anthropic:
      return [
        "stop_reason": "end_turn",
        "content": [["type": "thinking"], ["type": "text", "text": value]],
      ]
    case .ollama: return ["done": true, "message": ["role": "assistant", "content": value]]
    case .openRouter, .cloudflare: return chat(value)
    }
  }

  static func transportTests() throws {
    let destinations: [Provider: (String, String)] = [
      .gemini: ("generativelanguage.googleapis.com", "/v1beta/interactions"),
      .openAI: ("api.openai.com", "/v1/responses"),
      .anthropic: ("api.anthropic.com", "/v1/messages"),
      .ollama: ("ollama.com", "/api/chat"),
      .cloudflare: (
        "api.cloudflare.com", "/client/v4/accounts/" + account + "/ai/v1/chat/completions"
      ),
      .openRouter: ("openrouter.ai", "/api/v1/chat/completions"),
    ]
    for provider in Provider.taskProviders {
      let value = try Credential("fixture-" + UUID().uuidString, account: account, for: provider)
      let api = try ProviderAPI(provider, value)
      let catalog = try api.catalog()
      precondition(catalog.httpMethod == "GET" && catalog.url!.host == destinations[provider]!.0)
      for model in provider.examples {
        let request = try api.plan(
          model: model, system: "responder", data: "taskFixture", image: testData)
        let object = try wire(request)
        precondition(request.httpMethod == "POST" && request.url!.scheme == "https")
        precondition(
          request.url!.host == destinations[provider]!.0
            && request.url!.path == destinations[provider]!.1)
        precondition(!request.httpShouldHandleCookies && request.url!.query == nil)
        let raw = String(decoding: request.httpBody!, as: UTF8.self).replacingOccurrences(
          of: "\\/", with: "/")
        precondition(
          !raw.contains(value.key) && raw.contains(testData) && raw.contains("taskFixture"))
        precondition(object["model"] as? String == model)
        if provider == .gemini {
          precondition(request.value(forHTTPHeaderField: "x-goog-api-key") == value.key)
          precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
          precondition(object["store"] as? Bool == false)
        } else if provider == .anthropic {
          precondition(request.value(forHTTPHeaderField: "x-api-key") == value.key)
          precondition(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
          precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
        } else {
          precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + value.key)
          precondition(request.value(forHTTPHeaderField: "x-api-key") == nil)
        }
        if provider == .openAI { precondition(object["store"] as? Bool == false) }
        if provider == .openRouter {
          precondition((object["provider"] as? Payload)?["allow_fallbacks"] as? Bool == false)
        }
        let expected = #"{"op":"observe"}"#
        try require(try api.reply(response(for: provider, value: expected)) == expected)
        precondition((try? api.reply(response(for: provider, value: value.key))) == nil)
        precondition((try? api.reply(["error": "fixture"])) == nil)
        precondition((try? api.plan(model: model, system: "", data: "", image: "bad")) == nil)
      }
      for invalid in [
        "", "sk-" + String(repeating: "X", count: 44), "https://some.test/submit", "@test/../other",
        "abc\nX-Secret:fake",
      ] {
        precondition(
          (try? api.plan(model: invalid, system: "responder", data: "test", image: nil)) == nil)
      }
      guard let route = QuickRoute(rawValue: provider.id) else {
        precondition((try? api.decide(model: "other", target: "Garden", options: options)) == nil)
        continue
      }
      for model in route.examples {
        let request = try api.decide(model: model, target: "Garden", options: options)
        let object = try wire(request)
        precondition(
          Set(object.keys)
            == Set(["model", [.openAI, .gemini].contains(route) ? "input" : "state", "questions"]))
        precondition(request.timeoutInterval <= 3 && object["model"] as? String == model)
        let path = request.url!.path
        if route == .gemini { precondition(path == "/v1beta/decisions") }
        if route == .openRouter { precondition(path == "/api/v1/decisions") }
        if route == .ollama { precondition(path == "/v1/systemone") }
        if route == .cloudflare { precondition(path.hasSuffix("/ai/run/" + model)) }
        if route == .openAI {
          precondition(path == "/v1/decisions")
          let questions = object["questions"] as! [Payload]
          let question = questions[0]
          precondition(questions.count == 1 && question["name"] as? String == "control")
          let labels = question["choices"] as! [[String: String]]
          precondition(
            labels.count == 3 && labels[0]["value"] == "c0" && labels[0]["description"] == "Garden")
          continue
        }
        let question = (object["questions"] as! Payload)["control"] as! Payload
        let labels = question["criteria"] as! [String: String]
        precondition(
          question["type"] as? String == "choice" && labels["c0"] == "Garden"
            && labels["none"] != nil)
      }
      precondition((try? api.decide(model: "../data", target: "Garden", options: options)) == nil)
      precondition(
        (try? api.decide(model: route.examples[0], target: "Garden", options: options + options))
          == nil)
    }
    precondition((try? Credential("one\n two three", for: .openAI)) == nil)
    precondition((try? Credential("test-fixture", account: "../../test", for: .cloudflare)) == nil)
    let good = judgement("c0")
    for result in [good, ["success": true, "result": good] as Payload] {
      precondition(ProviderAPI.choice(result, target: "Garden", options: options) == "c0")
    }
    for result in [
      judgement("c1"), judgement("none"), judgement("c0", score: 0.72),
      judgement("c0", confidence: 0.44),
      judgement("c0", score: true), judgement("c0", score: 2),
      ["success": false, "result": good] as Payload,
    ] {
      precondition(ProviderAPI.choice(result, target: "Garden", options: options) == nil)
    }
    for status in [302, 400, 401, 402, 403, 404, 429, 500, 504] {
      do {
        try Network.check(status: status, hasImage: false)
        preconditionFailure("Accepted failed HTTP status")
      } catch let error as Stop {
        if status == 401 { precondition(error == .keyUnavailable) }
        if status == 402 { precondition(error == .paymentRequired && error.explanation.contains("402")) }
        if status == 429 { precondition(error == .rateLimit && error.explanation.contains("429")) }
      }
    }
    print(
      "All six task adapters, five decision services, privacy boundaries and error handling passed."
    )
  }

  @MainActor static func paired(defaults: UserDefaults) async throws {
    let vault = TestVault()
    let prefs = Preferences.forTest(defaults: defaults, vault: vault)
    let value = try Credential("fixture-" + UUID().uuidString, for: .openRouter)
    try prefs.save(.openRouter, credential: value)
    try prefs.use(.openRouter, model: "deepseek/deepseek-v4.1-flash-1214")
    prefs.chooseQuick(.openRouter, model: "cloudflare/clef-2")
    prefs.share(true)
    let restored = Preferences.forTest(defaults: defaults, vault: vault)
    precondition(
      restored.model == prefs.model && restored.quick == .openRouter
        && restored.decisionModel == "cloudflare/clef-2")
    precondition(
      restored.sharing && !defaults.dictionaryRepresentation().description.contains(value.key))
    prefs.chooseQuick(.openRouter, model: "cloudflare/clef")
    precondition(prefs.model == "deepseek/deepseek-v4.1-flash-1214" && prefs.sharing)
    let text = "Select Garden in the north building"
    let goal: Payload = [
      "mode": "live", "input": "voice", "text": text, "previous": "Opened a project",
      "sharing": "display", "quick": true,
    ]
    for confidence in [0.98, 0.21] {
      let net = FixtureTransport()
      net.replies = [
        chat(#"{"op":"observe","next":["tools"]}"#), judgement("c0", confidence: confidence),
        chat(#"{"op":"click","target":"History"}"#),
      ]
      let b = try Brain(preferences: prefs, transport: net, bundle: policy)
      let step = try await b.ask(goal)
      precondition(step["op"] == "observe")
      let answer = try await b.ask([
        "turn": 1, "result": "observed", "controls": ["More tools", "History"], "image": testData,
        "navigation": [
          ["role": "menu", "label": "More tools"], ["role": "tab", "label": "History"],
        ],
      ])
      precondition(answer["fast"] == "false" && answer["target"] == "History")
      precondition(net.calls.count == 3)
      let review = String(decoding: net.calls[1].httpBody!, as: UTF8.self)
      precondition(review.contains("More tools") && review.contains("Suggest the best"))
      precondition(
        !review.contains("north building") && !review.contains("Opened a project")
          && !review.contains("images") && !review.contains("data:image"))
      let main = String(decoding: net.calls[2].httpBody!, as: UTF8.self)
      precondition(main.contains(#"\"suggestedControl\":\"More tools\""#) == (confidence > 0.7))
      b.close()
      precondition(
        prefs.latest?.suggestions == (confidence > 0.7 ? 1 : 0)
          && prefs.latest?.accepted == 0 && prefs.latest?.decisionCount == 1
          && prefs.latest?.plannerCount == 2 && prefs.latest?.frames == 1)
    }
    for choice in ["c0", "c1", "none", "unknown"] {
      let net = FixtureTransport()
      net.replies = [
        chat(#"{"op":"observe","next":["Garden"]}"#), judgement(choice),
        chat(#"{"op":"click","target":"Garden"}"#),
      ]
      let b = try Brain(preferences: prefs, transport: net, bundle: policy)
      let step = try await b.ask(goal)
      precondition(step["op"] == "observe")
      let response = try await b.ask([
        "turn": 1, "result": "observed", "controls": ["Garden", "West"], "image": testData,
      ])
      precondition(response["op"] == "click" && response["target"] == "Garden")
      precondition(response["fast"] == (choice == "c0" ? "true" : "false"))
      precondition(net.calls.count == (choice == "c0" ? 2 : 3))
      for request in net.calls {
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + value.key)
      }
      let fast = net.calls[1]
      let raw = String(decoding: fast.httpBody!, as: UTF8.self)
      precondition(fast.url!.path == "/api/v1/decisions")
      precondition(
        !raw.contains("north building") && !raw.contains("Opened a project")
          && !raw.contains("images") && !raw.contains("data:image"))
      try require(try wire(fast)["model"] as? String == "cloudflare/clef")
      try require(try wire(net.calls[0])["model"] as? String == prefs.model)
      b.close()
      precondition(
        prefs.latest?.decisionCount == 1 && prefs.latest?.plannerCount == (choice == "c0" ? 1 : 2))
      precondition(
        prefs.latest?.accepted == (choice == "c0" ? 1 : 0)
          && prefs.latest?.frames == (choice == "c0" ? 0 : 1))
    }
    let off = FixtureTransport()
    prefs.share(false)
    let noView = try Brain(preferences: prefs, transport: off, bundle: policy)
    do {
      _ = try await noView.ask(goal)
      preconditionFailure("stale screen consent")
    } catch Stop.sensitive { precondition(off.calls.isEmpty) }
    noView.close()
    prefs.share(true)
    let revoked = try Brain(preferences: prefs, transport: off, bundle: policy)
    try prefs.remove(.openRouter)
    precondition(
      !prefs.sharing && prefs.quick == .off && !prefs.isReady && vault.credentials.isEmpty)
    do {
      _ = try await revoked.ask(goal)
      preconditionFailure("revoked credential")
    } catch Stop.cancelled { precondition(off.calls.isEmpty) }
    revoked.close()
    try prefs.save(.ollama, credential: value)
    try prefs.use(.ollama, model: "deepseek-v4.1-flash:1214")
    for id in ["clef:27b", "clef-2:35b-a3b"] {
      prefs.chooseQuick(.ollama, model: id)
      precondition(prefs.decisionModel == id && prefs.model == "deepseek-v4.1-flash:1214")
      try require(try prefs.credential(for: .ollama).key == value.key)
    }
    prefs.share(true)
    try prefs.use(.ollama, model: "deepseek-v4.1-flash")
    precondition(prefs.sharing && prefs.decisionModel == "clef-2:35b-a3b")
    vault.deny = true
    do {
      try prefs.remove(.ollama)
      preconditionFailure("vault denial")
    } catch Stop.keyUnavailable { precondition(prefs.isReady) }
    print(
      "One OpenRouter key, independent decision and task models, both Ollama Clefs, fallback and revocation passed."
    )
  }

  static func catalogs() async throws {
    // Opt-in check through the identical public catalog path used by Settings.
    // No headers, credential store, user requests or inference.
    let network = Network()
    defer { network.cancel() }
    for provider in [Provider.ollama, .openRouter] {
      let source = ModelSource.provider(provider)
      let request = try SpeechCatalog.unsigned(source)
      precondition(request.httpMethod == "GET" && request.allHTTPHeaderFields?.isEmpty != false)
      let response = try await network.send(request)
      let available = try SpeechCatalog.entries(response, source: source)
      print(provider.rawValue, "Speech", available.count, "transcription options.")
      for decision in [true, false] {
        let unsigned = try Catalog.publicRequest(provider, decision: decision)
        precondition(unsigned.httpMethod == "GET" && unsigned.allHTTPHeaderFields?.isEmpty != false)
        let result = try await network.send(unsigned)
        let entries = try Catalog.entries(result, provider: provider, decision: decision)
        let names = entries.map(\.id)
        if provider == .openRouter && !decision {
          let known = entries.filter { TaskModelOptions.rate(provider, $0.id) != nil }
          print("OpenRouter", known.count, "listed models with a known Fast tier.")
          precondition(known.contains { $0.id == "openai/gpt-6.2-sol" })
          precondition(
            entries.contains(where: {
              $0.id == "deepseek/deepseek-v4.1-flash-1214" && $0.support == .images
            }))
          print("OpenRouter", entries.filter { $0.support == .images }.count, "accept images.")
        }
        let required =
          provider == .ollama
          ? (decision ? ["clef:27b", "clef-2:35b-a3b"] : ["deepseek-v4.1-flash:1214"])
          : (decision
            ? ["cloudflare/clef", "cloudflare/clef-2"]
            : ["deepseek/deepseek-v4.1-flash-1214", "openai/gpt-6.2-sol"])
        guard required.allSatisfy(names.contains) else { throw Stop.invalidModel }
        if !decision { precondition(!names.contains(where: { $0.contains("clef") })) }
        print(
          provider.rawValue, decision ? "Decision Models" : "Task Models", names.count,
          "filtered entries and target examples verified.")
      }
    }
  }
}

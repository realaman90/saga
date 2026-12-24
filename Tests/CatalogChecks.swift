import Foundation

extension NativeChecks {
  static func filters() throws {
    let path = "/api/v1/chat/completions"
    let decision = "/api/v1/decisions"
    func entry(_ id: String, path: String, input: [String] = ["text"], out: String = "text")
      -> Payload
    {
      [
        "id": id, "endpoints": [path],
        "architecture": ["input_modalities": input, "output_modalities": [out]],
      ]
    }
    let body: Payload = [
      "data": [
        entry("sample/vision", path: path, input: ["image", "text"]),
        entry("sample/words", path: path),
        entry("sample/words", path: path),
        entry("sample/mismatch", path: path, input: ["text", "image"]),
        entry("sample/mismatch", path: path),
        entry("sample/batch", path: "/api/v1/batches"),
        entry("sample/captions", path: path, input: ["image"]),
        entry("sample/vectors", path: path, out: "embeddings"),
        entry("sample/decider", path: decision, out: "decisions"),
        entry("sample/legacy", path: "/api/alpha/extractions", out: "decisions"),
        entry("sample/wrong", path: path, out: "decisions"),
        entry("cloudflare/clef", path: path),
        entry("sample/../../invalid", path: path),
      ]
    ]
    let quick = try Catalog.entries(body, provider: .openRouter, decision: true)
    let tasks = try Catalog.entries(body, provider: .openRouter, decision: false)
    precondition(quick == [CatalogEntry("sample/decider")])
    precondition(
      tasks == [
        CatalogEntry("sample/mismatch", support: .text),
        CatalogEntry("sample/vision", support: .images),
        CatalogEntry("sample/words", support: .text),
      ])
    for p in Provider.allCases {
      if Catalog.isPublic(p) {
        for first in [true, false] {
          let r = try Catalog.publicRequest(p, decision: first)
          precondition(r.httpMethod == "GET" && r.httpBody == nil && !r.httpShouldHandleCookies)
          precondition(
            r.value(forHTTPHeaderField: "Authorization") == nil
              && r.value(forHTTPHeaderField: "x-api-key") == nil)
        }
      } else {
        precondition((try? Catalog.publicRequest(p, decision: false)) == nil)
      }
    }
    let reject: Payload = [
      "answers": [
        "control": [
          "type": "choice", "choice": "c0",
          "probabilities": ["c0": 0.95, "c1": 0.99],
        ] as Payload
      ]
    ]
    precondition(ProviderAPI.choice(reject, target: "Garden", options: options) == nil)
    let unsafe = [["key": "c0", "description": "Recovery code: hunter2x"]]
    let api = try ProviderAPI(
      .openRouter, Credential("fixture-" + UUID().uuidString, for: .openRouter))
    precondition(
      (try? api.decide(model: "cloudflare/clef", target: "Recovery code: hunter2x", options: unsafe)) == nil)
    print(
      "Endpoint, text and image capabilities, conflicting probabilities and unsigned public requests passed."
    )
  }

  static var openAIChoice: Payload {
    [
      "answers": [
        [
          "name": "control", "type": "choice", "choice": "c0", "confidence": 0.93,
          "probabilities": [
            ["value": "c0", "probability": 0.94], ["value": "c1", "probability": 0.03],
            ["value": "none", "probability": 0.03],
          ],
        ] as Payload
      ]
    ]
  }

  @MainActor static func providerMix() async throws {
    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let p = Preferences.forTest(defaults: defaults, vault: vault)
    let goal: Payload = [
      "mode": "live", "input": "typed", "text": "Select Garden in the north building",
      "sharing": "map", "quick": true,
    ]
    let view: Payload = ["turn": 1, "result": "observed", "controls": ["Garden", "West"]]
    let keys = try Dictionary(
      uniqueKeysWithValues: Provider.allCases.map { provider in
        (provider, try Credential("fixture-" + UUID().uuidString, account: account, for: provider))
      })
    for (provider, key) in keys { try p.save(provider, credential: key) }
    precondition(!p.isReady && !p.sharing)
    var combinations = 0
    for route in [QuickRoute.openRouter, .cloudflare, .ollama, .openAI, .gemini] {
      let quick = route.provider!
      for id in route.examples {
        p.chooseQuick(route, model: id)
        precondition(p.quick == route && p.decisionModel == id)
        for provider in Provider.taskProviders {
          combinations += 1
          try p.use(provider, model: provider.examples[0])
          let net = FixtureTransport()
          net.replies = [
            response(for: provider, value: #"{"op":"observe","next":["Garden"]}"#),
            route == .openAI ? openAIChoice : judgement("c0"),
          ]
          let brain = try Brain(preferences: p, transport: net, bundle: policy)
          let observe = try await brain.ask(goal)
          precondition(observe["op"] == "observe")
          let order = try await brain.ask(view)
          precondition(
            order["fast"] == "true" && order["target"] == "Garden" && net.calls.count == 2)
          let answer = net.calls[0]
          let selector = net.calls[1]
          let expected = keys[provider]!.key
          if provider == .gemini {
            precondition(answer.value(forHTTPHeaderField: "x-goog-api-key") == expected)
          } else if provider == .anthropic {
            precondition(answer.value(forHTTPHeaderField: "x-api-key") == expected)
          } else {
            precondition(answer.value(forHTTPHeaderField: "Authorization") == "Bearer " + expected)
          }
          if quick == .gemini {
            precondition(selector.value(forHTTPHeaderField: "x-goog-api-key") == keys[quick]!.key)
          } else {
            precondition(
              selector.value(forHTTPHeaderField: "Authorization") == "Bearer " + keys[quick]!.key)
          }
          for request in net.calls {
            let encoded = String(decoding: request.httpBody!, as: UTF8.self)
            precondition(keys.values.allSatisfy { !encoded.contains($0.key) })
          }
          try require(try wire(selector)["model"] as? String == id)
          try require(try wire(answer)["model"] as? String == provider.examples[0])
          brain.close()
        }
      }
    }
    p.chooseQuick(.ollama, model: "clef:27b")
    try p.use(.openRouter, model: "demo/visual", support: .images)
    let live = try Brain(preferences: p, transport: FixtureTransport(), bundle: policy)
    p.share(true)
    p.share(false)
    do {
      _ = try await live.ask(goal)
      preconditionFailure("Reused outdated sharing permission")
    } catch Stop.cancelled {}
    live.close()
    p.share(true)
    try p.use(.openRouter, model: "demo/words", support: .text)
    p.share(true)
    precondition(p.imageSupport == .text && !p.sharing)
    let restored = Preferences.forTest(defaults: defaults, vault: vault)
    restored.share(true)
    precondition(!restored.sharing && restored.imageSupport == .text)
    // A model that can't look leaves the switch as it was.
    try p.use(.openRouter, model: "demo/visual", support: .images)
    precondition(p.sharing && p.imageSupport == .images)
    p.share(false)
    let lost = vault.credentials.removeValue(forKey: .ollama)
    let degraded = FixtureTransport()
    degraded.replies = [
      chat(#"{"op":"observe","next":["Garden"]}"#), chat(#"{"op":"click","target":"Garden"}"#),
    ]
    let b = try Brain(preferences: p, transport: degraded, bundle: policy)
    _ = try await b.ask(goal)
    let action = try await b.ask(view)
    precondition(action["fast"] == "false" && degraded.calls.count == 2)
    precondition(degraded.calls.allSatisfy { $0.url?.host == "openrouter.ai" })
    b.close()
    precondition(p.latest?.helperUnavailable == true)
    vault.credentials[.ollama] = lost
    let probe = FixtureTransport()
    probe.replies = [
      judgement("c1"), chat(#"{"ok":true}"#), chat(#"{"ok":1}"#),
      chat(#"{"op":"click","target":"Garden"}"#), judgement("c0"),
    ]
    try await ModelCheck.verify(.decision, settings: p, via: probe)
    try await ModelCheck.verify(.task, settings: p, via: probe)
    for role in [ModelRole.task, .task, .decision] {
      do {
        try await ModelCheck.verify(role, settings: p, via: probe)
        preconditionFailure("Invalid probe accepted")
      } catch Stop.model {}
    }
    precondition(
      probe.calls.count == 5
        && probe.calls.allSatisfy {
          let body = String(decoding: $0.httpBody!, as: UTF8.self)
          return !body.contains("north building") && !body.contains("image_url")
            && !body.contains("transcript")
        })
    p.share(true)
    try p.save(
      .openRouter, credential: Credential("fixture-" + UUID().uuidString, for: .openRouter))
    precondition(p.sharing && p.quick == .ollama)
    defaults.set("../invalid", forKey: "model.OpenRouter")
    precondition(!Preferences.forTest(defaults: defaults, vault: vault).isReady)
    print(
      "\(combinations) route combinations, lost key recovery, consent changes and isolated connection checks passed."
    )
  }
}

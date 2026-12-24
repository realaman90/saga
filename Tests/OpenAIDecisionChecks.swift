import Foundation

extension NativeChecks {
  // /v1/models lists account IDs without a per-endpoint capability map.
  // The first five mirror the reported picker. The others exercise the same API shape.
  static var openAIAccountModels: Payload {
    let ids = [
      "gpt-6.2-sol", "gpt-6.2-astra", "gpt-6.1-terra", "gpt-6.1-sol", "gpt-6-luna",
      "gpt-6-astra", "gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra", "gpt-5.6-luna",
      "gpt-5.5", "gpt-5.4", "gpt-5.4-mini",
    ]
    let rows: [Payload] = ids.enumerated().map { index, id in
      [
        "id": id, "object": "model", "created": 1_800_000_000 - index,
        "owned_by": "openai", "shutdown_date": NSNull(),
      ]
    }
    return ["object": "list", "data": rows]
  }

  @MainActor static func openAIDecisionChecks() async throws {
    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let prefs = Preferences.forTest(defaults: defaults, vault: vault)
    let key = try Credential("fixture-" + UUID().uuidString, for: .openAI)
    try prefs.save(.openAI, credential: key)
    let task = "gpt-6.2-sol"
    let luna = "gpt-6-luna"
    try prefs.use(.openAI, model: task)

    let list = FixtureTransport()
    list.replies = [
      openAIAccountModels, openAIAccountModels,
      ["data": [["id": task], ["id": "gpt-5.6-luna"], ["id": "gpt-6-luna-pro"]]],
    ]
    let decisions = try await Catalog.load(
      source: .openAI, decision: true, settings: prefs, client: list)
    let tasks = try await Catalog.load(
      source: .openAI, decision: false, settings: prefs, client: list)
    let unavailable = try await Catalog.load(
      source: .openAI, decision: true, settings: prefs, client: list)
    precondition(decisions == [CatalogEntry(luna)] && unavailable.isEmpty)
    precondition(tasks.count == 13 && tasks.first?.id == task && tasks.contains(CatalogEntry(luna)))
    precondition(
      list.calls.count == 3
        && list.calls.allSatisfy {
          $0.httpMethod == "GET" && $0.url?.absoluteString == "https://api.openai.com/v1/models"
            && $0.value(forHTTPHeaderField: "Authorization") == "Bearer " + key.key
        })

    let api = try ProviderAPI(.openAI, key)
    // Account restrictions still take precedence over a documented model.
    for row: Payload in [
      ["id": luna, "endpoints": ["/v1/responses"]],
      ["id": luna, "capabilities": ["completion"]],
      ["id": luna, "output_modalities": ["text"]],
    ] {
      try require(try api.modelEntries(["data": [row]], decision: true).isEmpty)
    }
    let advertised: Payload = [
      "id": luna, "endpoints": ["/v1/decisions"], "capabilities": ["decisions"],
    ]
    try require(try api.modelEntries(["data": [advertised]], decision: true) == decisions)
    try require(try api.modelEntries(["data": [advertised]]).isEmpty)
    for id in [
      task, "gpt-6-luna-pro", "gpt-5.6-luna", "gpt-6-luna-2026-01-01",
      "sample-next-decider", "openai/gpt-6-luna",
    ] {
      prefs.chooseQuick(.openAI, model: id)
      precondition(prefs.quick == .off)
      precondition((try? api.decide(model: id, target: "Garden", options: options)) == nil)
    }
    // A previous app build could save a planner in the decision slot. Restore
    // the task model and key without silently choosing or calling another model.
    defaults.set("OpenAI", forKey: "quick")
    defaults.set(task, forKey: "decision.OpenAI")
    let restored = Preferences.forTest(defaults: defaults, vault: vault)
    precondition(restored.isReady && restored.model == task && restored.quick == .off)
    precondition(ModelShelf(restored).last(.decision, .company(.openAI)) == nil)
    restored.chooseQuick(.openAI, model: luna)
    let saved = Preferences.forTest(defaults: defaults, vault: vault)
    precondition(saved.model == task && saved.quick == .openAI && saved.decisionModel == luna)
    saved.chooseQuick(.openAI, model: task)
    precondition(saved.decisionModel == luna)
    let request = try api.decide(model: saved.decisionModel, target: "Garden", options: options)
    precondition(request.url?.path == "/v1/decisions")
    try require(try wire(request)["model"] as? String == luna)
    print(
      "OpenAI account fixture: 1 decision model (gpt-6-luna), 13 task models. Stale selections rejected."
    )
  }
}

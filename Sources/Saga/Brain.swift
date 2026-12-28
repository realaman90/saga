import AppKit
import Carbon
import Foundation
import JavaScriptCore
import os

private let brainLog = Logger(subsystem: "com.realaman90.saga", category: "policy")

@MainActor final class Policy {
  private let context: JSContext
  private let engine: JSValue

  init(bundle: URL? = Bundle.main.url(forResource: "policy", withExtension: "js")) throws {
    guard let bundle, let source = try? String(contentsOf: bundle, encoding: .utf8),
      let js = JSContext()
    else { throw Stop.bridge }
    js.evaluateScript(source)
    guard js.exception == nil, let api = js.objectForKeyedSubscript("Saga"), api.isObject else {
      throw Stop.bridge
    }
    context = js
    engine = api
  }

  func call(_ method: String, _ input: String? = nil) throws -> JSValue {
    context.exception = nil
    let args = input.map { [$0] } ?? []
    guard let value = engine.invokeMethod(method, withArguments: args), context.exception == nil
    else { throw Stop.bridge }
    return value
  }

  func take() async throws -> Payload {
    // JavaScriptCore normally runs the continuation before returning from
    // invokeMethod. Yield for deferred microtasks without blocking AppKit.
    for _ in 0..<120 {
      try Task.checkCancellation()
      let text = try call("take").toString() ?? ""
      if !text.isEmpty {
        guard let event = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? Payload
        else {
          throw Stop.bridge
        }
        return event
      }
      try await Task.sleep(for: .milliseconds(2))
    }
    throw Stop.bridge
  }

  static func workbook(
    _ json: String, bundle: URL? = Bundle.main.url(forResource: "policy", withExtension: "js")
  ) throws -> Data {
    guard let encoded = try? Policy(bundle: bundle).call("workbook", json).toString(),
      let data = Data(base64Encoded: encoded), data.starts(with: [80, 75, 3, 4]),
      data.count <= 512_000
    else { throw Stop.sheet }
    return data
  }
}

struct DecisionBudget {
  let text: Duration
  let visual: Duration
  let local: Duration
  // Includes starting Claude Code, which the first question of a task may have to wait for.
  var claude: Duration = .milliseconds(2500)

  static let `default` = DecisionBudget(
    text: .milliseconds(1800), visual: .milliseconds(3200), local: .milliseconds(2500))
}

// A fresh policy and a single, frozen billing choice per task. The policy
// only receives model text and local receipts, never keys or HTTP responses.
@MainActor final class Brain {
  private let policy: Policy
  private let transport: Transport
  private let preferences: Preferences
  private let provider: Provider
  private let localTask: Bool
  private let claudeTask: Bool
  private let model: String
  private let taskOptions: TaskModelOptions
  private let decision: QuickRoute
  private let localDecision: Bool
  private let claudeDecision: Bool
  private let claudePlanner: ClaudeAnswering?
  private let chatGPTTask: Bool
  private let chatGPT: ChatGPTAnswering?
  private let claudeHelper: ClaudeAnswering?
  private let quickModel: String
  let revision: Int
  var isCurrent: Bool { preferences.revision == revision }
  private let sharingOverride: Bool?
  private let sharing: Bool
  private let decisionBudget: DecisionBudget
  private let contextPrefetch: ContextPrefetch?
  let liveTurn: LiveTurn?
  private var started = false
  private var closed = false
  private var turnOneContextInjected = false
  private var isPrivateTask = false
  private var privately = false
  /// Asked from a private window, or an app that is skipped. Nothing about it is kept, and nothing
  /// that was kept goes along with it. "Remember that…" still works, because that asks for it.
  func keepPrivate() { privately = true }
  var remembers: Bool {
    preferences.taskMemoryAllowed || (preferences.passiveContextOptIn && !preferences.nativePreset)
  }
  var learnsWords: Bool { preferences.learnsWords && !privately }
  var wordMemory: MemoryStore { preferences.memory }
  var invisibleOnShare: Bool { preferences.invisibleOnShare }
  private var planner: ProviderAPI?
  private var helper: ProviderAPI?
  private var skippedQuick = false
  private var decisionFailures = 0
  private var decisionAbstains = 0
  private var incompleteRetries = 0
  private var escalatedTurns = 0
  private var jsonModeDisabled = false
  private var taskGoalText: String?
  private var tandemFastPath = false
  private var decisionGoal: String?
  private var lastGuidedTurn = -1
  var guided: Bool { decisionGoal != nil && !skippedQuick }
  var prefersWindow: Bool {
    sharing && guided && !localDecision && !claudeDecision
      && DecisionGuidance.acceptsImages(decision, model: quickModel)
  }
  func usedControlsOnly() { usage.usedControlsOnly() }
  private var usage: TaskUsage
  var quick: Bool { localDecision || claudeDecision || decision != .off }
  private let memoryTask = UUID()
  private var writeRequest: String?
  private var proposedHint = false
  private var methodKey: String?
  private var recorded = false
  var taskMemory: Bool { preferences.taskMemoryAllowed && preferences.rememberTasks && !privately }
  private(set) var memoryApp: MemoryApplication?
  private let lookupApp: @MainActor (String) -> Payload?
  private var localMessage = false
  var savedMemory: Bool { usage.memory == .saved }
  var memoryReply: Bool {
    usage.memory == .used || usage.memory == .method || writeRequest != nil || localMessage
      || lookedBack
  }

  // What the person asked, one line each, and finding it again. Off until they switch it on.
  var keepsAsks: Bool { preferences.taskMemoryAllowed && preferences.rememberAsks && !privately }
  private(set) var lookedBack = false
  private var lookBack: LookBack?

  func finishAsk(
    _ trail: AskTrail, _ ending: AskedLine.Ending, stillWanted: () -> Bool = { true }
  ) async {
    guard keepsAsks, writeRequest == nil, !localMessage, !trail.offLimits else { return }
    let echo = lookBack?.echo ?? .none
    let line = trail.line(ending, at: 0, echo: echo)
    do {
      // Forgetting or switching off while the task ran means this line must not appear after all.
      try validate()
      try await preferences.memory.recordAsk { line?.dated($0) }
    } catch { usage.journal = .failed }
    // The same, for what happened while it was being written down.
    if (try? validate()) == nil || !stillWanted() {
      let memory = preferences.memory
      await Task { try? await memory.forgetAsks([trail.id]) }.value
    }
  }

  // Only the operator can finish a task, after its final foreground and
  // result checks. Neither a proposed step nor a model "done" is evidence.
  func finishTask(
    _ trace: TaskTrace?, outcome: TaskRecord.Outcome, text: String, recent: [[String: String]]
  ) async {
    guard !recorded, let trace, !trace.excluded, taskMemory,
      (outcome == .verified || preferences.rememberStops),
      writeRequest == nil, !localMessage, TaskTrace.eligible(text, recent: recent)
    else { return }
    recorded = true
    do {
      try validate()
      let saved = try await preferences.memory.recordTask(
        trace, outcome: outcome, methodKey: methodKey)
      try validate()
      if saved { usage.journal = outcome == .verified ? .completed : .stopped }
    } catch { usage.journal = .failed }
  }

  func learn(
    _ text: String, recent: [[String: String]], verifiedName: String?,
    website: Bool, privateWindow: Bool
  ) async throws {
    try validate()
    guard preferences.taskMemoryAllowed, !privately, !memoryReply, let verifiedName,
      let event = MemoryEvidence.verified(
        text, last: recent.last, name: verifiedName,
        kind: website ? .website : .app, privateWindow: privateWindow, task: memoryTask)
    else { return }
    do {
      if try await preferences.memory.learn(event) { usage.memory = .learned }
    } catch { usage.memory = .unavailable }
    try validate()
  }

  init(
    preferences: Preferences? = nil, transport: Transport = Network(),
    bundle: URL? = Bundle.main.url(forResource: "policy", withExtension: "js"),
    lookupApp: @escaping @MainActor (String) -> Payload? = { MemoryApplication.lookup($0) },
    liveTurn: LiveTurn? = nil,
    sharingOverride: Bool? = nil,
    decisionBudget: DecisionBudget = .default,
    contextPrefetch: ContextPrefetch? = nil,
    claude: ClaudeCode.Maker = ClaudeCode.make,
    chatGPT: ChatGPTBrain.Maker = ChatGPTBrain.make
  ) throws {
    let prefs = preferences ?? .shared
    guard prefs.configured else { throw Stop.notConfigured }
    if let liveTurn {
      guard prefs.mode == .native, !prefs.isUniversalLive, prefs.liveModel == liveTurn.model,
        prefs.clientDelegation == liveTurn.client, !liveTurn.closed,
        prefs.revision == liveTurn.revision
      else { throw Stop.changed }
    }
    self.liveTurn = liveTurn
    self.preferences = prefs
    self.lookupApp = lookupApp
    self.transport = transport
    self.provider = prefs.taskProvider
    self.localTask = prefs.isLocalTask
    self.claudeTask = prefs.isClaudeTask
    // Nothing is started until the task needs an answer.
    self.claudePlanner = prefs.isClaudeTask ? claude(prefs.claudeModel, false) : nil
    self.chatGPTTask = prefs.isChatGPTTask
    self.chatGPT = prefs.isChatGPTTask ? chatGPT() : nil
    self.model = prefs.taskID
    self.taskOptions =
      prefs.nativePreset
      ? TaskModelOptions(prefs.taskProvider, prefs.taskID) : prefs.taskOptions
    self.decision = prefs.taskDecision
    self.localDecision = prefs.isLocalDecision
    self.claudeDecision = prefs.isClaudeDecision
    self.claudeHelper = prefs.isClaudeDecision ? claude(prefs.claudeDecisionModel, true) : nil
    self.quickModel = prefs.activeDecisionModel
    self.revision = prefs.revision
    self.sharingOverride = sharingOverride
    self.decisionBudget = decisionBudget
    self.contextPrefetch = contextPrefetch
    var startedUsage = prefs.beginUsage()
    if let liveTurn {
      startedUsage.live(liveTurn.model, client: liveTurn.client, view: liveTurn.viewStatus)
    }
    let effectiveOverride = sharingOverride.map { $0 && prefs.imageSupport != .text }
    self.sharing = liveTurn?.sharesWithTask ?? effectiveOverride ?? prefs.taskSharing
    do { policy = try Policy(bundle: bundle) } catch {
      startedUsage.finish(phase: "planning", steps: 0, failure: .bridge, hint: nil)
      prefs.record(startedUsage)
      transport.cancel()
      throw Stop.bridge
    }
    self.usage = startedUsage
  }

  func close() {
    guard !closed else { return }
    closed = true
    if let liveTurn {
      usage.live(liveTurn.model, client: liveTurn.client, view: liveTurn.viewStatus)
    }
    if Task.isCancelled { usage.finish(phase: "", steps: 0, failure: .cancelled, hint: nil) }
    if preferences.revision == revision { preferences.record(usage) }
    transport.cancel()
    claudePlanner?.close()
    chatGPT?.close()
    claudeHelper?.close()
    planner = nil
    helper = nil
    decisionGoal = nil
    lookBack = nil
  }

  private func validate() throws {
    try Task.checkCancellation()
    let effectiveOverride = sharingOverride.map { $0 && preferences.imageSupport != .text }
    guard !closed, preferences.configured, preferences.taskProvider == provider,
      preferences.isLocalTask == localTask, preferences.isClaudeTask == claudeTask,
      preferences.isChatGPTTask == chatGPTTask,
      preferences.taskID == model,
      preferences.taskDecision == decision, preferences.isLocalDecision == localDecision,
      preferences.isClaudeDecision == claudeDecision,
      preferences.activeDecisionModel == quickModel,
      preferences.revision == revision,
      liveTurn?.closed != true,
      (liveTurn?.sharesWithTask ?? effectiveOverride ?? preferences.taskSharing) == sharing
    else { throw Stop.cancelled }
  }

  private func sendDecision(
    _ request: URLRequest, hasImage: Bool, local: Bool
  ) async throws -> Payload {
    let limit =
      local ? decisionBudget.local : (hasImage ? decisionBudget.visual : decisionBudget.text)
    return try await within(limit, local: local) {
      try await self.transport.send(request, hasImage: hasImage)
    }
  }

  private func askHelper(_ ask: (system: String, data: String)) async throws -> Payload {
    guard let claudeHelper else { throw Stop.notConfigured }
    return try await within(decisionBudget.claude, local: true) {
      try await claudeHelper.ask(
        system: ask.system, data: ask.data, image: nil, effort: .low, allowed: self.validate)
    }
  }

  private func within(
    _ limit: Duration, local: Bool, _ ask: @escaping @MainActor () async throws -> Payload
  ) async throws -> Payload {
    let startedAt = ContinuousClock.now
    let work = Task { @MainActor in try await ask() }
    let timer = Task { @MainActor in
      do { try await Task.sleep(for: limit) } catch { return }
      work.cancel()
    }
    defer {
      timer.cancel()
      work.cancel()
    }
    do {
      // Stop ends the question at once, without waiting for its time to run out.
      return try await withTaskCancellationHandler {
        try await work.value
      } onCancel: {
        work.cancel()
      }
    } catch is CancellationError {
      try Task.checkCancellation()
      let ms = Int((ContinuousClock.now - startedAt) / .milliseconds(1))
      brainLog.notice(
        "system1 budget timeout: ms=\(ms, privacy: .public) local=\(local, privacy: .public)")
      throw Stop.timeout
    } catch Stop.cancelled {
      try Task.checkCancellation()
      let ms = Int((ContinuousClock.now - startedAt) / .milliseconds(1))
      brainLog.notice(
        "system1 budget timeout: ms=\(ms, privacy: .public) local=\(local, privacy: .public)")
      throw Stop.timeout
    }
  }

  private func choice(_ event: Payload) async throws -> String? {
    guard !skippedQuick, claudeDecision || localDecision || decision.provider != nil,
      let target = event["target"] as? String,
      let options = event["options"] as? [[String: String]], (1...25).contains(options.count)
    else { return nil }
    do {
      let review = event["review"] as? Bool == true
      if claudeDecision {
        let ask = try ClaudeChoice.decide(target: target, options: options, review: review)
        try validate()
        usage.submittedDecision()
        let body = try await askHelper(ask)
        try validate()
        let picked = ClaudeChoice.scored(
          body, target: target, options: options, review: review)?.key
        if picked != nil {
          decisionFailures = 0
          usage.matched(review: review)
        }
        return picked
      }
      let request: URLRequest
      if localDecision {
        request = try LocalOllama.decide(
          model: quickModel, target: target, options: options, review: review)
      } else {
        guard let route = decision.provider else { return nil }
        let api =
          try helper ?? (!localTask && route == provider ? planner : nil)
          ?? ProviderAPI(route, preferences.credential(for: route))
        helper = api
        request = try api.decide(
          model: quickModel, target: target, options: options, review: review)
      }
      try validate()
      usage.submittedDecision()
      let body = try await sendDecision(request, hasImage: false, local: localDecision)
      try validate()
      let choice =
        localDecision
        ? LocalOllama.choice(body, target: target, options: options, review: review)
        : ProviderAPI.choice(body, target: target, options: options, review: review)
      if choice != nil {
        decisionFailures = 0
        usage.matched(review: review)
      }
      return choice
    } catch is CancellationError {
      throw Stop.cancelled
    } catch Stop.cancelled {
      throw Stop.cancelled
    } catch {
      try validate()
      // Optional quick matching can fail without making a click. Back off immediately
      // on a latency-budget timeout so cold-starting models never stall the rest of the task.
      usage.unavailable()
      decisionFailures += 1
      let timedOut = (error as? Stop) == .timeout
      if timedOut || !tandemFastPath || decisionFailures >= 2 { skippedQuick = true }
      return nil
    }
  }

  private func encode(_ value: Any) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
    return String(decoding: data, as: UTF8.self)
  }

  private struct AdviceOutcome {
    let suggestion: [String: String]
    let fastAction: [String: String]?
  }

  private func adviceOutcome(
    _ picked: ProviderAPI.ScoredDecision?, scene: ControlAdvice, allowFast: Bool
  ) -> AdviceOutcome? {
    guard let picked, let suggestion = scene.recommendation(picked.key) else {
      decisionAbstains += 1
      if tandemFastPath && decisionAbstains >= 2 { skippedQuick = true }
      return nil
    }
    decisionFailures = 0
    decisionAbstains = 0
    let fast = (tandemFastPath && allowFast)
      ? scene.fastAction(for: picked.key, score: picked.score, confidence: picked.confidence)
      : nil
    usage.matched(review: fast == nil)
    return AdviceOutcome(suggestion: suggestion, fastAction: fast)
  }

  // Only current controls, checked context and (when supported and shared) the
  // isolated image also being sent to the planner. Never forward a full display,
  // the task model's prompt, memory or conversation to the helper.
  private func advice(
    _ input: Payload, scene: ControlAdvice?, image: String?, allowFast: Bool = false
  ) async throws -> AdviceOutcome? {
    guard !skippedQuick, claudeDecision || localDecision || decision.provider != nil, let goal = decisionGoal,
      let scene, scene.turn > lastGuidedTurn
    else { return nil }
    lastGuidedTurn = scene.turn
    let visual = !localDecision && !claudeDecision && DecisionGuidance.acceptsImages(decision, model: quickModel)
    let layout = visual ? scene.layout() : nil
    let window = visual && prefersWindow && input["isolated"] as? Bool == true
      && input["image"] as? String == image ? image : nil
    let images = [layout, window].compactMap { $0 }
    do {
      let picked: ProviderAPI.ScoredDecision?
      if claudeDecision {
        let ask = try ClaudeChoice.advise(goal: goal, scene: scene)
        try validate()
        usage.submittedAdvice(map: false, window: false)
        let body = try await askHelper(ask)
        try validate()
        picked = scene.groups.first.flatMap {
          ClaudeChoice.scored(body, target: "", options: $0.options, review: true)
        }
        return adviceOutcome(picked, scene: scene, allowFast: allowFast)
      }
      let request: URLRequest
      if localDecision {
        request = try LocalOllama.advise(model: quickModel, goal: goal, scene: scene)
      } else {
        guard let route = decision.provider else { return nil }
        let api = try helper ?? (!localTask && route == provider ? planner : nil)
          ?? ProviderAPI(route, preferences.credential(for: route))
        helper = api
        request = try api.advise(model: quickModel, goal: goal, scene: scene, images: images)
      }
      try validate()
      usage.submittedAdvice(map: layout != nil, window: window != nil)
      let body = try await sendDecision(
        request, hasImage: !images.isEmpty, local: localDecision)
      try validate()
      if localDecision {
        picked = LocalOllama.scoredAdviceChoice(body, scene: scene)
      } else {
        picked = ProviderAPI.scoredAdviceChoice(
          body, scene: scene, singleGroup: decision.provider != .ollama)
      }
      return adviceOutcome(picked, scene: scene, allowFast: allowFast)
    } catch is CancellationError {
      throw Stop.cancelled
    } catch Stop.cancelled {
      throw Stop.cancelled
    } catch {
      try validate()
      usage.unavailable()
      decisionFailures += 1
      let timedOut = (error as? Stop) == .timeout
      if timedOut || !tandemFastPath || decisionFailures >= 2 { skippedQuick = true }
      return nil
    }
  }

  // Adaptive effort routing: under Default (.automatic), run routine desktop turns at
  // the fastest supported effort (None/Minimal), and automatically escalate to Low (or
  // Medium after repeated snags) when a task needs structured/spatial planning or recovery.
  // Explicit user-pinned efforts (None, Minimal, Low, Medium, High, etc.) are never overridden.
  static func needsStructuredReasoning(goal: String?, data: String, hasDraft: Bool) -> String? {
    if data.contains(#""feedback":"#) { return "schema-repair" }
    if data.contains(#""recovery":"#) { return "recovery" }
    if data.contains(#""occupied":"#) { return "occupied-canvas" }
    guard let raw = goal?.lowercased(), !raw.isEmpty else { return nil }
    if raw.range(
      of: #"\b(?:spreadsheet|workbook|xlsx|budget|table|formula|columns?|rows?)\b"#,
      options: .regularExpression) != nil
    {
      return "spreadsheet"
    }
    if hasDraft
      && raw.range(
        of: #"\b(?:architecture|diagram|flowchart|workflow|sequence|boxes|arrows|labels|system|nodes)\b"#,
        options: .regularExpression) != nil
    {
      return "spatial-diagram"
    }
    return nil
  }

  // Strictly unwraps a standalone markdown JSON code fence (```json\n{...}\n``` or ```\n{...}\n```)
  // containing a single valid JSON object. Leaves prose, partial strings, non-JSON fences,
  // multi-fence payloads, and multi-object payloads untouched.
  static func unwrapMarkdownJSONFence(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count >= 6, trimmed.hasPrefix("```"), trimmed.hasSuffix("```") else {
      return raw
    }
    guard let newline = trimmed.firstIndex(where: \.isNewline) else { return raw }
    let headerStart = trimmed.index(trimmed.startIndex, offsetBy: 3)
    guard headerStart <= newline else { return raw }
    let lang = trimmed[headerStart..<newline]
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .lowercased()
    guard lang.isEmpty || lang == "json" else { return raw }
    let bodyStart = trimmed.index(after: newline)
    let bodyEnd = trimmed.index(trimmed.endIndex, offsetBy: -3)
    guard bodyStart <= bodyEnd else { return raw }
    let innerRaw = String(trimmed[bodyStart..<bodyEnd])
    guard !innerRaw.contains("```") else { return raw }
    let inner = innerRaw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard inner.hasPrefix("{"), inner.hasSuffix("}"),
      let parsed = try? JSONSerialization.jsonObject(with: Data(inner.utf8)),
      parsed is Payload
    else { return raw }
    return inner
  }

  private static func matchesRequiredKey(_ requiredKey: String?, in payload: Payload) -> Bool {
    guard let requiredKey else { return true }
    if requiredKey == "op" { return payload["op"] is String }
    return payload[requiredKey] != nil
  }

  // Safely extracts a single balanced JSON object from raw/fenced/prose-wrapped model output.
  // Security invariant: returns `raw` unchanged unless there is EXACTLY ONE top-level balanced
  // JSON object parsing as a dictionary (and satisfying `requiredKey` when specified).
  static func extractSingleJSONObject(_ raw: String, requiredKey: String? = nil) -> String {
    let unfenced = unwrapMarkdownJSONFence(raw)
    let trimmed = unfenced.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
      let payload = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? Payload,
      matchesRequiredKey(requiredKey, in: payload)
    {
      return trimmed
    }
    var inString = false
    var escaped = false
    var depth = 0
    var spanStart: String.Index?
    var spans: [Range<String.Index>] = []
    var idx = raw.startIndex
    while idx < raw.endIndex {
      let ch = raw[idx]
      if inString {
        if escaped {
          escaped = false
        } else if ch == "\\" {
          escaped = true
        } else if ch == "\"" {
          inString = false
        }
      } else {
        if ch == "\"" {
          inString = true
        } else if ch == "{" {
          if depth == 0 { spanStart = idx }
          depth += 1
        } else if ch == "}" {
          depth -= 1
          if depth < 0 { return raw }
          if depth == 0, let start = spanStart {
            spans.append(start..<raw.index(after: idx))
            spanStart = nil
          }
        }
      }
      idx = raw.index(after: idx)
    }
    guard depth == 0, !inString, spans.count == 1 else { return raw }
    let candidate = String(raw[spans[0]])
    guard let payload = (try? JSONSerialization.jsonObject(with: Data(candidate.utf8))) as? Payload,
      matchesRequiredKey(requiredKey, in: payload)
    else { return raw }
    return candidate
  }

  private func adaptivePlanOptions(
    data: String, hasDraft: Bool, decisionUncertain: Bool
  ) -> (options: TaskModelOptions, escalateLocalThink: Bool) {
    _ = decisionUncertain
    guard tandemFastPath else { return (taskOptions, false) }
    // Hard-pin explicit efforts chosen by the user (None, Minimal, Low, Medium, High, etc.).
    // Adaptive reasoning escalation applies ONLY when Thinking effort is Default (.automatic).
    guard taskOptions.effort == .automatic else { return (taskOptions, false) }
    let reason = Self.needsStructuredReasoning(goal: taskGoalText, data: data, hasDraft: hasDraft)
    if let reason {
      escalatedTurns = max(escalatedTurns, reason == "schema-repair" || reason == "recovery" ? 2 : 1)
    }
    if escalatedTurns > 0 {
      let tier = (reason == "schema-repair" || reason == "recovery") && escalatedTurns >= 2 ? 2 : 1
      escalatedTurns -= 1
      if let bumped = taskOptions.escalatedEffort(tier: tier) {
        brainLog.notice(
          "adaptive effort: \(self.taskOptions.effort.rawValue, privacy: .public) -> \(bumped.rawValue, privacy: .public) reason=\(reason ?? "carryover", privacy: .public)"
        )
        return (taskOptions.withEffort(bumped), true)
      }
      return (taskOptions, true)
    }
    if let fastLevel = taskOptions.fastestEffort, fastLevel != taskOptions.effort {
      return (taskOptions.withEffort(fastLevel), false)
    }
    return (taskOptions, false)
  }

  func ask(
    _ input: Payload, geometry: ControlGeometry = .init(),
    prepare: ((String) async throws -> Bool)? = nil,
    validateView: () throws -> Void = {}, maySave: () -> Bool = { true }
  ) async throws -> [String: String] {
    do {
      if let buttons = input["buttons"] as? [Payload] { usage.offeredButtons(buttons) }
      let reply = try await next(
        input, geometry: geometry, prepare: prepare, validateView: validateView, maySave: maySave)
      if reply["type"] == "result" {
        usage.finish(phase: "", steps: 0, failure: .policy(reply["status"]), hint: nil)
      }
      return reply
    } catch {
      let reason = error is CancellationError ? Stop.cancelled : (error as? Stop ?? .bridge)
      usage.finish(phase: "", steps: 0, failure: reason, hint: nil)
      throw reason
    }
  }

  private func memoryMessage(_ text: String, _ status: TaskUsage.MemoryStatus) -> [String: String] {
    localMessage = true
    usage.memory = status
    return ["type": "display", "surface": "bubble", "text": text]
  }

  private func saveMemory(_ event: Payload) async throws -> [String: String] {
    guard let text = writeRequest, preferences.taskMemoryAllowed else { throw Stop.bridge }
    guard event["status"] as? String == "proposed", let topic = event["topic"] as? String,
      let value = event["value"] as? String, let rawKind = event["kind"] as? String,
      let kind = MemoryFact.Kind(rawValue: rawKind),
      let fact = MemoryFact.fromRequest(text, topic: topic, value: value, kind: kind)
    else {
      return memoryMessage(
        translated("I couldn’t identify one preference. Try “Remember I use the Paper app for sketches.”"),
        .skipped)
    }
    do {
      try await preferences.memory.remember(fact)
    } catch MemoryError.conflict {
      try validate()
      return memoryMessage(
        translated("Several memories match that name. Choose one in Settings → Memory."), .skipped)
    } catch {
      try validate()
      return memoryMessage(
        translated("I couldn’t save that on this Mac. Check Settings → Memory."), .unavailable)
    }
    try validate()
    return memoryMessage(
      translated("Remembered “\(fact.topic)” → “\(fact.value)” on this Mac."), .saved)
  }

  // Append L0/L1 pre-fetched local context at the KV-cache-safe tail of Turn-1
  // user JSON while leaving the static system prompt pinned untouched at the top.
  static func appendTurnOneContextTail(
    _ data: String, promptBlock: String, key: String = "localContext"
  ) -> String {
    let trimmedBlock = promptBlock.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedBlock.isEmpty else { return data }
    let trimmedData = data.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmedData.hasPrefix("{"), trimmedData.hasSuffix("}"),
      let encoded = try? JSONSerialization.data(
        withJSONObject: trimmedBlock, options: [.fragmentsAllowed]),
      let jsonString = String(data: encoded, encoding: .utf8)
    else { return data }
    let prefix = String(trimmedData.dropLast())
    let separator = prefix.trimmingCharacters(in: .whitespacesAndNewlines) == "{" ? "" : ","
    return prefix + separator + "\"\(key)\":" + jsonString + "}"
  }

  private func resolveTurnOneContextBlock() async -> String? {
    guard preferences.passiveContextOptIn, !preferences.nativePreset, !isPrivateTask,
      writeRequest == nil, !IsSecureEventInputEnabled(), let prefetch = contextPrefetch
    else { return nil }
    if let front = NSWorkspace.shared.frontmostApplication, front != .current,
      let bundle = front.bundleIdentifier, !bundle.isEmpty,
      Sharing.protectedApp(bundle)
        || PrivacyFilter.isExcludedBundle(bundle, customExcluded: preferences.excludedBundleIDs)
    {
      return nil
    }
    prefetch.setExcludedBundleIDs(preferences.excludedBundleIDs)
    var candidate = prefetch.latestPrefetch()
    if candidate.promptBlock.isEmpty, let query = taskGoalText {
      candidate = await prefetch.prefetch(
        query: query,
        activeAppBundle: nil,
        activeWindowTitle: nil,
        excludedBundleIDs: preferences.excludedBundleIDs,
        maxTokens: ContextPrefetch.defaultMaxTokens
      )
    }
    guard !IsSecureEventInputEnabled(), !candidate.promptBlock.isEmpty,
      candidate.tokenEstimate <= ContextPrefetch.defaultMaxTokens,
      let sanitized = PrivacyFilter.sanitizeText(PublicHomepage.withoutKeys(candidate.promptBlock), maxLength: 1400),
      ContextPrefetch.estimateTokens(sanitized) <= ContextPrefetch.defaultMaxTokens
    else { return nil }
    return sanitized
  }

  // On-demand L2 verbatim snapshot lookup when the model cites a snapshot_id.
  // Enforces opt-in, privacy filter, excluded bundles, and URL/secret scrubbing.
  func readVerbatimSnapshot(id: String) async -> Payload {
    guard preferences.passiveContextOptIn, !preferences.nativePreset, !isPrivateTask,
      let prefetch = contextPrefetch,
      let snap = try? await prefetch.readSnapshot(id: id)
    else {
      return ["id": id, "found": false]
    }
    guard !Sharing.protectedApp(snap.appBundle),
      !PrivacyFilter.isExcludedBundle(
        snap.appBundle, customExcluded: preferences.excludedBundleIDs),
      !PrivacyFilter.isPrivateWindowTitle(snap.windowTitle)
    else {
      return ["id": id, "found": false]
    }
    func stripLinkSchemes(_ raw: String) -> String {
      raw
        .replacingOccurrences(of: #"(?i)\bhttps?://"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(?i)\bwww\."#, with: "", options: .regularExpression)
    }
    guard let cleanBody = PrivacyFilter.sanitizeText(stripLinkSchemes(snap.body), maxLength: 3800)
    else {
      return ["id": id, "found": false]
    }
    var result: Payload = [
      "id": snap.id,
      "found": true,
      "body": cleanBody,
    ]
    if let cleanApp = PrivacyFilter.sanitizeText(stripLinkSchemes(snap.appName), maxLength: 96),
      !cleanApp.isEmpty
    {
      result["app"] = cleanApp
    }
    if let cleanTitle = PrivacyFilter.sanitizeText(
      stripLinkSchemes(snap.windowTitle), maxLength: 190), !cleanTitle.isEmpty
    {
      result["title"] = cleanTitle
    }
    return result
  }

  // Resolve a compact 1-2 char control pick ("A", {"pick":"A"}) into full Saga
  // action JSON while preserving full JSON replies unchanged as fallback.
  static func resolveCompactControlReply(_ rawReply: String, index: CompactControlIndex?) -> String {
    guard let index, !index.isEmpty else { return rawReply }
    switch index.resolvePick(rawReply) {
    case .matched(let entry):
      let allowedOps: Set<String> = [
        "press", "click", "scrollDown", "scrollUp", "moveMouse",
        "rightClick", "doubleClick", "shortcut", "drag", "gesture",
      ]
      guard allowedOps.contains(entry.action), !entry.key.isEmpty,
        let data = try? JSONSerialization.data(withJSONObject: [
          "op": entry.action, "target": entry.key,
        ]),
        let json = String(data: data, encoding: .utf8)
      else { return rawReply }
      return json
    case .jsonFallback(let fullJSON):
      return fullJSON
    case .none:
      return rawReply
    }
  }

  private func noteMemoryHint(in data: String) {
    guard proposedHint else { return }
    if let fields = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? Payload,
      fields["memoryHint"] != nil || fields["pastMethod"] != nil
    {
      usage.memory = fields["pastMethod"] != nil ? .method : .used
    }
    proposedHint = false
  }

  private func next(
    _ incoming: Payload, geometry: ControlGeometry, prepare: ((String) async throws -> Bool)?,
    validateView: () throws -> Void,
    maySave: () -> Bool
  ) async throws -> [String: String] {
    try validate()
    var input = incoming
    if !started {
      guard input["sharing"] as? String == (sharing ? "display" : "map") else {
        throw Stop.sensitive
      }
      guard input["memoryHint"] == nil, input["memoryWrite"] == nil, input["pastMethod"] == nil,
        (input["macApp"] as? Payload)?["viaMemory"] == nil
      else { throw Stop.sensitive }
      input["guidance"] = nil
      tandemFastPath = input["recoverable"] as? Bool == true
      if let text = input["text"] as? String {
        taskGoalText = text
        let recent = input["recentTurns"] as? [[String: String]] ?? []
        isPrivateTask = privately || BrowsingMode.isPrivate(text, recent: recent)
        let canGuide =
          claudeDecision
          || (localDecision
          ? LocalOllama.isAllowedDecision(quickModel)
          : (tandemFastPath
            ? DecisionGuidance.supportsControlAdvice(decision, model: quickModel)
            : DecisionGuidance.acceptsImages(decision, model: quickModel)))
        if quick, input["quick"] as? Bool == true, canGuide,
          DecisionGuidance.eligible(text, recent: recent)
        {
          decisionGoal = text
          input["guidance"] = true
        }
        if keepsAsks, !isPrivateTask, !MemoryFact.wantsWrite(text) {
          lookBack = try? await preferences.memory.lookBack(
            text, recent: recent, skipping: preferences.excludedBundleIDs)
          try validate()
          // The helper that picks buttons may be someone else's. It never gets an earlier request,
          // or a name that came from one.
          if lookBack != nil {
            skippedQuick = true
            decisionGoal = nil
            input["guidance"] = nil
          }
        }
        if MemoryFact.wantsWrite(text) {
          writeRequest = text
          guard preferences.taskMemoryAllowed else {
            if preferences.nativePreset {
              return memoryMessage(NotebookWords.needsModel, .skipped)
            }
            return memoryMessage(
              translated("Memory is off. You can turn it on in Settings → Memory."), .skipped)
          }
          guard MemoryFact.safeText(text), MemoryFact.isClear(text), !BrowsingMode.isPrivate(text, recent: recent) else {
            return memoryMessage(translated("I can only remember short, non-sensitive preferences."), .skipped)
          }
          input["memoryWrite"] = true
        } else if preferences.taskMemoryAllowed && input["macApp"] == nil {
          do {
            if privately {
              // Nothing goes along.
            } else if let hint = try await preferences.memory.hint(for: text, recent: recent) {
              try validate()
              if input["noExactMacApp"] as? Bool == true,
                let chosen = MemoryApplication.candidate(text, hint: hint)
              {
                guard
                  let binding = MemoryApplication(
                    text: text, value: chosen, match: lookupApp(chosen))
                else {
                  return memoryMessage(
                    translated("I couldn’t find the app saved for that name. Check Settings → Memory."),
                    .unavailable)
                }
                memoryApp = binding
                input["noExactMacApp"] = nil
                input["macApp"] = binding.wire
              }
              input["memoryHint"] = hint
              proposedHint = true
            } else if taskMemory, TaskTrace.eligible(text, recent: recent),
              let key = TaskTrace.matchKey(text, foreground: input["foreground"] as? String)
            {
              methodKey = key
              if let method = try await preferences.memory.method(for: key) {
                try validate()
                input["pastMethod"] = method
                proposedHint = true
              }
            }
          } catch { usage.memory = .unavailable }
          try validate()
        }
      }
    }
    if !sharing && input["image"] != nil { throw Stop.sensitive }
    if !started {
      claudePlanner?.warm()
      if guided { claudeHelper?.warm() }
    }
    _ = try policy.call(started ? "supply" : "start", encode(input))
    started = true
    while true {
      let event = try await policy.take()
      try validate()
      switch event["type"] as? String {
      case "decide":
        let value: Any = try await choice(event) as Any? ?? NSNull()
        _ = try policy.call("supply", encode(value))
      case "plan":
        guard let system = event["system"] as? String, var data = event["data"] as? String else {
          throw Stop.bridge
        }
        let image = event["image"] as? String
        guard sharing || image == nil else { throw Stop.sensitive }
        if liveTurn != nil, image != nil, input["isolated"] as? Bool != true {
          throw Stop.sensitive
        }
        if let liveTurn, !liveTurn.client {
          usage.requestedLivePlan()
          let output = try await liveTurn.plan(system: system, data: data, image: image)
          try validate()
          _ = try policy.call("supply", encode(output))
          continue
        }
        if let options = event["firstLook"] as? [String], guided, let prepare {
          try validateView()
          let outcome = try await advice([:], scene: ControlAdvice(firstLook: options), image: nil)
          try validateView()
          if let pick = outcome?.suggestion, let op = pick["op"], try await prepare(op) {
            try validate()
            try validateView()
            // Use the ordinary policy step and consume its bound view.
            // The very first task call now gets the actual controls.
            lastGuidedTurn = 1
            _ = try policy.call("supply", encode(try encode(pick)))
            continue
          }
          try validate()
          try validateView()
        }
        var decisionUncertain = false
        let skipRedundantCanvasAdvice =
          tandemFastPath && input["draft"] != nil && (input["turn"] as? Int ?? 0) >= 2
        if event["advise"] as? Bool == true, decisionGoal != nil, !skipRedundantCanvasAdvice {
          try validateView()
          let outcome = try await advice(
            input, scene: ControlAdvice(input, geometry: geometry), image: image,
            allowFast: event["fastStep"] as? Bool == true)
          try validate()
          try validateView()
          if let outcome {
            // System 1 tandem fast-path: execute high-confidence routine Tier 0/1
            // steps directly, skipping the System 2 round-trip completely.
            if let direct = outcome.fastAction {
              let packet: Payload = ["fast": true, "output": try encode(direct)]
              _ = try policy.call("supply", encode(packet))
              continue
            }
            guard var fields = try JSONSerialization.jsonObject(with: Data(data.utf8)) as? Payload
            else { throw Stop.bridge }
            fields["suggestedAction"] = outcome.suggestion
            data = try encode(fields)
          } else {
            // System 1 abstained, timed out, or had low confidence -> hand off cleanly
            // to System 2 without overriding the user's thinking effort.
            decisionUncertain = true
          }
        }
        let activeCompactIndex: CompactControlIndex? =
          tandemFastPath ? ControlAdvice(input, geometry: geometry)?.compactIndex : nil
        let adapted = adaptivePlanOptions(
          data: data, hasDraft: input["draft"] != nil, decisionUncertain: decisionUncertain)
        if !turnOneContextInjected {
          turnOneContextInjected = true
          if let contextBlock = await resolveTurnOneContextBlock() {
            data = Self.appendTurnOneContextTail(data, promptBlock: contextBlock)
          }
          try validate()
        }
        // Every step is asked on its own, so each one needs to know what "like yesterday" means.
        if let lookBack {
          data = Self.appendTurnOneContextTail(
            data, promptBlock: lookBack.note(), key: "earlierRequests")
          if !lookBack.lines.isEmpty {
            lookedBack = true
            usage.memory = .earlier
          }
        }
        let useJsonMode = tandemFastPath && !jsonModeDisabled
        if claudeTask {
          guard let claudePlanner else { throw Stop.notConfigured }
          noteMemoryHint(in: data)
          if let count = event["compacted"] as? Int { usage.compacted = count }
          usage.submittedPlan(image: image != nil, fast: false)
          let body = try await claudePlanner.ask(
            system: system, data: data, image: image,
            effort: adapted.escalateLocalThink ? .medium : .low, allowed: validate)
          try validate()
          let reply = Self.resolveCompactControlReply(
            Self.extractSingleJSONObject(try ProviderAPI.planReply(body), requiredKey: "op"),
            index: activeCompactIndex)
          _ = try policy.call("supply", encode(reply))
        } else if chatGPTTask {
          // Never the key instead, whatever the plan answers.
          guard let chatGPT else { throw Stop.notConfigured }
          noteMemoryHint(in: data)
          if let count = event["compacted"] as? Int { usage.compacted = count }
          usage.submittedPlan(image: image != nil, fast: false)
          let body: Payload
          do {
            body = try await chatGPT.ask(
              model: model, system: system, data: data, image: image, options: adapted.options,
              jsonMode: useJsonMode, allowed: validate)
          } catch let error as Stop
            where useJsonMode && (error == .providerRejected || error == .incompatible)
          {
            jsonModeDisabled = true
            brainLog.notice("json_mode rejected with a ChatGPT plan; retrying without json_mode")
            try validate()
            body = try await chatGPT.ask(
              model: model, system: system, data: data, image: image, options: adapted.options,
              jsonMode: false, allowed: validate)
          }
          try validate()
          let reply = Self.resolveCompactControlReply(
            Self.extractSingleJSONObject(try ProviderAPI.chatGPTReply(body), requiredKey: "op"),
            index: activeCompactIndex)
          _ = try policy.call("supply", encode(reply))
        } else if localTask {
          let localThink =
            taskOptions.effort == .off
            ? false : (taskOptions.effort == .low ? true : adapted.escalateLocalThink)
          let request = try LocalOllama.plan(
            model: model, system: system, data: data, image: image,
            think: localThink, jsonMode: useJsonMode)
          try validate()
          noteMemoryHint(in: data)
          if let count = event["compacted"] as? Int { usage.compacted = count }
          usage.submittedPlan(image: image != nil, fast: false)
          let response: Payload
          do {
            response = try await transport.send(request, hasImage: image != nil)
          } catch let error as Stop
            where useJsonMode && (error == .providerRejected || error == .incompatible)
          {
            jsonModeDisabled = true
            brainLog.notice("json_mode rejected by Local Ollama; retrying without json_mode")
            let fallbackReq = try LocalOllama.plan(
              model: model, system: system, data: data, image: image,
              think: localThink, jsonMode: false)
            try validate()
            response = try await transport.send(fallbackReq, hasImage: image != nil)
          }
          try validate()
          let localReply = Self.resolveCompactControlReply(
            Self.extractSingleJSONObject(try LocalOllama.reply(response), requiredKey: "op"),
            index: activeCompactIndex)
          _ = try policy.call("supply", encode(localReply))
        } else {
          let api = try planner ?? ProviderAPI(provider, preferences.credential(for: provider))
          planner = api
          let limit = tandemFastPath ? 8192 : 4096
          let request = try api.plan(
            model: model, system: system, data: data, image: image, outputLimit: limit,
            options: adapted.options, jsonMode: useJsonMode)
          try validate()
          noteMemoryHint(in: data)
          if let count = event["compacted"] as? Int { usage.compacted = count }
          usage.submittedPlan(image: image != nil, fast: adapted.options.fast)
          var response: Payload
          do {
            response = try await transport.send(request, hasImage: image != nil)
          } catch let error as Stop
            where useJsonMode && (error == .providerRejected || error == .incompatible)
          {
            jsonModeDisabled = true
            brainLog.notice(
              "json_mode rejected by \(self.provider.rawValue, privacy: .public); retrying without json_mode"
            )
            let fallbackReq = try api.plan(
              model: model, system: system, data: data, image: image, outputLimit: limit,
              options: adapted.options, jsonMode: false)
            try validate()
            response = try await transport.send(fallbackReq, hasImage: image != nil)
          }
          try validate()
          if adapted.options.fast { usage.receivedSpeed(ReportedSpeed(provider, response)) }
          let replyText: String
          do {
            replyText = try api.reply(response)
          } catch Stop.providerIncomplete where tandemFastPath && incompleteRetries < 1 {
            incompleteRetries += 1
            let status = (response["status"] as? String) ?? "unknown"
            brainLog.notice(
              "provider incomplete on \(self.provider.rawValue, privacy: .public) status=\(status, privacy: .public); retrying once"
            )
            let compactSystem =
              system
              + " Return ONE concise valid JSON instruction immediately without long reasoning."
            let retryOptions =
              taskOptions.effort == .automatic
              ? (adapted.options.escalatedEffort(tier: 1).map { adapted.options.withEffort($0) }
                ?? adapted.options)
              : adapted.options
            let retryReq = try api.plan(
              model: model, system: compactSystem, data: data, image: image, outputLimit: limit,
              options: retryOptions, jsonMode: tandemFastPath && !jsonModeDisabled)
            try validate()
            usage.submittedPlan(image: image != nil, fast: retryOptions.fast)
            response = try await transport.send(retryReq, hasImage: image != nil)
            try validate()
            replyText = try api.reply(response)
          }
          let resolvedReply = Self.resolveCompactControlReply(
            Self.extractSingleJSONObject(replyText, requiredKey: "op"), index: activeCompactIndex)
          _ = try policy.call("supply", encode(resolvedReply))
        }
      case "memory":
        guard maySave() else { throw Stop.cancelled }
        return try await saveMemory(event)
      case "step", "display", "complete", "result":
        guard let reply = event as? [String: String] else { throw Stop.bridge }
        if reply["type"] == "result", let status = reply["status"] {
          let detail = reply["detail"] ?? "none"
          brainLog.notice(
            "policy halt: status=\(status, privacy: .public) detail=\(detail, privacy: .public)")
        }
        return reply
      default: throw Stop.bridge
      }
    }
  }
}

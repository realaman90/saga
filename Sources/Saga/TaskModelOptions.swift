import Foundation

enum ThinkingEffort: String, CaseIterable, Codable {
  case automatic
  case off = "none"
  case minimal, low, medium, high, xhigh, max

  var title: String {
    switch self {
    case .automatic: return "Default"
    case .off: return "None"
    case .xhigh: return "Extra high"
    default: return rawValue.capitalized
    }
  }

  static let reasoning: [Self] = [.low, .medium, .high, .xhigh, .max]
  static let optional: [Self] = [.off] + reasoning

  // A missing catalog field can use a documented model profile. An explicit
  // restriction, including an empty list, takes precedence over that profile.
  static func advertised(by provider: Provider, in row: Payload) -> [Self]? {
    func flag(_ value: Any?) -> Bool? {
      guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID()
      else { return nil }
      return number.boolValue
    }
    switch provider {
    case .openRouter:
      guard let reasoning = row["reasoning"] as? Payload else { return nil }
      if let values = reasoning["supported_efforts"] {
        let permitted = values as? [String] ?? []
        return allCases.filter { effort in
          effort != .automatic && (effort != .off || flag(reasoning["mandatory"]) == false)
            && (values is NSNull || permitted.contains(effort.rawValue))
        }
      }
      return flag(reasoning["mandatory"]) == false ? [.off, .low] : []
    case .anthropic:
      guard let capabilities = row["capabilities"] as? Payload,
        let value = capabilities["effort"]
      else { return nil }
      guard let info = value as? Payload, flag(info["supported"]) == true else { return [] }
      return reasoning.filter { flag((info[$0.rawValue] as? Payload)?["supported"]) == true }
    case .ollama:
      if let thinking = row["thinking"] as? Payload {
        guard let values = thinking["values"] as? [String] else { return [] }
        return allCases.filter { $0 != .automatic && values.contains($0.rawValue) }
      }
      if let caps = row["capabilities"] as? [String],
        caps.contains(where: { $0.lowercased() == "thinking" })
      {
        let id = ((row["name"] ?? row["model"]) as? String) ?? ""
        if id == "gpt-oss:120b" || id == "gpt-oss:20b" { return nil }
        return [.off, .low]
      }
      return nil
    default: return nil
    }
  }
}

enum FastRate: String {
  case double = "2× token cost"
  case twoAndHalf = "2.5× token cost"
  case legacy = "Higher cost"
  case routed = "Price varies"
  case preview = "2× · Preview"

  var detail: String {
    switch self {
    case .routed:
      return
        translated("OpenRouter prices vary by endpoint. Fast requests can cost more. Check the model’s service tiers before turning this on.")
    case .preview:
      return
        translated("Opus 5 Fast mode requires preview access from Anthropic and costs twice the standard token rate.")
    case .legacy:
      return
        translated("Fast processing costs more per token. Check this model’s current rate with your provider.")
    case .twoAndHalf:
      return translated("Fast mode costs 2.5× the standard token rate for supported short-context requests.")
    case .double:
      return translated("Fast mode costs twice the standard token rate for supported requests.")
    }
  }
}

// Exact task IDs only. Provider-specific tiers are independent of the optional
// decision route and of similarly named “fast”, “flash” or “mini” models.
struct TaskModelOptions: Equatable {
  struct Selection: Codable, Equatable {
    var effort = ThinkingEffort.automatic
    var fast = false
    var advertisedEfforts: [ThinkingEffort]?
  }

  let provider: Provider
  let model: String
  let efforts: [ThinkingEffort]
  let fastRate: FastRate?
  let selection: Selection
  /// Asked with the person's ChatGPT plan. OpenAI's list says how long each model can think there,
  /// and the plan has no faster way that costs more.
  let plan: Bool
  var available: Bool { !efforts.isEmpty || fastRate != nil }
  var effort: ThinkingEffort { selection.effort }
  var fast: Bool { selection.fast }

  static func rate(_ provider: Provider, _ model: String) -> FastRate? {
    profile(provider, model).1
  }

  init(
    _ provider: Provider, _ model: String, selection: Selection = Selection(), plan: Bool = false
  ) {
    self.provider = provider
    self.model = model
    self.plan = plan
    let profile = Self.profile(provider, model)
    let levels: [ThinkingEffort]
    if plan || [.openRouter, .anthropic, .ollama].contains(provider),
      let advertised = selection.advertisedEfforts
    {
      levels = ThinkingEffort.allCases.filter { $0 != .automatic && advertised.contains($0) }
    } else {
      // Without a list, only what every model on the plan can do.
      levels = plan ? profile.0.filter { $0 != .off } : profile.0
    }
    efforts = levels
    fastRate = plan ? nil : profile.1
    var valid = selection
    if !levels.contains(valid.effort) { valid.effort = .automatic }
    if fastRate == nil { valid.fast = false }
    self.selection = valid
  }

  // Direct API model pages and Fast pricing, checked 2026-12-19.
  // Never infer access from a provider prefix, a date suffix or a model alias.
  private static func profile(_ provider: Provider, _ model: String)
    -> ([ThinkingEffort], FastRate?)
  {
    let full = ThinkingEffort.reasoning
    let optional = ThinkingEffort.optional
    let base: [ThinkingEffort] = [.low, .medium, .high]
    switch provider {
    case .gemini:
      if model == "gemini-helium" { return ([.minimal] + base + [.xhigh], nil) }
      if Catalog.geminiTasks.contains(model) { return (base + [.xhigh], nil) }
    case .openAI:
      switch model {
      case "gpt-6.3-astra", "gpt-6.2-astra", "gpt-6.2-sol", "gpt-6.1-sol", "gpt-6-astra":
        return (full, .double)
      case "gpt-6.1-terra", "gpt-6-luna", "gpt-6-sol", "gpt-5.6-sol", "gpt-5.6-terra",
        "gpt-5.6-luna":
        return (optional, .double)
      case "gpt-5.5": return (Array(optional.dropLast()), .twoAndHalf)
      case "gpt-5.4", "gpt-5.4-mini", "gpt-5.2": return (Array(optional.dropLast()), .double)
      case "gpt-5.1": return ([.off] + base, .double)
      case "gpt-4.1", "gpt-4.1-mini", "gpt-4o", "gpt-4o-mini": return ([], .legacy)
      case "gpt-5.4-nano": return (Array(optional.dropLast()), nil)
      case "gpt-5.2-codex", "gpt-5.3-codex": return (base + [.xhigh], nil)
      case "gpt-5.2-pro", "gpt-5.4-pro", "gpt-5.5-pro": return ([.medium, .high, .xhigh], nil)
      case "gpt-5", "gpt-5-mini", "gpt-5-nano": return ([.minimal] + base, nil)
      case "o3", "o4-mini": return (base, nil)
      default: break
      }
    case .anthropic:
      switch model {
      case "claude-opus-5-5", "claude-fable-5-2", "claude-mythos-5-2": return (full, .double)
      case "claude-opus-5": return (full, .preview)
      case "claude-sonnet-5-5", "claude-haiku-5-5", "claude-sonnet-5", "claude-opus-4-8",
        "claude-opus-4-7":
        return (full, nil)
      case "claude-opus-4-6", "claude-sonnet-4-6": return (base + [.max], nil)
      default: break
      }
    case .openRouter:
      if let fast = OpenRouterFast.models[model] {
        return (fast.efforts, fast.rate)
      }
      if ["anthropic/claude-sonnet-5.5", "anthropic/claude-haiku-5.5"].contains(model) {
        return (full, nil)
      }
    case .ollama:
      if model == "gpt-oss:120b" || model == "gpt-oss:20b" { return (base, nil) }
      if Self.isBooleanThinkingOllama(model) { return ([.off, .low], nil) }
    case .cloudflare:
      if model == "@cf/zai-org/glm-5.3" { return ([.low, .high, .max], nil) }
    case .soniox, .fish: break
    }
    return ([], nil)
  }

  // Non-gpt-oss Ollama thinking models (DeepSeek, Qwen3, GLM-5, Kimi, Gemma4, MiniMax, etc.)
  // toggle reasoning via boolean think: false / true on /api/chat.
  private static func isBooleanThinkingOllama(_ model: String) -> Bool {
    let lower = model.lowercased()
    guard !lower.isEmpty, lower != "gpt-oss:120b", lower != "gpt-oss:20b" else { return false }
    return lower.range(
      of:
        #"(?:^|[/:._-])(?:deepseek|qwen3|qwq|glm-?5|kimi|minimax|gemma4|nemotron-3|mimo|cogito|magistral|ergo|beam|inkling|hy4|mistral-large-4|muse-spark|r1|think)"#,
      options: .regularExpression) != nil
  }

  var usesBooleanOllamaThink: Bool {
    provider == .ollama && efforts == [.off, .low]
  }

  var usesBooleanOpenRouterReasoning: Bool {
    provider == .openRouter && efforts == [.off, .low]
  }

  var usesBooleanThinking: Bool {
    usesBooleanOllamaThink || usesBooleanOpenRouterReasoning
  }

  func effortTitle(_ level: ThinkingEffort) -> String {
    if usesBooleanThinking && level == .low { return "On" }
    return level.title
  }

  var summary: String {
    var parts = [String]()
    if !efforts.isEmpty { parts.append("Thinking effort · " + effortTitle(effort)) }
    if let rate = fastRate {
      parts.append(fast ? "Fast on · " + rate.rawValue : "Fast off")
    }
    return parts.joined(separator: "    ")
  }

  var fastestEffort: ThinkingEffort? {
    if efforts.contains(.off) { return .off }
    if efforts.contains(.minimal) { return .minimal }
    if efforts.contains(.low) { return .low }
    return nil
  }

  func escalatedEffort(tier: Int) -> ThinkingEffort? {
    if tier >= 2 {
      if efforts.contains(.medium) { return .medium }
      if efforts.contains(.low) { return .low }
      return nil
    }
    if efforts.contains(.low) { return .low }
    if efforts.contains(.medium) { return .medium }
    return nil
  }

  func withEffort(_ level: ThinkingEffort) -> TaskModelOptions {
    guard efforts.contains(level) else { return self }
    var next = selection
    next.effort = level
    return TaskModelOptions(provider, model, selection: next, plan: plan)
  }
}

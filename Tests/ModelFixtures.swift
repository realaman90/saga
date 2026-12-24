// Sample IDs exercise transports. These are never used by the app's model picker.
extension Provider {
  var examples: [String] {
    switch self {
    case .soniox, .fish: return []
    case .gemini: return Catalog.geminiTasks
    case .openAI: return ["gpt-6.2-sol", "gpt-5.4-mini", "gpt-5.4"]
    case .anthropic: return ["claude-sonnet-5-5", "claude-opus-5-5"]
    case .ollama: return ["deepseek-v4.1-flash:1214", "deepseek-v4.1-flash"]
    case .cloudflare: return ["@cf/meta/llama-3.3-70b-instruct-fp8-fast"]
    case .openRouter:
      return [
        "openai/gpt-6.2-sol", "anthropic/claude-sonnet-5.5",
        "anthropic/claude-opus-5.5", "deepseek/deepseek-v4.1-flash-1214",
      ]
    }
  }

}
extension QuickRoute {
  var examples: [String] {
    switch self {
    case .off: return []
    case .gemini: return Catalog.geminiDecisions
    case .openAI: return ["gpt-6-luna"]
    case .cloudflare:
      return ["@cf/cloudflare/clef-flash", "@cf/cloudflare/clef", "@cf/cloudflare/clef-2"]
    case .ollama: return ["clef-2:35b-a3b", "clef:27b"]
    case .openRouter:
      return [
        "cloudflare/clef-2", "cloudflare/clef", "typesafe/jev-1.16", "google/gemini-decision-2",
      ]
    }
  }
}

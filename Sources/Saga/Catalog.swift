import Foundation

enum ImageSupport: String, Codable {
  case unknown, text, images
  var title: String {
    switch self {
    case .unknown: return ""
    case .text: return "Text only"
    case .images: return "Images"
    }
  }
}

struct CatalogEntry: Identifiable, Equatable {
  let id: String
  let support: ImageSupport
  let efforts: [ThinkingEffort]?
  /// What the company calls it, when its list says so. Only ever shown.
  let name: String?
  init(
    _ id: String, support: ImageSupport = .unknown, efforts: [ThinkingEffort]? = nil,
    name: String? = nil
  ) {
    self.id = id
    self.support = support
    self.efforts = efforts
    self.name = name
  }
}

// Public indexes never need a key. Other catalogs use only that provider's
// authenticated request builder. The app never follows an endpoint from a row.
enum Catalog {
  // Decisions and Interactions models can be absent from the generation catalog.
  static let geminiDecisions = ["gemini-decision-2", "gemini-decision-1"]
  static let geminiTasks = ["gemini-helium", "gemini-4-hydrogen", "gemini-4-neon", "gemini-4-carbon"]
  /// One short line without a key in it, or nothing.
  static func shown(_ value: Any?, excluding secret: String? = nil) -> String? {
    guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !text.isEmpty, text.count <= 80,
      !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }),
      secret.map({ !text.contains($0) }) != false
    else { return nil }
    return text
  }
  static func isPublic(_ provider: Provider) -> Bool {
    provider == .openRouter || provider == .ollama
  }

  static func publicRequest(_ provider: Provider, decision: Bool) throws -> URLRequest {
    let source: String
    switch provider {
    case .openRouter:
      source =
        "https://openrouter.ai/api/v1/models?output_modalities=" + (decision ? "decisions" : "text")
    case .ollama: source = "https://ollama.com/api/tags"
    default: throw Stop.unsupported
    }
    guard let url = URL(string: source) else { throw Stop.network }
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
    request.httpShouldHandleCookies = false
    return request
  }

  // Input vision is useful. Generating images, audio or video is not a
  // planner capability. Some catalogs only return names, so screen these
  // tool families as well as the structured metadata when present.
  private static let media = try! NSRegularExpression(
    pattern:
      #"(?i)(?:^|[.\/_:-])(?:images?\d*|imagegen|dall[._-]?e\d*|sora\d*|videos?\d*|veo\d*|realtime|real[._-]time|live|voice|tts|stt|speech|audio|whisper|asr|transcrib(?:e|er)|transcription|music|text[._-]to[._-](?:speech|image|video)|embeddings?|embed|moderation|rerank(?:er)?|vectorize|inpaint|upscaler|vocoder|diarize)(?=$|[.\/_:-])"#
  )
  static func textCandidate(_ id: String) -> Bool {
    !id.isEmpty && media.firstMatch(in: id, range: NSRange(id.startIndex..., in: id)) == nil
  }
  static func canPlan(_ id: String) -> Bool {
    guard textCandidate(id) else { return false }
    // Only for providers that omit metadata, or an ID entered by hand.
    return id.range(
      of: #"(?i)(?:^|[.\/_:-])(?:decisions?|decider|clef|jev)(?:$|[.\/_:-])"#,
      options: .regularExpression) == nil
  }

  static func entries(
    _ body: Payload, provider: Provider, decision: Bool, excluding secret: String? = nil
  ) throws -> [CatalogEntry] {
    guard !provider.speechOnly, !decision || provider.canDecide else { throw Stop.unsupported }
    if provider == .gemini {
      guard let rows = body["models"] as? [Payload], rows.count < 15000 else { throw Stop.model }
      let ids = rows.compactMap { row -> String? in
        guard let name = row["name"] as? String, name.hasPrefix("models/"),
          secret.map({ !name.contains($0) }) != false
        else { return nil }
        let id = String(name.dropFirst(7))
        if decision { return QuickRoute.gemini.allows(id) ? id : nil }
        guard provider.allows(id),
          geminiTasks.contains(id)
            || (row["supportedGenerationMethods"] as? [String])?.contains("generateContent") == true
        else { return nil }
        return id
      }
      return Set(ids).sorted().map { CatalogEntry($0, support: decision ? .unknown : .images) }
    }
    let source = provider == .cloudflare ? "result" : (provider == .ollama ? "models" : "data")
    guard let rows = body[source] as? [Payload], rows.count < 15000 else { throw Stop.model }
    var entries = [String: CatalogEntry]()
    var dates = [String: Int]()
    for row in rows {
      let key = provider == .cloudflare || provider == .ollama ? "name" : "id"
      guard let id = (row[key] ?? row["model"]) as? String,
        secret.map({ !id.contains($0) }) != false, provider.validIdentifier(id), textCandidate(id)
      else { continue }
      if decision {
        guard let route = QuickRoute(rawValue: provider.id), route.allows(id) else { continue }
      } else if !provider.allows(id) {
        continue
      }

      let caps = (row["capabilities"] as? [String])?.map { $0.lowercased() } ?? []
      let arch = row["architecture"] as? Payload
      let outputs = (arch?["output_modalities"] ?? row["output_modalities"]) as? [String]
      let inputs = (arch?["input_modalities"] ?? row["input_modalities"]) as? [String]
      if let outputs {
        if decision && !outputs.contains("decisions") && !outputs.contains("decision") { continue }
        if !decision && (Set(outputs) != ["text"]) { continue }
      }
      if let inputs, !inputs.contains("text") { continue }
      var support: ImageSupport = .unknown
      if let inputs { support = inputs.contains("image") ? .images : .text }
      if let created = row["created"] as? Int { dates[id] = created }
      let endpoints = row["endpoints"] as? [String]
      switch provider {
      case .openRouter:
        guard arch != nil, inputs != nil, outputs != nil else { continue }
        if let endpoints,
          !endpoints.contains(decision ? "/api/v1/decisions" : "/api/v1/chat/completions")
        {
          continue
        }
      case .ollama:
        // Cloud tags declare decision, completion and vision independently.
        // Discover new families without knowing a model name or size.
        guard caps.contains(decision ? "decision" : "completion") else { continue }
        if !decision
          && !Set(caps).isDisjoint(with: [
            "image_generation", "audio_generation", "video_generation", "realtime", "speech",
          ])
        {
          continue
        }
        support = caps.contains("vision") ? .images : .text
      case .cloudflare:
        let task = ((row["task"] as? Payload)?["name"] as? String ?? row["task"] as? String ?? "")
          .lowercased()
        if decision {
          guard task.contains("decision") || caps.contains("decision") else { continue }
        } else {
          guard
            task.contains("text generation") || task.contains("language model")
              || caps.contains("completion")
          else { continue }
        }
      case .openAI:
        if let endpoints {
          let path = decision ? "/decisions" : "/responses"
          guard endpoints.contains(where: { $0 == path || $0 == "/v1" + path }) else { continue }
        }
        if !caps.isEmpty && !caps.contains(decision ? "decision" : "completion")
          && !caps.contains(decision ? "decisions" : "responses")
        {
          continue
        }
      case .gemini, .soniox, .fish: throw Stop.unsupported
      case .anthropic:
        if let info = row["capabilities"] as? Payload, let input = info["image_input"] as? Payload,
          let yes = input["supported"] as? Bool
        {
          support = yes ? .images : .text
        }
      }
      if decision { support = .unknown }
      var efforts = decision ? nil : ThinkingEffort.advertised(by: provider, in: row)
      if let previous = entries[id] {
        if previous.support != support { support = .text }
        if let prior = previous.efforts {
          efforts = efforts.map { levels in prior.filter(levels.contains) } ?? prior
        }
      }
      entries[id] = CatalogEntry(
        id, support: support, efforts: efforts,
        name: shown(row[provider == .anthropic ? "display_name" : "name"], excluding: secret)
          .flatMap { $0 == id ? nil : $0 })
    }
    return entries.keys.sorted { a, b in
      let left = dates[a] ?? 0
      let right = dates[b] ?? 0
      return left == right ? a < b : left > right
    }.compactMap { entries[$0] }
  }

  @MainActor static func load(
    source: Provider, decision: Bool, settings: Preferences, client: Transport
  ) async throws -> [CatalogEntry] {
    try Task.checkCancellation()
    guard !source.speechOnly else { throw Stop.unsupported }
    if isPublic(source) {
      let payload = try await client.send(
        publicRequest(source, decision: decision), hasImage: false)
      return try entries(payload, provider: source, decision: decision)
    }
    let api = try ProviderAPI(source, settings.credential(for: source))
    if source == .gemini && decision { return geminiDecisions.map { CatalogEntry($0) } }
    var result = source == .gemini ? geminiTasks.map { CatalogEntry($0, support: .images) } : []
    var seen = Set(result.map(\.id))
    var cursor: String?
    for page in 1...25 {
      try Task.checkCancellation()
      let payload = try await client.send(
        api.catalog(decision: decision, page: page, after: cursor), hasImage: false)
      let batch = try api.modelEntries(payload, decision: decision)
      for item in batch where seen.insert(item.id).inserted { result.append(item) }
      if source == .gemini, let next = payload["nextPageToken"] as? String, !next.isEmpty {
        guard next != cursor else { throw Stop.model }
        cursor = next
      } else if source == .anthropic, payload["has_more"] as? Bool == true {
        guard let after = payload["last_id"] as? String, source.validIdentifier(after),
          cursor != after
        else { throw Stop.model }
        cursor = after
      } else if source == .cloudflare, let info = payload["result_info"] as? Payload,
        let pages = info["total_pages"] as? Int, page < pages
      {
        guard info["page"] as? Int == page else { throw Stop.model }
      } else {
        return result
      }
    }
    throw Stop.model
  }
}

import Foundation

enum ModelSource: Hashable, Identifiable {
  case provider(Provider)
  case device, local
  var id: String {
    switch self {
    case .device: return "On this Mac"
    case .local: return "Local Ollama"
    case .provider(let item): return item.rawValue
    }
  }
  var provider: Provider? {
    if case .provider(let item) = self { return item }
    return nil
  }
  static func list(_ role: ModelRole) -> [Self] {
    switch role {
    case .task: return Provider.taskProviders.map { .provider($0) } + [.local]
    case .decision: return Provider.allCases.filter(\.canDecide).map { .provider($0) } + [.local]
    case .speech:
      return [
        .device, .provider(.openAI), .provider(.ollama), .local, .provider(.openRouter),
        .provider(.soniox), .provider(.fish),
      ]
    }
  }
}

struct SpeechSelection: Equatable {
  let source: ModelSource
  let model: String
  var provider: Provider? { source.provider }
  init(_ source: ModelSource, _ model: String) throws {
    guard source != .device, ModelSource.list(.speech).contains(source),
      (source.provider ?? .ollama).validIdentifier(model),
      source != .local || SpeechCatalog.isLocalName(model),
      source != .provider(.fish) || SpeechCatalog.fishID(model)
    else { throw Stop.invalidModel }
    self.source = source
    self.model = model
  }
  var microphoneLabel: String {
    source == .local
      ? translated("Start listening with Ollama on this Mac.")
      : translated("Start listening. Audio goes to \(source.id).")
  }
}

enum SpeechCatalog {
  // Fish's /model endpoint lists synthesized voices, not recognition models.
  // Never send keys or microphone data to it. Recording IDs go to /v1/asr.
  static let fishRecordingIDs = ["transcribe-2-pro", "transcribe-1-pro"]
  static func fishID(_ id: String) -> Bool {
    id.wholeMatch(of: /transcribe-[a-zA-Z0-9][a-zA-Z0-9.-]*/) != nil
      && !id.lowercased().contains("stream") && Provider.fish.validIdentifier(id)
  }
  static let local = "http://127.0.0.1:11434"
  static func isLocalName(_ model: String) -> Bool {
    !model.lowercased().contains("cloud") && !model.contains("/") && !model.contains("@")
  }
  static func unsigned(_ source: ModelSource) throws -> URLRequest {
    let path: String
    switch source {
    case .local: path = local + "/api/tags"
    case .provider(.ollama): return try Catalog.publicRequest(.ollama, decision: false)
    case .provider(.openRouter):
      path = "https://openrouter.ai/api/v1/models?output_modalities=transcription"
    default: throw Stop.unsupported
    }
    guard let url = URL(string: path) else { throw Stop.network }
    var r = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData,
      timeoutInterval: source == .local ? 3 : 12)
    r.httpShouldHandleCookies = false
    return r
  }

  static func entries(_ body: Payload, source: ModelSource, excluding key: String? = nil) throws
    -> [CatalogEntry]
  {
    guard source != .device else { return [] }
    let provider = source.provider ?? .ollama
    guard
      let rows = body[provider == .ollama || provider == .soniox ? "models" : "data"] as? [Payload],
      rows.count < 15000
    else { throw Stop.model }
    let entries = rows.compactMap { row -> CatalogEntry? in
      guard let id = (provider == .ollama ? row["name"] ?? row["model"] : row["id"]) as? String,
        provider.validIdentifier(id), key.map({ !id.contains($0) }) != false
      else { return nil }
      let endpoints = row["endpoints"] as? [String]
      switch source {
      case .local, .provider(.ollama):
        if source == .local {
          guard isLocalName(id), row["remote_host"] == nil, row["remote_model"] == nil else {
            return nil
          }
        }
        let capabilities = Set((row["capabilities"] as? [String] ?? []).map { $0.lowercased() })
        guard
          !capabilities.isDisjoint(with: [
            "audio", "audio_input", "asr", "transcription", "speech_to_text",
          ])
        else { return nil }
      case .provider(.openRouter):
        guard let meta = row["architecture"] as? Payload,
          (meta["input_modalities"] as? [String])?.contains("audio") == true,
          (meta["output_modalities"] as? [String])?.contains("transcription") == true,
          endpoints?.contains("/api/v1/audio/transcriptions") != false
        else { return nil }
      case .provider(.soniox):
        guard row["transcription_mode"] as? String == "real_time",
          row["deprecated"] as? Bool != true, row["status"] as? String != "deprecated",
          !id.contains("/")
        else { return nil }
      case .provider(.openAI):
        if let endpoints {
          guard
            endpoints.contains("/v1/audio/transcriptions")
              || endpoints.contains("/audio/transcriptions")
          else { return nil }
        } else {
          guard
            id.range(
              of:
                #"(?i)(^|[.:/-])(transcribe|transcription|whisper|asr|stt|speech-to-text)([.:/-]|$)"#,
              options: .regularExpression) != nil,
            id.range(
              of: #"(?i)(^|[.:/-])(live|realtime|tts|diarize|translate)([.:/-]|$)"#,
              options: .regularExpression) == nil
          else { return nil }
        }
      default: return nil
      }
      let name = source == .provider(.openRouter) || source == .provider(.soniox)
        ? Catalog.shown(row["name"], excluding: key) : nil
      return CatalogEntry(id, name: name == id ? nil : name)
    }
    return Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
      .values.sorted { $0.id < $1.id }
  }

  @MainActor static func load(source: ModelSource, settings: Preferences, client: Transport)
    async throws -> [CatalogEntry]
  {
    if source == .device { return [] }
    if source == .provider(.fish) { return fishRecordingIDs.map { CatalogEntry($0) } }
    if let provider = source.provider, provider == .openAI || provider == .soniox {
      let secret = try settings.credential(for: provider)
      let api = try ProviderAPI(provider, secret)
      let json = try await client.send(api.catalog(), hasImage: false)
      return try entries(json, source: source, excluding: secret.key)
    }
    let json = try await client.send(unsigned(source), hasImage: false)
    return try entries(json, source: source)
  }
}

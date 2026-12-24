import Foundation

/// The lists of models, as each company or Ollama gives them, and which one Saga starts with.
@MainActor final class ModelShelf: ObservableObject {
  struct Spot: Hashable {
    let role: ModelRole
    let helper: Helper
  }
  enum State: Equatable {
    case loading
    case ready([CatalogEntry])
    case failed(Trouble)
  }
  enum Trouble: Equatable { case key, offline, noOllama }
  typealias Fetch = @MainActor (Spot, Transport) async throws -> [CatalogEntry]
  /// What a company says about a key. `untold`: it only shows with the first question.
  enum KeyAnswer: Equatable { case good, refused, offline, untold }
  /// False when the company has nothing that asks for the key without costing anything.
  typealias Probe = @MainActor (Provider, Credential, Transport) async throws -> Bool

  @Published private(set) var lists = [Spot: State]()
  private let settings: Preferences
  private let fetch: Fetch
  private let probe: Probe
  private var work = [Spot: (id: UUID, task: Task<[CatalogEntry]?, Never>)]()

  init(_ settings: Preferences, fetch: Fetch? = nil, probe: Probe? = nil) {
    self.settings = settings
    self.probe =
      probe ?? { provider, credential, client in
        guard let request = try ProviderAPI(provider, credential).keyCheck() else { return false }
        _ = try await client.send(request, hasImage: false)
        return true
      }
    self.fetch =
      fetch ?? { spot, client in
        switch (spot.role, spot.helper) {
        case (.speech, let helper):
          return try await SpeechCatalog.load(
            source: helper.source, settings: settings, client: client)
        case (let role, .local):
          return try await LocalOllama.load(decision: role == .decision, client: client)
        case (let role, .company(let provider)):
          return try await Catalog.load(
            source: provider, decision: role == .decision, settings: settings, client: client)
        case (.task, .chatGPT): return try await ChatGPTPlan.shared.models()
        default: throw Stop.unsupported
        }
      }
  }

  /// Asked before a key is kept, so a wrong one never takes the place of a good one.
  func ask(_ provider: Provider, about credential: Credential) async -> KeyAnswer {
    let network = Network()
    defer { network.cancel() }
    do {
      return try await probe(provider, credential, network) ? .good : .untold
    } catch let stop as Stop {
      switch stop {
      // Google answers a wrong key with "bad request", Cloudflare a wrong account with "not found".
      case .keyUnavailable, .providerRejected, .invalidModel: return .refused
      // Only a key they know can be out of money or too busy.
      case .paymentRequired, .rateLimit: return .good
      default: return .offline
      }
    } catch { return .offline }
  }

  func rows(_ role: ModelRole, _ helper: Helper) -> [CatalogEntry] {
    if case .ready(let rows) = lists[Spot(role: role, helper: helper)] { return rows }
    return []
  }
  func trouble(_ role: ModelRole, _ helper: Helper) -> Trouble? {
    if case .failed(let trouble) = lists[Spot(role: role, helper: helper)] { return trouble }
    return nil
  }
  func isLoading(_ role: ModelRole, _ helper: Helper) -> Bool {
    lists[Spot(role: role, helper: helper)] == .loading
  }

  /// OpenRouter and Ollama show their lists to everyone. The others want a key first.
  func canLook(_ helper: Helper) -> Bool {
    switch helper {
    case .mac, .plan: false
    case .local: true
    // Whether somebody is signed in is asked before this.
    case .chatGPT: settings.chatGPTPlans
    case .company(let provider):
      settings.connected.contains(provider) || Catalog.isPublic(provider)
    }
  }

  @discardableResult
  func load(_ role: ModelRole, _ helper: Helper, again: Bool = false) async -> [CatalogEntry]? {
    let spot = Spot(role: role, helper: helper)
    guard canLook(helper) else {
      forget(spot)
      return nil
    }
    if !again {
      if case .ready(let rows) = lists[spot] { return rows }
      if let running = work[spot] { return await running.task.value }
    }
    work[spot]?.task.cancel()
    // Looking again shouldn't make a list that is already there disappear for a moment.
    if case .ready = lists[spot] {} else { lists[spot] = .loading }
    let id = UUID()
    let task = Task { @MainActor [weak self] () -> [CatalogEntry]? in
      let network = Network()
      defer { network.cancel() }
      do {
        guard let self else { return nil }
        let rows = try await self.fetch(spot, network)
        guard !Task.isCancelled, self.work[spot]?.id == id else { return nil }
        self.lists[spot] = .ready(rows)
        self.work[spot] = nil
        return rows
      } catch {
        guard let self, !Task.isCancelled, self.work[spot]?.id == id else { return nil }
        self.lists[spot] = .failed(
          helper == .local ? .noOllama : (error as? Stop) == .keyUnavailable ? .key : .offline)
        self.work[spot] = nil
        return nil
      }
    }
    work[spot] = (id, task)
    return await task.value
  }

  private func forget(_ spot: Spot) {
    work[spot]?.task.cancel()
    work[spot] = nil
    lists[spot] = nil
  }
  /// A key was saved or removed. What it could see before says nothing any more.
  func forget(_ provider: Provider) { forget(.company(provider)) }
  func forget(_ helper: Helper) {
    for spot in Set(lists.keys).union(work.keys) where spot.helper == helper { forget(spot) }
  }
  func close() {
    for spot in work.keys { work[spot]?.task.cancel() }
    work.removeAll()
    lists = lists.filter { $0.value != .loading }
  }

  /// The list is there, and this one isn't in it.
  func misses(_ id: String, _ role: ModelRole, _ helper: Helper) -> Bool {
    guard case .ready(let rows) = lists[Spot(role: role, helper: helper)] else { return false }
    return !rows.contains { Self.same($0.id, id) }
  }
  /// Ollama calls the same model "name" and "name:latest".
  static func same(_ a: String, _ b: String) -> Bool {
    a == b || a == b + ":latest" || b == a + ":latest"
  }

  // MARK: Which one to start with

  static func isClef(_ id: String) -> Bool {
    let last = id.split(separator: "/").last.map(String.init) ?? id
    return last == "clef" || last.hasPrefix("clef-") || last.hasPrefix("clef:")
  }

  /// Models that finished Saga's own trials, or the only one the app knows
  /// for that job. Nobody else gets one picked: a list's first name can be the dearest one on it.
  static func starters(_ role: ModelRole, _ helper: Helper) -> [String] {
    switch (role, helper) {
    case (.task, .company(.openAI)): ["gpt-6.1-terra"]
    case (.task, .chatGPT): ["gpt-6.1-terra", "gpt-6-luna"]
    case (.task, .company(.gemini)): ["gemini-helium"]
    case (.task, .company(.ollama)): ["gemma4:31b"]
    case (.decision, .company(.openAI)): ["gpt-6-luna"]
    case (.decision, .company(.gemini)): ["gemini-decision-2"]
    case (.decision, .company(.ollama)): ["clef:27b", "clef-2:35b-a3b"]
    case (.speech, .company(.openAI)): ["gpt-transcribe"]
    case (.speech, .company(.soniox)): ["stt-rt-v6"]
    case (.speech, .company(.fish)): ["transcribe-2-pro"]
    default: []
    }
  }

  /// The model used with this company last time, while it's still there.
  func last(_ role: ModelRole, _ helper: Helper) -> String? {
    let id: String
    switch (role, helper) {
    case (.task, .local): id = settings.localTaskModel
    case (.task, .chatGPT): id = settings.chatGPTModel
    case (.task, .company(let provider)): id = settings.models[provider] ?? ""
    case (.decision, .local): id = settings.localDecisionModel
    case (.decision, .company(let provider)):
      id = QuickRoute(rawValue: provider.id).flatMap { settings.decisions[$0] } ?? ""
    case (.speech, let helper):
      id = settings.speech?.source == helper.source ? settings.speech?.model ?? "" : ""
    default: id = ""
    }
    return id.isEmpty ? nil : id
  }

  func start(_ role: ModelRole, _ helper: Helper) -> CatalogEntry? {
    let rows = rows(role, helper)
    if let last = last(role, helper) {
      if let row = rows.first(where: { Self.same($0.id, last) }) { return row }
      // A list that couldn't be loaded, or a name typed by hand, is no reason to switch. A ChatGPT
      // plan lists all it has, so with another account a model can really be gone.
      if helper != .chatGPT || rows.isEmpty { return CatalogEntry(last) }
    }
    for id in Self.starters(role, helper) {
      if let row = rows.first(where: { $0.id == id }) { return row }
    }
    if role == .decision, let clef = rows.first(where: { Self.isClef($0.id) }) { return clef }
    // What is on this Mac is free, and a list of one leaves nothing to choose.
    return helper == .local || rows.count == 1 ? rows.first : nil
  }
}

/// A name for people. Some companies send one with their list. The others send only an id, and then
/// the id is shown, because a made-up name could be wrong.
struct ModelName: Equatable {
  let title: String
  let maker: String?

  init(_ entry: CatalogEntry) {
    let parts = (entry.name ?? "").split(separator: ":", maxSplits: 1).map {
      $0.trimmingCharacters(in: .whitespaces)
    }
    if parts.count == 2, parts.allSatisfy({ !$0.isEmpty }), entry.id.contains("/") {
      maker = parts[0]
      title = parts[1]
    } else if let name = entry.name, !name.isEmpty {
      maker = nil
      title = name
    } else {
      maker = nil
      title = entry.id
    }
  }
}

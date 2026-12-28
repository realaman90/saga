import Combine
import CryptoKit
import Foundation
import Security

enum Provider: String, CaseIterable, Identifiable, Codable {
  case openAI = "OpenAI"
  case gemini = "Gemini"
  case anthropic = "Anthropic"
  case ollama = "Ollama"
  case cloudflare = "Cloudflare"
  case openRouter = "OpenRouter"
  case soniox = "Soniox"
  case fish = "Fish Audio"

  var speechOnly: Bool { self == .soniox || self == .fish }
  static var taskProviders: [Self] { allCases.filter { !$0.speechOnly } }

  var id: String { rawValue }
  var keyName: String { self == .cloudflare ? "API token" : "API key" }

  // Model IDs appear in preferences and can be displayed. Reject URLs,
  // account keys, whitespace and common accidental credential pastes.
  func validIdentifier(_ id: String) -> Bool {
    guard id.utf8.count <= 160,
      id.wholeMatch(of: /[@~A-Za-z0-9][A-Za-z0-9_.:@-]*(?:\/[A-Za-z0-9][A-Za-z0-9_.:@-]*)*/) != nil,
      !id.contains(".."), !id.contains("//"),
      id.range(
        of: #"(?i)(^|/)(?:sk[_-]|gh[pousr]_|akia|xox[bp]-|eyj|cfat_)|[A-Za-z0-9]{32,}"#,
        options: .regularExpression) == nil,
      !id.lowercased().hasSuffix(":batch")
    else { return false }
    if self == .openRouter {
      return id.contains("/") && !id.hasPrefix("openrouter/auto") && !id.hasPrefix("@")
    }
    if self == .cloudflare {
      return id.wholeMatch(of: /@[a-zA-Z0-9_-]+\/[a-zA-Z0-9_.-]+\/[a-zA-Z0-9_.:-]+/) != nil
    }
    return true
  }
  func allows(_ id: String) -> Bool {
    guard !speechOnly, validIdentifier(id), Catalog.canPlan(id) else { return false }
    if self == .gemini {
      return Catalog.geminiTasks.contains(id)
        || id.wholeMatch(of: /gemini-[23](?:[.][0-9]+)?-(?:pro|flash)(?:-lite)?(?:-preview)?/) != nil
    }
    return true
  }
  var canDecide: Bool { QuickRoute(rawValue: id) != nil }
}

enum QuickRoute: String, CaseIterable, Identifiable {
  case off = "Off"
  case openAI = "OpenAI"
  case gemini = "Gemini"
  case ollama = "Ollama"
  case cloudflare = "Cloudflare"
  case openRouter = "OpenRouter"
  var id: String { rawValue }
  var provider: Provider? { Provider(rawValue: rawValue) }
  func allows(_ model: String) -> Bool {
    guard let source = provider, source.validIdentifier(model) else { return false }
    // /v1/models lists account access, not Decisions support. Keep the picker,
    // restored preferences and /v1/decisions requests on the same exact IDs.
    // https://developers.openai.com/api/docs/guides/decisions (2026-12-19)
    if self == .openAI { return model == "gpt-6-luna" }
    if self == .gemini { return Catalog.geminiDecisions.contains(model) }
    return self != .cloudflare || model.hasPrefix("@cf/")
  }
}

struct Credential: Codable, CustomStringConvertible, CustomDebugStringConvertible {
  let key: String
  let account: String
  var description: String { "<private>" }
  var debugDescription: String { description }

  init(_ value: String, account: String = "", for provider: Provider) throws {
    let secret = value.trimmingCharacters(in: .whitespacesAndNewlines)
    let id = account.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (8...4096).contains(secret.utf8.count),
      secret.utf8.allSatisfy({ (33...126).contains($0) }),
      provider != .cloudflare || id.wholeMatch(of: /[0-9A-Fa-f]{32}/) != nil
    else { throw Stop.keyUnavailable }
    key = secret
    self.account = provider == .cloudflare ? id.lowercased() : ""
  }
}

protocol CredentialStore {
  func read(_ provider: Provider) throws -> Credential
  func write(_ value: Credential, for provider: Provider) throws
  func remove(_ provider: Provider) throws
}

struct Keychain: CredentialStore {
  private func query(_ provider: Provider) -> [CFString: Any] {
    RealData.openingKeys()
    return [
      kSecClass: kSecClassGenericPassword, kSecAttrService: "com.realaman90.saga.credentials",
      kSecAttrAccount: provider.rawValue, kSecAttrSynchronizable: false,
    ]
  }
  func read(_ provider: Provider) throws -> Credential {
    var options = query(provider)
    options[kSecReturnData] = true
    options[kSecMatchLimit] = kSecMatchLimitOne
    var item: CFTypeRef?
    guard SecItemCopyMatching(options as CFDictionary, &item) == errSecSuccess,
      let data = item as? Data, let value = try? JSONDecoder().decode(Credential.self, from: data)
    else { throw Stop.keyUnavailable }
    return try Credential(value.key, account: value.account, for: provider)
  }
  func write(_ value: Credential, for provider: Provider) throws {
    var entry = query(provider)
    let payload: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(value)]
    var status = SecItemUpdate(entry as CFDictionary, payload as CFDictionary)
    if status == errSecItemNotFound {
      entry[kSecAttrLabel] = "Saga · " + provider.rawValue
      entry.merge(payload) { _, rhs in rhs }
      status = SecItemAdd(entry as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw Stop.keyUnavailable }
  }
  func remove(_ provider: Provider) throws {
    let result = SecItemDelete(query(provider) as CFDictionary)
    guard result == errSecSuccess || result == errSecItemNotFound else { throw Stop.keyUnavailable }
  }
}

enum SagaMode: String, CaseIterable {
  case standard = "Standard"
  case native = "Native Live"
}

enum LiveModel: String, CaseIterable {
  case duplex = "gemini-live-duplex-1"
  case openAI = "gpt-live-1.2"

  var provider: Provider { self == .duplex ? .gemini : .openAI }
  var title: String { self == .duplex ? "Gemini Live Duplex 1" : "OpenAI GPT-Live-1.2" }
  var textModel: String { self == .duplex ? "gemini-helium" : "gpt-6-luna" }
}

// Duplex accepts a smaller set of thinking levels than Gemini's text models.
enum DuplexEffort: String, CaseIterable {
  case low, medium, high

  var title: String {
    switch self {
    case .low: return translated("Low")
    case .medium: return translated("Medium")
    case .high: return translated("High")
    }
  }
  var detail: String {
    switch self {
    case .low: return "Prioritizes fast tool calls."
    case .medium: return "Balances speed and planning depth."
    case .high: return "Plans more deeply and may take longer or cost more."
    }
  }
}

@MainActor final class Preferences: ObservableObject {
  static let shared = Preferences()
  private let defaults: UserDefaults
  private let vault: CredentialStore
  @Published private(set) var mode: SagaMode
  @Published private(set) var useTaskForLive: Bool
  @Published private(set) var liveTextOnly: Bool
  @Published private(set) var liveUniversal: Bool
  @Published private(set) var liveModel: LiveModel
  @Published private(set) var duplexEffort: DuplexEffort
  @Published private(set) var active: Provider
  @Published private(set) var activated: Bool
  @Published private(set) var useLocalTask: Bool
  @Published private(set) var localTaskModel: String
  @Published private(set) var quick: QuickRoute
  @Published private(set) var decisions: [QuickRoute: String]
  @Published private(set) var useLocalDecision: Bool
  @Published private(set) var localDecisionModel: String
  // The person's own Claude plan. Kept apart from an Anthropic key, so either can go on its own.
  let claudePlans: Bool
  @Published private(set) var useClaudeTask: Bool
  @Published private(set) var claudeModel: ClaudeModel
  @Published private(set) var useClaudeDecision: Bool
  @Published private(set) var claudeDecisionModel: ClaudeModel
  // The person's own ChatGPT plan. Kept apart from an OpenAI key in the same way. It only thinks.
  let chatGPTPlans: Bool
  @Published private(set) var useChatGPTTask: Bool
  @Published private(set) var chatGPTModel: String
  /// Counts every change, so nothing goes on with old settings.
  private(set) var revision = 0
  /// Stays the same after a change that leaves the conversation as it was. Another brain hears what
  /// was said before, unless that was said to a model on this Mac and the next one is online. Another
  /// account, or a screen that is turned off, starts a new one.
  var talkRevision: Int { revision - settled }
  private var settled = 0
  @Published private(set) var connected: Set<Provider>
  @Published private(set) var models: [Provider: String]
  /// Saga may see the screen from the start. A no counts for every brain, until they turn it on.
  @Published private(set) var seesScreen: Bool
  private static let seesKey = "seesScreen"
  /// Whether pictures go to the brain in use: it has to be there, and able to look at them.
  var sharing: Bool { seesScreen && sharingStep == .ready }
  @Published private(set) var speech: SpeechSelection?
  @Published private(set) var imageSupport: ImageSupport
  @Published private(set) var taskOptions: TaskModelOptions
  @Published private(set) var latest: TaskUsage?
  @Published private(set) var memoryEnabled = false
  @Published private(set) var rememberTasks = false
  @Published private(set) var rememberStops = false
  @Published private(set) var rememberAsks = false
  /// Saga keeps the words that worked, so it needn't ask a model for them again. They stay here, so
  /// this doesn't wait for a yes as the memory that goes along with requests does.
  @Published private(set) var learnsWords: Bool
  @Published private(set) var invisibleOnShare: Bool
  /// A little character may come by itself, for example while Saga is busy for long.
  @Published private(set) var charactersCome: Bool
  @Published private(set) var passiveContextOptIn: Bool
  @Published private(set) var customExcludedBundleIDs: [String]
  @Published private(set) var excludedBundleIDs: [String]
  private static let tasksKey = "memory.completed.v1"
  private static let stopsKey = "memory.stopped.v1"
  private static let asksKey = "memory.asked.v1"
  private static let wordsKey = "memory.words.v1"
  private static let invisibleKey = "invisibleOnShare"
  private static let charactersKey = "charactersCome"
  private static let passiveContextKey = "context.passiveOptIn.v1"
  private static let excludedBundlesKey = "context.excludedBundleIDs.v1"
  let memory: MemoryStore
  private static let memoryKey = "memory.taskModel.v1"
  private var taskCount = 0

  func beginUsage() -> TaskUsage {
    taskCount += 1
    return TaskUsage(
      id: taskCount, provider: taskProvider, quick: taskDecision,
      localTask: isLocalTask, localDecision: isLocalDecision, claudeDecision: isClaudeDecision,
      chatGPTTask: isChatGPTTask)
  }

  func record(_ usage: TaskUsage) {
    guard usage.id == taskCount else { return }
    latest = usage
  }

  func finishUsage(
    after previous: Int?, phase: String, steps: Int, failure: Stop?, hint: AccessHint?,
    scrolls: StepCounts = .init(), buttons: StepCounts = .init()
  ) {
    guard latest?.id != previous else { return }
    latest?.finish(
      phase: phase, steps: steps, failure: failure, hint: hint, scrolls: scrolls, buttons: buttons)
  }

  init(
    defaults: UserDefaults = .standard, vault: CredentialStore = Keychain(),
    memory: MemoryStore = MemoryStore(), claudePlans: Bool = ClaudePlan.allowed,
    chatGPTPlans: Bool = ChatGPTPlan.allowed
  ) {
    self.memory = memory
    learnsWords = defaults.object(forKey: Self.wordsKey) as? Bool ?? true
    self.claudePlans = claudePlans
    self.chatGPTPlans = chatGPTPlans
    self.defaults = defaults
    self.vault = vault
    let storedClaude = ClaudeModel(rawValue: defaults.string(forKey: "model.claudePlan") ?? "")
    let claudeOn = claudePlans && defaults.bool(forKey: "task.claudePlan") && storedClaude != nil
    claudeModel = storedClaude ?? .sonnet
    useClaudeTask = claudeOn
    let storedClaudeDecision = ClaudeModel(
      rawValue: defaults.string(forKey: "decision.claudeModel") ?? "")
    let claudeDecisionOn =
      claudePlans && defaults.bool(forKey: "decision.claudePlan") && storedClaudeDecision != nil
    claudeDecisionModel = storedClaudeDecision ?? .haiku
    useClaudeDecision = claudeDecisionOn
    let storedChatGPT = defaults.string(forKey: "model." + Self.chatGPTScope) ?? ""
    let validChatGPT = Provider.openAI.allows(storedChatGPT) ? storedChatGPT : ""
    let chatGPTOn =
      !claudeOn && chatGPTPlans && defaults.bool(forKey: "task." + Self.chatGPTScope)
      && !validChatGPT.isEmpty
    chatGPTModel = validChatGPT
    useChatGPTTask = chatGPTOn
    let provider =
      claudeOn
      ? .anthropic
      : chatGPTOn
      ? .openAI
      : Provider(rawValue: defaults.string(forKey: "active") ?? "") ?? .openRouter
    let saved = Set(Provider.allCases.filter { defaults.bool(forKey: "saved." + $0.id) })
    let route = QuickRoute(rawValue: defaults.string(forKey: "quick") ?? "") ?? .off
    useTaskForLive = defaults.bool(forKey: "liveUseTask")
    liveTextOnly = defaults.bool(forKey: "liveTextOnly")
    // Auto-migrate legacy Standard UI mode (or fresh launch) to Universal Live.
    // Keep SagaMode.standard and selectMode(.standard) functional for unit tests.
    let storedMode = SagaMode(rawValue: defaults.string(forKey: "sagaMode") ?? "")
    if storedMode == nil || storedMode == .standard {
      mode = .native
      liveUniversal = true
      defaults.set(SagaMode.native.rawValue, forKey: "sagaMode")
      defaults.set(true, forKey: "liveUniversal")
    } else {
      mode = .native
      liveUniversal = defaults.bool(forKey: "liveUniversal")
    }
    liveModel = LiveModel(rawValue: defaults.string(forKey: "liveModel") ?? "") ?? .duplex
    duplexEffort = DuplexEffort(rawValue: defaults.string(forKey: "duplexEffort") ?? "") ?? .low
    invisibleOnShare = defaults.bool(forKey: Self.invisibleKey)
    charactersCome = defaults.object(forKey: Self.charactersKey) as? Bool ?? true
    passiveContextOptIn = defaults.bool(forKey: Self.passiveContextKey)
    let storedCustomExcluded = Self.normalizeCustomExcludedBundles(
      defaults.stringArray(forKey: Self.excludedBundlesKey) ?? [])
    customExcludedBundleIDs = storedCustomExcluded
    excludedBundleIDs = Self.mergeExcludedBundles(storedCustomExcluded)
    active = provider
    connected = saved
    let storedLocalTask = defaults.string(forKey: "model.localTask") ?? ""
    let validLocalTask = LocalOllama.isAllowedTask(storedLocalTask) ? storedLocalTask : ""
    let localTaskOn =
      !claudeOn && !chatGPTOn && defaults.bool(forKey: "task.local") && !validLocalTask.isEmpty
    localTaskModel = validLocalTask
    useLocalTask = localTaskOn
    let storedLocalDecision = defaults.string(forKey: "decision.localModel") ?? ""
    let validLocalDecision =
      LocalOllama.isAllowedDecision(storedLocalDecision) ? storedLocalDecision : ""
    let localDecisionOn =
      !claudeDecisionOn && defaults.bool(forKey: "decision.local") && !validLocalDecision.isEmpty
    localDecisionModel = validLocalDecision
    useLocalDecision = localDecisionOn
    if let id = defaults.string(forKey: "speech.source"),
      let name = defaults.string(forKey: "speech.id"),
      let source = ModelSource.list(.speech).first(where: { $0.id == id }),
      source.provider.map(saved.contains) ?? (source == .local)
    {
      speech = try? SpeechSelection(source, name)
    }
    models = Dictionary(
      uniqueKeysWithValues: Provider.allCases.map { item in
        let value = defaults.string(forKey: "model." + item.id) ?? ""
        return (item, item.allows(value) ? value : "")
      })
    let previousDecisions = Dictionary(
      uniqueKeysWithValues: QuickRoute.allCases.map { route in
        var value = defaults.string(forKey: "decision." + route.id) ?? ""
        if route == .cloudflare, !value.isEmpty, !value.contains("/") {
          value = "@cf/cloudflare/" + value
        }
        return (route, route.allows(value) ? value : "")
      })
    decisions = previousDecisions
    let savedQuick = previousDecisions[route] ?? ""
    quick =
      !localDecisionOn && !claudeDecisionOn && route.provider.map(saved.contains) == true && route.allows(savedQuick)
      ? route : .off
    let storedModel = defaults.string(forKey: "model." + provider.id) ?? ""
    let activeScopeKey =
      claudeOn
      ? "claudePlan" : chatGPTOn ? Self.chatGPTScope : localTaskOn ? "localTask" : provider.id
    let supportKey = "input." + activeScopeKey
    let support =
      claudeOn
      ? .images : ImageSupport(rawValue: defaults.string(forKey: supportKey) ?? "") ?? .unknown
    imageSupport = support
    // A stale preference must never select a replacement on its own.
    let usable =
      defaults.string(forKey: "active") == provider.id && saved.contains(provider)
      && provider.allows(storedModel)
    activated = usable
    taskOptions =
      claudeOn
      ? TaskModelOptions(.anthropic, storedClaude?.rawValue ?? "")
      : chatGPTOn
      ? Self.options(.openAI, validChatGPT, scope: Self.chatGPTScope, in: defaults)
      : localTaskOn
        ? Self.options(.ollama, validLocalTask, scope: "localTask", in: defaults)
        : Self.options(provider, usable ? storedModel : "", in: defaults)
    let readyTask = claudeOn || chatGPTOn || localTaskOn || usable
    let activeModelID =
      claudeOn
      ? storedClaude?.rawValue ?? ""
      : chatGPTOn ? validChatGPT : localTaskOn ? validLocalTask : storedModel
    let refused = Self.refused(activeScopeKey, activeModelID, in: defaults)
    seesScreen = defaults.object(forKey: Self.seesKey) as? Bool ?? !refused
    if refused, defaults.object(forKey: Self.seesKey) == nil { defaults.set(false, forKey: Self.seesKey) }
    memoryEnabled =
      readyTask && defaults.stringArray(forKey: Self.memoryKey) == [activeScopeKey, activeModelID]
    rememberTasks =
      memoryEnabled
      && defaults.stringArray(forKey: Self.tasksKey) == [activeScopeKey, activeModelID]
    rememberStops =
      rememberTasks
      && defaults.stringArray(forKey: Self.stopsKey) == [activeScopeKey, activeModelID]
    rememberAsks =
      memoryEnabled
      && defaults.stringArray(forKey: Self.asksKey) == [activeScopeKey, activeModelID]
  }

  /// Before there was one switch, a no was kept for each brain and model.
  private static func refused(_ scope: String, _ model: String, in defaults: UserDefaults) -> Bool {
    let earlier = "talkSees.saga." + scope + "." + model + "."
    return defaults.dictionaryRepresentation().contains {
      $0.key.hasPrefix(earlier) && $0.value as? Bool == false
    }
  }
  /// It still counts for the one it was said to, until they use the switch for everybody.
  private func keepEarlierNo() {
    guard seesScreen, defaults.object(forKey: Self.seesKey) == nil,
      Self.refused(activeScopeKey, activeModelID, in: defaults)
    else { return }
    share(false)
  }

  private static let chatGPTScope = "chatGPTPlan"
  private var activeScopeKey: String {
    useClaudeTask
      ? "claudePlan"
      : useChatGPTTask ? Self.chatGPTScope : useLocalTask ? "localTask" : active.id
  }
  private var activeModelID: String {
    useClaudeTask
      ? claudeModel.rawValue
      : useChatGPTTask ? chatGPTModel : useLocalTask ? localTaskModel : model
  }
  /// Whoever thinks is paid with a key. Not with a plan, and not on this Mac.
  private var usesKey: Bool { !useClaudeTask && !useChatGPTTask && !useLocalTask }

  func useMemory(_ enabled: Bool) {
    let allowed = enabled && isReady
    if allowed != memoryEnabled { revision += 1 }
    memoryEnabled = allowed
    if allowed {
      defaults.set([activeScopeKey, activeModelID], forKey: Self.memoryKey)
    } else {
      defaults.removeObject(forKey: Self.memoryKey)
      useTaskMemory(false)
      useAskMemory(false)
    }
  }

  // Keeps what the person asks, one line each. Another model needs a new yes, like the rest.
  func useAskMemory(_ enabled: Bool) {
    let allowed = enabled && memoryEnabled && isReady
    if allowed != rememberAsks { revision += 1 }
    rememberAsks = allowed
    if allowed {
      defaults.set([activeScopeKey, activeModelID], forKey: Self.asksKey)
    } else {
      defaults.removeObject(forKey: Self.asksKey)
    }
  }

  func learnWords(_ on: Bool) {
    learnsWords = on
    defaults.set(on, forKey: Self.wordsKey)
  }

  func useTaskMemory(_ enabled: Bool) {
    let allowed = enabled && memoryEnabled && isReady
    if allowed != rememberTasks { revision += 1 }
    rememberTasks = allowed
    if allowed {
      defaults.set([activeScopeKey, activeModelID], forKey: Self.tasksKey)
    } else {
      defaults.removeObject(forKey: Self.tasksKey)
      useStoppedMemory(false)
    }
  }

  func useStoppedMemory(_ enabled: Bool) {
    let allowed = enabled && rememberTasks && memoryEnabled && isReady
    if allowed != rememberStops { revision += 1 }
    rememberStops = allowed
    if allowed {
      defaults.set([activeScopeKey, activeModelID], forKey: Self.stopsKey)
    } else {
      defaults.removeObject(forKey: Self.stopsKey)
    }
  }

  // Invalidate a pending prompt when the user changes its local context.
  func memoryChanged() {
    revision += 1
  }

  static func sanitizeBundleID(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf8.count <= 160, !trimmed.contains(".."),
      trimmed.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9._-]*/) != nil
    else { return nil }
    return trimmed
  }

  private static func normalizeCustomExcludedBundles(_ raw: [String]) -> [String] {
    let defaultLower = Set(PrivacyFilter.defaultExcludedBundleIDs.map { $0.lowercased() })
    var seen = Set<String>()
    var result = [String]()
    for item in raw {
      guard let clean = sanitizeBundleID(item) else { continue }
      let key = clean.lowercased()
      guard !defaultLower.contains(key), seen.insert(key).inserted else { continue }
      result.append(clean)
      if result.count >= 128 { break }
    }
    return result
  }

  static func mergeExcludedBundles(_ custom: [String]) -> [String] {
    var seen = Set<String>()
    var merged = [String]()
    for item in PrivacyFilter.defaultExcludedBundleIDs + custom {
      guard let clean = sanitizeBundleID(item) else { continue }
      if seen.insert(clean.lowercased()).inserted {
        merged.append(clean)
      }
    }
    return merged
  }

  func setInvisibleOnShare(_ enabled: Bool) {
    guard enabled != invisibleOnShare else { return }
    invisibleOnShare = enabled
    defaults.set(enabled, forKey: Self.invisibleKey)
  }

  func setCharactersCome(_ enabled: Bool) {
    guard enabled != charactersCome else { return }
    charactersCome = enabled
    defaults.set(enabled, forKey: Self.charactersKey)
  }

  func setPassiveContextOptIn(_ enabled: Bool) {
    guard enabled != passiveContextOptIn else { return }
    revision += 1
    passiveContextOptIn = enabled
    defaults.set(enabled, forKey: Self.passiveContextKey)
  }

  func setCustomExcludedBundleIDs(_ bundleIDs: [String]) {
    let normalized = Self.normalizeCustomExcludedBundles(bundleIDs)
    guard normalized != customExcludedBundleIDs else { return }
    revision += 1
    customExcludedBundleIDs = normalized
    excludedBundleIDs = Self.mergeExcludedBundles(normalized)
    defaults.set(normalized, forKey: Self.excludedBundlesKey)
  }

  func setExcludedBundleIDs(_ bundleIDs: [String]) {
    setCustomExcludedBundleIDs(bundleIDs)
  }

  // Switching modes leaves the Standard choices and consent untouched.
  func selectMode(_ mode: SagaMode, live: LiveModel? = nil) {
    let next = live ?? liveModel
    let nextUniversal = mode == .standard ? false : (live != nil ? false : liveUniversal)
    guard self.mode != mode || liveModel != next || liveUniversal != nextUniversal else { return }
    revision += 1
    self.mode = mode
    liveModel = next
    liveUniversal = nextUniversal
    defaults.set(mode.rawValue, forKey: "sagaMode")
    defaults.set(next.rawValue, forKey: "liveModel")
    defaults.set(nextUniversal, forKey: "liveUniversal")
  }
  func selectUniversalLive() {
    guard mode != .native || !liveUniversal else { return }
    // Their own brain goes on, and it knows what was said. One that wasn't in it starts anew.
    let same = clientDelegation
    revision += 1
    if same { settled += 1 }
    mode = .native
    liveUniversal = true
    defaults.set(SagaMode.native.rawValue, forKey: "sagaMode")
    defaults.set(true, forKey: "liveUniversal")
  }
  func setLiveTask(_ enabled: Bool) {
    guard enabled != useTaskForLive else { return }
    revision += 1
    useTaskForLive = enabled
    defaults.set(enabled, forKey: "liveUseTask")
  }
  func setLiveTextOnly(_ enabled: Bool) {
    guard enabled != liveTextOnly else { return }
    revision += 1
    liveTextOnly = enabled
    defaults.set(enabled, forKey: "liveTextOnly")
  }
  func setDuplexEffort(_ effort: DuplexEffort) {
    guard mode == .native, !liveUniversal, liveModel == .duplex, effort != duplexEffort else {
      return
    }
    revision += 1
    settled += 1
    duplexEffort = effort
    defaults.set(effort.rawValue, forKey: "duplexEffort")
  }
  var isUniversalLive: Bool { mode == .native && liveUniversal }
  var clientDelegation: Bool { mode == .native && !liveUniversal && useTaskForLive }
  var configured: Bool {
    if isUniversalLive { return isReady }
    return mode == .native
      ? connected.contains(liveModel.provider) && (!clientDelegation || isReady) : isReady
  }
  var nativePreset: Bool { mode == .native && !liveUniversal && !clientDelegation }
  var isClaudeTask: Bool { !nativePreset && useClaudeTask }
  var isChatGPTTask: Bool { !nativePreset && useChatGPTTask }
  var isClaudeDecision: Bool { !nativePreset && useClaudeDecision }
  var isLocalTask: Bool { !nativePreset && useLocalTask && LocalOllama.isAllowedTask(localTaskModel) }
  var isLocalDecision: Bool {
    !nativePreset && useLocalDecision && LocalOllama.isAllowedDecision(localDecisionModel)
  }
  var taskProvider: Provider { nativePreset ? liveModel.provider : active }
  var taskID: String { nativePreset ? liveModel.textModel : activeModelID }
  static let claudeLabel = "Your Claude plan"
  static let chatGPTLabel = "Your ChatGPT plan"
  /// These are kept and compared in English. Whoever shows one looks it up.
  static let kept: [String.LocalizationValue] = [
    "Your Claude plan", "Your ChatGPT plan", "Local Ollama",
  ]
  var taskSourceLabel: String {
    if nativePreset { return liveModel.provider.rawValue }
    return useClaudeTask
      ? Self.claudeLabel
      : useChatGPTTask ? Self.chatGPTLabel : useLocalTask ? "Local Ollama" : active.rawValue
  }
  var taskDecision: QuickRoute { nativePreset ? .off : quick }
  var hasDecision: Bool { isClaudeDecision || isLocalDecision || taskDecision != .off }
  var decisionSourceLabel: String? {
    isClaudeDecision
      ? Self.claudeLabel : isLocalDecision ? "Local Ollama" : taskDecision.provider?.rawValue
  }
  var activeDecisionModel: String {
    isClaudeDecision
      ? claudeDecisionModel.rawValue : isLocalDecision ? localDecisionModel : decisionModel
  }
  var usesVisualDecision: Bool {
    !isClaudeDecision && !isLocalDecision && DecisionGuidance.acceptsImages(taskDecision, model: decisionModel)
  }
  // The saved library belongs to the Standard task route, never to a
  // separate live provider or its automatically chosen backend.
  var taskMemoryAllowed: Bool { memoryEnabled && !nativePreset && isReady }
  var taskSharing: Bool { (mode == .standard || isUniversalLive) && sharing }

  var decisionModel: String { decisions[quick] ?? "" }
  // Whether Claude Code is there and signed in is asked when it's needed, not remembered here.
  // The same goes for the ChatGPT plan.
  var isReady: Bool {
    useClaudeTask || useChatGPTTask || (useLocalTask && LocalOllama.isAllowedTask(localTaskModel))
      || (activated && connected.contains(active) && active.allows(model))
  }
  // The only signup state on disk is whether we already offered it on this Mac.
  var releaseOfferSeen: Bool { defaults.bool(forKey: "releaseOfferSeenV1") }
  func markReleaseOfferSeen() { defaults.set(true, forKey: "releaseOfferSeenV1") }
  var model: String { models[active] ?? "" }

  // Preferences contain only selected IDs, finite effort values and an opt-in
  // flag. Removing or replacing a key clears every choice for that account.
  private static func optionsKey(_ scope: String) -> String { "taskOptions." + scope }

  private static func options(
    _ provider: Provider, _ id: String, scope: String? = nil, in defaults: UserDefaults
  )
    -> TaskModelOptions
  {
    let data = defaults.dictionary(forKey: optionsKey(scope ?? provider.id))?[id] as? Data
    let saved = data.flatMap {
      try? JSONDecoder().decode(TaskModelOptions.Selection.self, from: $0)
    }
    return TaskModelOptions(provider, id, selection: saved ?? .init(), plan: scope == chatGPTScope)
  }

  private func storeOptions(_ options: TaskModelOptions, scope: String? = nil) {
    let key = Self.optionsKey(scope ?? options.provider.id)
    var values = defaults.dictionary(forKey: key) ?? [:]
    if options.selection == .init() {
      values.removeValue(forKey: options.model)
    } else {
      values[options.model] = try? JSONEncoder().encode(options.selection)
    }
    defaults.set(values, forKey: key)
    taskOptions = options
  }

  private func clearOptions(_ provider: Provider) {
    defaults.removeObject(forKey: Self.optionsKey(provider.id))
    if active == provider && usesKey { taskOptions = TaskModelOptions(provider, model) }
    if provider == .gemini && connected.contains(.gemini) {
      defaults.removeObject(forKey: "duplexEffort")
      duplexEffort = .low
    }
  }

  func setTaskOptions(_ current: TaskModelOptions, effort: ThinkingEffort? = nil, fast: Bool? = nil)
  {
    let expectedProvider: Provider = useLocalTask ? .ollama : active
    let expectedModel = activeModelID
    guard isReady, current == taskOptions, current.provider == expectedProvider,
      current.model == expectedModel
    else {
      return
    }
    var selection = current.selection
    if let effort { selection.effort = effort }
    if let fast { selection.fast = fast }
    let next = TaskModelOptions(
      expectedProvider, expectedModel, selection: selection, plan: useChatGPTTask)
    guard next != current, !useClaudeTask else { return }
    revision += 1
    settled += 1
    storeOptions(next, scope: usesKey ? nil : activeScopeKey)
  }

  func fastEnabled(_ provider: Provider, model: String) -> Bool {
    Self.options(provider, model, in: defaults).fast
  }

  /// A model nobody knew about turned out to be blind. From now on it works without pictures.
  func cannotLook() {
    guard imageSupport == .unknown else { return }
    revision += 1
    settled += 1
    let mark = Self.blindMark(activeScopeKey, activeModelID)
    let known = defaults.stringArray(forKey: Self.blindKey) ?? []
    defaults.set(Array((known.filter { $0 != mark } + [mark]).suffix(50)), forKey: Self.blindKey)
    imageSupport = .text
    defaults.set(imageSupport.rawValue, forKey: "input." + activeScopeKey)
  }
  private static let blindKey = "blindModels"
  private static func blindMark(_ scope: String, _ model: String) -> String { scope + "/" + model }
  /// What the list says about a model, or what was found out when it said nothing.
  private func support(_ said: ImageSupport, _ scope: String, _ model: String) -> ImageSupport {
    guard said == .unknown else { return said }
    if defaults.stringArray(forKey: Self.blindKey)?.contains(Self.blindMark(scope, model)) == true {
      return .text
    }
    guard model == defaults.string(forKey: "model." + scope) else { return .unknown }
    return ImageSupport(rawValue: defaults.string(forKey: "input." + scope) ?? "") ?? .unknown
  }

  enum SharingStep: Equatable { case key, model, imageModel, ready }
  var sharingStep: SharingStep {
    if useClaudeTask { return .ready }
    if useChatGPTTask { return imageSupport == .text ? .imageModel : .ready }
    if useLocalTask && LocalOllama.isAllowedTask(localTaskModel) {
      return imageSupport == .text ? .imageModel : .ready
    }
    if connected.isDisjoint(with: Provider.taskProviders) { return .key }
    if !isReady { return .model }
    if imageSupport == .text { return .imageModel }
    return .ready
  }

  func credential(for provider: Provider) throws -> Credential {
    guard connected.contains(provider) else { throw Stop.notConfigured }
    return try vault.read(provider)
  }

  func save(_ provider: Provider, credential value: Credential) throws {
    let checked = try Credential(value.key, account: value.account, for: provider)
    try vault.write(checked, for: provider)
    // A first key changes nothing about the conversation. Another one can be somebody else's account,
    // also when that company answers again later.
    let talk = talkRevision, first = !connected.contains(provider)
    defer { if first { keepTalk(talk) } }
    revision += 1
    // Keep an effort chosen before first setup. Replacing a key resets paid options.
    clearOptions(provider)
    connected.insert(provider)
    defaults.set(true, forKey: "saved." + provider.id)
    // A replacement may bill a different account. Require fresh consent.
    askAgainToHear(provider)
    askAgainLive(provider)
    if active == provider && usesKey {
      useMemory(false)
      askAgainForWindows()
    }
    if quick.provider == provider { chooseQuick(.off) }
    if speech?.provider == provider { try useSpeech(nil) }
  }

  func use(
    _ provider: Provider, model: String, support: ImageSupport = .unknown,
    efforts: [ThinkingEffort]? = nil
  ) throws {
    let value = model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard provider.allows(value) else { throw Stop.invalidModel }
    guard connected.contains(provider) else { throw Stop.notConfigured }
    // What was said before comes along to another brain, so "the next move" still means something.
    // What was said to a model on this Mac stays on this Mac.
    let talk = talkRevision, stays = useLocalTask
    defer {
      if !stays { keepTalk(talk) }
      keepEarlierNo()
    }
    let prior = defaults.string(forKey: "model." + provider.id)
    imageSupport = self.support(support, provider.id, value)
    let moved = provider != active || !activated || !usesKey
    if value != prior || moved { useMemory(false) }
    // OpenRouter hands each model to a company of its own.
    if moved || (provider == .openRouter && value != prior) { askAgainForWindows() }
    defaults.set(imageSupport.rawValue, forKey: "input." + provider.id)
    revision += 1
    useLocalTask = false
    defaults.set(false, forKey: "task.local")
    leavePlans()
    models[provider] = value
    defaults.set(value, forKey: "model." + provider.id)
    active = provider
    activated = true
    var selection = Self.options(provider, value, in: defaults).selection
    if let efforts { selection.advertisedEfforts = efforts }
    storeOptions(TaskModelOptions(provider, value, selection: selection))
    defaults.set(provider.id, forKey: "active")
  }

  func useLocalTask(model: String, support: ImageSupport = .unknown) throws {
    let value = model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard LocalOllama.isAllowedTask(value) else { throw Stop.invalidModel }
    let talk = talkRevision
    defer {
      keepTalk(talk)
      keepEarlierNo()
    }
    let prior = defaults.string(forKey: "model.localTask")
    imageSupport = self.support(support, "localTask", value)
    if value != prior || !useLocalTask { useMemory(false) }
    if !useLocalTask { askAgainForWindows() }
    leavePlans()
    defaults.set(imageSupport.rawValue, forKey: "input.localTask")
    revision += 1
    useLocalTask = true
    localTaskModel = value
    defaults.set(true, forKey: "task.local")
    defaults.set(value, forKey: "model.localTask")
    let selection = Self.options(.ollama, value, scope: "localTask", in: defaults).selection
    storeOptions(TaskModelOptions(.ollama, value, selection: selection), scope: "localTask")
  }

  /// Whatever else a change switches off, the conversation goes on.
  private func keepTalk(_ talk: Int) { settled = revision - talk }

  private func leavePlans() {
    useClaudeTask = false
    defaults.set(false, forKey: "task.claudePlan")
    useChatGPTTask = false
    defaults.set(false, forKey: "task." + Self.chatGPTScope)
  }

  // Uses the person's own plan for tasks. No key is read, asked for or removed.
  func useClaudePlan(_ model: ClaudeModel) throws {
    guard claudePlans else { throw Stop.unsupported }
    let talk = talkRevision, stays = useLocalTask
    defer {
      if !stays { keepTalk(talk) }
      keepEarlierNo()
    }
    if !useClaudeTask || claudeModel != model {
      // Memory needs a fresh yes for whoever answers next.
      useMemory(false)
    }
    if !useClaudeTask { askAgainForWindows() }
    revision += 1
    useLocalTask = false
    defaults.set(false, forKey: "task.local")
    leavePlans()
    useClaudeTask = true
    claudeModel = model
    defaults.set(true, forKey: "task.claudePlan")
    defaults.set(model.rawValue, forKey: "model.claudePlan")
    // A saved key stays saved but is no longer chosen. If plans are ever switched off, Saga asks
    // again instead of quietly billing it.
    active = .anthropic
    activated = false
    defaults.removeObject(forKey: "active")
    imageSupport = .images
    taskOptions = TaskModelOptions(.anthropic, model.rawValue)
  }

  // The same with a ChatGPT plan. OpenAI's list says which models it has and what they can do.
  func useChatGPTPlan(_ entry: CatalogEntry) throws {
    guard chatGPTPlans else { throw Stop.unsupported }
    guard Provider.openAI.allows(entry.id) else { throw Stop.invalidModel }
    let talk = talkRevision, stays = useLocalTask
    defer {
      if !stays { keepTalk(talk) }
      keepEarlierNo()
    }
    let scope = Self.chatGPTScope
    let support = support(entry.support, scope, entry.id)
    let same = useChatGPTTask && chatGPTModel == entry.id
    if !same { useMemory(false) }
    if !useChatGPTTask { askAgainForWindows() }
    revision += 1
    useLocalTask = false
    defaults.set(false, forKey: "task.local")
    leavePlans()
    useChatGPTTask = true
    chatGPTModel = entry.id
    defaults.set(true, forKey: "task." + scope)
    defaults.set(entry.id, forKey: "model." + scope)
    imageSupport = support
    defaults.set(support.rawValue, forKey: "input." + scope)
    // A saved OpenAI key stays saved, and is never used instead.
    active = .openAI
    activated = false
    defaults.removeObject(forKey: "active")
    var selection = Self.options(.openAI, entry.id, scope: scope, in: defaults).selection
    if let efforts = entry.efforts { selection.advertisedEfforts = efforts }
    storeOptions(
      TaskModelOptions(.openAI, entry.id, selection: selection, plan: true), scope: scope)
  }

  // ChatGPT was signed out, or somebody else signed in.
  func forgetChatGPTConsent() {
    guard useChatGPTTask else { return }
    revision += 1
    useMemory(false)
    askAgainForWindows()
  }
  func chatGPTAccount(_ who: String) {
    guard isSomebodyNew(who, Self.chatGPTScope) else { return }
    // Also a task that somebody else is answering stops. It knows what the earlier account was told.
    if !useChatGPTTask { revision += 1 }
    forgetChatGPTConsent()
  }
  /// The one card that says what a ChatGPT plan is used for. It is shown once.
  var chatGPTGreeted: Bool { defaults.bool(forKey: Self.chatGPTScope + ".greeted") }
  func greetedChatGPT() { defaults.set(true, forKey: Self.chatGPTScope + ".greeted") }

  // Claude was signed out. Whoever signs in next hasn't agreed to anything yet.
  func forgetPlanConsent() {
    guard useClaudeTask else { return }
    // A task that is already running stops too, also when it was given the screen just for now.
    revision += 1
    useMemory(false)
    askAgainForWindows()
  }

  /// Someone can change accounts in Claude Code while Saga isn't running. The account is only kept
  /// as a mark that can't be read back, to see that it is still the same one.
  func planAccount(_ who: String) {
    guard isSomebodyNew(who, "claudePlan") else { return }
    if !useClaudeTask { revision += 1 }
    forgetPlanConsent()
  }
  private func isSomebodyNew(_ who: String, _ plan: String) -> Bool {
    let salt = defaults.string(forKey: plan + ".salt") ?? UUID().uuidString + UUID().uuidString
    defaults.set(salt, forKey: plan + ".salt")
    let mark = SHA256.hash(data: Data((salt + who).utf8)).map { String(format: "%02x", $0) }.joined()
    let known = defaults.string(forKey: plan + ".account")
    defaults.set(mark, forKey: plan + ".account")
    return known != nil && known != mark
  }

  /// Parts of the windows someone used go along with requests. They said yes to one company, or to
  /// this Mac, so whoever answers next needs a yes of their own.
  private func askAgainForWindows() { setPassiveContextOptIn(false) }

  func useClaudePlanDecisions(_ model: ClaudeModel) throws {
    guard claudePlans else { throw Stop.unsupported }
    chooseQuick(.off)
    useClaudeDecision = true
    claudeDecisionModel = model
    defaults.set(true, forKey: "decision.claudePlan")
    defaults.set(model.rawValue, forKey: "decision.claudeModel")
  }

  // Asked once for each company, before the first word leaves the Mac.
  private static let hearingKey = "speech.mayHear.v1"
  /// Somebody who talks out loud stays chosen when their key changes. Their yes doesn't.
  private static let hearingAgainKey = "speech.askAgain.v1"
  private var hearing: [String] { defaults.stringArray(forKey: Self.hearingKey) ?? [] }
  private var talks: Provider? { mode == .native && !liveUniversal ? liveModel.provider : nil }
  /// OpenRouter passes the voice on, so there a yes is for one model.
  private static func hearingMark(_ provider: Provider, _ model: String?) -> String {
    provider.id + (provider == .openRouter ? model.map { "/" + $0 } ?? "" : "")
  }
  /// Whoever listens already got a yes when they were chosen.
  func mayHear(_ provider: Provider, with model: String? = nil) -> Bool {
    if hearing.contains(Self.hearingMark(provider, model)) { return true }
    if speech?.provider == provider {
      return provider != .openRouter || model == nil || speech?.model == model
    }
    return talks == provider && defaults.string(forKey: Self.hearingAgainKey) != provider.id
  }
  func letHear(_ provider: Provider, with model: String? = nil) {
    let mark = Self.hearingMark(provider, model)
    defaults.set(hearing.filter { $0 != mark } + [mark], forKey: Self.hearingKey)
    if defaults.string(forKey: Self.hearingAgainKey) == provider.id {
      defaults.removeObject(forKey: Self.hearingAgainKey)
    }
  }
  /// Another key can be somebody else's account.
  private func askAgainToHear(_ provider: Provider) {
    defaults.set(
      hearing.filter { $0 != provider.id && !$0.hasPrefix(provider.id + "/") }, forKey: Self.hearingKey)
    if talks == provider { defaults.set(provider.id, forKey: Self.hearingAgainKey) }
    // The other people on a call are asked about once more as well.
    let calls = CallConsent(defaults: defaults)
    if calls.allows(provider) { calls.withdraw() }
  }

  func useSpeech(_ selection: SpeechSelection?) throws {
    if let source = selection?.provider, !connected.contains(source) { throw Stop.notConfigured }
    // On a call, a yes for one model at OpenRouter is no yes for the next one's company.
    if speech?.provider == .openRouter, selection != speech {
      let calls = CallConsent(defaults: defaults)
      if calls.allows(.openRouter) { calls.withdraw() }
    }
    if let selected = selection {
      defaults.set(selected.source.id, forKey: "speech.source")
      defaults.set(selected.model, forKey: "speech.id")
    } else {
      defaults.removeObject(forKey: "speech.source")
      defaults.removeObject(forKey: "speech.id")
    }
    // Whoever listens never gets the conversation, so it goes on.
    revision += 1
    settled += 1
    speech = selection
  }

  /// A company that talks back out loud gets a picture every second while it listens. That is asked
  /// once for each of them, and remembered from then on.
  private static func liveKey(_ provider: Provider) -> String { "liveSees." + provider.id }
  /// Another account would get those pictures from now on, or nobody may. A no stays a no.
  private func askAgainLive(_ provider: Provider? = nil) {
    for company in provider.map({ [$0] }) ?? LiveModel.allCases.map(\.provider)
    where defaults.bool(forKey: Self.liveKey(company)) {
      defaults.removeObject(forKey: Self.liveKey(company))
    }
  }
  private var talksItself: Bool { mode == .native && !liveUniversal }
  /// Whether somebody talks to Saga with the screen or without it. Nil when a company that talks
  /// back is chosen, and they never said.
  var talkSees: Bool? {
    talksItself ? defaults.object(forKey: Self.liveKey(liveModel.provider)) as? Bool : sharing
  }
  /// The same for a request that is said with the key held down. Saga listens to that one itself.
  /// When the live company also does the tasks, it goes there, and so its own answer counts.
  var askSees: Bool { (nativePreset || sharing) && talkSees ?? false }
  func rememberTalkSees(_ on: Bool) {
    guard talksItself else { return share(on) }
    objectWillChange.send()
    // Without the screen it is a new conversation, as with the switch for everybody.
    if talkSees == true, !on { revision += 1 }
    defaults.set(on, forKey: Self.liveKey(liveModel.provider))
  }

  func share(_ enabled: Bool) {
    if seesScreen != enabled {
      revision += 1
      // From now on Saga sees more. What they said before still counts.
      if enabled { settled += 1 }
      seesScreen = enabled
    }
    defaults.set(enabled, forKey: Self.seesKey)
    if !enabled { askAgainLive() }
  }

  func chooseQuick(_ route: QuickRoute, model selected: String? = nil) {
    if let source = route.provider {
      guard connected.contains(source), let id = selected ?? decisions[route],
        route.allows(id)
      else { return }
      decisions[route] = id
      defaults.set(id, forKey: "decision." + route.id)
    }
    // Whoever finds the buttons gets this request and never the ones before it.
    revision += 1
    settled += 1
    useLocalDecision = false
    defaults.set(false, forKey: "decision.local")
    useClaudeDecision = false
    defaults.set(false, forKey: "decision.claudePlan")
    quick = route
    defaults.set(quick.id, forKey: "quick")
  }

  func chooseLocalDecision(_ selected: String) throws {
    let value = selected.trimmingCharacters(in: .whitespacesAndNewlines)
    guard LocalOllama.isAllowedDecision(value) else { throw Stop.invalidModel }
    revision += 1
    settled += 1
    quick = .off
    defaults.set(QuickRoute.off.id, forKey: "quick")
    useClaudeDecision = false
    defaults.set(false, forKey: "decision.claudePlan")
    useLocalDecision = true
    localDecisionModel = value
    defaults.set(true, forKey: "decision.local")
    defaults.set(value, forKey: "decision.localModel")
  }

  func remove(_ provider: Provider) throws {
    try vault.remove(provider)
    clearOptions(provider)
    revision += 1
    connected.remove(provider)
    askAgainToHear(provider)
    latest = nil
    defaults.removeObject(forKey: "saved." + provider.id)
    askAgainLive(provider)
    if provider == active && usesKey {
      useMemory(false)
      askAgainForWindows()
      activated = false
      defaults.removeObject(forKey: "active")
    } else if provider == active {
      activated = false
      defaults.removeObject(forKey: "active")
    }
    if quick.provider == provider { chooseQuick(.off) }
    if speech?.provider == provider { try useSpeech(nil) }
  }
}

import Foundation

// Who does what. Settings shows four jobs, and this file is the one place that knows who does each
// of them and whether they are ready. It draws nothing and asks nobody anything.

/// What a model is needed for.
enum ModelRole: String, Identifiable {
  case decision, task, speech
  var id: String { rawValue }
}

/// Somebody who can do a job.
enum Helper: Hashable, Identifiable {
  /// The Mac itself. It can only listen.
  case mac
  /// Ollama on this Mac.
  case local
  /// The person's own Claude plan.
  case plan
  /// The person's own ChatGPT plan. It only thinks.
  case chatGPT
  /// A company, with a key.
  case company(Provider)

  var id: String {
    switch self {
    case .mac: "mac"
    case .local: "local"
    case .plan: "plan"
    case .chatGPT: "chatgpt"
    case .company(let provider): provider.id
    }
  }
  var name: String {
    switch self {
    case .mac: translated("This Mac")
    case .local: translated("Ollama on this Mac")
    case .plan, .company(.anthropic): "Claude"
    case .chatGPT: "ChatGPT"
    case .company(.ollama): "Ollama Cloud"
    case .company(let provider): provider.rawValue
    }
  }
  /// In the middle of a sentence, or where there is little room.
  var short: String { self == .local ? "Ollama" : name }
  var provider: Provider? {
    if case .company(let provider) = self { return provider }
    return nil
  }
  /// Nothing leaves the Mac, and nobody is paid.
  var free: Bool { self == .mac || self == .local }
  /// Paid by a plan the person already has, not by a key.
  var isPlan: Bool { self == .plan || self == .chatGPT }
  var source: ModelSource {
    switch self {
    case .mac: .device
    case .local: .local
    case .plan: .provider(.anthropic)
    case .chatGPT: .provider(.openAI)
    case .company(let provider): .provider(provider)
    }
  }
}

enum Job: String, CaseIterable, Identifiable {
  case think, listen, quick, talk
  var id: String { rawValue }

  var title: String {
    switch self {
    case .think: translated("Thinks")
    case .listen: translated("Listens")
    case .quick: translated("Quick decisions")
    case .talk: translated("Talks back out loud")
    }
  }
  var detail: String {
    switch self {
    case .think: translated("Works out what to do")
    case .listen: translated("Turns your voice into words")
    case .quick: translated("Finds the right button")
    case .talk: translated("Says the answer")
    }
  }
  var question: String {
    switch self {
    case .think: translated("Pick a brain")
    case .listen: translated("Who should listen?")
    case .quick: translated("Who finds the right button?")
    case .talk: translated("Who should talk?")
    }
  }
  var role: ModelRole? {
    switch self {
    case .think: .task
    case .listen: .speech
    case .quick: .decision
    case .talk: nil
    }
  }
  /// The face Saga makes while doing it.
  var mood: NotchMotionState {
    switch self {
    case .think: .thinking
    case .listen, .talk: .listening
    case .quick: .pointing
    }
  }

  @MainActor func helpers(_ settings: Preferences) -> [Helper] {
    let plan: [Helper] = settings.claudePlans ? [.plan] : []
    switch self {
    case .think:
      return plan + (settings.chatGPTPlans ? [.chatGPT] : []) + [.local]
        + [.openAI, .gemini, .openRouter, .ollama, .anthropic, .cloudflare].map(Helper.company)
    case .listen:
      return [.mac, .local] + [.openRouter, .openAI, .soniox, .fish].map(Helper.company)
    case .quick:
      return [.company(.ollama)] + plan
        + [.openAI, .gemini, .openRouter, .cloudflare].map(Helper.company) + [.local]
    case .talk: return LiveModel.allCases.reversed().map { .company($0.provider) }
    }
  }
}

/// One of the four rows: who does the job, and whether it works.
struct JobLine: Equatable {
  enum Mark: Equatable { case good(String), bad(String), plain(String) }
  /// Nil when nobody does it.
  let helper: Helper?
  let name: String
  let mark: Mark

  /// What the outside world says, so that rows can be checked without a microphone or a plan.
  struct World: Equatable {
    var plan = ClaudePlan.State.unknown
    var chatGPT = ChatGPTPlan.State.unknown
    /// The Mac can follow the person's language.
    var hears = true
    var voiceOff = false
    /// Which language that is.
    var tongue: String?
  }

  @MainActor static func of(_ job: Job, _ settings: Preferences, _ world: World) -> JobLine {
    let live = settings.mode == .native && !settings.isUniversalLive
    let company = Helper.company(settings.liveModel.provider)
    let connected = settings.connected.contains(settings.liveModel.provider)
    func row(_ helper: Helper, _ mark: Mark, name: String? = nil) -> JobLine {
      JobLine(helper: helper, name: name ?? helper.short, mark: mark)
    }
    func talking(_ good: String) -> JobLine {
      row(company, connected ? .good(good) : .bad(translated("needs a key")))
    }
    switch job {
    case .think:
      if settings.nativePreset { return talking(translated("key saved")) }
      guard let brain = settings.brain else {
        return JobLine(helper: nil, name: translated("Nobody yet"), mark: .bad(translated("pick one")))
      }
      switch brain {
      case .plan: return row(brain, world.plan.mark)
      case .chatGPT: return row(brain, world.chatGPT.mark)
      default: return row(brain, .good(brain.free ? translated("free") : translated("key saved")))
      }
    case .listen:
      if world.voiceOff {
        return JobLine(
          helper: nil, name: translated("Nobody"),
          mark: .plain(translated("switched off in Talk and see")))
      }
      if live { return talking(translated("while we talk")) }
      let ears = settings.ears
      if ears == .mac, !world.hears { return row(ears, .bad(translated("doesn’t know your language"))) }
      return row(ears, .good(ears.free ? translated("free") : translated("key saved")))
    case .quick:
      if settings.nativePreset { return talking(translated("does these too")) }
      guard let helper = settings.quickHelper else {
        guard let brain = settings.brain else {
          return JobLine(
            helper: nil, name: translated("Nobody yet"), mark: .plain(translated("comes with the brain")))
        }
        return row(brain, .good(translated("does these too")))
      }
      if settings.usesClef {
        return row(helper, .good(translated("on \(helper.name)")), name: "Clef")
      }
      if helper == .plan { return row(helper, world.plan.mark) }
      return row(
        helper,
        .good(
          helper.free
            ? translated("free")
            : helper == settings.brain
              ? translated("same key, small extra cost") : translated("key saved")))
    case .talk:
      guard live else {
        return JobLine(helper: nil, name: translated("Off"), mark: .plain(translated("I write my answers")))
      }
      return talking(settings.liveTextOnly ? translated("writes its answers") : settings.liveModel.short)
    }
  }
}

extension LiveModel {
  var short: String { self == .duplex ? "Live Duplex" : "GPT-Live" }
  init?(_ helper: Helper?) {
    guard let provider = helper?.provider,
      let model = Self.allCases.first(where: { $0.provider == provider })
    else { return nil }
    self = model
  }
}

extension ClaudePlan.State {
  var mark: JobLine.Mark {
    switch self {
    case .signedOut, .noPlan: .bad(translated("signed out"))
    case .missing: .bad(translated("Claude Code isn’t here"))
    case .outdated: .bad(translated("needs an update"))
    case .usedUp: .bad(translated("used up for now"))
    case .signingIn: .plain(translated("finish in your browser"))
    case .unknown, .checking, .ready, .stopped, .slow: .good(translated("your plan"))
    }
  }
}

extension ChatGPTPlan.State {
  var mark: JobLine.Mark {
    switch self {
    case .signedOut: .bad(translated("signed out"))
    case .noUse: .bad(translated("needs your yes"))
    case .notEligible: .bad(translated("can’t share its plan"))
    case .usedUp: .bad(translated("reached a limit"))
    case .signingIn: .plain(translated("finish in your browser"))
    case .unknown, .checking, .ready, .stopped, .slow, .offline: .good(translated("your plan"))
    }
  }
}

extension Preferences {
  /// Who thinks when the person picked somebody. Whoever talks can also think by itself: see
  /// `nativePreset`.
  var brain: Helper? {
    guard isReady else { return nil }
    return useClaudeTask
      ? .plan : useChatGPTTask ? .chatGPT : useLocalTask ? .local : .company(active)
  }
  var ears: Helper {
    guard let speech else { return .mac }
    return speech.provider.map(Helper.company) ?? .local
  }
  /// Nil when the brain finds the buttons itself.
  var quickHelper: Helper? {
    useClaudeDecision
      ? .plan : useLocalDecision ? .local : quick.provider.map(Helper.company)
  }
  var usesClef: Bool { quickHelper?.provider != nil && ModelShelf.isClef(decisionModel) }
  /// Who answers right now, for a sentence.
  var thinker: Helper? { nativePreset ? .company(liveModel.provider) : brain }
}

/// Who does all four jobs, written down so it can be put back.
struct JobChoices: Equatable {
  enum Brain: Equatable {
    case nobody, plan(ClaudeModel), chatGPT(CatalogEntry), local(CatalogEntry)
    case company(Provider, CatalogEntry)
  }
  enum Quick: Equatable { case brain, plan(ClaudeModel), local(String), company(QuickRoute, String) }
  /// With `ownBrain`, the company only talks and the person's own brain does the thinking.
  enum Talk: Equatable { case nobody, company(LiveModel, ownBrain: Bool) }

  var brain: Brain
  var ears: SpeechSelection?
  var quick: Quick
  var talk: Talk

  init(brain: Brain, ears: SpeechSelection? = nil, quick: Quick = .brain, talk: Talk = .nobody) {
    self.brain = brain
    self.ears = ears
    self.quick = quick
    self.talk = talk
  }

  private var talker: LiveModel? {
    if case .company(let model, _) = talk { return model }
    return nil
  }

  @MainActor init(_ settings: Preferences) {
    let entry = { (id: String) in
      CatalogEntry(
        id, support: settings.imageSupport,
        efforts: settings.taskOptions.selection.advertisedEfforts)
    }
    switch settings.brain {
    case .plan: brain = .plan(settings.claudeModel)
    case .chatGPT: brain = .chatGPT(entry(settings.chatGPTModel))
    case .local: brain = .local(entry(settings.localTaskModel))
    case .company(let provider): brain = .company(provider, entry(settings.model))
    case .mac, nil: brain = .nobody
    }
    ears = settings.speech
    quick =
      settings.useClaudeDecision
      ? .plan(settings.claudeDecisionModel)
      : settings.useLocalDecision
        ? .local(settings.localDecisionModel)
        : settings.quick == .off ? .brain : .company(settings.quick, settings.decisionModel)
    talk =
      settings.mode == .native && !settings.isUniversalLive
      ? .company(settings.liveModel, ownBrain: settings.useTaskForLive) : .nobody
  }

  /// Everything that needs a key or a plan is checked first, so either all of it changes or none.
  /// Only what changes: a voice that lost its key is no reason to refuse another brain.
  @MainActor private func check(_ settings: Preferences, _ now: JobChoices) throws {
    switch brain == now.brain ? .nobody : brain {
    case .plan: guard settings.claudePlans else { throw Stop.unsupported }
    case .chatGPT(let entry):
      guard settings.chatGPTPlans else { throw Stop.unsupported }
      guard Provider.openAI.allows(entry.id) else { throw Stop.invalidModel }
    case .local(let entry):
      guard LocalOllama.isAllowedTask(entry.id) else { throw Stop.invalidModel }
    case .company(let provider, let entry):
      guard settings.connected.contains(provider) else { throw Stop.notConfigured }
      guard provider.allows(entry.id) else { throw Stop.invalidModel }
    case .nobody: break
    }
    if ears != now.ears, let provider = ears?.provider, !settings.connected.contains(provider) {
      throw Stop.notConfigured
    }
    switch quick == now.quick ? .brain : quick {
    case .plan: guard settings.claudePlans else { throw Stop.unsupported }
    case .local(let id):
      guard LocalOllama.isAllowedDecision(id) else { throw Stop.invalidModel }
    case .company(let route, let id):
      guard route.provider.map(settings.connected.contains) == true else {
        throw Stop.notConfigured
      }
      guard route.allows(id) else { throw Stop.invalidModel }
    case .brain: break
    }
    if case .company(let model, _) = talk, now.talker != model,
      !settings.connected.contains(model.provider)
    {
      throw Stop.notConfigured
    }
  }

  /// Touches only what is different. Choosing the same brain again would take back a yes for nothing.
  @MainActor func apply(to settings: Preferences) throws {
    let now = JobChoices(settings)
    try check(settings, now)
    if brain != now.brain {
      switch brain {
      case .plan(let model): try settings.useClaudePlan(model)
      case .chatGPT(let entry): try settings.useChatGPTPlan(entry)
      case .local(let entry): try settings.useLocalTask(model: entry.id, support: entry.support)
      case .company(let provider, let entry):
        try settings.use(provider, model: entry.id, support: entry.support, efforts: entry.efforts)
      // Whoever talks does the thinking too. The brain from before stays noted, unused.
      case .nobody: break
      }
    }
    if ears != now.ears { try settings.useSpeech(ears) }
    if quick != now.quick {
      switch quick {
      case .brain: settings.chooseQuick(.off)
      case .plan(let model): try settings.useClaudePlanDecisions(model)
      case .local(let id): try settings.chooseLocalDecision(id)
      case .company(let route, let id): settings.chooseQuick(route, model: id)
      }
    }
    if talk != now.talk {
      switch talk {
      case .nobody: settings.selectUniversalLive()
      case .company(let model, let ownBrain):
        settings.setLiveTask(ownBrain)
        settings.selectMode(.native, live: model)
      }
    }
  }
}

/// What the person allowed the last brain to know. Another brain needs a yes of its own. The screen
/// isn't here: that is one switch for every brain.
struct Allowed: OptionSet {
  let rawValue: Int
  static let memory = Allowed(rawValue: 1)
  static let windows = Allowed(rawValue: 4)

  init(rawValue: Int) { self.rawValue = rawValue }
  @MainActor init(_ settings: Preferences) {
    self = []
    if settings.memoryEnabled { insert(.memory) }
    if settings.passiveContextOptIn { insert(.windows) }
  }

  static let names: [(Allowed, String)] = [
    (.memory, translated("Remembering")), (.windows, translated("The windows you use")),
  ]
}

/// The four cards that fill in everything at once.
enum ReadyMade: String, CaseIterable, Identifiable {
  case mac, apps, plan, loud
  var id: String { rawValue }

  var title: String {
    switch self {
    case .mac: translated("All on this Mac")
    case .apps: translated("Good at using apps")
    case .plan: translated("The plan you have")
    case .loud: translated("Talk out loud")
    }
  }
  @MainActor func helpers(_ settings: Preferences) -> [Helper] {
    switch self {
    case .mac: [.mac, .local]
    case .apps: [.company(.ollama)]
    case .plan: (settings.claudePlans ? [.plan] : []) + (settings.chatGPTPlans ? [.chatGPT] : [])
    case .loud: [.company(.openAI), .company(.gemini)]
    }
  }
  var face: Job? { self == .apps ? .quick : self == .loud ? .talk : nil }

  @MainActor static func offered(_ settings: Preferences) -> [ReadyMade] {
    allCases.filter { !$0.helpers(settings).isEmpty }
  }

  @MainActor func needs(_ settings: Preferences) -> String {
    switch self {
    case .mac: translated("Free, no key")
    case .apps: settings.connected.contains(.ollama) ? translated("Key saved") : translated("One Ollama Cloud key")
    case .plan:
      settings.claudePlans && settings.chatGPTPlans
        ? translated("Claude or ChatGPT")
        : settings.chatGPTPlans ? translated("Your ChatGPT plan") : translated("Your Claude plan")
    case .loud:
      settings.connected.isDisjoint(with: [.openAI, .gemini])
        ? translated("One OpenAI or Gemini key") : translated("Key saved")
    }
  }

  /// The pen goes round a card only when all four jobs match it.
  @MainActor func isOn(_ settings: Preferences) -> Bool {
    let now = JobChoices(settings)
    let quiet = now.talk == .nobody && now.ears == nil
    switch (self, now.brain) {
    case (.mac, .local):
      if case .local = now.quick { return quiet }
      return quiet && now.quick == .brain
    case (.apps, .company(.ollama, _)):
      if case .company(.ollama, let id) = now.quick { return quiet && ModelShelf.isClef(id) }
      return quiet && now.quick == .brain
    case (.plan, .plan):
      if case .plan = now.quick { return quiet }
      return quiet && now.quick == .brain
    case (.plan, .chatGPT): return quiet && now.quick == .brain
    case (.loud, _):
      return settings.nativePreset && !settings.liveTextOnly
        && settings.connected.contains(settings.liveModel.provider)
    default: return false
    }
  }
}

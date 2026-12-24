import AppKit
import Combine

/// What happens on the Brain pages. The pages only draw it, so a test can press the same buttons.
@MainActor final class BrainRoom: ObservableObject {
  enum Page: Equatable { case jobs, pick(Job), models(Job), name(Job), keys, checks, last }

  /// What the person was doing when something was missing. It carries on afterwards.
  enum Step: Equatable { case stay, look(Job), use(Job), listen, setup(ReadyMade) }

  /// The black card that hangs over the window and asks one thing.
  enum Card: Equatable {
    /// One key. With two names, the person says which company it is from.
    case key([Provider], Step)
    /// Before a company hears the first word. The second name is the model it passes the voice to.
    case hears(Provider, String?, Step)
    /// Whoever talks out loud also listens. Choosing other ears ends the talking.
    case silence(LiveModel, Step)
    case remove(Provider)
    /// Once, when the ChatGPT plan is used for the first time.
    case greet
    /// Signing out of ChatGPT.
    case leave
  }

  /// One line about what just changed. Without words there is only something to undo.
  struct News: Equatable {
    var text: String
    var undo: JobChoices?
    /// What went off. Undo can't bring back a yes.
    var off: Allowed = []
  }

  /// What the big button does.
  enum Press: Equatable {
    case done, use, models, again, openOllama, signIn, cancelSignIn, ownKey
    case continueWithChatGPT, usage
    case key(Provider), fix(Provider), wait(String)
  }

  @Published private(set) var page = Page.jobs
  @Published private(set) var card: Card?
  /// Nil is "nobody else": the brain itself, or nobody who talks.
  @Published private(set) var pick: Helper?
  @Published private(set) var news: News?
  @Published private(set) var busy: ReadyMade?
  /// Which of two companies a key is for. Nil until the person, or the key itself, says so.
  @Published private(set) var asked: Provider?
  /// What is wrong with the key that was just pasted.
  @Published private(set) var problem: String?
  /// The company said no, but some keys can do the work without being allowed to show a list.
  @Published private(set) var refused = false
  @Published private(set) var checking = false
  /// While somebody talks out loud, the person's own brain can do the thinking.
  @Published var ownBrain = true
  @Published private var wanted = [ModelShelf.Spot: CatalogEntry]()
  /// A face for a moment, after something worked.
  @Published private(set) var glad = false
  /// The four rows fill in one after the other only when something was just chosen.
  @Published private(set) var filled = 0

  let settings: Preferences
  let shelf: ModelShelf
  let ears: Ears
  let plan: ClaudePlan
  let chatGPT: ChatGPTPlan
  /// After every change, so the notch and the shortcuts follow.
  var changed: () -> Void = {}
  /// Somebody came here from another page for one thing, and goes back when it is done.
  var after: (() -> Void)?
  private let world: @MainActor (ClaudePlan, ChatGPTPlan) -> JobLine.World
  private let visit: @MainActor (URL) -> Void
  private let patience: Duration
  private var following = Set<AnyCancellable>()
  private var turn = UUID()
  /// One try of one key. An answer about an older one is no longer for the card on the screen.
  private var attempt = UUID()
  /// The key the company refused, until the person decides. It isn't saved.
  private var held: Credential?
  /// Still to be said once the setup is done.
  private var owed = ""
  private var watching: Task<Void, Never>?
  /// The person didn't pick anybody yet. The page shows a guess, and it may still get better.
  private var guessed = false
  /// "The plan you have" was picked, so nothing with a key helps along once the plan is there.
  private var onlyPlan = false
  private var smile: Task<Void, Never>?

  init(
    _ settings: Preferences, shelf: ModelShelf? = nil, ears: Ears? = nil, plan: ClaudePlan? = nil,
    chatGPT: ChatGPTPlan? = nil,
    world: (@MainActor (ClaudePlan, ChatGPTPlan) -> JobLine.World)? = nil,
    visit: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
    patience: Duration = .seconds(4)
  ) {
    self.settings = settings
    // Only the real settings reach the real companies, the real plan and the real microphone.
    let real = settings === Preferences.shared
    self.shelf =
      shelf
      ?? ModelShelf(
        settings, fetch: real ? nil : { _, _ in throw Stop.network },
        probe: real ? nil : { _, _, _ in throw Stop.network })
    self.ears = ears ?? Ears(make: { Dictation(trying: $0) })
    self.plan = plan ?? (real ? .shared : ClaudePlan(allowed: false))
    self.chatGPT = chatGPT ?? (real ? .shared : ChatGPTPlan(allowed: false))
    self.world =
      world ?? { plan, chatGPT in
        JobLine.World(
          plan: plan.state, chatGPT: chatGPT.state, hears: VoiceSource.current == .device,
          voiceOff: UserDefaults.standard.bool(forKey: "disableSagaVoice"), tongue: VoiceSource.tongue)
      }
    self.visit = visit
    self.patience = patience
    for change in [
      settings.objectWillChange.eraseToAnyPublisher(),
      self.shelf.objectWillChange.eraseToAnyPublisher(),
      self.ears.objectWillChange.eraseToAnyPublisher(),
      self.plan.objectWillChange.eraseToAnyPublisher(),
      self.chatGPT.objectWillChange.eraseToAnyPublisher(),
    ] {
      change.sink { [weak self] in self?.objectWillChange.send() }.store(in: &following)
    }
  }

  // MARK: The four rows

  private var outside: JobLine.World { world(plan, chatGPT) }
  func line(_ job: Job) -> JobLine { JobLine.of(job, settings, outside) }

  /// The window came up, or this group was opened.
  func arrive() {
    // Saga was quit while this was on the screen.
    if card == nil, let talker, settings.connected.contains(talker) { voiceAgain(talker) }
    // The window was closed, or another group was open, in the middle of something.
    if case .pick(let job) = page {
      look(job)
      if pick?.isPlan == true { return }
    }
    if settings.claudePlans, settings.useClaudeTask || settings.useClaudeDecision {
      checkPlan()
    }
    if settings.useChatGPTTask { checkChatGPT() }
  }
  private func checkPlan() {
    guard settings.claudePlans, plan.allowed, plan.state != .signingIn else { return }
    Task { @MainActor [plan] in await plan.check() }
  }
  private func checkChatGPT(again: Bool = false) {
    guard settings.chatGPTPlans, chatGPT.allowed else { return }
    Task { @MainActor [chatGPT] in await chatGPT.check(again: again) }
  }

  // MARK: Moving around

  func home() {
    after = nil
    move(.jobs)
  }
  func openKeys() {
    news = nil
    move(.keys)
    checkChatGPT()
  }
  func openChecks() {
    news = nil
    move(.checks)
  }
  func openLast() {
    news = nil
    move(.last)
  }
  func openModels(_ job: Job) { move(.models(job)) }
  func openName(_ job: Job) { move(.name(job)) }
  /// From the list back to who does the job, with the same one still chosen.
  func back(to job: Job) {
    move(.pick(job))
    look(job)
  }

  func open(_ job: Job, at helper: Helper? = nil) {
    news = nil
    wanted = [:]
    onlyPlan = false
    ownBrain = isLive ? settings.useTaskForLive : settings.brain != nil
    pick = helper ?? current(job)
    // Nobody thinks yet: show the first one, so the page is never empty.
    guessed = pick == nil && job == .think
    if guessed { pick = guess() }
    move(.pick(job))
    if job == .think, pick != .chatGPT, !guessed { checkChatGPT() }
    if job == .listen {
      // Ollama Cloud belongs in this list only when it has somebody who can listen.
      Task { @MainActor [shelf] in await shelf.load(.speech, .company(.ollama)) }
    }
    look(job)
  }

  /// A plan the person already has comes first: Claude's, or ChatGPT's when only that one is here.
  private func guess() -> Helper? {
    let plans = Job.think.helpers(settings).filter(\.isPlan)
    if plans.contains(.chatGPT), !plan.state.usable, chatGPT.found || chatGPT.state.usable,
      !plans.contains(.plan) || [.missing, .outdated].contains(plan.state)
    {
      return .chatGPT
    }
    return plans.first { $0 == .plan } ?? (chatGPT.found ? .chatGPT : .local)
  }

  func choose(_ helper: Helper?) {
    guard case .pick(let job) = page, helper != pick else { return }
    ears.stop()
    guessed = false
    pick = helper
    look(job)
  }

  private func move(_ next: Page) {
    rest()
    // Leaving a sign-in halfway ends it, like before.
    if case .pick = next {} else {
      plan.cancelSignIn()
      chatGPT.cancelSignIn()
    }
    page = next
  }
  /// Nothing listens, and nothing that is still on its way changes anything any more.
  private func rest() {
    turn = UUID()
    busy = nil
    watching?.cancel()
    watching = nil
    owed = ""
    ears.stop()
  }
  /// Another group was opened on the left.
  func leave() {
    rest()
    plan.cancelSignIn()
    chatGPT.cancelSignIn()
  }

  /// The window closes. Nothing goes on by itself.
  func close() {
    after = nil
    leave()
    smile?.cancel()
    shelf.close()
    putAway()
  }

  // MARK: One job

  private var isLive: Bool { settings.mode == .native && !settings.isUniversalLive }
  /// The company that hears everything while it talks for Saga.
  var talker: Provider? { isLive ? settings.liveModel.provider : nil }
  /// Whether this Mac knows the person's language.
  var macHears: Bool { outside.hears }
  /// The one it does know, when that isn't the one on the screen.
  var otherTongue: String? { outside.hears ? outside.tongue.flatMap { $0 == SagaLanguage.code ? nil : $0 } : nil }

  func current(_ job: Job) -> Helper? {
    switch job {
    case .think: settings.thinker
    case .listen: isLive ? .company(settings.liveModel.provider) : settings.ears
    case .quick: settings.nativePreset ? nil : settings.quickHelper
    case .talk: isLive ? .company(settings.liveModel.provider) : nil
    }
  }

  /// Everybody who could do it, the one who comes with it first.
  func choices(_ job: Job) -> [Helper?] {
    let others = job.helpers(settings).map(Optional.some)
    switch job {
    case .think: return others
    case .talk: return [nil] + others
    case .quick: return settings.nativePreset ? [nil] : [nil] + others
    case .listen:
      let cloud = Helper.company(.ollama)
      let hears = settings.ears == cloud || !shelf.rows(.speech, cloud).isEmpty
      let live = isLive && !others.contains(current(.listen)) ? [current(.listen)] : []
      return live + others.prefix(2) + (hears ? [cloud] : []) + others.dropFirst(2)
    }
  }

  func title(_ helper: Helper?, _ job: Job) -> String {
    guard let helper else {
      return job == .talk ? translated("Nobody") : settings.thinker?.name ?? translated("Your brain")
    }
    if job == .quick, helper == .company(.ollama), clefLeads { return "Clef" }
    if job == .think || job == .quick, helper == .company(.anthropic), settings.claudePlans {
      return translated("Claude with a key")
    }
    return helper.name
  }
  /// Ollama Cloud is in the quick list for Clef, unless somebody picked another model there.
  private var clefLeads: Bool {
    guard let entry = model(.quick, .company(.ollama)) else { return true }
    return ModelShelf.isClef(entry.id)
  }

  func note(_ helper: Helper?, _ job: Job) -> String {
    guard let helper else { return job == .talk ? translated("I write my answers") : translated("does these too") }
    if helper == .mac, !outside.hears { return translated("doesn’t know your language") }
    if helper.free { return translated("free") }
    if helper == .plan {
      if case .bad(let why) = outside.plan.mark { return why }
      return job == .quick && settings.brain == .plan
        ? translated("a quicker one, your plan") : translated("your plan")
    }
    if helper == .chatGPT {
      if outside.chatGPT == .signedOut, settings.brain != .chatGPT {
        return chatGPT.found ? translated("found on this Mac, sign in") : translated("your plan, sign in once")
      }
      switch outside.chatGPT.mark {
      case .bad(let why), .plain(let why): return why
      default: return translated("your plan")
      }
    }
    guard let provider = helper.provider else { return "" }
    let saved = settings.connected.contains(provider)
    if job == .quick, provider == .ollama, clefLeads {
      return saved ? translated("Ollama Cloud, key saved") : translated("needs an Ollama Cloud key")
    }
    if job == .quick, saved, helper == settings.brain { return translated("a quicker one, small extra cost") }
    return saved ? translated("key saved") : translated("needs a key")
  }

  /// The model that would be used. Nil while the list loads, or when the person has to pick one.
  func model(_ job: Job, _ helper: Helper?) -> CatalogEntry? {
    guard let role = job.role, let helper, helper != .mac else { return nil }
    if let entry = wanted[.init(role: role, helper: helper)] { return entry }
    if helper == .plan {
      return Self.entry(role == .decision ? settings.claudeDecisionModel : settings.claudeModel)
    }
    return shelf.start(role, helper)
  }
  static func entry(_ model: ClaudeModel) -> CatalogEntry {
    CatalogEntry(model.rawValue, support: .images, name: model.title)
  }
  func rows(_ job: Job) -> [CatalogEntry] {
    guard let role = job.role, let pick else { return [] }
    return pick == .plan ? ClaudeModel.allCases.map(Self.entry) : shelf.rows(role, pick)
  }

  /// How the model got there, in a few words.
  func origin(_ job: Job) -> String {
    guard let role = job.role, let pick else { return "" }
    if wanted[.init(role: role, helper: pick)] != nil { return translated("You picked") }
    if pick == .plan || shelf.last(role, pick) != nil {
      return isNow(job) ? translated("In use") : translated("Last time")
    }
    return pick == .local ? translated("Found on this Mac") : translated("Picked for you")
  }

  func want(_ entry: CatalogEntry, for job: Job) {
    guard let role = job.role, let pick else { return }
    wanted[.init(role: role, helper: pick)] = entry
    move(.pick(job))
  }

  /// Names that aren't in a list. Everywhere else the list is all there is.
  func canType(_ job: Job) -> Bool {
    switch (job, pick) {
    case (.think, .local), (.think, .company), (.quick, .local), (.listen, .company(.fish)): true
    default: false
    }
  }
  private func fits(_ name: String, _ job: Job) -> Bool {
    switch (job, pick) {
    case (.think, .local): LocalOllama.isAllowedTask(name)
    case (.think, .company(let provider)): provider.allows(name)
    case (.quick, .local): LocalOllama.isAllowedDecision(name)
    case (.listen, .company(.fish)): SpeechCatalog.fishID(name)
    default: false
    }
  }
  enum Typed: Equatable { case fine, wrong, cloud, unknown(near: String?) }
  /// Looks in the list first. A name nobody knows can still be right, so the person decides.
  func typed(_ text: String, for job: Job, anyway: Bool = false) -> Typed {
    let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard fits(name, job) else {
      let cloud = pick == .local && (name.hasSuffix(":cloud") || name.hasSuffix("-cloud"))
      return cloud ? .cloud : .wrong
    }
    let known = rows(job)
    if let row = known.first(where: { $0.id == name }) {
      want(row, for: job)
      return .fine
    }
    if known.isEmpty || anyway {
      want(CatalogEntry(name), for: job)
      return .fine
    }
    let near = known.map { ($0.id, Self.distance($0.id.lowercased(), name.lowercased())) }
      .min { $0.1 < $1.1 }
    return .unknown(near: near.flatMap { $0.1 < 4 ? $0.0 : nil })
  }
  static func distance(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b)
    guard abs(a.count - b.count) < 4 else { return 99 }
    var row = Array(0...b.count)
    for i in a.indices {
      var last = row[0]
      row[0] = i + 1
      for j in b.indices {
        let old = row[j + 1]
        row[j + 1] = min(old + 1, row[j] + 1, last + (a[i] == b[j] ? 0 : 1))
        last = old
      }
    }
    return row[b.count]
  }

  private func look(_ job: Job) {
    watching?.cancel()
    watching = nil
    guard let role = job.role, let helper = pick else { return }
    if helper == .plan, guessed { return lookFurther() }
    if helper == .plan { return checkPlan() }
    if helper == .chatGPT { return lookAtChatGPT() }
    guard helper != .mac else { return }
    watching = Task { @MainActor [weak self] in
      guard let self else { return }
      await self.shelf.load(role, helper)
      // Ollama may be starting, or somebody is getting a model right now. Look again by itself.
      while helper == .local, self.shelf.rows(role, helper).isEmpty, !Task.isCancelled {
        do { try await Task.sleep(for: self.patience) } catch { return }
        await self.shelf.load(role, helper, again: true)
      }
    }
  }
  /// Nobody was picked yet. Without Claude Code, a ChatGPT that is on this Mac is the better guess.
  private func lookFurther() {
    watching = Task { @MainActor [weak self, plan, chatGPT, settings] in
      async let claude: Void = plan.check()
      async let other: Void = settings.chatGPTPlans ? chatGPT.check() : ()
      _ = await (claude, other)
      guard let self, !Task.isCancelled, self.guessed, self.page == .pick(.think),
        self.pick == .plan, let better = self.guess(), better != .plan
      else { return }
      self.pick = better
      self.look(.think)
    }
  }
  /// Its list of models can only be asked for once somebody is signed in.
  private func lookAtChatGPT(again: Bool = false) {
    watching = Task { @MainActor [shelf, chatGPT] in
      await chatGPT.check(again: again)
      // Also when the person already went on to its list of models.
      guard chatGPT.state.usable else { return }
      await shelf.load(.task, .chatGPT, again: again)
    }
  }
  func lookAgain(_ job: Job) {
    if pick == .plan { return checkPlan() }
    if pick == .chatGPT { return lookAtChatGPT(again: true) }
    guard let role = job.role, let pick else { return }
    Task { @MainActor [shelf] in await shelf.load(role, pick, again: true) }
  }

  /// Exactly what is on the page is what is in use.
  func isNow(_ job: Job) -> Bool {
    guard pick == current(job) else { return false }
    let now = JobChoices(settings)
    if job == .talk {
      return pick == nil
        || !settings.liveTextOnly && (ownBrain == settings.useTaskForLive || settings.brain == nil)
    }
    if job == .listen, isLive { return true }
    // Who talks also thinks, with a model of its own, until the person picks one.
    if job == .think, settings.nativePreset {
      return pick.map { wanted[.init(role: .task, helper: $0)] == nil } ?? true
    }
    guard let role = job.role, let pick,
      let want = wanted[.init(role: role, helper: pick)]
    else { return true }
    switch job {
    case .think:
      switch now.brain {
      case .plan(let model): return model.rawValue == want.id
      case .chatGPT(let entry), .local(let entry), .company(_, let entry): return entry.id == want.id
      case .nobody: return false
      }
    case .listen: return now.ears?.model == want.id
    case .quick:
      switch now.quick {
      case .plan(let model): return model.rawValue == want.id
      case .local(let id), .company(_, let id): return id == want.id
      case .brain: return false
      }
    case .talk: return true
    }
  }

  func press(_ job: Job) -> Press {
    guard let pick else { return isNow(job) ? .done : .use }
    if job == .quick, settings.nativePreset { return .done }
    if pick == .plan {
      switch plan.state {
      case .unknown, .checking: return .wait(translated("Looking for Claude…"))
      case .signedOut, .noPlan: return .signIn
      case .signingIn: return .cancelSignIn
      case .missing, .outdated: return job == .think ? .ownKey : .again
      case .ready, .usedUp, .stopped, .slow: return isNow(job) ? .done : .use
      }
    }
    if pick == .chatGPT {
      switch chatGPT.state {
      case .unknown, .checking: return .wait(translated("Looking for ChatGPT…"))
      case .signedOut, .noUse: return .continueWithChatGPT
      case .signingIn: return .cancelSignIn
      case .notEligible: return .ownKey
      case .usedUp: return .usage
      case .ready, .stopped, .slow, .offline: break
      }
    }
    if let provider = pick.provider, !settings.connected.contains(provider) { return .key(provider) }
    guard let role = job.role else { return isNow(job) ? .done : .use }
    if pick == .mac { return !outside.hears ? .wait(translated("Not on this Mac")) : isNow(job) ? .done : .use }
    // Also for who already does it: a tick on somebody who can't answer would be a lie.
    let trouble = shelf.trouble(role, pick)
    if trouble == .key, let provider = pick.provider { return .fix(provider) }
    if trouble == .noOllama { return .openOllama }
    if gone(job) { return shelf.rows(role, pick).isEmpty ? .openOllama : .models }
    if isNow(job) { return .done }
    if model(job, pick) != nil { return .use }
    if trouble != nil { return .again }
    if !shelf.rows(role, pick).isEmpty { return .models }
    if case .ready = shelf.lists[.init(role: role, helper: pick)] {
      return pick == .local ? .openOllama : .again
    }
    return .wait(translated("Looking…"))
  }

  /// Ollama's list is everything there is on this Mac, so a model that isn't in it was deleted.
  func gone(_ job: Job) -> Bool {
    guard let role = job.role, pick == .local, wanted[.init(role: role, helper: .local)] == nil,
      let entry = model(job, .local)
    else { return false }
    return shelf.misses(entry.id, role, .local)
  }

  // MARK: Pressing it

  func go(_ job: Job) {
    switch press(job) {
    case .done: home()
    case .use: use(job)
    case .models: openModels(job)
    case .again: lookAgain(job)
    case .openOllama: openOllama()
    case .signIn: plan.signIn()
    case .cancelSignIn: pick == .chatGPT ? chatGPT.cancelSignIn() : plan.cancelSignIn()
    case .ownKey: choose(.company(pick == .chatGPT ? .openAI : .anthropic))
    case .continueWithChatGPT: continueWithChatGPT()
    case .usage: openUsage()
    case .key(let provider), .fix(let provider): ask([provider], then: .look(job))
    case .wait: break
    }
  }

  // MARK: ChatGPT

  /// OpenAI's own page opens in the browser. Whoever comes back from it wants to use the plan.
  func continueWithChatGPT(another: Bool = false) {
    guard page == .pick(.think), pick == .chatGPT else { return }
    guessed = false
    let signing = chatGPT.signIn(another: another)
    let mine = turn
    Task { @MainActor [weak self] in
      let worked = await signing.value
      guard let self else { return }
      guard worked else { return }
      // Another account can have other models.
      let old = self.shelf.start(.task, .chatGPT)
      self.shelf.forget(.chatGPT)
      guard self.turn == mine, self.pick == .chatGPT else { return }
      await self.shelf.load(.task, .chatGPT)
      guard self.turn == mine, self.pick == .chatGPT, self.card == nil else { return }
      guard self.isNow(.think) else { return self.use(.think) }
      guard let old, self.shelf.misses(old.id, .task, .chatGPT) else { return self.settle() }
      // This account doesn't have the model that was in use.
      guard let entry = self.shelf.start(.task, .chatGPT),
        (try? self.chosen(.think).apply(to: self.settings)) != nil
      else { return self.openModels(.think) }
      self.settle()
      self.news = News(
        text: translated(
          "This account doesn’t have \(ModelName(old).title). I think with \(ModelName(entry).title) now."))
    }
  }
  /// It was already chosen and only had to be signed in again.
  private func settle() {
    guard press(.think) == .done else { return }
    changed()
    move(.jobs)
    filled += 1
    beGlad()
    greet()
  }
  private func greet() {
    guard settings.brain == .chatGPT, !settings.chatGPTGreeted, card == nil else { return }
    settings.greetedChatGPT()
    card = .greet
  }
  func anotherChatGPT() {
    open(.think, at: .chatGPT)
    continueWithChatGPT(another: true)
  }
  func openUsage() { visit(ChatGPTAddress.usage) }

  func askToLeaveChatGPT() {
    problem = nil
    card = .leave
  }
  func leaveChatGPT() {
    guard card == .leave, !checking else { return }
    let allowed = Allowed(settings)
    checking = true
    let mine = UUID()
    attempt = mine
    Task { @MainActor [weak self, chatGPT] in
      let end = await chatGPT.signOut()
      guard let self else { return }
      self.shelf.forget(.chatGPT)
      self.changed()
      if self.attempt == mine { self.checking = false }
      guard end != .kept else {
        if self.attempt == mine {
          self.problem = translated("This Mac couldn’t forget the sign-in. Is your keychain unlocked?")
        }
        return
      }
      if self.card == .leave { self.card = nil }
      let off = Self.words(allowed.subtracting(Allowed(self.settings)))
      self.news = News(
        text: translated("You’re signed out of ChatGPT.")
          + (end == .untold
            ? " " + translated("I couldn’t tell ChatGPT, so take Saga off in its settings too.") : "")
          + (off.isEmpty ? "" : " " + off))
    }
  }

  private func use(_ job: Job) {
    // A list that took too long, or a company that went away while a card was open.
    guard press(job) == .use else { return }
    if let provider = pick?.provider, job == .listen || job == .talk,
      !settings.mayHear(provider, with: job == .listen ? model(.listen, pick)?.id : nil)
    {
      card = .hears(provider, job == .listen ? onward(job) : nil, .use(job))
      return
    }
    if job == .listen, isLive {
      card = .silence(settings.liveModel, .use(job))
      return
    }
    // Who is picked to talk, talks.
    if job == .talk, pick != nil { settings.setLiveTextOnly(false) }
    do {
      try commit(chosen(job))
    } catch {
      news = News(text: translated("That didn’t work. Is the key still there?"))
    }
  }

  /// OpenRouter passes everything on. Which company runs the model is up to OpenRouter, and often
  /// that isn't who made it, so only the model has a name here.
  func onward(_ job: Job) -> String? {
    guard pick == .company(.openRouter), let entry = model(job, pick) else { return nil }
    return ModelName(entry).title
  }

  private func chosen(_ job: Job) throws -> JobChoices {
    var next = JobChoices(settings)
    let entry = model(job, pick)
    switch job {
    case .think:
      guard let entry else { throw Stop.invalidModel }
      switch pick {
      case .plan: next.brain = .plan(ClaudeModel(rawValue: entry.id) ?? settings.claudeModel)
      case .chatGPT: next.brain = .chatGPT(entry)
      case .local: next.brain = .local(entry)
      case .company(let provider): next.brain = .company(provider, entry)
      case .mac, nil: throw Stop.invalidModel
      }
      if case .company(let model, _) = next.talk { next.talk = .company(model, ownBrain: true) }
      if onlyPlan, pick?.isPlan == true { next.quick = .brain }
    case .listen:
      next.ears = try pick.flatMap { helper in
        helper == .mac ? nil : try SpeechSelection(helper.source, entry?.id ?? "")
      }
      next.talk = .nobody
    case .quick:
      switch pick {
      case nil: next.quick = .brain
      case .plan:
        next.quick = .plan(entry.flatMap { ClaudeModel(rawValue: $0.id) } ?? settings.claudeDecisionModel)
      case .local: next.quick = .local(entry?.id ?? "")
      case .company(let provider):
        guard let route = QuickRoute(rawValue: provider.id) else { throw Stop.invalidModel }
        next.quick = .company(route, entry?.id ?? "")
      case .mac, .chatGPT: throw Stop.invalidModel
      }
    case .talk:
      next.talk =
        LiveModel(pick).map { .company($0, ownBrain: ownBrain && settings.brain != nil) } ?? .nobody
    }
    return next
  }

  /// Everything the person chooses goes through here, so what goes off is always said.
  private func commit(_ next: JobChoices) throws {
    let before = JobChoices(settings), allowed = Allowed(settings), ready = settings.configured
    let saw = settings.sharing
    try next.apply(to: settings)
    changed()
    let off = allowed.subtracting(Allowed(settings))
    let undo = ready && before != JobChoices(settings) ? before : nil
    let blind = saw && settings.sharingStep == .imageModel
      ? translated("This one can’t look at pictures, so I won’t see your screen.") : ""
    let text = [blind, Self.words(off), owed].filter { !$0.isEmpty }.joined(separator: " ")
    move(.jobs)
    owed = ""
    filled += 1
    news = text.isEmpty && undo == nil ? nil : News(text: text, undo: undo, off: off)
    beGlad()
    greet()
    let back = after
    after = nil
    back?()
  }

  /// What went off with the last brain, and that it stays off until the person says yes again.
  static func words(_ off: Allowed, stay: Bool = false) -> String {
    let names = Allowed.names.filter { off.contains($0.0) }.map(\.1)
    guard let first = names.first else { return "" }
    switch off {
    case .memory:
      return stay
        ? translated("Remembering stays off. Turn it on again if you like.")
        : translated(
          "Remembering is off now, because your yes was for somebody else. Turn it on again if you like.")
    case .windows:
      return stay
        ? translated("The windows you use stay off. Turn them on again if you like.")
        : translated(
          "The windows you use are off now, because your yes was for somebody else. Turn them on again if you like.")
    default:
      let rest = names.dropFirst().map(\.startingSmall)
      let list = ([first] + rest).formatted(.list(type: .and).locale(SagaLanguage.lists))
      return stay
        ? translated("\(list) stay off. Turn them on again if you like.")
        : translated(
          "\(list) are off now, because your yes was for somebody else. Turn them on again if you like.")
    }
  }

  func undo() {
    guard let last = news, let before = last.undo else { return }
    news = nil
    let allowed = Allowed(settings)
    do {
      try before.apply(to: settings)
      changed()
      beGlad()
      // The yes doesn't come back by itself, and one given since then is over too.
      let off = last.off.union(allowed).subtracting(Allowed(settings))
      if !off.isEmpty { news = News(text: translated("That’s back.") + " " + Self.words(off, stay: true)) }
    } catch { news = News(text: translated("I couldn’t put it back. One of them needs its key again.")) }
  }
  func dismissNews() { news = nil }

  private func beGlad() {
    smile?.cancel()
    glad = true
    smile = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
      self?.glad = false
    }
  }

  // MARK: All four at once

  func setUp(_ ready: ReadyMade, with company: Provider? = nil) {
    guard busy == nil else { return }
    news = nil
    let mine = UUID()
    turn = mine
    busy = ready
    Task { @MainActor [weak self] in
      guard let self, self.turn == mine else { return }
      do {
        let next = try await self.fill(ready, company)
        guard self.turn == mine else { return }
        self.busy = nil
        guard let next else { return }
        if ready == .loud { self.settings.setLiveTextOnly(false) }
        try self.commit(next)
      } catch {
        guard self.turn == mine else { return }
        self.busy = nil
        self.news = News(text: translated("That didn’t work. Try again in a moment."))
      }
    }
  }

  /// Nil when something has to be asked first. The question is on the screen by then.
  private func fill(_ ready: ReadyMade, _ company: Provider?) async throws -> JobChoices? {
    let mine = turn
    switch ready {
    case .mac:
      await shelf.load(.task, .local, again: true)
      guard turn == mine else { return nil }
      guard let entry = shelf.start(.task, .local), shelf.rows(.task, .local).contains(entry) else {
        open(.think, at: .local)
        return nil
      }
      return JobChoices(brain: .local(entry))
    case .apps:
      guard settings.connected.contains(.ollama) else {
        ask([.ollama], then: .setup(.apps))
        return nil
      }
      let cloud = Helper.company(.ollama)
      async let brains = shelf.load(.task, cloud)
      async let quick = shelf.load(.decision, cloud)
      _ = await (brains, quick)
      guard turn == mine else { return nil }
      if shelf.trouble(.task, cloud) == .key {
        ask([.ollama], then: .setup(.apps))
        return nil
      }
      guard let entry = shelf.start(.task, cloud) else {
        open(.think, at: cloud)
        return nil
      }
      // Clef is an extra. Without it the brain finds the buttons.
      let clef = shelf.rows(.decision, cloud).filter { ModelShelf.isClef($0.id) }
      let choice =
        ModelShelf.starters(.decision, cloud).first { id in clef.contains { $0.id == id } }
        ?? clef.first?.id
      return JobChoices(
        brain: .company(.ollama, entry), quick: choice.map { .company(.ollama, $0) } ?? .brain)
    case .plan:
      async let claude: Void = settings.claudePlans ? plan.check() : ()
      async let other: Void = settings.chatGPTPlans ? chatGPT.check() : ()
      _ = await (claude, other)
      guard turn == mine else { return nil }
      let working = ready.helpers(settings).filter {
        $0 == .plan ? plan.state.usable : chatGPT.state.usable
      }
      // Two plans: the one that thinks already, or else the person says which.
      guard let helper = working.count == 1 ? working[0] : working.first(where: { $0 == settings.brain })
      else {
        open(.think, at: working.first ?? guess())
        onlyPlan = true
        return nil
      }
      if helper == .plan { return JobChoices(brain: .plan(settings.claudeModel)) }
      await shelf.load(.task, .chatGPT)
      guard turn == mine else { return nil }
      guard let entry = shelf.start(.task, .chatGPT) else {
        open(.think, at: .chatGPT)
        onlyPlan = true
        return nil
      }
      return JobChoices(brain: .chatGPT(entry))
    case .loud:
      let both: [Provider] = [.openAI, .gemini]
      let saved = both.filter(settings.connected.contains)
      // Both keys are there: the brain's own company talks.
      let own = settings.brain?.provider.flatMap { saved.contains($0) ? $0 : nil }
      guard let provider = company ?? own ?? saved.first,
        settings.connected.contains(provider),
        let model = LiveModel(.company(provider))
      else {
        ask(both, then: .setup(.loud))
        return nil
      }
      guard settings.mayHear(provider) else {
        card = .hears(provider, nil, .setup(.loud))
        asked = provider
        return nil
      }
      return JobChoices(brain: .nobody, ears: settings.speech, talk: .company(model, ownBrain: false))
    }
  }

  // MARK: Keys

  func ask(_ companies: [Provider], then step: Step) {
    putAway()
    rest()
    asked = companies.count == 1 ? companies[0] : nil
    card = .key(companies, step)
  }
  func replace(_ provider: Provider) { ask([provider], then: .stay) }
  /// Something else is being pasted, so the refused key is out of the question.
  func retype() {
    guard refused, !checking else { return }
    problem = nil
    refused = false
    held = nil
  }
  func choose(company: Provider) {
    guard case .key(let companies, _) = card, companies.contains(company), !checking else { return }
    guard company != asked else { return }
    asked = company
    problem = nil
    refused = false
    held = nil
  }

  func save(_ text: String, account: String = "") {
    guard case .key(let companies, let step) = card, !checking else { return }
    let secret = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let known = Provider.whose(secret)
    if asked == nil, let known { choose(company: known) }
    guard let provider = asked else {
      let names = companies.map(\.name).formatted(.list(type: .or).locale(SagaLanguage.lists))
      problem = translated("Is it from \(names)?")
      return
    }
    // A key goes to its own company and nobody else, not even to be told that it's wrong.
    if let known, known != provider {
      problem = translated("That looks like a key from \(known.name).")
      return
    }
    let credential: Credential
    do { credential = try Credential(secret, account: account, for: provider) } catch {
      problem =
        secret.count < 8
        ? translated("That looks too short for a key.")
        : provider == .cloudflare && (try? Credential(secret, for: .openAI)) != nil
          ? translated("The account ID has 32 letters and numbers. Is all of it there?")
          : translated("That doesn’t look like a key. Copy it again?")
      return
    }
    problem = nil
    refused = false
    held = nil
    checking = true
    let mine = UUID()
    attempt = mine
    Task { @MainActor [weak self] in
      guard let self else { return }
      let answer = await self.shelf.ask(provider, about: credential)
      // Put away, or another try is on the screen by now. Nothing was saved.
      guard self.attempt == mine else { return }
      self.checking = false
      if answer == .refused {
        self.problem = translated("\(provider.name) didn’t take that key. Is all of it there?")
        self.refused = true
        self.held = credential
        return
      }
      self.keep(provider, credential, answer, step)
    }
  }
  /// Some keys do the work without being allowed to show a list, so the person decides.
  func keepKey() {
    guard refused, let held, case .key(_, let step) = card, let provider = asked else { return }
    keep(provider, held, .good, step)
  }

  /// Only here a key is saved, and only here what ran on the old one ends.
  private func keep(
    _ provider: Provider, _ credential: Credential, _ answer: ModelShelf.KeyAnswer, _ step: Step
  ) {
    let before = JobChoices(settings), allowed = Allowed(settings)
    do { try settings.save(provider, credential: credential) } catch {
      problem = translated("This Mac couldn’t keep the key. Is your keychain unlocked?")
      return
    }
    shelf.forget(provider)
    changed()
    card = nil
    problem = nil
    refused = false
    held = nil
    let doubt =
      switch answer {
      case .good, .refused: ""
      case .offline: " " + translated("I couldn’t reach \(provider.name) to try it.")
      case .untold: " " + translated("\(provider.name) only shows if it works when you ask something.")
      }
    let text = doubt + lost(provider, before, allowed)
    owed = step == .stay || text.isEmpty ? "" : translated("Key saved.") + text
    if step == .stay { news = News(text: translated("Key saved.") + text) }
    carry(step)
    if !owed.isEmpty { news = News(text: owed) }
    if card == nil { voiceAgain(provider) }
  }

  /// Somebody who talks out loud got another key. Their account may be another one too.
  private func voiceAgain(_ provider: Provider) {
    guard talker == provider, !settings.mayHear(provider) else { return }
    card = .hears(provider, nil, .stay)
  }

  /// A new key can be somebody else's account, so what ran on the old one waits for a yes.
  private func lost(_ provider: Provider, _ before: JobChoices, _ allowed: Allowed) -> String {
    let now = JobChoices(settings)
    let gone =
      switch (before.ears != now.ears, before.quick != now.quick) {
      case (true, true):
        translated(
          "\(provider.name) no longer listens or makes the quick decisions, until you pick it again.")
      case (true, false): translated("\(provider.name) no longer listens, until you pick it again.")
      case (false, true):
        translated("\(provider.name) no longer makes the quick decisions, until you pick it again.")
      case (false, false): ""
      }
    let off = allowed.subtracting(Allowed(settings))
    return (gone.isEmpty ? "" : " " + gone) + (off.isEmpty ? "" : " " + Self.words(off))
  }

  func askToRemove(_ provider: Provider) {
    problem = nil
    card = .remove(provider)
  }
  func remove(_ provider: Provider) {
    let before = JobChoices(settings), allowed = Allowed(settings)
    do {
      try settings.remove(provider)
      shelf.forget(provider)
      changed()
      card = nil
      news = News(text: translated("The \(provider.name) key is gone.") + lost(provider, before, allowed))
    } catch { problem = translated("This Mac couldn’t remove the key. Is your keychain unlocked?") }
  }

  // MARK: Cards

  func agree() {
    switch card {
    case .hears(let provider, _, let step):
      let ears = step == .use(.listen) || step == .listen
      settings.letHear(provider, with: ears ? model(.listen, pick)?.id : nil)
      card = nil
      carry(step)
    case .silence(_, let step):
      card = nil
      if case .use(let job) = step { try? commit(chosen(job)) }
    default: break
    }
  }
  func putAway() {
    let last = card
    attempt = UUID()
    card = nil
    problem = nil
    refused = false
    checking = false
    held = nil
    // No yes for the new account, so nobody talks until the person picks somebody.
    if case .hears(let provider, _, _) = last, talker == provider, !settings.mayHear(provider) {
      settings.selectUniversalLive()
      changed()
      news = News(text: translated("\(provider.name) no longer talks out loud, until you pick it again."))
    }
  }

  private func carry(_ step: Step) {
    switch step {
    case .stay: break
    case .look(let job): look(job)
    case .use(let job): use(job)
    case .listen: tryIt()
    case .setup(let ready): setUp(ready, with: ready == .loud ? asked : nil)
    }
  }

  // MARK: Trying a voice

  func tryIt() {
    guard case .pick(.listen) = page, let pick else { return }
    if ears.listening { return ears.stop() }
    if let provider = pick.provider,
      !settings.mayHear(provider, with: model(.listen, pick)?.id)
    {
      card = .hears(provider, onward(.listen), .listen)
      return
    }
    guard pick != .mac else { return ears.start(nil) }
    guard let entry = model(.listen, pick),
      let who = try? SpeechSelection(pick.source, entry.id)
    else { return }
    ears.start(who)
  }
  var canTry: Bool {
    guard let pick else { return false }
    if pick == .mac { return outside.hears }
    if let provider = pick.provider, !settings.connected.contains(provider) { return false }
    // The company that talks out loud has no words of its own to show here.
    return model(.listen, pick) != nil
  }

  // MARK: Out of the window

  func openOllama() {
    let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama")
    visit(app ?? URL(string: "https://ollama.com/download")!)
  }
  func openKeyPage(_ provider: Provider) {
    if let page = provider.keyPage { visit(page) }
  }
}

extension Provider {
  /// What people call it. Claude is the one thing Anthropic is known for here.
  var name: String { Helper.company(self).name }

  /// Whose key this is, when its first letters say so. Nil for everybody else.
  static func whose(_ key: String) -> Provider? {
    let starts: [(String, Provider)] = [
      ("sk-ant-", .anthropic), ("sk-or-", .openRouter), ("sk-proj-", .openAI), ("AIza", .gemini),
    ]
    return starts.first { key.hasPrefix($0.0) }?.1
  }

  /// Where a key comes from. Checked 22 Dec 2026.
  var keyPage: URL? {
    let page =
      switch self {
      case .openAI: "https://platform.openai.com/api-keys"
      case .gemini: "https://aistudio.google.com/apikey"
      case .anthropic: "https://platform.claude.com/settings/keys"
      case .ollama: "https://ollama.com/settings/keys"
      case .openRouter: "https://openrouter.ai/settings/keys"
      case .cloudflare: "https://dash.cloudflare.com/profile/api-tokens"
      case .soniox: "https://console.soniox.com"
      case .fish: "https://fish.audio/app/api-keys/"
      }
    return URL(string: page)
  }
}

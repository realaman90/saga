import AppKit
import SwiftUI

/// Made-up companies, keys and lists, so Settings can be drawn and pressed without a network, a
/// keychain or a microphone.
@MainActor struct SettingsStand {
  let defaults: UserDefaults
  let vault = TestVault()
  let files: MemoryFiles
  let prefs: Preferences
  let desk = Desk()
  /// What the companies would answer.
  @MainActor final class Desk {
    var lists = [ModelShelf.Spot: [CatalogEntry]]()
    var trouble = [Helper: Stop]()
    var asked = [ModelShelf.Spot]()
    /// The companies that were shown a key.
    var shown = [Provider]()
    var world = JobLine.World(plan: .ready)
    var visited = [URL]()
    var ears = [StandIn]()
    /// Holds every answer back until it is let go.
    var slow = false
  }
  /// A microphone that hears what the test says.
  @MainActor final class StandIn: Listener {
    let who: SpeechSelection?
    let meter = LevelMeter()
    var refuse: String?
    var send: ((String) -> Void)?
    var failed: ((String) -> Void)?
    var closed = false
    init(_ who: SpeechSelection?) { self.who = who }
    func requestAccess(_ reply: @escaping @MainActor (String?) -> Void) { reply(refuse) }
    func record(send: @escaping (String) -> Void, failed: @escaping (String) -> Void) throws {
      self.send = send
      self.failed = failed
    }
    func close() { closed = true }
  }

  init(_ keys: [Provider] = [], plans: Bool = true) throws {
    defaults = UserDefaults.forTest()
    // Its own memory. Without one, a page that shows what is remembered opens the real notes.
    files = try NativeChecks.memoryFiles()
    prefs = Preferences(
      defaults: defaults, vault: vault, memory: MemoryStore(files: files), claudePlans: plans,
      chatGPTPlans: plans)
    for key in keys { try add(key) }
    let e = { (id: String, name: String?) in CatalogEntry(id, support: .images, name: name) }
    desk.lists = [
      .init(role: .task, helper: .local): [e("gemma4:e4b", nil), e("qwen3.5:9b", nil)],
      .init(role: .task, helper: .company(.openAI)): [
        e("gpt-6-luna", nil), e("gpt-6.1-terra", nil), e("gpt-6.2-sol", nil),
      ],
      .init(role: .task, helper: .chatGPT): [
        ("gpt-6.3-astra", "GPT-6.3 Astra"), ("gpt-6.2-astra", "GPT-6.2 Astra"),
        ("gpt-6.2-sol", "GPT-6.2 Sol"), ("gpt-6.1-terra", "GPT-6.1 Terra"),
        ("gpt-6-luna", "GPT-6 Luna"),
      ].map { CatalogEntry($0.0, support: .images, efforts: [.low, .medium, .high, .xhigh], name: $0.1) },
      .init(role: .task, helper: .company(.gemini)): [e("gemini-helium", nil)],
      .init(role: .task, helper: .company(.ollama)): [
        CatalogEntry("deepseek-v4.1:671b", support: .text), e("gemma4:31b", nil),
      ],
      .init(role: .task, helper: .company(.anthropic)): [
        e("claude-haiku-5-5", "Claude Haiku 5.5"), e("claude-sonnet-5-6", "Claude Sonnet 5.6"),
      ],
      .init(role: .task, helper: .company(.openRouter)): [
        e("anthropic/claude-sonnet-5.6", "Anthropic: Claude Sonnet 5.6"),
        CatalogEntry(
          "deepseek/deepseek-v4.1-flash-1214", support: .text, name: "DeepSeek: V4.1 Flash"),
        e("google/gemini-helium", "Google: Gemini Helium"),
        e("openai/gpt-6.2-sol", "OpenAI: GPT-6.2 Sol"),
      ],
      .init(role: .decision, helper: .company(.ollama)): [
        CatalogEntry("clef-2:35b-a3b"), CatalogEntry("clef:27b"),
      ],
      .init(role: .decision, helper: .company(.openAI)): [CatalogEntry("gpt-6-luna")],
      .init(role: .decision, helper: .company(.gemini)): Catalog.geminiDecisions.map {
        CatalogEntry($0)
      },
      .init(role: .decision, helper: .local): [CatalogEntry("clef:27b")],
      .init(role: .speech, helper: .company(.openAI)): [CatalogEntry("gpt-transcribe")],
      .init(role: .speech, helper: .company(.soniox)): [CatalogEntry("stt-rt-v6")],
      .init(role: .speech, helper: .company(.fish)): SpeechCatalog.fishRecordingIDs.map {
        CatalogEntry($0)
      },
      .init(role: .speech, helper: .company(.openRouter)): [
        ("cohere/transcribe-2", "Cohere: Transcribe 2"),
        ("deepgram/nova-3", "Deepgram: Nova-3"),
        ("elevenlabs/scribe-v3", "ElevenLabs: Scribe v3"),
        ("google/gemini-3.5-transcribe", "Google: Gemini 3.5 Transcribe"),
        ("microsoft/mai-transcribe-2.5", "Microsoft: MAI-Transcribe 2.5"),
        ("mistralai/voxtral-small-transcribe-3.1", "Mistral: Voxtral Small Transcribe 3.1"),
        ("openai/gpt-transcribe", "OpenAI: GPT Transcribe"),
        ("qwen/qwen3-asr-1.7b", "Qwen: Qwen3 ASR 1.7B"),
      ].map { CatalogEntry($0.0, name: $0.1) },
    ]
  }

  func add(_ provider: Provider) throws {
    try prefs.save(
      provider,
      credential: Credential(
        "fixture-" + UUID().uuidString, account: String(repeating: "a1", count: 16), for: provider))
  }
  func shelf() -> ModelShelf {
    ModelShelf(
      prefs,
      fetch: { [desk] spot, _ in
        desk.asked.append(spot)
        while desk.slow { try await Task.sleep(for: .milliseconds(5)) }
        if let stop = desk.trouble[spot.helper] { throw stop }
        return desk.lists[spot] ?? []
      },
      probe: { [desk] provider, credential, _ in
        desk.shown.append(provider)
        while desk.slow { try await Task.sleep(for: .milliseconds(5)) }
        if let stop = desk.trouble[.company(provider)] { throw stop }
        return try ProviderAPI(provider, credential).keyCheck() != nil
      })
  }
  func room(_ plan: ClaudePlan? = nil, chatGPT: ChatGPTPlan? = nil, tongue: String? = nil) -> BrainRoom {
    BrainRoom(
      prefs, shelf: shelf(),
      ears: Ears(patience: .milliseconds(120)) { [desk] who in
        let ear = StandIn(who)
        desk.ears.append(ear)
        return ear
      },
      plan: plan ?? ClaudePlan(allowed: false), chatGPT: chatGPT ?? ChatGPTPlan(allowed: false),
      world: { [desk] _, chatGPT in
        var world = desk.world
        world.chatGPT = chatGPT.state
        world.tongue = tongue
        return world
      },
      visit: { [desk] in desk.visited.append($0) }, patience: .milliseconds(10))
  }
  func close() {
    try? FileManager.default.removeItem(at: files.root.deletingLastPathComponent())
  }
}

extension NativeChecks {
  /// Lets everything that was started come to rest.
  @MainActor static func settle(_ until: () -> Bool = { false }) async {
    for _ in 0..<60 {
      if until() { return }
      try? await Task.sleep(for: .milliseconds(5))
    }
  }

  @MainActor static func readyForPictures() throws {
    NSApplication.shared.setActivationPolicy(.prohibited)
    NSApplication.shared.applicationIconImage = NSImage(contentsOfFile: "Resources/Saga.png")
    Logo.folder = URL(fileURLWithPath: "Resources/logos")
    Portrait.book = FaceBook(try Data(contentsOf: URL(fileURLWithPath: "Resources/saga_face.json")))
  }

  /// Every new screen, light and dark, without a window on screen. For next to the mock-ups.
  @MainActor static func settingsPictures(only: String? = nil) async throws {
    try readyForPictures()
    let folder = root.appendingPathComponent("settings-pictures")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var drawn = 0

    func draw(
      _ name: String, _ stand: SettingsStand, _ room: BrainRoom, _ section: Section = .brain,
      height: CGFloat = SettingsView.size.height, grants: MacAccess = .init(control: true, screen: true),
      account: SagaAccount? = nil, language: LanguageChoice? = nil, version: NewVersion? = nil,
      start: StartsWithMac? = nil
    ) async throws {
      if let only, !name.contains(only) { return }
      let setup = Setup()
      setup.grants = grants
      setup.section = section
      try await take(name, NSSize(width: SettingsView.size.width, height: height)) {
        SettingsView(setup: setup, settings: stand.prefs, releaseEmails: true, room: room, account: account,
          language: language ?? still(), version: version, start: start)
      }
    }
    // Never the real choice of this Mac.
    func still(picked: String? = nil, starts: Bool = true) -> LanguageChoice {
      let choice = LanguageChoice(mac: [SagaLanguage.code], saved: nil, keep: { _ in }, restart: { starts })
      choice.pick(picked)
      if !starts { choice.switchNow() }
      return choice
    }
    func take<V: View>(_ name: String, _ fixed: NSSize? = nil, _ view: () -> V) async throws {
      for dark in [false, true] {
        let host = NSHostingView(
          rootView: view().environment(\.settingsStill, true)
            .environment(\.colorScheme, dark ? .dark : .light))
        let size = fixed ?? host.fittingSize
        let window = NSWindow(
          contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
          throw Stop.screen
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(
          to: folder.appendingPathComponent("\(dark ? "dark" : "light")-\(name).png"))
        window.contentView = nil
        drawn += 1
      }
    }
    // The made-up program goes away with its owner, and the pages look for it again.
    var programs = [FakeClaude]()
    defer { programs.removeAll() }
    func plan(_ mode: String = "ready", _ status: String = FakeClaude.signedIn) async throws -> ClaudePlan {
      let program = try FakeClaude(mode, status: status)
      programs.append(program)
      let plan = program.plan()
      await plan.check()
      return plan
    }

    // The small guide beside System Settings, the first thing anybody sees of Saga.
    let guide = Setup()
    for (name, step, sees) in [
      ("control", AccessStep.control, true), ("recording", .recording, true), ("done", .done, true),
      ("recording-off", .recording, false), ("done-off", .done, false),
    ] where only == nil || "guide-\(name)".contains(only!) {
      try await take("guide-\(name)") {
        PermissionPanel(setup: guide, preview: step, sees: sees)
          .background(Color(nsColor: .windowBackgroundColor))
      }
    }

    // Another language: the question is in that one.
    let here = try SettingsStand()
    defer { here.close() }
    for code in SagaLanguage.all where code != SagaLanguage.code {
      try await draw("language-\(code)", here, here.room(), .talk, language: still(picked: code))
    }
    let other = SagaLanguage.code == "fi" ? "sv" : "fi"
    try await draw("language-stays", here, here.room(), .talk, language: still(picked: other, starts: false))
    try await draw("language-low", here, here.room(), .talk, height: 480, language: still(picked: other))
    try await draw(
      "language-heard", here, here.room(tongue: SagaLanguage.code == "en" ? "sv" : "en"),
      .talk, language: still())

    // The account, from signing in to deleting it.
    let page = try SettingsStand()
    defer { page.close() }
    func account(
      _ name: String, kept: Bool = false, locked: Bool = false, height: CGFloat = SettingsView.size.height,
      welcome: Bool = false, google: Bool = true, then: (AccountStand, SagaAccount) async -> Void = { _, _ in }
    ) async throws {
      let name = (welcome ? "hello-" : "account-") + name
      if let only, !name.contains(only) { return }
      let stand = AccountStand(google: google)
      stand.clock = Date()
      if kept { stand.vault.record = AccountStand.ada }
      stand.vault.locked = locked
      stand.account.arrive()
      await stand.account.rest()
      await then(stand, stand.account)
      if welcome {
        try await take(name, WelcomeView.size) { WelcomeView(account: stand.account) {} }
      } else {
        try await draw(name, page, page.room(), .account, height: height, account: stand.account)
      }
      stand.account.cancel()
    }
    func write(_ account: SagaAccount, _ address: String = "ada@saga.example") async {
      account.email()
      await account.rest()
      account.address = address
      account.sendCode()
      await account.rest()
    }
    try await account("out")
    try await account("locked", kept: true, locked: true)
    try await account("offline") { stand, account in
      stand.server.instead = { _ in throw ChatGPTFailure.offline }
      account.google()
      await account.rest()
    }
    try await account("browser") { _, account in
      account.google()
      await settle { account.step == .browser }
    }
    try await account("not-through") { stand, account in
      account.google()
      await settle { account.step == .browser }
      _ = try? await AccountStand.comeBack(stand.opened[0], ["error": "cancelled"])
      await account.rest()
    }
    try await account("email") { _, account in
      account.email()
      await account.rest()
    }
    try await account("email-slip") { _, account in await write(account, "ada@gmial.com") }
    try await account("code") { _, account in await write(account) }
    try await account("code-wrong") { stand, account in
      await write(account)
      stand.server.instead = { _ in (400, ["error": "wrong_code", "tries_left": 4]) }
      account.check("000000")
      await account.rest()
    }
    try await account("code-offline") { stand, account in
      await write(account)
      stand.server.instead = { _ in throw ChatGPTFailure.offline }
      account.check("482913")
      await account.rest()
    }
    try await account("code-old") { stand, account in
      await write(account)
      stand.server.instead = { _ in (400, ["error": "code_expired"]) }
      account.check("000000")
      await account.rest()
    }
    try await account("in", kept: true)
    try await account("in-long", kept: true) { stand, account in
      stand.server.me["email"] = "somebody.with.a.very.long.name.indeed@a-rather-long-company-name.example"
      stand.server.me["release_emails"] = true
      account.arrive()
      await account.rest()
    }
    try await account("welcome") { _, account in
      await write(account)
      account.check("482913")
      await account.rest()
    }
    try await account("delete", kept: true) { _, account in account.askToDelete() }
    try await account("delete-low", kept: true, height: 480) { _, account in account.askToDelete() }
    try await account("gone", kept: true) { _, account in
      account.askToDelete()
      account.delete()
      await account.rest()
    }

    // The same steps at the first start, in a window of their own. First the window itself, with its button.
    if only.map({ "hello-window".contains($0) }) ?? true {
      let stand = AccountStand()
      let welcome = Welcome(account: stand.account, defaults: .forTest()) { _ in }
      welcome.greet {}
      await settle { welcome.window != nil }
      guard let frame = welcome.window?.contentView?.superview else { throw Stop.screen }
      frame.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(200))
      guard let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { throw Stop.screen }
      frame.cacheDisplay(in: frame.bounds, to: bitmap)
      try bitmap.representation(using: .png, properties: [:])!.write(
        to: folder.appendingPathComponent("hello-window.png"))
      drawn += 1
      welcome.window?.close()
    }
    try await account("out", welcome: true)
    try await account("no-google", google: false)
    try await account("no-google", welcome: true, google: false)
    try await account("offline", welcome: true) { stand, account in
      stand.server.instead = { _ in throw ChatGPTFailure.offline }
      account.google()
      await account.rest()
    }
    try await account("browser", welcome: true) { _, account in
      account.google()
      await settle { account.step == .browser }
    }
    try await account("not-through", welcome: true) { stand, account in
      account.google()
      await settle { account.step == .browser }
      _ = try? await AccountStand.comeBack(stand.opened[0], ["error": "access_denied"])
      await account.rest()
    }
    try await account("email-slip", welcome: true) { _, account in await write(account, "ada@gmial.com") }
    try await account("code-wrong", welcome: true) { stand, account in
      await write(account)
      stand.server.instead = { _ in (400, ["error": "wrong_code", "tries_left": 4]) }
      account.check("000000")
      await account.rest()
    }
    try await account("in", welcome: true) { _, account in
      await write(account)
      account.check("482913")
      await account.rest()
    }

    // Who does what, with four different brains.
    let ready = try await plan()
    let claude = try SettingsStand()
    defer { claude.close() }
    try claude.prefs.useClaudePlan(.sonnet)
    try await draw("jobs-claude", claude, claude.room(ready))
    let local = try SettingsStand()
    defer { local.close() }
    try local.prefs.useLocalTask(model: "gemma4:e4b", support: .images)
    try await draw("jobs-ollama", local, local.room(ready))
    let router = try SettingsStand([.openRouter])
    defer { router.close() }
    try router.prefs.use(.openRouter, model: "anthropic/claude-sonnet-5.6", support: .images)
    try await draw("jobs-openrouter", router, router.room(ready))
    let openAI = try SettingsStand([.openAI, .ollama])
    defer { openAI.close() }
    try openAI.prefs.use(.openAI, model: "gpt-6.1-terra", support: .images)
    openAI.prefs.chooseQuick(.openAI, model: "gpt-6-luna")
    openAI.prefs.selectMode(.native, live: .openAI)
    openAI.prefs.setLiveTask(true)
    try await draw("jobs-openai-talks", openAI, openAI.room(ready))
    let fresh = try SettingsStand()
    defer { fresh.close() }
    try await draw("jobs-nobody", fresh, fresh.room(ready))
    try await draw("jobs-small-screen", claude, claude.room(ready), height: 520)

    // After a switch: what went off, and Undo.
    let switched = try SettingsStand([.openRouter, .ollama])
    defer { switched.close() }
    try switched.prefs.use(.openRouter, model: "anthropic/claude-sonnet-5.6", support: .images)
    switched.prefs.useMemory(true)
    switched.prefs.share(true)
    switched.prefs.setPassiveContextOptIn(true)
    let changedRoom = switched.room(ready)
    changedRoom.setUp(.apps)
    await settle { changedRoom.news != nil }
    try await draw("jobs-changed", switched, changedRoom)

    // ChatGPT is on this Mac, and nobody signed in yet.
    let nobody = ChatGPTStand()
    await nobody.plan.check()

    // One job at a time.
    func pick(
      _ name: String, _ stand: SettingsStand, _ job: Job, _ helper: Helper?, plan: ClaudePlan? = nil,
      chatGPT: ChatGPTPlan? = nil, height: CGFloat = SettingsView.size.height, then: (BrainRoom) async -> Void = { _ in }
    ) async throws {
      if let only, !name.contains(only) { return }
      let plan = plan ?? ready
      stand.desk.world = JobLine.World(plan: plan.state)
      let room = stand.room(plan, chatGPT: chatGPT ?? nobody.plan)
      room.open(job)
      room.choose(helper)
      await settle {
        helper == nil || helper == .mac || helper == .plan || helper == .chatGPT
          || room.model(job, helper) != nil
      }
      await then(room)
      try await draw(name, stand, room, height: height)
      room.close()
    }
    try await pick("think-plan", claude, .think, .plan)
    try await pick("think-signed-out", claude, .think, .plan, plan: plan("ready", FakeClaude.signedOut))
    try await pick("think-key", claude, .think, .company(.openAI))
    try await pick("think-local", local, .think, .local)
    try await pick("think-router", router, .think, .company(.openRouter))
    let quicker = try SettingsStand([.openAI])
    defer { quicker.close() }
    try quicker.prefs.use(.openAI, model: "gpt-6.1-terra", support: .images)
    try await pick("think-options", quicker, .think, .company(.openAI))
    try await pick("listen-mac", claude, .listen, .mac)
    try await pick("listen-need", claude, .listen, .company(.soniox))
    try await pick("listen-saved", router, .listen, .company(.openRouter))
    try await pick("listen-heard", claude, .listen, .mac) { room in
      room.tryIt()
      claude.desk.ears.last?.send?("Remind me to call Grandma on Sunday")
    }
    try await pick("listen-deaf", local, .listen, .local)
    try await pick("listen-live", openAI, .listen, .company(.openAI))
    try await pick("quick-same", claude, .quick, nil)
    try await pick("quick-clef", claude, .quick, .company(.ollama))
    try await pick("quick-clef-saved", openAI, .quick, .company(.ollama))
    try await pick("talk-nobody", claude, .talk, nil)
    try await pick("talk-saved", openAI, .talk, .company(.openAI))
    let duplex = try SettingsStand([.gemini])
    defer { duplex.close() }
    duplex.prefs.selectMode(.native, live: .duplex)
    try await pick("talk-duplex", duplex, .talk, .company(.gemini))
    try await draw("jobs-duplex", duplex, duplex.room(ready))

    // Lists, names, keys and checks.
    try await pick("models-listen", router, .listen, .company(.openRouter)) { $0.openModels(.listen) }
    try await pick("models-think", router, .think, .company(.openRouter)) { $0.openModels(.think) }
    try await pick("models-plan", claude, .think, .plan) { $0.openModels(.think) }
    try await pick("name", router, .think, .company(.openRouter)) { $0.openName(.think) }
    try await pick("keys", openAI, .think, .company(.openAI)) { $0.openKeys() }
    try await pick("checks", openAI, .think, .company(.openAI)) { $0.openChecks() }

    // The cards.
    try await pick("card-key", claude, .listen, .company(.soniox)) { $0.go(.listen) }
    try await pick("card-two-keys", claude, .think, .plan) { room in
      room.home()
      room.setUp(.loud)
      await settle { room.card != nil }
    }
    try await pick("card-cloudflare", claude, .think, .company(.cloudflare)) { $0.go(.think) }
    try await pick("card-hears", router, .listen, .company(.openRouter)) { room in
      room.want(room.rows(.listen).first { $0.id.hasPrefix("mistralai/") }!, for: .listen)
      room.go(.listen)
    }
    try await pick("listen-picked", router, .listen, .company(.openRouter)) { room in
      room.want(room.rows(.listen).first { $0.id.hasPrefix("mistralai/") }!, for: .listen)
    }
    try await pick("card-refused", claude, .listen, .company(.soniox)) { room in
      room.go(.listen)
      room.save("short")
    }
    // The lowest window there is, with everything on the card that can be on it.
    try await pick("card-low-two-keys", claude, .think, .plan, height: 480) { room in
      room.home()
      room.setUp(.loud)
      await settle { room.card != nil }
      room.save("fixture-" + UUID().uuidString)
    }
    try await pick("card-low-cloudflare", claude, .think, .company(.cloudflare), height: 480) { room in
      room.go(.think)
      claude.desk.trouble[.company(.cloudflare)] = .keyUnavailable
      room.save("fixture-" + UUID().uuidString, account: String(repeating: "0a", count: 16))
      await settle { room.refused }
      claude.desk.trouble[.company(.cloudflare)] = nil
    }
    try await pick("card-low-hears", router, .listen, .company(.openRouter), height: 480) { room in
      room.want(room.rows(.listen).first { $0.id.hasPrefix("mistralai/") }!, for: .listen)
      room.go(.listen)
    }
    try await pick("think-stopped", openAI, .think, .company(.openAI)) { room in
      openAI.desk.trouble[.company(.openAI)] = .keyUnavailable
      room.lookAgain(.think)
      await settle { if case .fix = room.press(.think) { true } else { false } }
    }
    openAI.desk.trouble[.company(.openAI)] = nil
    try await pick("card-silence", openAI, .listen, .mac) { $0.go(.listen) }
    try await pick("card-remove", openAI, .think, .company(.openAI)) { room in
      room.openKeys()
      room.askToRemove(.openAI)
    }

    // With a ChatGPT plan, from the first look to signing out.
    let terra = CatalogEntry("gpt-6.1-terra", support: .images, efforts: [.low, .medium, .high, .xhigh])
    try await pick("chatgpt-found", claude, .think, .chatGPT) { room in
      await settle { room.press(.think) == .continueWithChatGPT }
    }
    let away = ChatGPTStand()
    away.found = false
    try await pick("chatgpt-not-found", claude, .think, .chatGPT, chatGPT: away.plan) { room in
      await settle { room.press(.think) == .continueWithChatGPT }
    }
    let waiting = ChatGPTStand()
    waiting.comes = { _ in nil }
    try await pick("chatgpt-signing-in", claude, .think, .chatGPT, chatGPT: waiting.plan) { room in
      await settle { room.press(.think) == .continueWithChatGPT }
      room.go(.think)
      await settle { !waiting.pages.isEmpty }
    }
    let declined = ChatGPTStand()
    declined.comes = { _ in ["error": "access_denied"] }
    try await pick("chatgpt-declined", claude, .think, .chatGPT, chatGPT: declined.plan) { room in
      await settle { room.press(.think) == .continueWithChatGPT }
      room.go(.think)
      await settle { declined.plan.problem != nil }
    }
    let half = ChatGPTStand().signedIn(plan: false)
    try await pick("chatgpt-no-yes", claude, .think, .chatGPT, chatGPT: half.plan) { _ in
      await settle { half.plan.state == .noUse }
    }
    let mine = ChatGPTStand().signedIn()
    await mine.plan.check()
    try await pick("chatgpt-ready", claude, .think, .chatGPT, chatGPT: mine.plan) { room in
      await settle { room.press(.think) == .use }
    }
    let chatty = try SettingsStand([.ollama])
    defer { chatty.close() }
    try await pick("chatgpt-first-time", chatty, .think, .chatGPT, chatGPT: mine.plan) { room in
      await settle { room.press(.think) == .use }
      room.go(.think)
      await settle { room.card == .greet }
    }
    try chatty.prefs.useChatGPTPlan(terra)
    try await draw("chatgpt-jobs", chatty, chatty.room(ready, chatGPT: mine.plan))
    try await pick("chatgpt-in-use", chatty, .think, .chatGPT, chatGPT: mine.plan) { room in
      await settle { room.press(.think) == .done }
    }
    try await pick("chatgpt-models", chatty, .think, .chatGPT, chatGPT: mine.plan) { room in
      await settle { room.press(.think) == .done }
      room.openModels(.think)
      await settle { !room.rows(.think).isEmpty }
    }
    try await pick("chatgpt-keys", chatty, .think, .chatGPT, chatGPT: mine.plan) { $0.openKeys() }
    try await pick("chatgpt-keys-out", chatty, .think, .chatGPT) { $0.openKeys() }
    try await pick("chatgpt-leave", chatty, .think, .chatGPT, chatGPT: mine.plan) { room in
      room.openKeys()
      room.askToLeaveChatGPT()
    }
    let full = ChatGPTStand().signedIn()
    await full.plan.check()
    full.plan.stopped(.usedUp)
    try await pick("chatgpt-used-up", chatty, .think, .chatGPT, chatGPT: full.plan) { room in
      await settle { room.press(.think) == .usage }
    }
    try await draw("chatgpt-jobs-used-up", chatty, chatty.room(ready, chatGPT: full.plan))
    let shut = ChatGPTStand().signedIn()
    await shut.plan.check()
    shut.plan.stopped(.notEligible)
    try await pick("chatgpt-not-this-one", chatty, .think, .chatGPT, chatGPT: shut.plan) { room in
      await settle { room.press(.think) == .ownKey }
    }

    // The screen is on from the start, so this is what a new person reads.
    claude.prefs.share(true)
    router.prefs.share(true)
    try await pick("think-sees", claude, .think, .chatGPT, chatGPT: shut.plan)
    try await pick("think-sees-router", router, .think, .company(.openRouter))
    try await draw(
      "talk-not-allowed-sees", claude, claude.room(ready), .talk, grants: .init(control: true, screen: false))
    try await draw(
      "talk-new-low", claude, claude.room(ready), .talk, height: 520, grants: .init(control: false, screen: false))
    claude.prefs.share(false)
    router.prefs.share(false)

    // The other three groups.
    try await draw("talk", claude, claude.room(ready), .talk)
    // A newer Saga is out. The page is tall, so the switch for it shows too.
    let kept = UserDefaults.forTest()
    kept.set("0.2.0", forKey: "newestVersion")
    let newer = NewVersion(offered: true, current: "0.1.0", defaults: kept)
    try await draw("talk-newer", claude, claude.room(ready), .talk, height: 1100, version: newer)
    for state in [StartsWithMac.State.on, .off, .refused] {
      let start = StartsWithMac(
        app: URL(fileURLWithPath: "/Applications/Saga.app"),
        list: .init(state: { state }, add: {}, remove: {}, open: {}), defaults: .forTest())
      try await draw("talk-starts-\(state)", claude, claude.room(ready), .talk, height: 1100, start: start)
    }
    try await draw(
      "talk-not-allowed", claude, claude.room(ready), .talk, grants: .init(control: true, screen: false))
    claude.prefs.share(true)
    claude.prefs.setInvisibleOnShare(true)
    try await draw("talk-hidden", claude, claude.room(ready), .talk)
    try await draw("talk-loud", openAI, openAI.room(ready), .talk)
    try await draw("talk-nobody-yet", fresh, fresh.room(ready), .talk)
    claude.prefs.useMemory(true)
    try await claude.prefs.memory.save(
      MemoryFact(topic: "Storyboards", value: "Harborleaf", alias: "Sketchpad", kind: .app)!)
    try await draw("memory", claude, claude.room(ready), .memory)
    try await draw("shortcuts", claude, claude.room(ready), .shortcuts)

    var usage = openAI.prefs.beginUsage()
    for _ in 1...4 { usage.submittedPlan(image: true, fast: true) }
    for _ in 1...3 { usage.submittedDecision() }
    usage.matched()
    usage.receivedSpeed(.fast)
    usage.journal = .completed
    usage.finish(phase: "completed", steps: 3, failure: nil, hint: nil)
    openAI.prefs.record(usage)
    let last = openAI.room(ready)
    last.openLast()
    try await draw("last-task", openAI, last)
    print("\(drawn) Settings pictures drawn, none on screen.")
  }
}

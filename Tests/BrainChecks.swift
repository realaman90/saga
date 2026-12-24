import AppKit
import SwiftUI

extension NativeChecks {
  /// The new Settings: who does what, what is asked first, and what goes off with a change.
  @MainActor static func brainChecks() async throws {
    try jobLines()
    try listedNames()
    try await readySetups()
    try await askedFirst()
    try await keysInSettings()
    try await voiceAndKeys()
    try await listeningInSettings()
    try await typedNames()
    try await tryingAVoice()
    try await slowAnswers()
    try settingsWords()
    try rememberedScreen()
    try await blindModels()
    try settingsWindow()
    try await previewEyes()
    print("Settings: four jobs, setups, keys, consent, trying a voice and plain words passed.")
  }

  @MainActor private static func jobLines() throws {
    let stand = try SettingsStand()
    defer { stand.close() }
    let prefs = stand.prefs
    var world = JobLine.World(plan: .ready)
    func line(_ job: Job) -> JobLine { .of(job, prefs, world) }

    // Nobody yet: the Mac can already listen, and nothing pretends to be ready.
    try require(line(.think).helper == nil && line(.think).mark == .bad("pick one"))
    try require(line(.listen).helper == .mac && line(.listen).mark == .good("free"))
    try require(line(.quick).helper == nil)
    try require(line(.talk).name == "Off" && line(.talk).mark == .plain("I write my answers"))

    // A plan does two jobs, and says when it can't.
    try prefs.useClaudePlan(.sonnet)
    try require(line(.think).helper == .plan && line(.think).mark == .good("your plan"))
    try require(line(.quick).helper == .plan && line(.quick).mark == .good("does these too"))
    world.plan = .signedOut
    try require(line(.think).mark == .bad("signed out"))
    world.plan = .usedUp(nil)
    try require(line(.think).mark == .bad("used up for now"))
    world.plan = .ready

    // A second helper from the brain's own company costs extra, and the row says so.
    try stand.add(.openAI)
    try prefs.use(.openAI, model: "gpt-6.1-terra")
    try require(line(.think).name == "OpenAI" && line(.think).mark == .good("key saved"))
    prefs.chooseQuick(.openAI, model: "gpt-6-luna")
    try require(line(.quick).mark == .good("same key, small extra cost"))
    try stand.add(.ollama)
    prefs.chooseQuick(.ollama, model: "clef-2:35b-a3b")
    try require(line(.quick).name == "Clef" && line(.quick).mark == .good("on Ollama Cloud"))

    // Whoever talks also listens. By itself it thinks too, and then nobody else does.
    prefs.selectMode(.native, live: .openAI)
    try require(line(.think).helper == .company(.openAI) && line(.listen).helper == .company(.openAI))
    try require(line(.quick).helper == .company(.openAI) && line(.quick).mark == .good("does these too"))
    try require(line(.talk).mark == .good("GPT-Live"))
    prefs.setLiveTextOnly(true)
    try require(line(.talk).mark == .good("writes its answers"))
    prefs.setLiveTextOnly(false)
    try prefs.useClaudePlan(.haiku)
    prefs.setLiveTask(true)
    try require(line(.think).helper == .plan && line(.quick).name == "Clef")
    prefs.selectMode(.native, live: .duplex)
    try require(line(.talk).mark == .bad("needs a key") && line(.listen).mark == .bad("needs a key"))
    prefs.selectUniversalLive()

    // The Mac's own ears: switched off, or in a language it doesn't know.
    world.hears = false
    try require(line(.listen).mark == .bad("doesn’t know your language"))
    world.voiceOff = true
    try require(line(.listen).helper == nil)

    // Every helper that today's lists offer still has a place.
    for job in [Job.think, .quick, .listen] {
      let offered = Set(job.helpers(prefs).map(\.source))
      let listed = Set(ModelSource.list(job.role!))
      let missing = listed.subtracting(offered)
      try require(missing.isEmpty || (job == .listen && missing == [.provider(.ollama)]))
    }
    let without = try SettingsStand(plans: false)
    defer { without.close() }
    try require(!ReadyMade.offered(without.prefs).contains(.plan))
    try require(ReadyMade.offered(prefs).count == 4)
  }

  /// Names come from the companies. A made-up one could be wrong, so an id stays an id.
  @MainActor private static func listedNames() throws {
    let rows: Payload = [
      "data": [
        [
          "id": "sample/thinker-2", "name": "Sample: Thinker 2",
          "architecture": ["input_modalities": ["text", "image"], "output_modalities": ["text"]],
          "endpoints": ["/api/v1/chat/completions"],
        ] as Payload,
        [
          "id": "sample/plain", "name": "sample/plain",
          "architecture": ["input_modalities": ["text"], "output_modalities": ["text"]],
          "endpoints": ["/api/v1/chat/completions"],
        ] as Payload,
      ]
    ]
    let found = try Catalog.entries(rows, provider: .openRouter, decision: false)
    let named = try found.first { $0.id == "sample/thinker-2" }.map(ModelName.init)
    try require(named?.title == "Thinker 2" && named?.maker == "Sample")
    try require(found.first { $0.id == "sample/plain" }?.name == nil)
    try require(ModelName(CatalogEntry("gpt-6.1-terra")).title == "gpt-6.1-terra")
    try require(ModelName(CatalogEntry("odd:name", name: "Odd: name")).title == "Odd: name")
    try require(Catalog.shown("Two\nlines") == nil && Catalog.shown("  Fine ") == "Fine")
    try require(Catalog.shown("has secret-key", excluding: "secret-key") == nil)
    try require(Catalog.shown(String(repeating: "x", count: 200)) == nil)
    let list = [CatalogEntry("a/one", name: "A: One"), CatalogEntry("b/two", name: "B: Two")]
    try require(ModelsPage.found(list, "TWO b", first: nil).map(\.id) == ["b/two"])
    try require(ModelsPage.found(list, "", first: "b/two").map(\.id) == ["b/two", "a/one"])
    try require(ModelShelf.isClef("cloudflare/clef-2") && ModelShelf.isClef("clef:27b"))
    try require(!ModelShelf.isClef("clefairy") && !ModelShelf.isClef("gemma4:31b"))
  }

  @MainActor private static func readySetups() async throws {
    let stand = try SettingsStand([.openRouter])
    defer { stand.close() }
    let prefs = stand.prefs
    try prefs.use(.openRouter, model: "anthropic/claude-sonnet-5.6", support: .images)
    prefs.useMemory(true)
    prefs.share(true)
    prefs.setPassiveContextOptIn(true)
    let room = stand.room()
    var told = 0
    room.changed = { told += 1 }

    // Missing key: nothing changes yet, one key is asked for, and then the setup carries on.
    let before = JobChoices(prefs)
    room.setUp(.apps)
    await settle { room.card != nil }
    try require(room.card == .key([.ollama], .setup(.apps)) && JobChoices(prefs) == before)
    room.save("fixture-" + UUID().uuidString)
    // "Key saved" is news too, while the setup is still busy.
    await settle { room.busy == nil && room.page == .jobs && room.news != nil }
    try require(room.card == nil && prefs.active == .ollama && prefs.model == "gemma4:31b")
    try require(prefs.quick == .ollama && prefs.decisionModel == "clef:27b" && prefs.speech == nil)
    try require(ReadyMade.apps.isOn(prefs) && ReadyMade.allCases.filter { $0.isOn(prefs) } == [.apps])
    try require(told > 0)

    // Another brain: the old yes is over, and that is said in words. The screen stays on.
    try require(!prefs.memoryEnabled && prefs.sharing && !prefs.passiveContextOptIn)
    let words = room.news?.text ?? ""
    try require(words.contains("Remembering and the windows you use are off now"))
    try require(words.contains("Turn them on again") && !words.contains("screen"))

    // Undo puts the four jobs back, and never the yes.
    room.undo()
    try require(JobChoices(prefs) == before && room.news?.undo == nil)
    try require(room.news?.text.contains("That’s back. Remembering and the windows you use stay off.") == true)
    try require(!prefs.memoryEnabled && prefs.sharing && !prefs.passiveContextOptIn)

    // Clef is an extra: without it, the brain finds the buttons.
    stand.desk.lists[.init(role: .decision, helper: .company(.ollama))] = []
    let plain = stand.room()
    plain.setUp(.apps)
    await settle { prefs.active == .ollama }
    try require(prefs.active == .ollama && prefs.quick == .off && ReadyMade.apps.isOn(prefs))

    // All on this Mac. When Ollama has nothing, its page opens and nothing changes.
    plain.setUp(.mac)
    await settle { prefs.useLocalTask }
    try require(prefs.localTaskModel == "gemma4:e4b" && ReadyMade.mac.isOn(prefs))
    let empty = try SettingsStand()
    defer { empty.close() }
    empty.desk.trouble[.local] = .network
    let bare = empty.room()
    bare.setUp(.mac)
    // The page looks again by itself, and says "Looking…" for a moment each time.
    await settle { bare.page == .pick(.think) && bare.press(.think) == .openOllama }
    try require(bare.page == .pick(.think) && bare.pick == .local && !empty.prefs.isReady)
    try require(bare.news == nil && bare.press(.think) == .openOllama)
    // Ollama starts while the page is open. Nobody has to press anything.
    empty.desk.trouble[.local] = nil
    await settle { bare.press(.think) == .use }
    try require(bare.press(.think) == .use)
    bare.go(.think)
    // Nothing worked before, so there is nothing to undo.
    try require(empty.prefs.useLocalTask && bare.news == nil && bare.page == .jobs)
    bare.close()

    // Talk out loud with both keys: the brain's own company talks.
    let both = try SettingsStand([.openAI, .gemini])
    defer { both.close() }
    try both.prefs.use(.gemini, model: "gemini-helium", support: .images)
    let loud = both.room()
    loud.setUp(.loud)
    await settle { loud.card != nil }
    try require(loud.card == .hears(.gemini, nil, .setup(.loud)) && both.prefs.isUniversalLive)
    loud.agree()
    await settle { both.prefs.nativePreset }
    try require(both.prefs.liveModel == .duplex && ReadyMade.loud.isOn(both.prefs))
    loud.undo()
    try require(both.prefs.isUniversalLive && both.prefs.active == .gemini)
    // With no key at all, the person says which company.
    let none = try SettingsStand()
    defer { none.close() }
    let which = none.room()
    which.setUp(.loud)
    await settle { which.card != nil }
    try require(which.card == .key([.openAI, .gemini], .setup(.loud)))
    // Nobody is picked beforehand, so a key never goes to the wrong company.
    which.save("fixture-" + UUID().uuidString)
    try require(which.problem == "Is it from OpenAI or Gemini?" && none.desk.shown.isEmpty)
    which.save("AIza-fixture-" + UUID().uuidString)
    try require(which.asked == .gemini && which.checking && which.problem == nil)
    await settle { if case .hears = which.card { true } else { false } }
    try require(which.card == .hears(.gemini, nil, .setup(.loud)))
    which.putAway()
    try require(!none.prefs.nativePreset && none.prefs.connected == [.gemini])
  }

  @MainActor private static func askedFirst() async throws {
    // Turning on somebody who talks: heard first, and the person's own brain keeps thinking.
    let stand = try SettingsStand([.openAI, .soniox])
    defer { stand.close() }
    let prefs = stand.prefs
    try prefs.useClaudePlan(.sonnet)
    let room = stand.room()
    room.open(.talk)
    try require(room.pick == nil && room.press(.talk) == .done && room.ownBrain)
    room.choose(.company(.openAI))
    room.go(.talk)
    try require(room.card == .hears(.openAI, nil, .use(.talk)) && prefs.isUniversalLive)
    room.putAway()
    try require(prefs.isUniversalLive && !prefs.mayHear(.openAI))
    room.go(.talk)
    room.agree()
    try require(prefs.clientDelegation && prefs.isClaudeTask && prefs.liveModel == .openAI)
    try require(room.line(.think).helper == .plan && room.line(.listen).helper == .company(.openAI))
    // Asked once. Coming back later needs no second yes.
    room.open(.talk)
    room.choose(nil)
    room.go(.talk)
    try require(prefs.isUniversalLive && prefs.mayHear(.openAI))
    room.open(.talk, at: .company(.openAI))
    room.go(.talk)
    try require(room.card == nil && prefs.clientDelegation)

    // Other ears end the talking, and that is asked too.
    room.open(.listen)
    try require(room.pick == .company(.openAI) && room.press(.listen) == .done)
    room.choose(.company(.soniox))
    await settle { room.press(.listen) == .use }
    room.go(.listen)
    try require(room.card == .hears(.soniox, nil, .use(.listen)))
    room.agree()
    try require(room.card == .silence(.openAI, .use(.listen)) && prefs.speech == nil)
    room.agree()
    try require(prefs.isUniversalLive && prefs.speech?.provider == .soniox)

    // Whoever thinks can be swapped while somebody talks.
    try stand.add(.gemini)
    prefs.selectMode(.native, live: .openAI)
    prefs.setLiveTask(false)
    room.open(.think)
    try require(room.pick == .company(.openAI) && room.press(.think) == .done)
    room.choose(.company(.gemini))
    await settle { room.press(.think) == .use }
    room.go(.think)
    try require(prefs.clientDelegation && prefs.active == .gemini && prefs.liveModel == .openAI)
  }

  @MainActor private static func keysInSettings() async throws {
    let stand = try SettingsStand([.openAI])
    defer { stand.close() }
    let prefs = stand.prefs
    try prefs.use(.openAI, model: "gpt-6.1-terra", support: .images)
    prefs.chooseQuick(.openAI, model: "gpt-6-luna")
    try prefs.useSpeech(SpeechSelection(.provider(.openAI), "gpt-transcribe"))
    prefs.useMemory(true)
    let room = stand.room()

    // What was typed is checked before anything is kept.
    room.openKeys()
    room.replace(.soniox)
    room.save("abc")
    try require(room.problem != nil && !prefs.connected.contains(.soniox) && room.card != nil)
    room.save("two words here")
    try require(room.problem != nil && !prefs.connected.contains(.soniox))
    stand.vault.deny = true
    room.save("fixture-" + UUID().uuidString)
    await settle { room.problem != nil }
    try require(room.problem?.contains("keychain") == true && !prefs.connected.contains(.soniox))
    stand.vault.deny = false

    // The company refuses. Some keys work without showing a list, so the person decides.
    stand.desk.trouble[.company(.soniox)] = .keyUnavailable
    room.save("fixture-" + UUID().uuidString)
    await settle { room.refused }
    try require(room.refused && room.problem?.contains("Soniox didn’t take") == true)
    // "Not now" means not: nothing was saved.
    room.putAway()
    try require(!prefs.connected.contains(.soniox) && !room.refused)
    room.replace(.soniox)
    room.save("fixture-" + UUID().uuidString)
    await settle { room.refused }
    // A new one is being pasted: the refused one can't be kept by mistake.
    room.retype()
    room.keepKey()
    try require(!room.refused && room.card != nil && !prefs.connected.contains(.soniox))
    room.save("fixture-" + UUID().uuidString)
    await settle { room.refused }
    room.keepKey()
    try require(room.card == nil && prefs.connected.contains(.soniox) && room.page == .keys)
    // A company that can't be reached is no reason to call the key wrong.
    stand.desk.trouble[.company(.soniox)] = .network
    room.replace(.soniox)
    room.save("fixture-" + UUID().uuidString)
    await settle { room.card == nil }
    try require(room.card == nil && room.news?.text.hasPrefix("Key saved.") == true)

    // A key of another company is never sent, not even to hear that it's wrong.
    stand.desk.shown = []
    room.replace(.openAI)
    room.save("sk-ant-fixture-" + UUID().uuidString)
    try require(room.problem == "That looks like a key from Anthropic." || room.problem == "That looks like a key from Claude.")
    try require(stand.desk.shown.isEmpty && !room.checking)

    // A refused key leaves the good one, and everything that runs on it, alone.
    let good = try prefs.credential(for: .openAI).key
    stand.desk.trouble[.company(.openAI)] = .keyUnavailable
    room.save("fixture-" + UUID().uuidString)
    await settle { room.refused }
    room.putAway()
    try require(try prefs.credential(for: .openAI).key == good && prefs.speech != nil)
    try require(prefs.quick == .openAI && prefs.memoryEnabled)
    stand.desk.trouble[.company(.openAI)] = nil

    // An old answer says nothing about the card that is on the screen now.
    stand.desk.slow = true
    room.replace(.openAI)
    room.save("fixture-" + UUID().uuidString)
    room.putAway()
    room.replace(.openAI)
    stand.desk.slow = false
    await settle()
    try require(room.card == .key([.openAI], .stay) && !room.checking)
    try require(try prefs.credential(for: .openAI).key == good)
    room.putAway()

    // Another key can be somebody else's account: what ran on it waits, and that is said.
    room.replace(.openAI)
    room.save("fixture-" + UUID().uuidString)
    await settle { room.card == nil }
    try require(prefs.speech == nil && prefs.quick == .off && !prefs.memoryEnabled)
    let said = room.news?.text ?? ""
    try require(said.contains("no longer listens or makes the quick decisions"))
    try require(said.contains("Remembering is off now"))

    // Ollama's list is open to everybody, so its key can't be tried for nothing. That is said.
    room.replace(.ollama)
    room.save("fixture-" + UUID().uuidString)
    await settle { room.card == nil }
    try require(room.news?.text.contains("only shows if it works when you ask something") == true)

    // Who already thinks can stop answering. The page says so instead of "Done".
    stand.desk.trouble[.company(.openAI)] = .keyUnavailable
    room.open(.think)
    await settle { room.press(.think) == .fix(.openAI) }
    try require(room.press(.think) == .fix(.openAI))
    stand.desk.trouble[.company(.openAI)] = nil
    room.openKeys()

    // Removing asks first.
    room.askToRemove(.openAI)
    try require(room.card == .remove(.openAI) && prefs.connected.contains(.openAI))
    room.putAway()
    try require(prefs.connected.contains(.openAI))
    room.askToRemove(.openAI)
    room.remove(.openAI)
    try require(!prefs.connected.contains(.openAI) && !prefs.isReady && room.card == nil)
    try require(room.line(.think).mark == .bad("pick one"))

    // Cloudflare also wants an account number.
    room.replace(.cloudflare)
    room.save("fixture-" + UUID().uuidString, account: "12")
    try require(room.problem?.contains("32") == true)
    room.save("fixture-" + UUID().uuidString, account: String(repeating: "0a", count: 16))
    await settle { room.card == nil }
    try require(prefs.connected.contains(.cloudflare))
    for provider in Provider.allCases {
      try require(provider.keyPage?.scheme == "https")
      room.openKeyPage(provider)
    }
    try require(stand.desk.visited.count == Provider.allCases.count)
  }

  /// Somebody talks out loud, and then something about their key changes.
  @MainActor private static func voiceAndKeys() async throws {
    let stand = try SettingsStand([.openAI, .ollama])
    defer { stand.close() }
    let prefs = stand.prefs
    try prefs.use(.ollama, model: "gemma4:31b", support: .images)
    let room = stand.room()
    room.open(.talk, at: .company(.openAI))
    room.go(.talk)
    room.agree()
    try require(prefs.clientDelegation && prefs.mayHear(.openAI))
    let calls = CallConsent(defaults: stand.defaults)
    calls.allow(.openAI)

    // Another key: it hears nothing before a new yes, also not in "Try it" or on a call.
    room.replace(.openAI)
    room.save("fixture-" + UUID().uuidString)
    await settle { if case .hears = room.card { true } else { false } }
    try require(room.card == .hears(.openAI, nil, .stay) && !prefs.mayHear(.openAI))
    try require(!calls.allows(.openAI))
    room.agree()
    try require(prefs.mayHear(.openAI) && prefs.clientDelegation && room.card == nil)
    room.replace(.openAI)
    room.save("fixture-" + UUID().uuidString)
    await settle { if case .hears = room.card { true } else { false } }
    // Saga is started again before anybody answered: the question is still there.
    let later = stand.room()
    later.arrive()
    try require(later.card == .hears(.openAI, nil, .stay))
    room.close()
    try require(prefs.isUniversalLive && room.news?.text.contains("no longer talks out loud") == true)

    // Picked to talk, so it talks, also when the answers were in writing before.
    room.open(.talk, at: .company(.openAI))
    room.go(.talk)
    room.agree()
    prefs.setLiveTextOnly(true)
    room.open(.talk)
    try require(room.press(.talk) == .use)
    room.go(.talk)
    try require(!prefs.liveTextOnly && prefs.clientDelegation)

    // It thinks as well. Another model of the same company can still be picked.
    prefs.setLiveTask(false)
    room.open(.think)
    await settle { !room.rows(.think).isEmpty }
    try require(room.pick == .company(.openAI) && room.press(.think) == .done)
    room.want(CatalogEntry("gpt-6.2-sol", support: .images), for: .think)
    try require(room.press(.think) == .use)
    room.go(.think)
    try require(prefs.clientDelegation && prefs.active == .openAI && prefs.model == "gpt-6.2-sol")

    // The voice lost its key. Somebody else can still think.
    room.remove(.openAI)
    room.open(.think, at: .company(.ollama))
    await settle { room.press(.think) == .use }
    room.go(.think)
    try require(prefs.active == .ollama && prefs.isReady)

    // A model that was deleted from this Mac isn't offered as if it were there.
    try prefs.useLocalTask(model: "gone:4b", support: .images)
    room.open(.think)
    await settle { room.gone(.think) }
    try require(room.gone(.think) && room.press(.think) == .models)
    // The last one was deleted: nothing left, and that isn't "Done".
    stand.desk.lists[.init(role: .task, helper: .local)] = []
    room.lookAgain(.think)
    await settle { room.press(.think) == .openOllama }
    try require(room.press(.think) == .openOllama)
    try require(room.typed("big:cloud", for: .think) == .cloud)

    // Another key somewhere else changes nothing for the brain on this Mac.
    prefs.useMemory(true)
    try stand.add(.ollama)
    try require(prefs.memoryEnabled)
    // OpenRouter gives every model to somebody else.
    try stand.add(.openRouter)
    try prefs.use(.openRouter, model: "anthropic/claude-sonnet-5.6", support: .images)
    prefs.setPassiveContextOptIn(true)
    try prefs.use(.openRouter, model: "openai/gpt-6.2-sol", support: .images)
    try require(!prefs.passiveContextOptIn)
    room.close()
  }

  @MainActor private static func listeningInSettings() async throws {
    let stand = try SettingsStand([.openRouter])
    defer { stand.close() }
    let prefs = stand.prefs
    try prefs.use(.openRouter, model: "anthropic/claude-sonnet-5.6", support: .images)
    let room = stand.room()
    room.open(.listen)
    try require(room.pick == .mac && room.press(.listen) == .done)
    await settle()
    // Ollama Cloud shows up here only when it has somebody who can listen.
    try require(!room.choices(.listen).contains(.company(.ollama)))
    stand.desk.lists[.init(role: .speech, helper: .company(.ollama))] = [CatalogEntry("hears:1b")]
    let later = stand.room()
    later.open(.listen)
    await settle { later.choices(.listen).contains(.company(.ollama)) }
    try require(later.choices(.listen).contains(.company(.ollama)))

    // Nobody gets a model picked that Saga hasn't tried. The person picks it.
    room.choose(.company(.openRouter))
    await settle { room.press(.listen) == .models }
    try require(room.press(.listen) == .models && room.model(.listen, room.pick) == nil)
    room.go(.listen)
    try require(room.page == .models(.listen))
    let voxtral = room.rows(.listen).first { $0.id.hasPrefix("mistralai/") }!
    room.want(voxtral, for: .listen)
    try require(room.page == .pick(.listen) && room.origin(.listen) == "You picked")
    // Who runs it is up to OpenRouter, so no company is named that may never hear it.
    try require(room.onward(.listen) == "Voxtral Small Transcribe 3.1" && prefs.speech == nil)
    room.go(.listen)
    try require(room.card == .hears(.openRouter, "Voxtral Small Transcribe 3.1", .use(.listen)))
    room.agree()
    try require(prefs.speech?.model == voxtral.id && room.page == .jobs)
    // Another model there is somebody else, so it asks again. The same one doesn't.
    try require(prefs.mayHear(.openRouter, with: voxtral.id))
    room.open(.listen)
    let nova = room.rows(.listen).first { $0.id.hasPrefix("deepgram/") }!
    room.want(nova, for: .listen)
    room.tryIt()
    try require(room.card == .hears(.openRouter, "Nova-3", .listen) && !room.ears.listening)
    room.putAway()
    let calls = CallConsent(defaults: stand.defaults)
    calls.allow(.openRouter)
    try prefs.useSpeech(prefs.speech)
    try require(calls.allows(.openRouter))
    try prefs.useSpeech(SpeechSelection(.provider(.openRouter), nova.id))
    try require(!calls.allows(.openRouter))
    // Replacing the key asks again.
    try stand.add(.openRouter)
    try require(!prefs.mayHear(.openRouter) && prefs.speech == nil)

    // The Mac can't follow the language: it can't be picked, and another can.
    stand.desk.world.hears = false
    room.open(.listen)
    try require(room.press(.listen) == .wait("Not on this Mac") && !room.canTry)
  }

  @MainActor private static func typedNames() async throws {
    let stand = try SettingsStand([.openRouter, .fish, .soniox])
    defer { stand.close() }
    let room = stand.room()
    room.open(.think, at: .company(.openRouter))
    await settle { !room.rows(.think).isEmpty }
    try require(room.canType(.think))
    room.openName(.think)
    try require(room.typed("not a name", for: .think) == .wrong && room.page == .name(.think))
    try require(
      room.typed("openai/gpt-6.2-soll", for: .think) == .unknown(near: "openai/gpt-6.2-sol"))
    try require(room.typed("nobody/knows-this-one", for: .think) == .unknown(near: nil))
    try require(room.typed("nobody/knows-this-one", for: .think, anyway: true) == .fine)
    try require(room.page == .pick(.think) && room.press(.think) == .use)
    room.go(.think)
    try require(stand.prefs.model == "nobody/knows-this-one" && stand.prefs.isReady)
    // Coming back shows it, although no list has it.
    room.open(.think)
    try require(room.model(.think, room.pick)?.id == "nobody/knows-this-one")
    room.open(.listen, at: .company(.fish))
    try require(room.canType(.listen))
    room.open(.listen, at: .company(.soniox))
    try require(!room.canType(.listen))
    try require(BrainRoom.distance("scribe-v3", "scrib-v3") == 1 && BrainRoom.distance("a", "abcdefgh") == 99)
  }

  @MainActor private static func tryingAVoice() async throws {
    let stand = try SettingsStand([.soniox])
    defer { stand.close() }
    let room = stand.room()
    room.open(.listen)
    try require(room.canTry && stand.desk.ears.isEmpty)
    room.tryIt()
    try require(room.ears.listening && stand.desk.ears.count == 1 && stand.desk.ears[0].who == nil)
    stand.desk.ears[0].send?("The cake needs thirty minutes")
    try require(room.ears.phase == .heard("The cake needs thirty minutes") && stand.desk.ears[0].closed)
    // A late word from a closed microphone changes nothing.
    stand.desk.ears[0].send?("late")
    try require(room.ears.phase == .heard("The cake needs thirty minutes"))

    // A company hears nothing before a yes. The choice itself stays as it was.
    room.choose(.company(.soniox))
    await settle { room.canTry }
    try require(room.ears.phase == .quiet)
    room.tryIt()
    try require(room.card == .hears(.soniox, nil, .listen) && stand.desk.ears.count == 1)
    room.putAway()
    try require(stand.desk.ears.count == 1 && !room.ears.listening)
    room.tryIt()
    room.agree()
    try require(room.ears.listening && stand.desk.ears.last?.who?.provider == .soniox)
    try require(stand.prefs.speech == nil)
    // So does opening another group on the left.
    room.leave()
    try require(!room.ears.listening && stand.desk.ears.last?.closed == true)
    room.tryIt()
    try require(room.ears.listening)
    // Leaving the page, or the window, closes the microphone.
    room.home()
    try require(!room.ears.listening && stand.desk.ears.last?.closed == true)
    room.open(.listen)
    room.tryIt()
    room.close()
    try require(!room.ears.listening && stand.desk.ears.last?.closed == true)
    // Silence ends by itself.
    room.open(.listen)
    room.tryIt()
    await settle { if case .failed = room.ears.phase { true } else { false } }
    try require(room.ears.phase == .failed("I didn’t hear anything. Is your microphone on?"))
    // No permission: the reason is shown and nothing listens.
    let shut = Ears { who in
      let ear = SettingsStand.StandIn(who)
      ear.refuse = "Allow the microphone first."
      return ear
    }
    shut.start(nil)
    try require(shut.phase == .failed("Allow the microphone first."))
  }

  /// An answer that comes late never changes anything behind the person's back.
  @MainActor private static func slowAnswers() async throws {
    let stand = try SettingsStand([.ollama, .openRouter])
    defer { stand.close() }
    let prefs = stand.prefs
    try prefs.use(.openRouter, model: "anthropic/claude-sonnet-5.6", support: .images)
    let before = JobChoices(prefs)
    stand.desk.slow = true
    let room = stand.room()
    room.setUp(.apps)
    try require(room.busy == .apps)
    room.open(.listen)
    try require(room.busy == nil)
    stand.desk.slow = false
    await settle()
    try require(JobChoices(prefs) == before && room.page == .pick(.listen))
    // Closing the window in the middle does the same.
    stand.desk.slow = true
    let other = stand.room()
    other.setUp(.apps)
    other.close()
    stand.desk.slow = false
    await settle()
    try require(JobChoices(prefs) == before && other.page == .jobs)
    // Another group on the left does as well.
    stand.desk.slow = true
    let third = stand.room()
    third.setUp(.apps)
    third.leave()
    // Not even a question comes up when it was left at once.
    let bare = try SettingsStand()
    defer { bare.close() }
    let quick = bare.room()
    quick.setUp(.apps)
    quick.leave()
    await settle()
    try require(quick.card == nil && quick.busy == nil)
    stand.desk.slow = false
    await settle()
    try require(JobChoices(prefs) == before && third.busy == nil)
    // A key that is still being checked when the card is put away isn't saved.
    stand.desk.slow = true
    other.ask([.soniox], then: .look(.listen))
    other.save("fixture-" + UUID().uuidString)
    other.putAway()
    stand.desk.slow = false
    await settle()
    try require(other.card == nil && !prefs.connected.contains(.soniox) && prefs.speech == nil)
    // All or nothing: one missing key stops the whole change.
    var next = before
    next.brain = .company(.ollama, CatalogEntry("gemma4:31b"))
    next.quick = .company(.gemini, "gemini-decision-2")
    do {
      try next.apply(to: prefs)
      fatalError("A setup without its key was used")
    } catch Stop.notConfigured {}
    try require(JobChoices(prefs) == before)
  }

  /// One switch for every brain, on from the start. A company that talks back is asked about once.
  @MainActor private static func rememberedScreen() throws {
    let defaults = UserDefaults.forTest(asNew: true), vault = TestVault()
    let prefs = Preferences.forTest(defaults: defaults, vault: vault, claudePlans: true)
    func again() -> Preferences { .forTest(defaults: defaults, vault: vault, claudePlans: true) }
    for provider in [Provider.openRouter, .ollama, .openAI] {
      try prefs.save(provider, credential: Credential("fixture-" + UUID().uuidString, for: provider))
    }
    prefs.selectUniversalLive()
    // Nobody to see it yet.
    try require(prefs.seesScreen && !prefs.sharing && prefs.talkSees == false)
    let words = TalkSettings.seeingWords(prefs)
    try require(words.hasPrefix("Whoever you pick as my brain gets pictures of your screen"))
    // A no said now counts for the first brain as well.
    prefs.share(false)
    try prefs.useClaudePlan(.haiku)
    try require(!prefs.sharing && !again().sharing)
    prefs.share(true)
    try require(prefs.sharing && again().sharing)
    try prefs.use(.openRouter, model: "anthropic/claude-sonnet-5.6", support: .images)
    try require(prefs.sharing && prefs.taskSharing && prefs.talkSees == true && prefs.askSees)

    // Whoever thinks, listens or finds the buttons, it stays on and the conversation goes on.
    let talk = prefs.talkRevision
    func goesOn(_ change: () throws -> Void) throws {
      prefs.useMemory(true)
      prefs.setPassiveContextOptIn(true)
      let before = prefs.talkRevision, changes = prefs.revision
      try change()
      try require(prefs.talkRevision == before && prefs.revision > changes)
      try require(prefs.sharing && prefs.askSees && again().sharing)
    }
    try goesOn { try prefs.useClaudePlan(.haiku) }
    try require(!prefs.memoryEnabled && !prefs.passiveContextOptIn)
    try goesOn { try prefs.useClaudePlan(.opus) }
    try goesOn { prefs.chooseQuick(.ollama, model: "clef-2:35b-a3b") }
    try goesOn { try prefs.use(.openAI, model: "gpt-6.1-terra") }
    try goesOn { try prefs.useSpeech(SpeechSelection(.provider(.openAI), "gpt-4o-transcribe")) }
    try goesOn { try prefs.save(.gemini, credential: Credential("fixture-another-key", for: .gemini)) }
    try goesOn { try prefs.useLocalTask(model: "gemma4:e4b", support: .images) }
    try goesOn { try prefs.useLocalTask(model: "gemma4:12b", support: .images) }
    try require(prefs.talkRevision != talk)

    // What was said to a model on this Mac stays there, also when nothing else goes off.
    for change in [
      { try prefs.useClaudePlan(.haiku) }, { try prefs.use(.openAI, model: "gpt-6.1-terra") },
    ] {
      try prefs.useLocalTask(model: "gemma4:e4b", support: .images)
      let here = prefs.talkRevision
      try change()
      try require(prefs.talkRevision != here && prefs.sharing)
    }
    // Another account starts a new one too, also when that company only answers again later.
    for change in [
      { try prefs.save(.openAI, credential: Credential("fixture-another-key", for: .openAI)) },
      { try prefs.save(.gemini, credential: Credential("fixture-one-more-key", for: .gemini)) },
      { try prefs.remove(.gemini) },
    ] {
      let account = prefs.talkRevision
      try change()
      try require(prefs.talkRevision != account && prefs.sharing)
    }
    try prefs.useClaudePlan(.haiku)
    prefs.planAccount("ada@example.invalid org-1")
    try prefs.use(.openAI, model: "gpt-6.1-terra")
    let plan = prefs.talkRevision, running = prefs.revision
    prefs.planAccount("ada@example.invalid org-1")
    try require(prefs.talkRevision == plan)
    prefs.planAccount("bo@example.invalid org-2")
    try require(prefs.talkRevision != plan && prefs.revision != running)

    // A model that can't look gets nothing, and the next one that can does.
    try prefs.use(.openRouter, model: "demo/words", support: .text)
    try require(prefs.seesScreen && !prefs.sharing && prefs.talkSees == false && !prefs.askSees)
    try prefs.useClaudePlan(.haiku)
    try require(prefs.sharing)

    // A no is a no for everybody, whichever switch said it, and after a restart.
    let seen = prefs.talkRevision
    prefs.rememberTalkSees(false)
    try require(prefs.talkRevision != seen)
    for change in [
      { try prefs.use(.openAI, model: "gpt-6.1-terra") }, { try prefs.useClaudePlan(.sonnet) },
      { try prefs.useLocalTask(model: "gemma4:e4b", support: .images) }, { prefs.forgetPlanConsent() },
    ] {
      try change()
      try require(!prefs.sharing && prefs.talkSees == false && !prefs.askSees && !again().sharing)
    }

    // A company that talks back gets a picture every second, so that is a question of its own.
    prefs.share(true)
    try prefs.use(.openAI, model: "gpt-6.1-terra")
    prefs.selectMode(.native, live: .openAI)
    prefs.setLiveTask(true)
    try require(prefs.talkSees == nil && !prefs.askSees && !prefs.taskSharing)
    prefs.rememberTalkSees(false)
    try require(prefs.talkSees == false && !prefs.askSees && prefs.seesScreen)
    // It is the same company, whoever thinks or finds the buttons, so a no holds.
    prefs.chooseQuick(.off)
    try prefs.useClaudePlan(.haiku)
    prefs.setLiveTask(false)
    try require(prefs.nativePreset && prefs.talkSees == false && !prefs.askSees)
    prefs.rememberTalkSees(true)
    try require(prefs.talkSees == true && prefs.askSees)
    // Without the screen from here on, what was said with it doesn't go along.
    let watched = prefs.talkRevision
    prefs.rememberTalkSees(false)
    try require(prefs.talkRevision != watched)
    prefs.rememberTalkSees(true)
    // A key for somebody else asks nothing again. Its own does, and the switch for everybody too.
    try prefs.save(.gemini, credential: Credential("fixture-key-again", for: .gemini))
    try require(prefs.talkSees == true)
    try prefs.save(.openAI, credential: Credential("fixture-new-account", for: .openAI))
    try require(prefs.talkSees == nil && !prefs.askSees)
    prefs.rememberTalkSees(true)
    prefs.share(false)
    try require(prefs.talkSees == nil && !prefs.askSees)
    // Off for every brain, and a yes for the company that talks doesn't change that.
    prefs.setLiveTask(true)
    prefs.rememberTalkSees(true)
    let turn = LiveTurn(settings: prefs, video: true, id: "a", frame: { _ in }, respond: { _, _ in })
    try require(prefs.talkSees == true && !prefs.askSees && !turn.sharesWithTask)
    prefs.share(true)
    try require(prefs.askSees)
    try require(
      LiveTurn(settings: prefs, video: true, id: "b", frame: { _ in }, respond: { _, _ in }).sharesWithTask)
    // Back to Saga itself: the same brain, and the conversation goes on.
    let back = prefs.talkRevision
    prefs.selectUniversalLive()
    try require(prefs.talkRevision == back && prefs.sharing)
    // While the company did the thinking, the brain wasn't in it.
    prefs.selectMode(.native, live: .openAI)
    prefs.setLiveTask(false)
    let theirs = prefs.talkRevision
    prefs.selectUniversalLive()
    try require(prefs.talkRevision != theirs)

    // An earlier Saga kept a no for each brain. The one for the brain in use still counts.
    for (said, now) in [(false, false), (true, true)] {
      let old = UserDefaults.forTest(asNew: true)
      old.set(true, forKey: "task.claudePlan")
      old.set("haiku", forKey: "model.claudePlan")
      old.set(said, forKey: "talkSees.saga.claudePlan.haiku.Ollama")
      let kept = Preferences.forTest(defaults: old, vault: vault, claudePlans: true)
      try require(kept.sharing == now)
      try kept.useClaudePlan(.opus)
      try require(kept.sharing == now)
      try require(Preferences.forTest(defaults: old, vault: vault, claudePlans: true).sharing == now)
    }
    // One that was said to another brain counts as soon as that one is used again, and an answer
    // for everybody is newer than all of them.
    for answered in [false, true] {
      let old = UserDefaults.forTest(asNew: true)
      old.set(true, forKey: "task.claudePlan")
      old.set("haiku", forKey: "model.claudePlan")
      old.set(true, forKey: "talkSees.saga.claudePlan.haiku.Ollama")
      old.set(false, forKey: "talkSees.saga.claudePlan.opus.Ollama")
      let kept = Preferences.forTest(defaults: old, vault: vault, claudePlans: true)
      try require(kept.sharing)
      if answered { kept.share(true) }
      try kept.useClaudePlan(.sonnet)
      try require(kept.sharing)
      let before = kept.talkRevision
      try kept.useClaudePlan(.opus)
      try require(kept.sharing == answered)
      // Without the screen it is a new conversation, as with the switch.
      try require((kept.talkRevision == before) == answered)
      try kept.useClaudePlan(.haiku)
      try require(kept.sharing == answered)
    }
  }

  /// A model nobody knows about gets a picture first. If it can't look, that is found out once.
  @MainActor private static func blindModels() async throws {
    final class Eyes: Transport {
      var calls = [Bool]()
      let picture: Stop?, words: Stop?
      init(picture: Stop?, words: Stop? = nil) {
        self.picture = picture
        self.words = words
      }
      func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
        calls.append(hasImage)
        if let stop = hasImage ? picture : words { throw stop }
        return [:]
      }
      func cancel() {}
    }
    let defaults = UserDefaults.forTest(asNew: true), vault = TestVault()
    let prefs = Preferences.forTest(defaults: defaults, vault: vault)
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try prefs.use(.openAI, model: "future-01")
    try require(prefs.imageSupport == .unknown && prefs.sharing)
    // It can look after all, the key is the problem, or there is no internet: nothing is decided.
    for eyes in [
      Eyes(picture: nil), Eyes(picture: .incompatible, words: .providerRejected),
      Eyes(picture: .network), Eyes(picture: .incompatible, words: .network),
    ] {
      let blind = await ModelCheck.cannotLook(prefs, revision: prefs.revision, via: eyes)
      try require(!blind)
    }
    let eyes = Eyes(picture: .incompatible)
    let late = await ModelCheck.cannotLook(prefs, revision: prefs.revision - 1, via: eyes)
    try require(!late && eyes.calls.isEmpty)
    let blind = await ModelCheck.cannotLook(prefs, revision: prefs.revision, via: eyes)
    try require(blind)
    try require(eyes.calls == [true, false])
    let talk = prefs.talkRevision
    prefs.cannotLook()
    try require(prefs.sharingStep == .imageModel && !prefs.sharing && prefs.talkRevision == talk)
    try require(!Preferences.forTest(defaults: defaults, vault: vault).sharing)
    // It is remembered by name, also after another one from the same company.
    try prefs.use(.openAI, model: "future-03")
    try require(prefs.imageSupport == .unknown && prefs.sharing)
    try prefs.use(.openAI, model: "future-01")
    try require(prefs.imageSupport == .text && !prefs.sharing)
    // A model whose list says that it can look is never called blind.
    try prefs.use(.openAI, model: "future-02", support: .images)
    let known = await ModelCheck.cannotLook(
      prefs, revision: prefs.revision, via: Eyes(picture: .incompatible))
    try require(!known)
    prefs.cannotLook()
    try require(prefs.sharing)
  }

  /// Nothing technical on the screens, and what is said about pictures is what the code does.
  @MainActor private static func settingsWords() throws {
    let stand = try SettingsStand([.openRouter, .ollama])
    defer { stand.close() }
    let prefs = stand.prefs
    try prefs.useLocalTask(model: "gemma4:e4b", support: .images)
    try require(TalkSettings.seeingWords(prefs).hasPrefix("Off, I still read"))
    // Showing the screen halfway a conversation keeps it. Taking it away starts a new one.
    let talk = prefs.talkRevision, changes = prefs.revision
    prefs.share(true)
    try require(prefs.talkRevision == talk && prefs.revision == changes + 1)
    prefs.share(false)
    try require(prefs.talkRevision != talk)
    prefs.share(true)
    try require(TalkSettings.seeingWords(prefs).contains("stay on this Mac"))
    // Clef in the cloud can get the window in front, so then they don't stay.
    prefs.chooseQuick(.ollama, model: "clef-2:35b-a3b")
    try require(prefs.sharing && !TalkSettings.seeingWords(prefs).contains("stay on this Mac"))
    try require(TalkSettings.seeingWords(prefs).contains("also go to Ollama Cloud"))
    prefs.chooseQuick(.off)
    try prefs.use(.openRouter, model: "anthropic/claude-sonnet-5.6", support: .images)
    prefs.share(true)
    prefs.chooseQuick(.ollama, model: "clef-2:35b-a3b")
    let words = TalkSettings.seeingWords(prefs)
    try require(words.contains("OpenRouter, and on to a company that runs the model"))
    try require(words.contains("Ollama Cloud") && words.contains("something can slip through"))
    try prefs.useClaudePlan(.sonnet)
    prefs.share(true)
    try require(TalkSettings.seeingWords(prefs).contains("go to Claude"))
    prefs.useMemory(true)
    try require(NotebookWords.knowFoot(prefs).hasSuffix("a request, your Claude plan gets it too."))

    try require(BrainRoom.words([]) == "")
    try require(BrainRoom.words(.memory).hasPrefix("Remembering is off now"))
    try require(BrainRoom.words(.windows).contains("Turn them on"))
    try require(NotchPreview.State(hears: false).inside == "Type to me")
    try require(NotchPreview.State(hidden: true).under == "Only you can see me")

    let files = [
      "Jobs", "ModelShelf", "BrainRoom", "BrainSettings", "BrainPages", "TalkSettings", "SettingsView",
      "Ears",
    ]
    let banned = [
      "decision model", "task model", "system 2", "transcri", "provider", "api key", "token",
      "endpoint", "suggested", "latency", "reasoning", "zero voice-back",
    ]
    for file in files {
      let source = try String(contentsOfFile: "Sources/Saga/\(file).swift", encoding: .utf8)
      for line in source.split(separator: "\n") {
        let code = line.trimmingCharacters(in: .whitespaces)
        guard !code.hasPrefix("//") else { continue }
        for (index, part) in code.components(separatedBy: "\"").enumerated() where index % 2 == 1 {
          // Only sentences and labels. A single small word is a name in the code.
          guard part.contains(" ") || part.first?.isUppercase == true else { continue }
          let text = part.replacing(/\\\([^)]*\)/, with: "").lowercased()
          for word in banned where text.contains(word) {
            fatalError("\(file).swift shows “\(word)”: \(part)")
          }
        }
      }
    }
  }

  /// Hiding shows dashed eyes for a moment. Opening the page with it on does not.
  @MainActor private static func previewEyes() async throws {
    Portrait.book = FaceBook(try Data(contentsOf: URL(fileURLWithPath: "Resources/saga_face.json")))
    // The living face, also on a Mac with less motion.
    func preview(_ hidden: Bool) -> some View {
      NotchPreview(state: .init(hidden: hidden)).environment(\.settingsStill, false)
    }
    let host = NSHostingView(rootView: preview(true))
    host.frame = NSRect(x: 0, y: 0, width: 640, height: 138)
    let window = NSWindow(
      contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.contentView = nil }
    func face(in view: NSView) -> NotchFaceView? {
      (view as? NotchFaceView) ?? view.subviews.lazy.compactMap { face(in: $0) }.first
    }
    func hidden(after wait: Duration) async throws -> Bool {
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: wait)
      host.layoutSubtreeIfNeeded()
      guard let face = face(in: host) else { throw Stop.screen }
      return face.motion.hidden
    }
    let short = Duration.milliseconds(200)
    let past = RiveNotchAdapter.hiddenMoment + .milliseconds(400)
    // What the switch says, how long to wait, and whether the eyes are dashed then.
    let steps: [(on: Bool, wait: Duration, dashed: Bool)] = [
      (true, short, false), (false, short, false), (true, short, true), (true, past, false),
      // Off again before the moment is over.
      (false, short, false), (true, short, true), (false, short, false),
    ]
    for (index, step) in steps.enumerated() {
      host.rootView = preview(step.on)
      let dashed = try await hidden(after: step.wait)
      guard dashed == step.dashed else { fatalError("The preview's eyes are wrong at step \(index)") }
    }
  }

  @MainActor private static func settingsWindow() throws {
    try require(Setup.fitting(height: 1200) == NSSize(width: 920, height: 672))
    try require(Setup.fitting(height: 620).height == 604 && Setup.fitting(height: 300).height == 480)
    let setup = Setup()
    setup.hideFromSharing(true)
    try require(setup.window.sharingType == .none)
    // A menu or a question on top of it is a window of its own.
    let small = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless],
      backing: .buffered, defer: true)
    small.isReleasedWhenClosed = false
    small.sharingType = .readOnly
    setup.window.addChildWindow(small, ordered: .above)
    setup.hideSmallWindows(false)
    try require(small.sharingType == .readOnly)
    setup.hideSmallWindows(true)
    try require(small.sharingType == .none)
    setup.hideSmallWindows(false)
    try require(small.sharingType == .readOnly)
    setup.window.removeChildWindow(small)
    small.orderOut(nil)
    setup.hideFromSharing(false)
    try require(Section.allCases.map(\.rawValue) == ["Talk and see", "Brain", "Memory", "Shortcuts", "Account"])
    // Every logo that is shown exists, or none: the public repository leaves them out. The others are drawn, never copied.
    let logos = URL(fileURLWithPath: "Resources/logos")
    let here = FileManager.default.fileExists(atPath: logos.path)
    Logo.folder = logos
    for helper in [Helper.plan, .chatGPT, .local] + [.openAI, .gemini, .anthropic, .openRouter, .ollama].map(Helper.company) {
      try require((Logo.image(helper) != nil) == here)
      try require(NSImage(systemSymbolName: Logo.symbol(helper), accessibilityDescription: nil) != nil)
    }
    for helper in [Helper.mac] + [.cloudflare, .soniox, .fish].map(Helper.company) {
      try require(Logo.image(helper) == nil)
    }
    let build = try String(contentsOfFile: "Scripts/build-mac.sh", encoding: .utf8)
    try require(build.contains("Resources/logos"))
  }
}

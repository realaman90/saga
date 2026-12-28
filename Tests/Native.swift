import AppKit
import Vision
import SwiftUI

final class TestVault: CredentialStore {
  var credentials: [Provider: Credential] = [:]
  var deny = false
  func read(_ provider: Provider) throws -> Credential {
    guard !deny, let v = credentials[provider] else { throw Stop.keyUnavailable }
    return v
  }
  func write(_ value: Credential, for provider: Provider) throws {
    guard !deny else { throw Stop.keyUnavailable }
    credentials[provider] = value
  }
  func remove(_ provider: Provider) throws {
    guard !deny else { throw Stop.keyUnavailable }
    credentials.removeValue(forKey: provider)
  }
}

final class FixtureTransport: Transport {
  var calls = [URLRequest]()
  var replies = [Payload]()
  var cancelled = false
  /// What to refuse with, once somebody has answered.
  var refusal: Stop?
  var answered: Bool { refusal != nil }
  func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
    precondition(!cancelled)
    calls.append(request)
    if let refusal { throw refusal }
    guard !replies.isEmpty else { throw Stop.network }
    // Exercise the same Foundation JSON boundary as real HTTP responses.
    return try Network.decode(JSONSerialization.data(withJSONObject: replies.removeFirst()))
  }
  func cancel() { cancelled = true }
}

@main struct NativeChecks {
  static let policy = URL(fileURLWithPath: ".build/policy.js")
  static let root = URL(fileURLWithPath: ".build")
  static let sample =
    #"{"title":"June budget","unit":"SEK","sample":true,"columns":["Plan","Actual"],"rows":[["Income",20000,21000],["Rent",9000,9000],["Food",600,550],["Costs","sum",2,3],["Balance","diff",1,4]],"compare":true}"#
  static func message(_ text: String) -> Payload {
    [
      "status": "completed", "error": NSNull(), "incomplete_details": NSNull(),
      "output": [
        [
          "type": "message", "role": "assistant",
          "content": [["type": "output_text", "text": text]],
        ] as Payload
      ],
    ]
  }
  static func require(_ value: @autoclosure () throws -> Bool, line: Int = #line) throws {
    if try !value() { fatalError("Check failed at line \(line)") }
  }

  /// macOS prepares its text reader anew for every newly built program. That can take half a minute,
  /// longer than the checks that read words are willing to wait.
  static func warmTextReader() {
    guard
      let page = CGContext(
        data: nil, width: 400, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return }
    page.setFillColor(.white)
    page.fill(CGRect(x: 0, y: 0, width: 400, height: 120))
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: "Saga", attributes: [.font: NSFont.systemFont(ofSize: 48)]))
    page.textPosition = CGPoint(x: 40, y: 40)
    CTLineDraw(line, page)
    guard let image = page.makeImage() else { return }
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    try? VNImageRequestHandler(cgImage: image).perform([request])
  }

  private nonisolated(unsafe) static var done = false

  /// A real click or key that reaches a test window stops the main loop. With an async main() the
  /// run then ended halfway through and still counted as passed.
  @MainActor static func main() {
    // Next to an Info.plist of Saga, UserDefaults.standard would be the real settings.
    precondition(Bundle.main.bundleIdentifier == nil, "Run saga-tests outside the app and its files")
    ReaderProbe.handleStartup()
    atexit {
      guard !NativeChecks.done else { return }
      fflush(stdout)
      fputs("The run ended before its last check.\n", stderr)
      _exit(1)
    }
    Task { @MainActor in
      do { try await run() } catch { fatalError("A check stopped with \(error)") }
      done = true
      CFRunLoopStop(CFRunLoopGetMain())
    }
    while !done { CFRunLoopRun() }
  }

  @MainActor private static func run() async throws {
    defer { try? FileManager.default.removeItem(at: ownFolder) }
    if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--open-real" {
      try await openReal(CommandLine.arguments[2])
      return
    }
    if CommandLine.arguments.dropFirst().elementsEqual(["--reader-check"]) {
      try await actualReaderChecks()
      return
    }
    // Only the call parts, for quick work on them.
    if CommandLine.arguments.dropFirst().elementsEqual(["--calls"]) {
      try await systemAudioChecks()
      try await callCaptionsChecks()
      return
    }
    if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--memory-reopen" {
      try await reopenMemory(CommandLine.arguments[2])
      return
    }
    if CommandLine.arguments.contains("--long-task") {
      try await longTaskChecks(paced: true)
      return
    }
    if CommandLine.arguments.contains("--notebook") {
      try await notebookChecks()
      return
    }
    if CommandLine.arguments.contains("--notebook-pictures") {
      try await notebookPictures()
      return
    }
    if CommandLine.arguments.contains("--settings-pictures") {
      let only = CommandLine.arguments.dropFirst(2).first { !$0.hasPrefix("-") && !$0.hasPrefix("(") }
      try await settingsPictures(only: only)
      return
    }
    if let at = CommandLine.arguments.firstIndex(of: "--desk-live"), at + 1 < CommandLine.arguments.count {
      try await deskLive(CommandLine.arguments[at + 1])
      return
    }
    if CommandLine.arguments.contains("--levels-live") {
      try await levelsLive()
      return
    }
    if CommandLine.arguments.contains("--instant") {
      try instantRulesChecks()
      try await instantWordsChecks()
      print("PASS instant")
      return
    }
    if CommandLine.arguments.contains("--levels") {
      try levelChecks()
      return
    }
    if CommandLine.arguments.contains("--desk") {
      try deskChecks()
      return
    }
    if CommandLine.arguments.contains("--settings") {
      try await brainChecks()
      return
    }
    if CommandLine.arguments.contains("--doodles") {
      try doodleChecks()
      try await labelChecks()
      try await privateControlChecks()
      try await doodleMomentChecks()
      try doodlePictures()
      try doodleFilm()
      return
    }
    if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--pink-window" {
      try await pinkWindow(CommandLine.arguments[2])
      return
    }
    if CommandLine.arguments.contains("--private") {
      try await privateControlChecks()
      try await privateSiteChecks()
      try await privatePictureChecks()
      return
    }
    if CommandLine.arguments.contains("--memory-benchmark") {
      try await memoryBenchmark()
      return
    }
    if CommandLine.arguments.contains("--claude-live") {
      try await claudeLive()
      return
    }
    if CommandLine.arguments.contains("--accounts") {
      try await startsWithMacChecks()
      try await newVersionChecks()
      try await accountChecks()
      return
    }
    if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--accounts-live" {
      try await accountsLive(codes: CommandLine.arguments[2])
      return
    }
    if CommandLine.arguments.contains("--chatgpt") {
      try await chatGPTChecks()
      return
    }
    if CommandLine.arguments.contains("--words") {
      try spokenChecks()
      try guardWordChecks()
      try languageChecks()
      try fitChecks()
      return
    }
    if CommandLine.arguments.contains("--notch") {
      try await notchFaceChecks()
      return
    }
    if CommandLine.arguments.contains("--claude") {
      try await claudeChecks()
      return
    }
    // The two halves don't need each other, so they can run side by side. Without a flag both run.
    let half = CommandLine.arguments.contains("--first-half") ? 1
      : CommandLine.arguments.contains("--second-half") ? 2 : 0
    try await memoryHome()
    try realDataChecks()
    try ownSettingsChecks()
    warmTextReader()
    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let scratch = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: scratch.root.deletingLastPathComponent()) }
    let prefs = Preferences(defaults: defaults, vault: vault, memory: MemoryStore(files: scratch))
    precondition(!prefs.sharing && !prefs.isReady && prefs.quick == .off)
    let mock = try Credential("fixture-" + UUID().uuidString, for: .openAI)
    try prefs.save(.openAI, credential: mock)
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    print("Checking the built-in policy in JavaScriptCore")
    let p = try Policy(bundle: policy)
    try require(try p.call("permitted", "Open a new document").toBool())
    try require(try p.call("permitted", "Where do I reset my password?").toBool())
    try require(try !p.call("permitted", "my password is hunter2").toBool())
    let network = FixtureTransport()
    network.replies = [message(#"{"op":"focus","target":"Notes"}"#), message(#"{"op":"done"}"#)]
    let engine = try Brain(preferences: prefs, transport: network, bundle: policy)
    let start: Payload = [
      "mode": "live", "input": "typed", "text": "Open Notes", "sharing": "map", "quick": false,
    ]
    let step = try await engine.ask(start)
    precondition(
      step["type"] == "step" && step["op"] == "focus" && step["target"] == "Notes"
        && step["turn"] == "1" && step["fast"] == "false" && step["deferScreen"] == "true")
    let end = try await engine.ask([
      "turn": 1, "result": "opened", "controls": [], "foreground": "Notes",
    ])
    precondition(end["type"] == "complete" && network.calls.count == 2)
    engine.close()
    precondition(network.cancelled)
    prefs.finishUsage(after: nil, phase: "completed", steps: 1, failure: nil, hint: nil)
    precondition(prefs.latest?.outcome == "Done, and I checked it.")
    let previous = prefs.latest?.id
    prefs.finishUsage(after: previous, phase: "planning", steps: 0, failure: .timeout, hint: nil)
    precondition(prefs.latest?.outcome == "Done, and I checked it.")
    let visual = FixtureTransport()
    visual.replies = [message(#"{"op":"needsView"}"#)]
    let noPixels = try Brain(preferences: prefs, transport: visual, bundle: policy)
    var question = start
    question["text"] = "Read the graph"
    let notice = try await noPixels.ask(question)
    noPixels.close()
    precondition(notice == ["type": "result", "status": "needs-display"])
    prefs.finishUsage(
      after: previous, phase: "planning", steps: 0,
      failure: .needsDisplay, hint: .sharing)
    precondition(prefs.latest?.outcome == AccessHint.sharing.message && prefs.latest?.frames == 0)
    precondition(visual.calls.count == 1 && !prefs.sharing)
    let data = try Policy.workbook(sample, bundle: policy)
    try data.write(to: root.appendingPathComponent("sample.xlsx"))
    print("Offline planner, typed request, fresh receipt and workbook passed.")
    if half != 2 { try await firstHalf(prefs) }
    if half != 1 { try await secondHalf(prefs, defaults: defaults) }
  }

  @MainActor static func firstHalf(_ prefs: Preferences) async throws {
    try await memoryChecks()
    try await longTaskChecks()
    try await taskHistoryChecks()
    try await conversationChecks(prefs)
    try await privateWindowChecks()
    try await privateSiteChecks()
    try await privatePictureChecks()
    try await desktop()
    try await computerActions()
    try await scrolling()
    try await buttonChecks()
    try hiddenDrawing()
    try await drawingRoutes()
    try await observationRecoveryChecks()
    try await readerChecks()
    try await controlGuidanceChecks()
    try await destinations()
    try await destinationPipeline()
    try permissionGuide()
    try settingsReopen()
    try await releaseEmailChecks()
    try await startsWithMacChecks()
    try await newVersionChecks()
    try await accountChecks()
    try await accessHints(preview: CommandLine.arguments.contains("--preview"))
    try await speechChecks()
    try transportTests()
    try await nativeLiveChecks()
    try await tandemChecks()
    try await viewChecks()
    try glassNotchChecks()
    try await notchFaceChecks()
    try settingChecks()
    try deskChecks()
    try await brainChecks()
  }

  @MainActor static func secondHalf(_ prefs: Preferences, defaults: UserDefaults) async throws {
    try speechCoalescerChecks()
    try await talkKeyChecks()
    try spokenChecks()
    try guardWordChecks()
    try languageChecks()
    try fitChecks()
    try await heldTalkChecks()
    try await overlaySceneChecks()
    try await pointChecks()
    try await systemAudioChecks()
    try await callCaptionsChecks()
    try await hybridMemoryChecks()
    try await notebookChecks()
    try await wave2IntegrationChecks()
    try instantRulesChecks()
    try await instantWordsChecks()
    try levelChecks()
    try visionCacheChecks()
    try axTreeCacheChecks()
    try await sprint2IntegrationChecks()
    if CommandLine.arguments.contains("--peer") { try await peerCheck() }
    try wireDecoding()
    try wireStages()
    try await responseStages()
    try filters()
    try await openAIDecisionChecks()
    try await taskModelOptions()
    try await providerMix()
    try await paired(defaults: defaults)
    try await claudeChecks()
    try await chatGPTChecks()
    if CommandLine.arguments.contains("--catalogs") { try await catalogs() }
    if CommandLine.arguments.contains("--preview") { try await preview(prefs) }
  }

  @MainActor static func preview(_ settings: Preferences) async throws {
    // Offscreen render only. No window is ordered front. The mock key stays in memory.
    try settings.save(
      .openRouter, credential: Credential("fixture-" + UUID().uuidString, for: .openRouter))
    try settings.use(.openRouter, model: "deepseek/deepseek-v4.1-flash-1214")
    settings.chooseQuick(.openRouter, model: "cloudflare/clef-2")
    var usage = settings.beginUsage()
    usage.submittedPlan(image: false)
    usage.submittedDecision()
    usage.matched()
    usage.submittedPlan(image: false)
    settings.record(usage)
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    app.applicationIconImage = NSImage(contentsOfFile: "Resources/Saga.png")
    let setup = Setup()
    for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
      if mode == "dark" {
        settings.useMemory(true)
        for (topic, value, alias) in [
          ("Storyboards", "Harborleaf", "Sketchpad"),
          ("Copper Finch", "Lanternfold", "Copper Pinch"),
        ] {
          try await settings.memory.save(
            MemoryFact(topic: topic, value: value, alias: alias, kind: .app)!)
        }
      }
      settings.setTaskOptions(
        settings.taskOptions, effort: mode == "dark" ? .high : .automatic, fast: mode == "dark")
      settings.selectMode(.standard)
      let sheetWindow = NSWindow(
        contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
      sheetWindow.appearance = NSAppearance(named: appearance)
      func sheet<V: View>(_ id: String, _ content: V) throws {
        let host = NSHostingView(
          rootView: content.background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, mode == "dark" ? .dark : .light))
        let size = host.fittingSize
        guard size.width <= 816, size.height <= 566, size.width >= 300, size.height >= 128 else {
          throw Stop.screen
        }
        host.frame = NSRect(origin: .zero, size: size)
        sheetWindow.contentView = host
        sheetWindow.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
          throw Stop.screen
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = bitmap.representation(using: .png, properties: [:])!
        try png.write(to: root.appendingPathComponent("settings-\(mode)-\(id).png"))
      }
      try sheet("memory", MemoryEditor(settings: settings, page: nil, finished: {}))
      settings.useMemory(true)
      settings.useTaskMemory(true)
      settings.useStoppedMemory(true)
      try await settings.memory.clearTasks()
      var stopped = TaskTrace()
      stopped.record(.inspectControls)
      try await settings.memory.recordTask(stopped, outcome: .target, methodKey: nil)
      try await settings.memory.recordTask(
        drawingTrace(), outcome: .verified, methodKey: "illustration")
      let saved = try await settings.memory.snapshot()
      precondition(saved.tasks.count == 2 && saved.tasks[0].reusable)
      try sheet("method", TaskDetail(item: saved.tasks[0], forget: {}))
      try sheet("stopped", TaskDetail(item: saved.tasks[1], forget: {}))
      let taskHost = NSHostingView(
        rootView: MemorySettings(settings: settings, showingTasks: true)
          .frame(width: 553, height: 450, alignment: .topLeading).padding(24)
          .background(Color(nsColor: .windowBackgroundColor))
          .environment(\.colorScheme, mode == "dark" ? .dark : .light))
      let taskSize = taskHost.fittingSize
      taskHost.frame = NSRect(origin: .zero, size: taskSize)
      sheetWindow.contentView = taskHost
      sheetWindow.setContentSize(taskSize)
      try await Task.sleep(for: .milliseconds(180))
      taskHost.layoutSubtreeIfNeeded()
      guard let taskBitmap = taskHost.bitmapImageRepForCachingDisplay(in: taskHost.bounds) else {
        throw Stop.screen
      }
      taskHost.cacheDisplay(in: taskHost.bounds, to: taskBitmap)
      try taskBitmap.representation(using: .png, properties: [:])!.write(
        to: root.appendingPathComponent("settings-\(mode)-tasks.png"))
      try await settings.memory.clearTasks()
      settings.useTaskMemory(false)
      var longUsage = settings.beginUsage()
      for _ in 1...23 { longUsage.submittedPlan(image: false) }
      longUsage.compacted = 14
      longUsage.journal = .completed
      longUsage.finish(phase: "completed", steps: 21, failure: nil, hint: nil)
      try sheet("long", LastTaskView(usage: longUsage))
      try sheet("glide", PermissionPanel(setup: setup, preview: .control, sees: true))
      try sheet("screen", PermissionPanel(setup: setup, preview: .recording, sees: true))
      try sheet("ready", PermissionPanel(setup: setup, preview: .done, sees: true))
      try sheet("signup", ReleaseEmailSheet(origin: .setup))
      try sheet("release-emails", ReleaseEmailSheet(origin: .settings))
      var failed = settings.beginUsage()
      failed.submittedPlan(image: false)
      failed.finish(phase: "planning", steps: 0, failure: .invalidInstruction, hint: nil)
      try sheet("last-task", LastTaskView(usage: failed))
    }
    try await settingsPictures()
    print("Settings previews rendered offscreen in both appearances.")
  }

  // Wave-2 integration tests: Preferences persistence & auto-migration, KV-cache-safe
  // Turn-1 context tail injection, on-demand verbatim readSnapshot, invisibleOnShare
  // propagation across main notch + ReplyPanel + OverlayController, and SpeechCoalescer wiring.
  @MainActor static func wave2IntegrationChecks() async throws {
    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let scratch = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: scratch.root.deletingLastPathComponent()) }
    let store = MemoryStore(files: scratch)

    // 1. Legacy Standard auto-migration to Universal Live on launch + persisted toggles
    defaults.set(SagaMode.standard.rawValue, forKey: "sagaMode")
    let migrated = Preferences(defaults: defaults, vault: vault, memory: store)
    try require(migrated.mode == .native && migrated.isUniversalLive)
    try require(!migrated.invisibleOnShare && !migrated.passiveContextOptIn)
    try require(
      PrivacyFilter.defaultExcludedBundleIDs.allSatisfy { migrated.excludedBundleIDs.contains($0) }
    )
    migrated.setInvisibleOnShare(true)
    migrated.setPassiveContextOptIn(true)
    migrated.setExcludedBundleIDs(["com.example.vault", "../bad"])
    let restored = Preferences(defaults: defaults, vault: vault, memory: store)
    try require(restored.invisibleOnShare && restored.passiveContextOptIn)
    try require(restored.excludedBundleIDs.contains("com.example.vault"))
    try require(!restored.excludedBundleIDs.contains("../bad"))
    try require(restored.excludedBundleIDs.contains("com.1password.1password"))
    // selectMode(.standard) still works for existing callers/tests
    restored.selectMode(.standard)
    try require(restored.mode == .standard && !restored.isUniversalLive)
    restored.selectUniversalLive()
    try require(restored.isUniversalLive)

    // 2. Turn-1 KV-cache-safe tail injection (static system prompt pinned at top) + readSnapshot
    guard let canonicalTmp = realpath(FileManager.default.temporaryDirectory.path, nil) else {
      throw ContextStoreError.unavailable
    }
    defer { free(canonicalTmp) }
    let ctxParent = URL(fileURLWithPath: String(cString: canonicalTmp), isDirectory: true)
      .appendingPathComponent("saga-w2-ctx-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: ctxParent, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: ctxParent) }
    let ctxStore = ContextStore(
      root: ctxParent.appendingPathComponent("Memory.noindex", isDirectory: true))
    let prefetch = ContextPrefetch(store: ctxStore)
    let recorded = try await ctxStore.recordSnapshot(
      ContextSnapshot(
        appBundle: "com.apple.Notes",
        appName: "Notes",
        windowTitle: "Q4 Launch Plan",
        focusedName: "Editor",
        focusedRole: "AXTextArea",
        body: "Q4 Launch Plan milestone target is 42,500 active teams by December."
      )
    )
    _ = await prefetch.prefetch(query: "Q4 Launch Plan", activeAppBundle: "com.apple.Notes")

    try restored.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try restored.use(.openAI, model: "gpt-6.2-sol")

    // Baseline static system prompt with passiveContextOptIn = false
    restored.setPassiveContextOptIn(false)
    let baseNet = FixtureTransport()
    baseNet.replies = [message(#"{"op":"reply","target":"No context."}"#)]
    let baseBrain = try Brain(
      preferences: restored, transport: baseNet, bundle: policy, contextPrefetch: prefetch)
    _ = try await baseBrain.ask([
      "mode": "live", "input": "typed", "text": "What is the Q4 Launch Plan target?",
      "sharing": "map", "quick": false,
    ])
    baseBrain.close()
    let baseBody = try wire(baseNet.calls[0])
    let baseSystem = baseBody["instructions"] as? String ?? ""
    let baseFields = try taskPlan(baseNet.calls[0])
    try require(baseFields["localContext"] == nil)

    // With passiveContextOptIn = true: static system prompt MUST stay byte-identical,
    // Turn-1 user payload ends with localContext (<=250 tokens), and readSnapshot returns exact body.
    restored.setPassiveContextOptIn(true)
    let ctxNet = FixtureTransport()
    ctxNet.replies = [
      message("{\"op\":\"readSnapshot\",\"target\":\"\(recorded.id)\"}"),
      message(#"{"op":"answer","target":"The Q4 Launch Plan target is 42,500 active teams."}"#),
    ]
    let ctxBrain = try Brain(
      preferences: restored, transport: ctxNet, bundle: policy, contextPrefetch: prefetch)
    let readStep = try await ctxBrain.ask([
      "mode": "live", "input": "typed", "text": "What is the Q4 Launch Plan target?",
      "sharing": "map", "quick": false,
    ])
    try require(readStep["type"] == "step" && readStep["op"] == "readSnapshot")
    try require(readStep["target"] == recorded.id)
    let turn1Body = try wire(ctxNet.calls[0])
    let turn1System = turn1Body["instructions"] as? String ?? ""
    try require(turn1System == baseSystem)
    let turn1Text =
      (((turn1Body["input"] as? [Payload])?.first?["content"] as? [Payload])?.first?["text"]
        as? String) ?? ""
    // Behind the lock screen nothing from the windows goes along.
    if leftOut("what goes along from the windows somebody used") {
      try require(!turn1Text.contains("localContext"))
    } else {
      try require(turn1Text.contains(#","localContext":"#))
      let turn1Fields = try taskPlan(ctxNet.calls[0])
      let injectedBlock = turn1Fields["localContext"] as? String ?? ""
      try require(
        !injectedBlock.isEmpty && injectedBlock.contains(recorded.id)
          && ContextPrefetch.estimateTokens(injectedBlock) <= ContextPrefetch.defaultMaxTokens
      )
    }
    let verbatim = await ctxBrain.readVerbatimSnapshot(id: recorded.id)
    try require(verbatim["found"] as? Bool == true)
    try require((verbatim["body"] as? String)?.contains("42,500 active teams") == true)
    let finalReply = try await ctxBrain.ask([
      "turn": 1, "result": "observed", "controls": [String](), "snapshot": verbatim,
    ])
    try require(finalReply["type"] == "display")
    try require((try taskPlan(ctxNet.calls[1]))["localContext"] == nil)
    ctxBrain.close()

    // Newly excluding com.apple.Notes immediately prevents Turn-1 localContext from leaking it
    restored.setExcludedBundleIDs(["com.apple.Notes"])
    let exclNet = FixtureTransport()
    exclNet.replies = [message(#"{"op":"reply","target":"Not available."}"#)]
    let exclBrain = try Brain(
      preferences: restored, transport: exclNet, bundle: policy, contextPrefetch: prefetch)
    _ = try await exclBrain.ask([
      "mode": "live", "input": "typed", "text": "What is the Q4 Launch Plan target?",
      "sharing": "map", "quick": false,
    ])
    let exclFields = try taskPlan(exclNet.calls[0])
    try require((exclFields["localContext"] as? String ?? "").contains("42,500") == false)
    let exclRead = await exclBrain.readVerbatimSnapshot(id: recorded.id)
    try require(exclRead["found"] as? Bool == false)
    exclBrain.close()
    restored.setExcludedBundleIDs([])

    // End-to-end Live.swift streaming overlayUpdateBubble appendText + streaming:false check
    let overlayCtrl = OverlayController(presentOnScreen: false)
    let streamNet = FixtureTransport()
    streamNet.replies = [
      message(
        #"{"op":"overlayRender","overlayScene":{"version":1,"primitives":[{"kind":"bubble","id":"s1","text":"Alpha","anchor":{"kind":"screen","placement":"bottom"},"streaming":true}]}}"#
      ),
      message(#"{"op":"overlayUpdateBubble","bubbleUpdate":{"id":"s1","appendText":" Beta"}}"#),
      message(
        #"{"op":"overlayUpdateBubble","bubbleUpdate":{"id":"s1","appendText":" Gamma","streaming":false}}"#
      ),
      message(#"{"op":"done"}"#),
    ]
    let streamBrain = try Brain(preferences: restored, transport: streamNet, bundle: policy)
    let streamOp = Operator()
    let streamOutcome = try await streamOp.operate(
      text: "Show streaming translation bubble",
      previous: nil,
      typed: true,
      in: CGRect(x: 0, y: 0, width: 1440, height: 900),
      sharing: .map,
      ink: Annotation(),
      overlays: overlayCtrl,
      overlaysEnabled: true,
      using: streamBrain)
    if case .complete = streamOutcome {
      let liveBubble = overlayCtrl.bubble(for: "s1")
      try require(liveBubble?.text == "Alpha Beta Gamma" && liveBubble?.streaming == false)
    } else {
      throw Stop.unconfirmed
    }
    overlayCtrl.clear()

    // Switched after the request began: hidden stays hidden, and off stays off.
    for (hidden, on) in [(true, true), (false, true), (true, false)] {
      let net = FixtureTransport()
      net.replies = [
        message(
          #"{"op":"overlayRender","overlayScene":{"version":1,"primitives":[{"kind":"bubble","id":"s2","text":"Here","anchor":{"kind":"screen","placement":"bottom"}}]}}"#
        ), message(#"{"op":"done"}"#),
      ]
      let brain = try Brain(preferences: restored, transport: net, bundle: policy)
      overlayCtrl.setInvisibleOnShare(hidden)
      overlayCtrl.enabled = on
      do {
        _ = try await Operator().operate(
          text: "Show me", previous: nil, typed: true, in: CGRect(x: 0, y: 0, width: 1440, height: 900),
          sharing: .map, ink: Annotation(), overlays: overlayCtrl, overlaysEnabled: true, using: brain)
      } catch Stop.network where !on {
        // It heard that nothing was drawn and asks what to do now. There is no answer to that here.
      }
      try require(net.calls.count > 1)
      try require((overlayCtrl.bubble(for: "s2") != nil) == on)
      try require(overlayCtrl.activePanels.allSatisfy { $0.sharingType == (hidden ? .none : .readOnly) })
      overlayCtrl.clear()
    }

    // 3. Writer integration: invisibleOnShare propagation across notch + ReplyPanel + ReplyDismissal + OverlayController,
    //    idle stillness, no Send button, quiet "..." button, streaming appendText accumulation, Hindi clause coalescing.
    let writer = Writer()
    writer.configureBar()
    try require(writer.notchMotion.mode == .idle && !writer.notchMotion.isAnimating)
    try require(!writer.moreButton.isHidden)
    let panel = ReplyPanel()
    writer.replies = [panel]
    let scene = try OverlayScene.decode(
      from: #"{"version":1,"primitives":[{"kind":"bubble","id":"w2-b1","text":"Part 1","anchor":{"kind":"screen","placement":"topRight"},"streaming":true}]}"#
    )
    writer.overlayController.render(
      scene, on: CGRect(x: 0, y: 0, width: 1440, height: 900), invisibleOnShare: false)
    // Consecutive streaming bubble updates accumulate cleanly and sync currentScene + streaming flag
    let b0 = writer.overlayController.bubble(for: "w2-b1")
    try require(b0?.text == "Part 1" && b0?.streaming == true)
    try require(writer.overlayController.updateBubble(id: "w2-b1", text: (b0?.text ?? "") + " + Part 2"))
    let b1 = writer.overlayController.bubble(for: "w2-b1")
    try require(b1?.text == "Part 1 + Part 2" && b1?.streaming == true)
    try require(
      writer.overlayController.updateBubble(
        id: "w2-b1", text: (b1?.text ?? "") + " + Part 3", streaming: false))
    let b2 = writer.overlayController.bubble(for: "w2-b1")
    try require(b2?.text == "Part 1 + Part 2 + Part 3" && b2?.streaming == false)
    if case let .bubble(sceneBubble)? = writer.overlayController.currentScene?.primitives.first {
      try require(sceneBubble.text == "Part 1 + Part 2 + Part 3" && sceneBubble.streaming == false)
    } else {
      throw Stop.unconfirmed
    }
    writer.applyInvisibleOnShare(false)
    try require(writer.win.sharingType == .readOnly)
    try require(writer.dismissal.window.sharingType == .readOnly)
    try require(panel.pane.sharingType == .readOnly)
    try require(writer.overlayController.activePanels.allSatisfy { $0.sharingType == .readOnly })
    writer.applyInvisibleOnShare(true)
    try require(writer.win.sharingType == .none)
    try require(writer.dismissal.window.sharingType == .none)
    try require(panel.pane.sharingType == .none)
    try require(writer.overlayController.activePanels.allSatisfy { $0.sharingType == .none })
    writer.applyInvisibleOnShare(false)
    try require(writer.win.sharingType == .readOnly)
    try require(writer.dismissal.window.sharingType == .readOnly)
    try require(panel.pane.sharingType == .readOnly)
    try require(writer.overlayController.activePanels.allSatisfy { $0.sharingType == .readOnly })
    writer.overlaysEnabled = false
    try require(!writer.overlayController.enabled)
    writer.overlaysEnabled = true
    try require(writer.overlayController.enabled)
    writer.overlayController.clear()
    writer.replies.removeAll()
    // Hindi clause buffering in receiveVoice does not prematurely launch Turn 1
    writer.voice = Dictation()
    writer.receiveVoice(OwnWords(typed: "इस पेज को देखो"))
    try require(writer.run == nil && writer.speechCoalescer.hasPending)
    writer.stopListening()
    try require(!writer.speechCoalescer.hasPending)
    print("Wave-2 integration checks (Preferences, KV-cache tail, readSnapshot, invisibleOnShare, SpeechCoalescer) passed.")
  }

  @MainActor static func sprint2IntegrationChecks() async throws {
    // 1. One-time legacy bottom barAnchor migration clears stale anchor once and preserves future drags.
    let migDefaults = UserDefaults.forTest()
    migDefaults.set([0.5, 0.92], forKey: "barAnchor")
    try require(!migDefaults.bool(forKey: BarPosition.notchAnchorMigrationKey))
    BarPosition.migrateLegacyAnchorIfNeeded(defaults: migDefaults)
    try require(migDefaults.object(forKey: "barAnchor") == nil)
    try require(migDefaults.bool(forKey: BarPosition.notchAnchorMigrationKey))
    // Subsequent user drag is preserved across later launches.
    migDefaults.set([0.25, 0.40], forKey: "barAnchor")
    BarPosition.migrateLegacyAnchorIfNeeded(defaults: migDefaults)
    let savedAnchor = migDefaults.array(forKey: "barAnchor") as? [Double]
    try require(savedAnchor == [0.25, 0.40])

    // 2. CompactControlIndex integration in Brain: resolves 1-token picks, excludes risky/review
    //    controls (even if review:false), and preserves full JSON fallback verbatim.
    let adviceScene = ControlAdvice(
      [
        "turn": 1,
        "buttons": [
          ["id": "button-1-1", "label": "Save", "role": "button", "effect": "act", "review": false],
          ["id": "button-1-2", "label": "Delete", "role": "button", "effect": "act", "review": true],
          ["id": "button-1-3", "label": "Send", "role": "button", "effect": "act", "review": false],
        ] as [Payload],
      ],
      geometry: .init()
    )!
    let idx = adviceScene.compactIndex
    try require(idx.count == 1 && idx.entry(for: "A")?.key == "button-1-1")
    let resolvedBare = Brain.resolveCompactControlReply("A", index: idx)
    let parsedBare = try JSONSerialization.jsonObject(with: Data(resolvedBare.utf8)) as! [String: String]
    try require(parsedBare["op"] == "press" && parsedBare["target"] == "button-1-1")
    let resolvedPickObj = Brain.resolveCompactControlReply(#"{"pick":"A"}"#, index: idx)
    let parsedObj = try JSONSerialization.jsonObject(with: Data(resolvedPickObj.utf8)) as! [String: String]
    try require(parsedObj["op"] == "press" && parsedObj["target"] == "button-1-1")
    let fullJSON = #"{"op":"press","target":"button-1-2","confirm":true}"#
    try require(Brain.resolveCompactControlReply(fullJSON, index: idx) == fullJSON)
    try require(Brain.resolveCompactControlReply("Z", index: idx) == "Z")

    // 3. VisionCache wired into Frame.checkedJPEG: caches verified non-sensitive isolated frame,
    //    refuses protected apps and protectedBackground.
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
      data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(red: 0.14, green: 0.22, blue: 0.36, alpha: 1.0)
    ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
    let img = ctx.makeImage()!
    let cache = VisionCache(maxEntries: 8, ttl: 20)
    let safeFrame = Frame(
      pixels: img, bounds: CGRect(x: 0, y: 0, width: 600, height: 400),
      display: CGMainDisplayID(), protectedBackground: false,
      windowID: 4242, bundleID: "com.apple.Notes", windowTitle: "Sprint Notes")
    let firstJPEG = try await safeFrame.checkedJPEG(cache: cache)
    try require(!firstJPEG.isEmpty && cache.count == 1)
    let cachedJPEG = try await safeFrame.checkedJPEG(cache: cache)
    try require(cachedJPEG == firstJPEG)
    let protectedFrame = Frame(
      pixels: img, bounds: CGRect(x: 0, y: 0, width: 600, height: 400),
      display: CGMainDisplayID(), protectedBackground: false,
      windowID: 4243, bundleID: "com.1password.1password", windowTitle: "Vault")
    func refused(_ frame: Frame, excluded: [String]? = nil) async throws -> Bool {
      do { _ = try await frame.checkedJPEG(cache: cache, excludedBundleIDs: excluded) } catch
        Stop.sensitive
      { return true }
      return false
    }
    let refused1 = try await refused(protectedFrame)
    try require(refused1)
    try require(cache.count == 1)
    let privBgFrame = Frame(
      pixels: img, bounds: CGRect(x: 0, y: 0, width: 600, height: 400),
      display: CGMainDisplayID(), protectedBackground: true,
      windowID: 4244, bundleID: "com.apple.Notes", windowTitle: "Sprint Notes")
    var blockedBg = false
    do { _ = try await privBgFrame.checkedJPEG(cache: cache) } catch Stop.sensitive { blockedBg = true }
    try require(blockedBg && cache.count == 1)
    // A private window that only says so in its toolbar never becomes a picture, not even one from before
    let toolbarPrivateFrame = Frame(
      pixels: img, bounds: CGRect(x: 0, y: 0, width: 600, height: 400),
      display: CGMainDisplayID(), protectedBackground: false,
      windowID: 4242, bundleID: "com.apple.Safari", windowTitle: "GitHub",
      isPrivateOrExcluded: true)
    let refused2 = try await refused(toolbarPrivateFrame, excluded: [])
    try require(refused2)
    try require(cache.count == 0)
    // Custom user excludedBundleIDs refuses caching in VisionCache and evicts previously cached window
    let customBundle = "com.example.secret-notes"
    let customFrame = Frame(
      pixels: img, bounds: CGRect(x: 0, y: 0, width: 600, height: 400),
      display: CGMainDisplayID(), protectedBackground: false,
      windowID: 4245, bundleID: customBundle, windowTitle: "Roadmap")
    _ = try await customFrame.checkedJPEG(cache: cache, excludedBundleIDs: [])
    try require(cache.count == 1)
    let vKey = VisionCache.Key(
      windowID: 4245, pixelHash: VisionCache.pixelHash(cgImage: img),
      bounds: CGRect(x: 0, y: 0, width: 600, height: 400))
    try require(
      cache.lookup(key: vKey, bundleID: customBundle, windowTitle: "Roadmap", secureInput: false,
        excludedBundleIDs: [customBundle]) == nil)
    try require(cache.count == 0)
    try require(
      !cache.store(key: vKey, jpeg: firstJPEG, bundleID: customBundle, windowTitle: "Roadmap",
        secureInput: false, excludedBundleIDs: [customBundle]))
    let refused3 = try await refused(customFrame, excluded: [customBundle])
    try require(refused3)
    try require(cache.count == 0)

    // 3b. AXTreeCache enforces user custom excludedBundleIDs on both store and lookup
    let axCache = AXTreeCache(ttl: 3.0)
    let axHash = AXTreeCache.windowHash(
      windowNumber: 909, bounds: CGRect(x: 0, y: 0, width: 800, height: 600), title: "Roadmap")
    let sampleCtrl = [CachedAXControl(label: "Save", role: "button")]
    try require(
      axCache.store(
        controls: sampleCtrl, pid: 7777, windowHash: axHash, bundleID: customBundle,
        windowTitle: "Roadmap", isPrivate: false, secureInput: false, excludedBundleIDs: []))
    try require(
      axCache.cachedControls(
        pid: 7777, windowHash: axHash, bundleID: customBundle, windowTitle: "Roadmap",
        isPrivate: false, secureInput: false, excludedBundleIDs: [])?.count == 1)
    // Excluding customBundle immediately refuses & evicts cached AX controls
    try require(
      axCache.cachedControls(
        pid: 7777, windowHash: axHash, bundleID: customBundle, windowTitle: "Roadmap",
        isPrivate: false, secureInput: false, excludedBundleIDs: [customBundle]) == nil)
    try require(
      !axCache.store(
        controls: sampleCtrl, pid: 7777, windowHash: axHash, bundleID: customBundle,
        windowTitle: "Roadmap", isPrivate: false, secureInput: false,
        excludedBundleIDs: [customBundle]))

    // 3c. NativeSession capture gate refuses private/incognito windows, PrivacyFilter default-excluded
    //     bundles, and user-excluded bundles while allowing safe non-sensitive app windows.
    try require(
      NativeSession.canStreamFrame(
        bundleID: "com.apple.Notes", windowTitle: "Meeting Notes",
        isPrivate: false, secureInput: false, excludedBundleIDs: [customBundle]))
    for (bundle, title, isPriv) in [
      ("com.google.Chrome", "GitHub - Incognito", false),
      ("com.apple.Safari", "Private Browsing", false),
      ("com.apple.Safari", "GitHub", true),
      ("com.authy.desktop", "Authy", false),
      ("com.enpass.Enpass", "Vault", false),
      ("com.apple.Health", "Health", false),
      ("com.ledger.live", "Portfolio", false),
      (customBundle, "Roadmap", false),
    ] {
      try require(
        !NativeSession.canStreamFrame(
          bundleID: bundle, windowTitle: title, isPrivate: isPriv, secureInput: false,
          excludedBundleIDs: [customBundle]))
    }

    // 4. Writer.dockToNotch resets anchor and uses warm luminous gold Screen ON caption (not systemYellow).
    let writer = Writer()
    writer.configureBar()
    writer.barPosition.anchor = CGPoint(x: 0.5, y: 0.9)
    writer.dockToNotch()
    try require(writer.barPosition.anchor == nil)
    let gold = GlassNotch.screenOnCaption.usingColorSpace(.sRGB)!
    try require(gold.redComponent > 0.95 && gold.greenComponent > 0.78 && gold.greenComponent < 0.90 && gold.blueComponent > 0.30)

    print("Sprint-2 integration checks (notch migration, CompactControlIndex, VisionCache, dockToNotch) passed.")
  }
}

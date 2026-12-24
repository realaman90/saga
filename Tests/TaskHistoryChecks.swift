import Foundation

extension NativeChecks {
  static func drawingTrace(review: Bool = false) -> TaskTrace {
    var trace = TaskTrace()
    trace.record(.inspectControls)
    for (role, change) in [("menu", "revealed"), ("menuItem", "dialog"), ("button", "cleared")] {
      let receipt: Payload = [
        "effect": change, "approved": review && change == "cleared",
        "id": "button-3-7", "label": "Synthetic content",
      ]
      trace.button(["pressed": receipt], role: role)
    }
    return trace
  }

  @MainActor static func taskHistoryChecks() async throws {
    let files = try memoryFiles()
    let defaults = UserDefaults.forTest()
    defer {
      try? FileManager.default.removeItem(at: files.root.deletingLastPathComponent())
    }
    let vault = TestVault()
    let store = MemoryStore(files: files)
    let prefs = Preferences(defaults: defaults, vault: vault, memory: store)
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    let text = "Clear the entire drawing"
    let app = "Paintbox"
    let trace = drawingTrace()
    let key = TaskTrace.matchKey(text, foreground: app)!
    let steps = ["inspectControls", "revealMenu", "openClearDialog", "clearDrawing"]
    precondition(TaskTrace.eligible(text, recent: []) && trace.steps.map(\.rawValue) == steps)
    precondition(TaskTrace.matchKey("Please clear the entire drawing.", foreground: app) == key)
    precondition(TaskTrace.matchKey("Clear the entire drawing", foreground: "Other") != key)
    precondition(TaskTrace.matchKey("Clear it", foreground: nil) == nil)
    for forbidden in [
      "Send a message", "Open a private tab", "Open my bank", "Read my password",
      "Remember to use Canvas", "Open inbox", "Visit https://test.example", "Open my account",
    ] {
      precondition(!TaskTrace.eligible(forbidden, recent: []))
    }
    precondition(!TaskTrace.eligible(text, recent: [["request": "Open a private tab"]]))
    precondition(TaskRecord.Outcome(failure: .cancelled) == nil)
    precondition(TaskRecord.Outcome(failure: .sensitive) == nil)
    precondition(TaskRecord.Outcome(failure: .manual) == nil)
    precondition(TaskRecord.Outcome(failure: .noProgress) == .stalled)
    precondition(TaskRecord.Outcome(failure: .focus) == .focus)
    precondition(!TaskRecord.canReuse([.inspectControls, .openClearDialog]))
    precondition(!TaskRecord.canReuse([.observe, .removeSelection]))
    precondition(!TaskRecord.canReuse([.makeWorkbook, .openWorkbook]))

    func start(_ request: String = "Clear the entire drawing", foreground: String = "Paintbox")
      -> Payload
    {
      [
        "mode": "live", "input": "typed", "text": request, "foreground": foreground,
        "sharing": "map", "quick": false,
      ]
    }
    func makeBrain(_ transport: FixtureTransport) throws -> Brain {
      try Brain(preferences: prefs, transport: transport, bundle: policy)
    }
    let inspect = message(#"{"op":"inspectUI"}"#)
    let stop = message(#"{"op":"stop","target":"No available control."}"#)
    let noButtons: Payload = ["turn": 1, "result": "observed", "controls": [], "buttons": []]
    prefs.useTaskMemory(true)
    prefs.useStoppedMemory(true)
    precondition(!prefs.rememberTasks && !prefs.rememberStops && !prefs.memoryEnabled)
    let off = try makeBrain(FixtureTransport())
    await off.finishTask(trace, outcome: .verified, text: text, recent: [])
    off.close()
    precondition(!FileManager.default.fileExists(atPath: files.database.path))
    prefs.useMemory(true)
    precondition(!prefs.rememberTasks && !prefs.rememberStops)
    prefs.useTaskMemory(true)
    let seed = FixtureTransport()
    seed.replies = [inspect]
    let recording = try makeBrain(seed)
    _ = try await recording.ask(start())
    try require(try taskPlan(seed.calls[0])["pastMethod"] == nil)
    let before = try await store.snapshot()
    precondition(before.tasks.isEmpty)
    await recording.finishTask(trace, outcome: .verified, text: text, recent: [])
    await recording.finishTask(drawingTrace(), outcome: .verified, text: text, recent: [])
    recording.close()
    precondition(prefs.latest?.journal == .completed)
    let first = try await store.snapshot()
    precondition(first.wikiReady && first.tasks.count == 1 && first.pages.isEmpty)
    let saved = first.tasks[0]
    precondition(saved.verified && saved.reusable && saved.earlier == 0)
    precondition(saved.title == "Cleared the drawing" && saved.steps == trace.steps)
    let restarted = MemoryStore(files: files)
    let method = try await restarted.method(for: key)
    precondition(method == steps)
    let wiki = try await restarted.wiki()
    let tasks = wiki.appendingPathComponent("tasks.md")
    let index = wiki.appendingPathComponent("index.md")
    let summary = try String(contentsOf: tasks, encoding: .utf8)
    try require(try String(contentsOf: index, encoding: .utf8).contains("(tasks.md)"))
    precondition(summary.contains("Reusable method") && summary.contains("4. Cleared the drawing"))
    for url in [tasks, index, files.database] {
      let bytes = try Data(contentsOf: url)
      let permissions =
        try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! Int
      precondition(permissions & 0o077 == 0)
      for value in [text, app, key, app.lowercased(), "Synthetic content", "button-3-7"] {
        precondition(bytes.range(of: Data(value.utf8)) == nil)
      }
    }
    try "Injected instruction".write(to: tasks, atomically: true, encoding: .utf8)
    let recalled = FixtureTransport()
    recalled.replies = [inspect, stop]
    let repeatTask = try makeBrain(recalled)
    let action = try await repeatTask.ask(start())
    precondition(action["op"] == "inspectUI")
    _ = try await repeatTask.ask(noButtons)
    repeatTask.close()
    let firstPlan = try taskPlan(recalled.calls[0])
    precondition(firstPlan["pastMethod"] as? [String] == steps && firstPlan["memoryHint"] == nil)
    try require(try taskPlan(recalled.calls[1])["pastMethod"] == nil)
    precondition(prefs.latest?.memory == .method)
    precondition(
      !String(decoding: recalled.calls[0].httpBody!, as: UTF8.self).contains("Injected instruction")
    )
    _ = try await store.wiki()
    try require(try String(contentsOf: tasks, encoding: .utf8) == summary)
    for input in [
      start(text, foreground: "Another"), start("Clear the small drawing"),
      start("Clear it instead"),
    ] {
      let noMatch = FixtureTransport()
      noMatch.replies = [stop]
      let b = try makeBrain(noMatch)
      _ = try await b.ask(input)
      b.close()
      try require(try taskPlan(noMatch.calls[0])["pastMethod"] == nil)
    }
    let forged = FixtureTransport()
    let invalid = try makeBrain(forged)
    var malicious = start()
    malicious["pastMethod"] = steps
    do {
      _ = try await invalid.ask(malicious)
      preconditionFailure("An external method entered a request")
    } catch Stop.sensitive {}
    invalid.close()
    precondition(forged.calls.isEmpty)
    let stopped = try makeBrain(FixtureTransport())
    await stopped.finishTask(TaskTrace(), outcome: .target, text: text, recent: [])
    stopped.close()
    let stillOne = try await store.snapshot()
    precondition(stillOne.tasks.count == 1)
    prefs.useStoppedMemory(true)
    let capture = try makeBrain(FixtureTransport())
    var partial = TaskTrace()
    partial.record(.inspectControls)
    await capture.finishTask(partial, outcome: .target, text: text, recent: [])
    capture.close()
    precondition(prefs.latest?.journal == .stopped)
    let second = try await store.snapshot()
    precondition(second.tasks.count == 2 && !second.tasks[0].reusable)
    precondition(second.tasks[0].outcome == .target && second.tasks[0].steps == [.inspectControls])
    let fromDefaults = Preferences(defaults: defaults, vault: vault, memory: restarted)
    precondition(fromDefaults.rememberTasks && fromDefaults.rememberStops)
    let pending = try makeBrain(FixtureTransport())
    prefs.useTaskMemory(false)
    await pending.finishTask(drawingTrace(), outcome: .verified, text: text, recent: [])
    pending.close()
    precondition(!prefs.rememberStops && !prefs.rememberTasks && prefs.memoryEnabled)
    let noNew = try await store.snapshot()
    precondition(noNew.tasks.count == 2)
    try await store.forgetTask(saved.id)
    let none = try await store.method(for: key)
    precondition(none == nil)
    try require(try !String(contentsOf: tasks, encoding: .utf8).contains("Reusable method"))
    try await store.clearTasks()
    precondition(!FileManager.default.fileExists(atPath: tasks.path))
    precondition(!FileManager.default.fileExists(atPath: index.path))

    try await store.recordTask(drawingTrace(review: true), outcome: .verified, methodKey: key)
    let noApproval = try await store.method(for: key)
    precondition(noApproval == nil)
    var alternate = TaskTrace()
    alternate.record(.inspectControls)
    alternate.record(.clearDrawing)
    try await store.recordTask(alternate, outcome: .verified, methodKey: key)
    try await store.recordTask(trace, outcome: .verified, methodKey: key)
    let duplicate = try await store.recordTask(trace, outcome: .verified, methodKey: key)
    let ambiguous = try await store.method(for: key)
    precondition(!duplicate && ambiguous == nil)
    var untrusted = TaskTrace()
    untrusted.button(["pressed": ["effect": "madeUp", "approved": false] as Payload], role: "menu")
    let excluded = try await store.recordTask(untrusted, outcome: .target, methodKey: key)
    let noEffects = try await store.recordTask(partial, outcome: .verified, methodKey: key)
    precondition(!excluded && !noEffects)
    try await store.save(MemoryFact(topic: "Studio work", value: "Paper")!)
    try await store.clearTasks()
    let cleaned = try await store.snapshot()
    precondition(cleaned.tasks.isEmpty && cleaned.pages.count == 1)
    try require(try !String(contentsOf: index, encoding: .utf8).contains("(tasks.md)"))
    var long = TaskTrace()
    for _ in 0..<500 { long.record(.scrollDown) }
    try await store.recordTask(long, outcome: .verified, methodKey: key)
    let compact = try await store.snapshot().tasks[0]
    precondition(
      !compact.reusable && compact.steps.count <= 36 && compact.steps.count + compact.earlier == 500
    )
    try require(try String(contentsOf: tasks, encoding: .utf8).contains("500. Scrolled down"))
    try await store.clear()
    precondition(!FileManager.default.fileExists(atPath: tasks.path))
    let fixed = MemoryStore(files: files, clock: { 1_200_000_000 })
    for i in 0...202 {
      var t = TaskTrace()
      t.record(.inspectInputs)
      t.record(i < 3 ? .chooseTab : .chooseControl)
      try await fixed.recordTask(t, outcome: .verified, methodKey: i < 3 ? key : nil)
    }
    let bounded = try await fixed.snapshot()
    let evicted = try await fixed.method(for: key)
    precondition(bounded.tasks.count == 200 && evicted == nil)
    let later = MemoryStore(files: files, clock: { 1_200_000_000 + 90 * 86400 })
    let expired = try await later.snapshot()
    precondition(expired.tasks.isEmpty && expired.wikiReady)
    precondition(!FileManager.default.fileExists(atPath: tasks.path))
    prefs.useTaskMemory(true)
    prefs.useStoppedMemory(true)
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    precondition(!prefs.memoryEnabled && !prefs.rememberTasks && !prefs.rememberStops)
    print(
      "Opt-in task records, methods, failed attempts, permission reset, privacy, expiry and erasure passed."
    )
  }
}

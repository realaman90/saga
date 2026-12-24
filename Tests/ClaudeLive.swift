import AppKit

// By hand only: bash Scripts/check-mac.sh --claude-live
// Uses this Mac's own Claude login for a few short requests about made-up things.
extension NativeChecks {
  @MainActor static func claudeLive() async throws {
    let clock = ContinuousClock()
    func timed<T>(_ name: String, _ work: () async throws -> T) async throws -> T {
      let start = clock.now
      let value = try await work()
      print(name, String(format: "%.2f s", (clock.now - start) / .seconds(1)))
      return value
    }
    let plan = ClaudePlan()
    try await timed("Find Claude Code and check sign-in:") { await plan.check() }
    precondition(plan.state == .ready, plan.state.line())

    let defaults = UserDefaults.forTest()
    let prefs = Preferences.forTest(defaults: defaults, vault: TestVault(), claudePlans: true)
    try prefs.useClaudePlan(.sonnet)
    try prefs.useClaudePlanDecisions(.haiku)
    let make: ClaudeCode.Maker = { ClaudeCode($0, helper: $1, plan: plan) }
    let brain = try Brain(
      preferences: prefs, transport: FixtureTransport(), bundle: policy, claude: make)
    let step = try await timed("Task, first step (cold):") {
      try await brain.ask([
        "mode": "live", "input": "typed", "text": "Open Notes", "sharing": "map", "quick": false,
      ])
    }
    precondition(step["op"] == "focus" || step["op"] == "open", "\(step)")
    let end = try await timed("Task, second step:") {
      try await brain.ask([
        "turn": 1, "result": "opened", "controls": [], "foreground": "Notes",
      ])
    }
    precondition(end["type"] == "complete", "\(end)")
    brain.close()

    let helper = make(.haiku, true)
    let options = [
      ["key": "c0", "description": "Calendar"], ["key": "c1", "description": "Library"],
    ]
    let choice = try ClaudeChoice.decide(target: "Library", options: options, review: false)
    for name in ["Decision (cold):", "Decision (warm):"] {
      let body = try await timed(name) {
        try await helper.ask(system: choice.system, data: choice.data, image: nil, effort: .low, allowed: {})
      }
      let picked = ClaudeChoice.scored(body, target: "Library", options: options, review: false)
      precondition(picked?.key == "c1", "\(body)")
    }
    helper.close()

    let picture = NSImage(size: NSSize(width: 900, height: 560), flipped: true) { area in
      NSColor.white.setFill()
      area.fill()
      ("Plant Diary" as NSString).draw(
        at: NSPoint(x: 40, y: 30), withAttributes: [.font: NSFont.systemFont(ofSize: 30)])
      NSColor.systemBlue.setFill()
      NSRect(x: 690, y: 30, width: 170, height: 48).fill()
      ("New entry" as NSString).draw(
        at: NSPoint(x: 720, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 22)])
      return true
    }
    let jpeg = NSBitmapImageRep(data: picture.tiffRepresentation!)!
      .representation(using: .jpeg, properties: [.compressionFactor: 0.7])!.base64EncodedString()
    let claude = make(.sonnet, false)
    let reply = try await timed("Picture (cold):") {
      try ProviderAPI.planReply(
        try await claude.ask(
          system: "Output only {\"point\":[x,y]} where 0-1000 spans the picture from top-left.",
          data: #"{"request":"Where is the button that adds a plant note?"}"#, image: jpeg,
          effort: .low, allowed: {}))
    }
    let point = (try JSONSerialization.jsonObject(
      with: Data(Brain.extractSingleJSONObject(reply, requiredKey: "point").utf8)) as? Payload)?[
        "point"] as? [Double]
    precondition(point.map { (760...960).contains($0[0]) && (50...145).contains($0[1]) } == true, reply)
    claude.close()

    let answers = PointAnswer(transport: FixtureTransport(), settings: prefs, claude: make)
    let words = try await timed("Pointing at a word (cold):") {
      try await answers.answer(
        "Translate to English", about: PointTarget(text: "Lykta", line: "En gammal lykta", box: .zero),
        while: { true })
    }
    print("Answer:", words)
    ClaudeChild.stopAll()
    let end2 = Date().addingTimeInterval(3)
    while ClaudeChild.count > 0, Date() < end2 { try await Task.sleep(for: .milliseconds(20)) }
    precondition(ClaudeChild.count == 0)
    print("Nothing left running.")
  }
}

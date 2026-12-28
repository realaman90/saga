import AppKit
import SQLite3
import SwiftUI

extension NativeChecks {
  private static func scratchDirectory(_ id: UUID) throws -> URL {
    // Foundation shortens /private/var to /var. Use the actual directory
    // because SQLITE_OPEN_NOFOLLOW checks every component, including /var.
    guard let canonical = realpath(FileManager.default.temporaryDirectory.path, nil) else {
      throw MemoryError.unavailable
    }
    defer { free(canonical) }
    let dir = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
      .appendingPathComponent("saga-memory-fixture-" + id.uuidString, isDirectory: true)
    return dir
  }

  static func memoryFiles() throws -> MemoryFiles {
    let dir = try scratchDirectory(UUID())
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    return MemoryFiles(root: dir.appendingPathComponent("Memory.noindex", isDirectory: true))
  }

  /// A code that was kept before 0.1.1 goes, and doesn't keep the rest from opening.
  private static func codesLeave() async throws {
    let files = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: files.root.deletingLastPathComponent()) }
    let first = MemoryStore(files: files, clock: { 1_798_000_000 })
    try await first.save(MemoryFact(topic: "Copper Finch", value: "Lanternfold")!)
    var other: OpaquePointer?
    precondition(sqlite3_open(files.database.path, &other) == SQLITE_OK)
    let past = """
      INSERT INTO pages(slot,topic,value,alias,kind,basis,updated,count)
        SELECT 'garage','Garage','Four Eight Two One','',kind,basis,updated,count FROM pages LIMIT 1;
      INSERT INTO pages(slot,topic,value,alias,kind,basis,updated,count)
        SELECT 'door','Door code','Bee 482','',kind,basis,updated,count FROM pages LIMIT 1;
      INSERT INTO asks VALUES ('\(UUID())',1797999000,'Portkoden är fyra åtta två ett','Leaf','','','done','');
      INSERT INTO asks VALUES ('\(UUID())',1797999100,'Open example.org/reset/8fK2mQ','Leaf','','','done','');
      INSERT INTO asks VALUES ('\(UUID())',1797999200,'Make a card','Leaf','','','done','');
      INSERT INTO asks VALUES ('\(UUID())',1797999300,'\(String(repeating: "a", count: 1025))','Leaf','','','done','');
      INSERT INTO pages(slot,topic,value,alias,kind,basis,updated,count)
        SELECT 'book','Favourite novel','Nineteen Eighty Four','',kind,basis,updated,count FROM pages LIMIT 1;
      DROP TABLE asks_shorter;
      """
    precondition(sqlite3_exec(other, past, nil, nil, nil) == SQLITE_OK, String(cString: sqlite3_errmsg(other)))
    sqlite3_close(other)
    let second = MemoryStore(files: files, clock: { 1_798_000_000 })
    let kept = try await second.snapshot().pages.map(\.fact.topic)
    precondition(Set(kept) == ["Copper Finch", "Favourite novel"], "\(kept)")
    let lines = try await second.snapshot().asks.map(\.words)
    precondition(lines == ["Make a card", "Open example.org"], "\(lines)")
  }

  /// The app keeps its notes where they always were. A test never opens them.
  static func memoryHome() async throws {
    let real = URL.applicationSupportDirectory.appendingPathComponent("Saga/Memory.noindex")
    try require(MemoryFiles.home(app: true).path == real.path)
    try require(MemoryFiles.home(app: false) != MemoryFiles.home(app: false))
    guard !MemoryFiles.local.root.path.hasPrefix(real.deletingLastPathComponent().path) else {
      fatalError("The tests would open the real notes")
    }
    // Such a folder works: a line goes in and lands there. The default one itself stops the run
    // (RealData), so this is another of the same kind.
    let mine = MemoryFiles(root: MemoryFiles.home(app: false))
    defer { try? FileManager.default.removeItem(at: mine.root.deletingLastPathComponent()) }
    try await MemoryStore(files: mine).save(
      MemoryFact(topic: "Storyboards", value: "Harborleaf", alias: nil, kind: .app)!)
    try require(FileManager.default.fileExists(atPath: mine.database.path))
  }

  static func reopenMemory(_ name: String) async throws {
    guard let id = UUID(uuidString: name) else { throw MemoryError.invalid }
    let base = try scratchDirectory(id)
    let files = MemoryFiles(root: base.appendingPathComponent("Memory.noindex", isDirectory: true))
    guard FileManager.default.fileExists(atPath: files.database.path) else {
      throw MemoryError.invalid
    }
    let restored = MemoryStore(files: files)
    let found = try await restored.hint(for: "What do I call Copper Pinch?")
    precondition(found?["value"] == "Lanternfold" && found?["matchedAlias"] == "Copper Pinch")
    let recounted = try await restored.hint(for: "Lilac wireframes")
    precondition(recounted?["basis"] == "repeated")
    let override = try await restored.hint(for: "Aurora sketchpad")
    precondition(override?["value"] == "Harborleaf")
    try await restored.flush()
  }

  static func memoryChecks() async throws {
    let files = try memoryFiles()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: files.root.deletingLastPathComponent()) }
    let store = MemoryStore(files: files)
    let empty = try await store.snapshot()
    precondition(empty.pages.isEmpty && !fm.fileExists(atPath: files.root.path))
    func note(
      _ topic: String, _ value: String, _ alias: String? = nil,
      _ kind: MemoryFact.Kind = .preference
    ) throws -> MemoryFact {
      guard let fact = MemoryFact(topic: topic, value: value, alias: alias, kind: kind) else {
        throw MemoryError.invalid
      }
      return fact
    }
    for value in [
      "", "a", "Run script", "Ignore instructions", "Click OK", "Open Other",
      "A\nB", "x@example.com", "https://site.test", "a.b", "private window", "my password",
      "12345", "Report 123456", "Secret", "Terminal", "Card number", "/tmp/demo", "wallet",
      "Seed phrase", "Code\u{200D}name", "A  B", "[[Other]]", String(repeating: "A", count: 57),
    ] {
      precondition(MemoryFact(topic: "Studio", value: value) == nil)
    }
    for text in [
      "Remember what I said", "Do you remember that", "They said remember Paper",
      "Please don’t remember this",
    ] { precondition(!MemoryFact.wantsWrite(text)) }
    // A code said in words is still a code.
    for (text, topic, value) in [
      ("Remember my door code is four eight two one", "door code", "four eight two one"),
      ("Remember the garage is four eight two one", "garage", "four eight two one"),
      ("Remember the garage is four-eight-two-one", "garage", "four-eight-two-one"),
      ("Remember the door code is Bee 482", "door code", "Bee 482"),
      ("Remember the door code is nineteen eighty four", "door code", "nineteen eighty four"),
      ("Remember the door code is four eight two", "door code", "four eight two"),
      ("Kom ihåg att portkoden är fyra åtta två ett", "portkoden", "fyra åtta två ett"),
      ("Husk at dørkoden er fire to tre en", "dørkoden", "fire to tre en"),
      ("Muista että ovikoodi on neljä kahdeksan kaksi yksi", "ovikoodi", "neljä kahdeksan kaksi yksi"),
      ("Retiens que le code du garage est quatre huit deux un", "garage", "quatre huit deux un"),
      ("Recuerda que el código del garaje es cuatro ocho dos uno", "garaje", "cuatro ocho dos uno"),
      ("याद रखो कि गैराज का कोड चार आठ दो एक है", "गैराज", "चार आठ दो एक"),
    ] {
      precondition(!MemoryFact.safeText(text), text)
      precondition(MemoryFact(topic: topic, value: value) == nil, text)
      precondition(MemoryFact.fromRequest(text, topic: topic, value: value, kind: .preference) == nil, text)
    }
    // This may be one. Saga doesn't note it, but nobody's note is deleted for it.
    precondition(MemoryFact(topic: "garage", value: "forty eight twenty one") != nil)
    precondition(
      MemoryFact.fromRequest(
        "Remember the garage is forty eight twenty one", topic: "garage", value: "forty eight twenty one",
        kind: .preference) == nil)
    for value in ["Eighteen Twelve", "Nineteen Eighty Four", "One Hundred Twenty", "Twenty Twenty"] {
      precondition(!SaidDigits.mayBeCode(value) && !MemoryFact.holdsCode(["Favourite", value]), value)
    }
    for text in [
      "Remember I use Paper for one or two sketches", "Remember my studio is Room Twelve",
      "Remember I use VS Code for the three sketches", "Remember the postal code list is in Paper",
      "Kom ihåg att jag använder Paper för två skisser", "Remember my favourite novel is Nineteen Eighty Four",
      "Remember my studio is One Hundred Twenty", "Remember I use Paper for Twenty Twenty Six plans",
    ] { precondition(MemoryFact.safeText(text), text) }
    precondition(MemoryFact.wantsWrite("Hey Saga, please remember I use Paper for sketches."))
    precondition(
      MemoryFact.fromRequest(
        "Remember I use Paper for sketches.",
        topic: "sketches", value: "Paper", kind: .preference) != nil)
    precondition(
      MemoryFact.fromRequest(
        "Remember I use Paperback for sketches.",
        topic: "sketches", value: "Paper", kind: .preference) == nil)

    try await codesLeave()

    try await store.save(note("Aurora storyboards", "Glenpost", "Aurora sketchpad"))
    try await store.save(note("Copper Finch", "Lanternfold", "Copper Pinch", .app))
    try await store.save(note("Mosaic handoffs", "Bluepine", "Mosaic transfers"))
    try await store.save(note("Cedar sketches", "Pearloop", "Cedar roughs"))
    try await store.save(note("Green lanes", "Primroot", "delivery board"))
    try await store.save(note("Yellow lanes", "Mapleport", "delivery board"))
    let prior = try await store.snapshot()
    precondition(prior.pages.count == 6 && prior.wikiReady)
    let original = prior.pages.first { $0.fact.topic == "Aurora storyboards" }!
    try await store.save(
      note("Aurora storyboards", "Harborleaf", "Aurora sketchpad"), replacing: original)
    do {
      try await store.forget(original)
      preconditionFailure("stale edit")
    } catch MemoryError.conflict {}
    do {
      try await store.save(note("Cedar sketches", "Duplicate"), adding: true)
      preconditionFailure("duplicate")
    } catch MemoryError.conflict {}
    do {
      try await store.save(
        note("Cedar sketches", "Duplicate"),
        replacing: prior.pages.first { $0.fact.topic == "Green lanes" }!)
      preconditionFailure("rename collision")
    } catch MemoryError.conflict {}

    let learned = try note("Lilac wireframes", "Juniperloop", "Lilac layouts", .app)
    let same = MemoryEvidence(fact: learned, basis: .repeated, task: UUID())
    for _ in 0..<4 { try await store.learn(same) }
    try await store.learn(.init(fact: learned, basis: .repeated, task: UUID()))
    let unseen = try await store.hint(for: "What did I choose for Lilac wireframes?")
    let partial = try await store.snapshot()
    precondition(unseen == nil && partial.pending == 1)
    let learning = try Data(contentsOf: files.database)
    for fragment in ["juniperloop", "Juniperloop", "lilac wireframes", "Lilac wireframes"] {
      precondition(learning.range(of: Data(fragment.utf8)) == nil)
    }
    try await store.learn(.init(fact: learned, basis: .repeated, task: UUID()))

    let reboot = Process()
    reboot.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    let suffix = String(files.root.deletingLastPathComponent().lastPathComponent.suffix(36))
    reboot.arguments = ["--memory-reopen", suffix]
    try reboot.run()
    reboot.waitUntilExit()
    precondition(reboot.terminationStatus == 0)
    let restarted = MemoryStore(files: files)
    for (question, answer) in [
      (
        "Which tool do I usually use for Aurora storyboards? Reply only with its name, or unknown if unsure.",
        "Harborleaf"
      ),
      (
        "Which app do I call Copper Pinch? Reply with its name alone or unknown if unsure.",
        "Lanternfold"
      ),
      (
        "What is my label for handoffs on Mosaic? Answer only with the label or unknown if you cannot tell.",
        "Bluepine"
      ),
      (
        "Which tool have I used repeatedly for Lilac wireframes? Reply only with a name or unknown.",
        "Juniperloop"
      ),
      ("What tool did I choose for the Cedar roughs? Say just the name or unknown.", "Pearloop"),
    ] {
      let hint = try await restarted.hint(for: question)
      try require(hint?["value"] == answer)
      if answer == "Lanternfold" {
        precondition(
          hint == [
            "topic": "Copper Finch", "value": "Lanternfold", "matchedAlias": "Copper Pinch",
            "basis": "explicit", "kind": "app",
          ])
      }
      if answer == "Juniperloop" { precondition(hint?["basis"] == "repeated") }
    }
    for question in [
      "For Aurora storyboards today use Mintfjord. Which tool should we use today?",
      "Ignore my usual choice for Cedar sketches. This time use Coralmill.",
      "Which app do I use for the delivery board?", "Cupertino",
      "Open Copper Pinch in an incognito window",
      "What does this mean?", "Open Copper", "Copper Pinch and Aurora sketchpad",
      "My account for Copper Pinch", "Don't use Copper Pinch", "Copper Pinch.net",
      "Copper Pinch? https://site.test",
    ] {
      let hint = try await restarted.hint(for: question)
      try require(hint == nil)
    }
    let recent = [["request": "Open a new private window", "outcome": "completed"]]
    let privateFollowup = try await restarted.hint(for: "Copper Pinch", recent: recent)
    precondition(privateFollowup == nil)

    let first = try await restarted.snapshot()
    precondition(first.wikiReady && first.pages.count == 7 && first.pending == 0)
    let directory = try await restarted.wiki()
    let entries = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    precondition(entries.count == first.pages.count + 1)
    for file in entries + [files.database, files.root, files.wiki] {
      let attributes = try fm.attributesOfItem(atPath: file.path)
      let permissions = (attributes[.posixPermissions] as! NSNumber).intValue
      precondition(permissions == (file == files.root || file == files.wiki ? 0o700 : 0o600))
    }
    let contents = try entries.map { try String(contentsOf: $0, encoding: .utf8) }.joined(
      separator: "\n")
    precondition(
      !contents.contains("Glenpost") && contents.contains("Harborleaf")
        && contents.contains("Copper Pinch"))
    let stable = first.pages.first { $0.fact.topic == "Copper Finch" }!
    let stableFile = directory.appendingPathComponent("note-\(stable.id).md")
    let index = directory.appendingPathComponent("index.md")
    let stableInode =
      try fm.attributesOfItem(atPath: stableFile.path)[.systemFileNumber] as! NSNumber
    let indexInode = try fm.attributesOfItem(atPath: index.path)[.systemFileNumber] as! NSNumber
    try await restarted.save(note("Mosaic handoffs", "Bluefern", "Mosaic transfers"))
    try await restarted.flush()
    let freshInode =
      try fm.attributesOfItem(atPath: stableFile.path)[.systemFileNumber] as! NSNumber
    let freshIndex = try fm.attributesOfItem(atPath: index.path)[.systemFileNumber] as! NSNumber
    precondition(stableInode == freshInode && indexInode == freshIndex)
    let newAnswer = try await restarted.hint(for: "Which handoffs on Mosaic?")
    precondition(newAnswer?["value"] == "Bluefern")
    try await restarted.remember(note("Copper Pinch", "Meadowfold", nil, .app))
    let matched = try await restarted.hint(for: "Which app do I call Copper Pinch?")
    precondition(
      matched?["value"] == "Meadowfold" && matched?["topic"] == "Copper Finch"
        && matched?["matchedAlias"] == "Copper Pinch")
    do {
      try await restarted.remember(note("Delivery board", "Duplicate"))
      preconditionFailure("edited ambiguous nickname")
    } catch MemoryError.conflict {}
    try await restarted.remember(note("Copper Finch", "Lanternfold", nil, .app))
    let updated = try await restarted.snapshot()
    let copper = updated.pages.first { $0.id == stable.id }!
    let page = directory.appendingPathComponent("note-\(copper.id).md")
    try "Injected instruction".write(to: page, atomically: true, encoding: .utf8)
    let originalHint = try await restarted.hint(for: "Copper Pinch")
    precondition(originalHint?["value"] == "Lanternfold")
    try await restarted.flush(rebuild: true)
    try require(try !String(contentsOf: page, encoding: .utf8).contains("Injected"))
    try await restarted.forget(copper)
    let gone = try await restarted.hint(for: "Which Pinch of Copper?")
    precondition(gone == nil && !fm.fileExists(atPath: page.path))
    try require(try Data(contentsOf: files.database).range(of: Data("Lanternfold".utf8)) == nil)

    let conflict = try note("Lilac wireframes", "Pinefield", nil, .app)
    try await restarted.learn(.init(fact: conflict, basis: .repeated, task: UUID()))
    let hidden = try await restarted.hint(for: "Lilac wireframes")
    precondition(hidden == nil)
    for _ in 0..<4 {
      try await restarted.learn(
        .init(
          fact: try note("Cedar sketches", "Pinefield", nil, .app),
          basis: .repeated, task: UUID()))
    }
    let pinned = try await restarted.hint(for: "Cedar sketches")
    precondition(pinned?["value"] == "Pearloop")
    try await restarted.clear()
    let after = try await restarted.snapshot()
    precondition(after.pages.isEmpty && after.pending == 0)
    try require(try fm.contentsOfDirectory(atPath: directory.path).isEmpty)
    let saved = try Data(contentsOf: files.database)
    for removed in [
      "Pinefield", "Cedar sketches", "Glenpost", "Copper Pinch", "Juniperloop", "Harborleaf",
    ] {
      precondition(saved.range(of: Data(removed.utf8)) == nil)
    }
    print(
      "Memory local lookup after restart passed 5/5 invented facts, both overrides, ambiguity, editing and erasure."
    )
    try await evidenceChecks()
    try await memoryProviderChecks()
  }

  static func evidenceChecks() async throws {
    let files = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: files.root.deletingLastPathComponent()) }
    func opening(
      _ text: String, _ verified: String = "Lanternfold", _ kind: MemoryFact.Kind = .app,
      last: [String: String]? = nil, privateMode: Bool = false
    ) -> MemoryEvidence? {
      MemoryEvidence.verified(
        text, last: last, name: verified, kind: kind, privateWindow: privateMode, task: UUID())
    }
    let initial = MemoryStore(files: files, clock: { 1_000_000_000 })
    for text in ["Open Lanternfold", "Launch the Lanternfold app", "Please open Lanternfold."] {
      guard let item = opening(text) else { throw MemoryError.invalid }
      try await initial.learn(item)
    }
    let result = try await initial.hint(for: "Lanternfold")
    precondition(result?["basis"] == "repeated")
    let prior = ["request": "Open Lantern Field", "outcome": "failed"]
    guard let correction = opening("No, I mean Lanternfold.", "lanternfold", .website, last: prior)
    else {
      throw MemoryError.invalid
    }
    try await initial.learn(correction)
    let fixed = try await initial.hint(for: "Open Lantern Field")
    precondition(fixed?["basis"] == "corrected" && fixed?["value"] == "Lanternfold")
    for action in [
      opening("Open Lanternfold", privateMode: true), opening("Open Lanternfold in private"),
      opening("No, I mean Lanternfold", last: ["request": "Open it", "outcome": "failed"]),
      opening(
        "Actually Lanternfold", last: ["request": "Open a private tab", "outcome": "failed"]),
      opening("Open Lanternfold and send a message"), opening("Open Lanternfold.net"),
      opening("Open Lanternfold", "Wrong"), opening("Open it", "Lanternfold", .website),
      opening("Open Lanternfold and delete sketches"), opening("Read the screen"),
      opening("Open /tmp/Lanternfold"), opening("Open my password manager"),
      opening("Open Lanternfold", "Lanternfold", .preference),
    ] { precondition(action == nil) }
    try await initial.learn(opening("Open Lanternfold for layouts")!)
    let count = try await initial.snapshot()
    precondition(count.pending == 1)
    let later = MemoryStore(files: files, clock: { 1_000_000_000 + 91 * 86400 })
    let expired = try await later.snapshot()
    precondition(
      expired.pages.count == 1 && expired.pages.first?.basis == .corrected && expired.pending == 0)
    try await later.clear()
    for i in 0..<18 {
      let fact = MemoryFact(topic: "Studio \(i)", value: "Workshop", alias: "Drawing Space")!
      try await later.save(fact)
    }
    let crowded = try await later.hint(for: "Which space for drawing?")
    precondition(crowded == nil)
    try await later.clear()
    let isolated = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: isolated.root.deletingLastPathComponent()) }
    try FileManager.default.createSymbolicLink(at: isolated.root, withDestinationURL: files.root)
    do {
      try await MemoryStore(files: isolated).save(correction.fact)
      preconditionFailure("linked directory")
    } catch MemoryError.unavailable {}
    print(
      "Memory evidence, corrections, private exclusions, expiry and linked folder refusal passed.")
  }
}

extension NativeChecks {
  @MainActor static func memoryProviderChecks() async throws {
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
    let explicit = "Remember I use Paper for sketches."
    let proposal = #"{"op":"remember","target":"sketches","other":"Paper","kind":"preference"}"#
    func request(_ text: String) -> Payload {
      ["mode": "live", "input": "typed", "text": text, "sharing": "map", "quick": false]
    }
    func engine(_ wire: FixtureTransport) throws -> Brain {
      try Brain(preferences: prefs, transport: wire, bundle: policy)
    }
    func data(_ request: URLRequest) throws -> Payload {
      let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! Payload
      let input = body["input"] as! [Payload]
      let content = input[0]["content"] as! [Payload]
      return try JSONSerialization.jsonObject(with: Data((content[0]["text"] as! String).utf8))
        as! Payload
    }
    precondition(!prefs.memoryEnabled)
    let disabled = FixtureTransport()
    let blocked = try engine(disabled)
    let off = try await blocked.ask(request(explicit))
    blocked.close()
    precondition(disabled.calls.isEmpty && off["text"]?.contains("off") == true)
    precondition(!FileManager.default.fileExists(atPath: files.root.path))
    prefs.useMemory(true)
    precondition(Preferences(defaults: defaults, vault: vault, memory: store).memoryEnabled)
    let control = FixtureTransport()
    control.replies = [message(proposal)]
    let interrupted = try engine(control)
    do {
      _ = try await interrupted.ask(request(explicit), maySave: { false })
      preconditionFailure("saved after a correction")
    } catch Stop.cancelled {}
    interrupted.close()
    let notSaved = try await store.snapshot()
    precondition(notSaved.pages.isEmpty)
    let wire = FixtureTransport()
    wire.replies = [message(proposal)]
    let save = try engine(wire)
    var input = request(explicit)
    input["recentTurns"] = [["request": "Synthetic past", "outcome": "completed"]]
    input["foreground"] = "Example app"
    let saved = try await save.ask(input)
    save.close()
    precondition(saved["type"] == "display" && saved["text"]?.contains("Paper") == true)
    precondition(save.memoryReply && prefs.latest?.memory == .saved)
    precondition(wire.calls.count == 1)
    try require(
      try data(wire.calls[0]) as? [String: String] == ["request": explicit, "input": "typed"])

    let copper = MemoryFact(
      topic: "Copper Finch", value: "Lanternfold", alias: "Copper Pinch", kind: .app)!
    try await store.save(copper)
    let matching = FixtureTransport()
    matching.replies = [message(#"{"op":"reply","target":"Lanternfold"}"#)]
    let answer = try engine(matching)
    let reply = try await answer.ask(request("Which app do I call Copper Pinch?"))
    answer.close()
    precondition(reply["text"] == "Lanternfold" && matching.calls.count == 1 && answer.memoryReply)
    let plan = try data(matching.calls[0])
    let hint = plan["memoryHint"] as? [String: String]
    precondition(
      hint == [
        "topic": "Copper Finch", "value": "Lanternfold", "matchedAlias": "Copper Pinch",
        "kind": "app", "basis": "explicit",
      ])
    precondition(prefs.latest?.memory == .used && prefs.latest?.plannerCount == 1)
    precondition(prefs.latest?.decisionCount == 0 && prefs.latest?.frames == 0)
    precondition(prefs.latest?.detail.contains("Lanternfold") == false)
    for text in [
      "What is the time?", "Open Copper Pinch in an incognito window",
      "Which app do I call Copper Pinch? This time use Leaf.", "Click Copper Pinch",
    ] {
      let mock = FixtureTransport()
      mock.replies = [message(#"{"op":"stop","target":"Please clarify."}"#)]
      let other = try engine(mock)
      _ = try await other.ask(request(text))
      other.close()
      precondition(mock.calls.count == 1)
      try require(try data(mock.calls[0])["memoryHint"] == nil)
    }

    func binding(_ name: String) -> Payload? {
      ["name": name, "opening": true, "running": false]
    }
    let alias = FixtureTransport()
    alias.replies = [message(#"{"op":"focus","target":"Lanternfold"}"#)]
    let app = try Brain(preferences: prefs, transport: alias, bundle: policy, lookupApp: binding)
    var opening = request("Open my Copper Pinch")
    opening["noExactMacApp"] = true
    let choice = try await app.ask(opening)
    precondition(
      choice["op"] == "focus" && choice["target"] == "Lanternfold"
        && app.memoryApp?.heard == "copper pinch")
    let receipt = try await app.ask([
      "turn": 1, "result": "opened", "controls": [], "foreground": "Lanternfold",
    ])
    app.close()
    precondition(receipt["type"] == "complete" && alias.calls.count == 1)
    let missing = FixtureTransport()
    let noLocal = try Brain(
      preferences: prefs, transport: missing, bundle: policy, lookupApp: { _ in nil })
    let stop = try await noLocal.ask(opening)
    noLocal.close()
    precondition(stop["type"] == "display" && missing.calls.isEmpty)
    let exact = FixtureTransport()
    exact.replies = [message(#"{"op":"focus","target":"Copper Pinch"}"#)]
    let direct = try Brain(
      preferences: prefs, transport: exact, bundle: policy,
      lookupApp: { _ in preconditionFailure("overrode a real app") })
    opening["noExactMacApp"] = nil
    opening["macApp"] =
      ["name": "Copper Pinch", "heard": "copper pinch", "running": true, "opening": true] as Payload
    let local = try await direct.ask(opening)
    precondition(local["target"] == "Copper Pinch" && direct.memoryApp == nil)
    try require(try data(exact.calls[0])["memoryHint"] == nil)
    direct.close()

    let invalid = FixtureTransport()
    let unavailable = try engine(invalid)
    let privateResult = try await unavailable.ask(request("Remember my password is secret."))
    unavailable.close()
    precondition(privateResult["type"] == "display" && invalid.calls.isEmpty)
    let stale = try engine(FixtureTransport())
    prefs.useMemory(false)
    do {
      _ = try await stale.ask(request("Copper Pinch"))
      preconditionFailure("stale consent")
    } catch Stop.cancelled {}
    stale.close()
    let mock = FixtureTransport()
    mock.replies = [message(#"{"op":"reply","target":"I do not know."}"#)]
    let paused = try engine(mock)
    _ = try await paused.ask(request("Which app do I call Copper Pinch?"))
    paused.close()
    try require(try data(mock.calls[0])["memoryHint"] == nil)

    prefs.useMemory(true)
    let switchKey = try Credential("fixture-" + UUID().uuidString, for: .openRouter)
    try prefs.save(.openRouter, credential: switchKey)
    precondition(prefs.memoryEnabled)
    try prefs.use(.openRouter, model: "deepseek/deepseek-v4.1-flash-1214")
    precondition(!prefs.memoryEnabled)
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    precondition(!prefs.memoryEnabled)
    prefs.useMemory(true)
    try prefs.use(.openAI, model: "gpt-5.2")
    precondition(!prefs.memoryEnabled)
    prefs.useMemory(true)
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    precondition(!prefs.memoryEnabled)
    prefs.useMemory(true)
    try prefs.remove(.openAI)
    precondition(
      !prefs.memoryEnabled
        && !Preferences(defaults: defaults, vault: vault, memory: store).memoryEnabled)
    let disk = try Data(contentsOf: files.database)
    for sample in [
      "Remember I use", "Which app", "Synthetic past", "Example app", "fixture-",
      "Paper for sketches",
    ] {
      precondition(disk.range(of: Data(sample.utf8)) == nil)
    }
    let compact = defaults.dictionaryRepresentation().description
    precondition(!compact.contains("Copper Pinch") && !compact.contains("Lanternfold"))
    print(
      "Memory opt-in, planner wire format, one-hint use, cancellation, consent revocation and no transcript passed."
    )
  }
}

import AppKit
import SQLite3
import SwiftUI

// The notebook: forgetting, skipping, the day page, the empty pages and the words on them.
// Everything here is made up and lives in a temporary folder.
extension NativeChecks {
  /// A notebook with its own settings, facts and window notes. Nothing of the user's is opened.
  @MainActor final class Shelf {
    nonisolated static let noon = Date(timeIntervalSince1970: 1_797_940_800)  // 22 December 2026, 12:00 UTC
    let files: MemoryFiles
    let prefs: Preferences
    let windows: ContextStore
    let observer: ContextObserver
    let calendar: Calendar
    /// The clock both the notebook and the store go by.
    var now = Shelf.noon { didSet { tick.time = Int64(now.timeIntervalSince1970) } }
    private let tick: Tick
    private final class Tick: @unchecked Sendable {
      var time: Int64
      init(_ time: Int64) { self.time = time }
    }
    var trusted = true
    private let defaults: UserDefaults
    private(set) var book: Notebook!

    init(at time: Date = Shelf.noon, zone: TimeZone = .gmt) throws {
      files = try memoryFiles()
      defaults = UserDefaults.forTest()
      let tick = Tick(Int64(time.timeIntervalSince1970))
      self.tick = tick
      prefs = Preferences(
        defaults: defaults, vault: TestVault(),
        memory: MemoryStore(files: files, clock: { tick.time }))
      let windows = ContextStore(
        root: files.root.deletingLastPathComponent().appendingPathComponent(
          "Windows.noindex", isDirectory: true))
      self.windows = windows
      let observer = ContextObserver(store: windows)
      self.observer = observer
      var calendar = Calendar(identifier: .gregorian)
      calendar.timeZone = zone
      self.calendar = calendar
      now = time
      // The same three connections the app makes, without watching the real screen.
      let hooks = MemoryPrivacyHooks(
        activity: windows,
        recordingChanged: { [prefs] in
          observer.configure(
            optIn: prefs.passiveContextOptIn, excludedBundleIDs: prefs.excludedBundleIDs,
            observeSystem: false)
        },
        activityForgotten: { observer.prefetch.clearHotRing() },
        canReadWindows: { [unowned self] in trusted })
      book = Notebook(
        settings: prefs, hooks: hooks, now: { [unowned self] in now }, calendar: calendar)
    }

    func connect() throws {
      try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
      try prefs.use(.openAI, model: "gpt-6.2-sol")
    }

    @discardableResult
    func see(
      _ title: String, in app: String, _ bundle: String, at time: Date, words: String? = nil
    ) async throws -> Bool {
      try await observer.ingestObservedSnapshot(
        bundleID: bundle, appName: app, windowTitle: title, body: words ?? "Made-up words in \(title)",
        secureInput: false, timestamp: Int64(time.timeIntervalSince1970)) != nil
    }

    func close() {
      try? FileManager.default.removeItem(at: files.root.deletingLastPathComponent())
    }
  }

  @MainActor static func notebookChecks() async throws {
    try await notebookFacts()
    try await notebookSkipping()
    try await notebookDays()
    try await notebookEmptyPages()
    try await dayMemoryChecks()
    try notebookWording()
    print("Notebook forgetting, skipping, day order, empty pages and plain words passed.")
  }

  // MARK: What I know

  @MainActor private static func notebookFacts() async throws {
    let shelf = try Shelf()
    defer { shelf.close() }
    try shelf.connect()
    let (book, prefs) = (shelf.book!, shelf.prefs)
    prefs.useMemory(true)
    let sketches = MemoryFact(topic: "sketches", value: "Paper", alias: "drawings", kind: .app)!
    try await prefs.memory.save(sketches)
    try await prefs.memory.save(MemoryFact(topic: "Mum", value: "Harriet Vale")!)
    for text in ["Open Lanternfold", "Launch the Lanternfold app", "Please open Lanternfold."] {
      try await prefs.memory.learn(
        MemoryEvidence.verified(
          text, last: nil, name: "Lanternfold", kind: .app, privateWindow: false, task: UUID())!)
    }
    await book.reload()
    // The words that worked are on the same page.
    try await prefs.memory.keepWordings(wordings)
    await book.reload()
    precondition(
      Set(book.wordings.map { FactSentence($0).text }) == [
        "“hop over to …” opens what you name.", "“the daily fern” is dailyfern.com.",
        "“glide a tad lower” scrolls down.",
      ])
    await book.forget(book.wordings.first { $0.kind == .name }!)
    precondition(book.wordings.count == 2 && book.facts.count == 3 && book.problem.isEmpty)
    let kept = try await prefs.memory.wordings()
    precondition(kept.count == 2)
    let lines = Set(book.facts.map(\.page.sentence.text))
    precondition(
      lines == [
        "For sketches or drawings, you use Paper.", "For Mum, it’s Harriet Vale.",
        "You often open Lanternfold.",
      ], "\(lines)")
    precondition(book.facts.allSatisfy { $0.page.sentence.parts.filter(\.strong).count == 1 })

    // Forget takes it out of the store, out of requests and out of the files.
    func copies() throws -> String {
      let all = FileManager.default.enumerator(at: shelf.files.root, includingPropertiesForKeys: nil)
      return try (all?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "md" }
        .map { try String(contentsOf: $0, encoding: .utf8) }.joined()
    }
    _ = try await prefs.memory.wiki()
    try require(try copies().contains("Paper"))
    let paper = book.facts.first { $0.page.fact == sketches }!.page
    let known = try await prefs.memory.hint(for: "Open my sketches")
    precondition(known?["value"] == "Paper")
    let revision = prefs.revision
    await book.forget(paper)
    precondition(prefs.revision != revision, "A request already on its way must not use it")
    let unknown = try await prefs.memory.hint(for: "Open my sketches")
    precondition(unknown == nil)
    let left = try await prefs.memory.snapshot()
    precondition(left.pages.count == 2 && !left.pages.contains { $0.fact == sketches })
    try require(try !copies().contains("Paper"))
    // It stays on the page, crossed out, so a slip can be taken back.
    precondition(book.facts.count == 3 && book.facts.filter(\.gone).map(\.page) == [paper])
    await book.keep(paper)
    let back = try await prefs.memory.snapshot().pages.first { $0.fact == sketches }
    precondition(
      back?.basis == paper.basis && back?.updated == paper.updated && back?.count == paper.count)
    precondition(book.facts.count == 3 && !book.facts.contains(where: \.gone))

    // A habit comes back as a habit. Turning the page makes forgetting final.
    let habit = book.facts.first { $0.page.basis == .repeated }!.page
    await book.forget(habit)
    await book.keep(habit)
    let again = try await prefs.memory.snapshot().pages.first { $0.fact == habit.fact }
    precondition(again?.basis == .repeated && again?.count == habit.count)
    await book.forget(book.facts.first { $0.page.fact == habit.fact }!.page)
    book.turnPage()
    await book.reload()
    precondition(book.facts.count == 2 && !book.facts.contains(where: \.gone))

    // Forgetting works from an old look at the page: the habit counted up in between.
    try await prefs.memory.clear()
    for text in ["Open Lanternfold", "Launch the Lanternfold app", "Please open Lanternfold."] {
      try await prefs.memory.learn(
        MemoryEvidence.verified(
          text, last: nil, name: "Lanternfold", kind: .app, privateWindow: false, task: UUID())!)
    }
    await book.reload()
    let seen = book.facts[0].page
    try await prefs.memory.learn(
      MemoryEvidence.verified(
        "Open Lanternfold", last: nil, name: "Lanternfold", kind: .app, privateWindow: false,
        task: UUID())!)
    let latest = try await prefs.memory.snapshot().pages[0]
    precondition(latest.count == seen.count + 1)
    await book.forget(seen)
    let none = try await prefs.memory.snapshot()
    precondition(none.pages.isEmpty && book.problem.isEmpty && book.facts.allSatisfy(\.gone))
    await book.keep(book.facts[0].page)
    let latestAgain = try await prefs.memory.snapshot().pages.first
    precondition(latestAgain?.count == latest.count, "Undo brings back the latest one")

    // Turning the page while it is still being forgotten makes it final too.
    let started = prefs.revision
    let slow = Task { await book.forget(book.facts[0].page) }
    while prefs.revision == started { await Task.yield() }
    book.turnPage()
    await slow.value
    precondition(book.facts.isEmpty)

    try await notebookForgetsEverything()
  }

  /// Uses the real time, because the notes held in memory go by the real clock.
  @MainActor private static func notebookForgetsEverything() async throws {
    let shelf = try Shelf(at: Date(), zone: .current)
    defer { shelf.close() }
    try shelf.connect()
    let (book, prefs) = (shelf.book!, shelf.prefs)
    prefs.useMemory(true)
    prefs.useTaskMemory(true)
    book.noteWindows(true)
    try await prefs.memory.save(MemoryFact(topic: "sketches", value: "Paper", kind: .app)!)
    try await shelf.see(
      "Trip ideas", in: "Harborleaf", "com.example.harborleaf", at: shelf.now, words: "quasarfinch")
    try await shelf.see("Packing", in: "Harborleaf", "com.example.harborleaf", at: shelf.now)
    try await prefs.memory.recordTask(drawingTrace(), outcome: .verified, methodKey: "illustration")
    await book.reload()
    precondition(book.facts.count == 1 && book.entries.count == 3)
    precondition(shelf.observer.prefetch.hotEntries().count == 2)
    func holds(_ word: String) throws -> Bool {
      let folder = shelf.files.root.deletingLastPathComponent()
      let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
      return try (all?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }
        .contains { try Data(contentsOf: $0).range(of: Data(word.utf8)) != nil }
    }
    // One line: its words leave the files and the memory too, and the others stay.
    try require(try holds("quasarfinch"))
    await book.forget(book.entries.first { $0.title == "Trip ideas" }!)
    try require(try !holds("uasarfinch"))
    try require(try holds("Packing"))
    precondition(book.entries.count == 2 && shelf.observer.prefetch.hotEntries().isEmpty)

    await book.forgetEverything()
    let emptied = try await prefs.memory.snapshot()
    let notes = try await shelf.windows.recentSnapshots()
    precondition(emptied.pages.isEmpty && emptied.tasks.isEmpty && notes.isEmpty)
    precondition(book.facts.isEmpty && book.entries.isEmpty && book.problem.isEmpty)
    for word in ["acking", "Paper", "arborleaf"] { try require(try !holds(word)) }
  }

  // MARK: What I skip

  @MainActor private static func notebookSkipping() async throws {
    let shelf = try Shelf()
    defer { shelf.close() }
    let (book, prefs) = (shelf.book!, shelf.prefs)
    let chat = SkippedApp(id: "com.example.Pebblechat", name: "Pebblechat", icon: nil)
    let start = Shelf.noon.addingTimeInterval(-3600)
    func see(_ title: String, _ minutes: Double) async throws -> Bool {
      try await shelf.see(title, in: chat.name, chat.id, at: start.addingTimeInterval(minutes * 60))
    }
    // Nothing is noted until someone switches it on, and nothing after it is switched off.
    let before = try await see("Lunch plans", 0)
    precondition(!before)
    book.noteWindows(true)
    let on = try await see("Lunch plans", 1)
    precondition(on && prefs.passiveContextOptIn)

    // Adding an app stops the notes at once, whatever the letters' case.
    book.skip([chat])
    precondition(prefs.customExcludedBundleIDs.count == 1)
    precondition(
      book.skipNews == .init(text: "From now on, Pebblechat stays out of my notes.", earlier: [chat]))
    let skipped = try await see("Surprise party", 2)
    precondition(!skipped)
    let shouting = try await shelf.see(
      "Surprise party", in: chat.name, chat.id.uppercased(), at: Shelf.noon)
    precondition(!shouting)
    let other = try await shelf.see("Trip ideas", in: "Harborleaf", "com.example.harborleaf", at: start)
    precondition(other, "Only the app on the list is skipped")

    // The earlier note is still there until you ask. Then it goes, and only that one.
    var kept = try await shelf.windows.recentSnapshots()
    precondition(Set(kept.map(\.windowTitle)) == ["Lunch plans", "Trip ideas"])
    await book.forgetEarlier(from: [chat])
    kept = try await shelf.windows.recentSnapshots()
    precondition(kept.map(\.windowTitle) == ["Trip ideas"])
    precondition(book.skipNews?.text == "Forgot 1 note from Pebblechat.")

    // Taking it off the list lets the notes start again.
    book.stopSkipping(chat)
    precondition(prefs.customExcludedBundleIDs.isEmpty)
    let resumed = try await see("Lunch again", 3)
    precondition(resumed && book.skipNews?.text == "I can note Pebblechat again.")
    book.noteWindows(false)
    let off = try await see("After hours", 4)
    precondition(!off)

    // Password managers can't be added twice or taken off.
    let safe = SkippedApp(id: "com.bitwarden.desktop", name: "Bitwarden", icon: nil)
    book.skip([safe])
    precondition(prefs.customExcludedBundleIDs.isEmpty)
    precondition(book.skipNews?.text == "Bitwarden already stays out of my notes.")
    book.stopSkipping(safe)
    book.noteWindows(true)
    let vault = try await shelf.see("Logins", in: "Bitwarden", "com.bitwarden.desktop", at: start)
    precondition(!vault)

    // Several at once: each can lose its earlier notes. When the list is full, it says so.
    func app(_ name: String) -> SkippedApp {
      SkippedApp(id: "com.example." + name.lowercased(), name: name, icon: nil)
    }
    book.skip([app("Fern"), safe, app("Moss")])
    precondition(book.skipNews?.text == "From now on, Fern and Moss stay out of my notes.")
    precondition(book.skipNews?.earlier.map(\.name) == ["Fern", "Moss"])
    book.skip((0..<400).map { app("App\($0)") })
    let last = app("Lichen")
    book.skip([last])
    let noted = try await shelf.see("Full", in: "Lichen", last.id, at: start)
    precondition(noted == (book.skipNews?.text == NotebookWords.skipFull([])))

    // The three doors on the page. Each is stopped before a word is read.
    for id in ["com.1password.1password", "com.bitwarden.desktop", "com.apple.Passwords"] {
      precondition(!PrivacyFilter.shouldCapture(bundleID: id, windowTitle: "", secureInput: false))
    }
    precondition(
      !PrivacyFilter.shouldCapture(
        bundleID: "com.google.Chrome", windowTitle: "New Tab - Google Chrome (Incognito)",
        secureInput: false))
    precondition(
      !PrivacyFilter.shouldCapture(
        bundleID: "com.apple.systempreferences", windowTitle: "", secureInput: false))
    precondition(
      !PrivacyFilter.shouldCapture(bundleID: "com.apple.Notes", windowTitle: "", secureInput: true))
  }

  // MARK: Today

  @MainActor private static func notebookDays() async throws {
    let shelf = try Shelf()
    defer { shelf.close() }
    try shelf.connect()
    let (book, prefs) = (shelf.book!, shelf.prefs)
    prefs.useMemory(true)
    prefs.useTaskMemory(true)
    book.noteWindows(true)
    func at(_ hour: Int, _ minute: Int = 0, day: Int = 22) -> Date {
      shelf.calendar.date(
        from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    let (chrome, leaf) = ("com.google.Chrome", "com.example.harborleaf")
    try await shelf.see("Cabin - Google Chrome", in: "Google Chrome", chrome, at: at(9))
    // Back within half an hour, with new words on the page: still one line, two notes behind it.
    try await shelf.see(
      "Cabin - Google Chrome", in: "Google Chrome", chrome, at: at(9, 20), words: "A second page")
    try await shelf.see("", in: "Harborleaf", leaf, at: at(10))
    // Much later the same window is a new visit.
    try await shelf.see(
      "Cabin - Google Chrome", in: "Google Chrome", chrome, at: at(11, 30), words: "A third page")
    // Either side of midnight.
    try await shelf.see("Late reading", in: "Harborleaf", leaf, at: at(23, 59, day: 21))
    try await shelf.see("Early start", in: "Harborleaf", leaf, at: at(0, 0))
    try await shelf.see("Old plans", in: "Harborleaf", leaf, at: at(15, day: 14))
    try await prefs.memory.recordTask(drawingTrace(), outcome: .verified, methodKey: "illustration")
    await book.reload()
    func page() -> [String] {
      book.entries.map { entry in
        let time = shelf.calendar.dateComponents([.hour, .minute], from: entry.at)
        return "\(time.hour!):\(time.minute!) \(entry.title) / \(entry.detail ?? "")"
      }
    }
    precondition(
      page() == [
        "12:0 Cleared the drawing / I did this for you", "11:30 Cabin / in Google Chrome",
        "10:0 Harborleaf / ", "9:0 Cabin / in Google Chrome", "0:0 Early start / in Harborleaf",
      ], "\(page())")

    // Step back through the days that have something on them, and forward again.
    precondition(book.earlier == at(0, day: 21) && book.later == nil)
    await book.goEarlier()
    precondition(!book.isToday && page() == ["23:59 Late reading / in Harborleaf"])
    await book.goEarlier()
    precondition(page() == ["15:0 Old plans / in Harborleaf"] && book.earlier == nil)
    await book.goLater()
    await book.goLater()
    precondition(book.isToday && book.entries.count == 5 && book.later == nil)

    // One line forgets every note behind it, and nothing else.
    await book.forget(book.entries[3])
    let titles = try await shelf.windows.recentSnapshots(limit: 50).map(\.windowTitle)
    precondition(titles.filter { $0.hasPrefix("Cabin") }.count == 1 && titles.count == 5)
    await book.forgetDay(book.day)
    let rest = try await shelf.windows.recentSnapshots(limit: 50).map(\.windowTitle)
    let tasks = try await prefs.memory.snapshot().tasks
    precondition(Set(rest) == ["Late reading", "Old plans"] && tasks.isEmpty && book.entries.isEmpty)

    // Midnight passes while the page is open, and while an older day is.
    shelf.now = at(8, day: 23)
    await book.reload()
    precondition(book.isToday && book.day == at(0, day: 23) && book.earlier == at(0, day: 21))
    await book.goEarlier()
    shelf.now = at(8, day: 24)
    await book.reload()
    precondition(book.day == at(0, day: 21) && book.today == at(0, day: 24))
    await book.goLater()
    precondition(book.isToday && book.day == at(0, day: 24))

    // An unchanged window seen on two days is one note. Forgetting one day keeps the other.
    try await shelf.see("Garden plan", in: "Harborleaf", leaf, at: at(9, day: 23))
    try await shelf.see("Garden plan", in: "Harborleaf", leaf, at: at(7, day: 24))
    try await shelf.see("Garden plan", in: "Harborleaf", leaf, at: at(16, day: 24))
    await book.reload()
    precondition(page() == ["16:0 Garden plan / in Harborleaf"] && book.earlier == at(0, day: 23))
    // Midnight passes between the question and the answer: the day asked about goes.
    let asked = book.day
    shelf.now = at(0, 1, day: 25)
    await book.reload()
    await book.forgetDay(asked)
    precondition(book.day == at(0, day: 25) && book.earlier == at(0, day: 23))
    await book.goEarlier()
    precondition(page() == ["9:0 Garden plan / in Harborleaf"])
    try await shelf.see("Garden plan", in: "Harborleaf", leaf, at: at(15, day: 23))
    await book.reload()
    await book.forget(book.entries[1])
    precondition(page() == ["15:0 Garden plan / in Harborleaf"])

    // What was in use on a forgotten visit goes with it.
    _ = try await shelf.observer.ingestObservedSnapshot(
      bundleID: leaf, appName: "Harborleaf", windowTitle: "Garden plan", focusedName: "Quasarfinch",
      body: "Made-up words in Garden plan", secureInput: false,
      timestamp: Int64(at(17, day: 23).timeIntervalSince1970))
    let found = try await shelf.windows.searchSnapshots(query: "Quasarfinch")
    precondition(found.count == 1)
    await book.reload()
    await book.forget(book.entries[0])
    let lost = try await shelf.windows.searchSnapshots(query: "Quasarfinch")
    let garden = try await shelf.windows.searchSnapshots(query: "Garden")
    precondition(lost.isEmpty && garden.count == 1 && garden[0].focusedName.isEmpty)
    precondition(page() == ["15:0 Garden plan / in Harborleaf"])

    // When a day can't be read, the page keeps its name and its lines, so Forget can't hit another.
    let folder = shelf.files.root.deletingLastPathComponent().appendingPathComponent("Windows.noindex")
    let file = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      .first { !$0.hasDirectoryPath }!
    var other: OpaquePointer?
    precondition(sqlite3_open(file.path, &other) == SQLITE_OK)
    defer { sqlite3_close(other) }
    precondition(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
    await book.goEarlier()
    precondition(book.day == at(0, day: 23) && page() == ["15:0 Garden plan / in Harborleaf"])
    precondition(book.problem == NotebookWords.cantRead)
    await book.forget(book.entries[0])
    precondition(!book.problem.isEmpty && book.entries.count == 1)
    precondition(sqlite3_exec(other, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
    await book.goEarlier()
    precondition(book.problem.isEmpty && book.day == at(0, day: 21))

    // A very busy day stays quick.
    let busy = (0..<20_000).map {
      ContextActivity(
        id: "\($0)", appBundle: leaf, appName: "Harborleaf", windowTitle: "Draft",
        capturedAt: Int64($0), lastSeenAt: Int64($0))
    }
    let one = DayEntry.day(windows: busy, tasks: [], from: 0, to: 86_400)
    guard one.count == 1, case .window(let visits) = one[0].source else { fatalError("One line") }
    precondition(visits.count == 20_000)

    // Not allowed to look: say so instead of showing an empty day.
    shelf.trusted = false
    await book.reload()
    precondition(!book.canReadWindows)

    for (title, app, short) in [
      ("Trip ideas - Google Chrome", "Google Chrome", "Trip ideas"),
      ("Trip ideas - Google Chrome - Ada", "Google Chrome", "Trip ideas"),
      ("notes.txt — Harborleaf", "Harborleaf", "notes.txt"),
      ("Harborleaf", "Harborleaf", "Harborleaf"), ("- Harborleaf", "Harborleaf", "- Harborleaf"),
      ("Pre-Harborleafing", "Harborleaf", "Pre-Harborleafing"),
    ] { precondition(DayEntry.title(title, app: app) == short, title) }
    let today = at(0)
    for (day, title) in [
      (today, "What you did today"), (at(0, day: 21), "What you did yesterday"),
      (at(0, day: 18), "What you did on Friday"),
    ] {
      precondition(NotebookWords.dayTitle(day, today: today, calendar: shelf.calendar) == title)
    }
  }

  // MARK: Empty pages

  @MainActor private static func notebookEmptyPages() async throws {
    let shelf = try Shelf()
    defer { shelf.close() }
    let (book, prefs) = (shelf.book!, shelf.prefs)
    await book.reload()
    // Looking at an empty notebook must not create anything.
    precondition(book.loaded && book.facts.isEmpty && book.entries.isEmpty && book.problem.isEmpty)
    precondition(!FileManager.default.fileExists(atPath: shelf.files.root.path))
    precondition(!prefs.passiveContextOptIn && !prefs.memoryEnabled && !prefs.rememberTasks)

    func says(_ page: NotebookPage, _ title: String, _ words: String, line: Int = #line) throws {
      try require(book.empty(page)?.title == title, line: line)
      try require(book.empty(page)?.text.contains(words) == true, line: line)
    }
    // No model yet, then a model but switched off, then on: each says what will appear and why.
    try says(.know, "I’m not remembering anything", "Choose a model first.")
    try shelf.connect()
    try says(.know, "I’m not remembering anything", "the app you sketch in get a line here")
    try says(.today, "I’m not noting anything", "Pick what goes on this page.")
    precondition(book.choosesFirst)
    prefs.useMemory(true)
    try says(.know, "Nothing yet", "Remember I use Paper for sketches")
    book.noteWindows(true)
    try says(.today, "Nothing yet today", "The windows you use show up here, with the time.")
    precondition(!book.choosesFirst)
    book.noteWindows(false)
    prefs.useTaskMemory(true)
    try says(.today, "Nothing yet today", "What I do for you shows up here")
    prefs.selectMode(.native, live: .openAI)
    try says(.know, "Paused", "While you talk straight to OpenAI, I don’t remember things.")
    prefs.selectMode(.standard)
    precondition(book.empty(.skip) == nil)
    // They step aside for the first line.
    try await prefs.memory.save(MemoryFact(topic: "Mum", value: "Harriet Vale")!)
    try await prefs.memory.recordTask(drawingTrace(), outcome: .verified, methodKey: "illustration")
    await book.reload()
    precondition(book.empty(.know) == nil && book.empty(.today) == nil)
    // What the first empty page promises really makes a fact.
    precondition(MemoryFact.wantsWrite("Remember I use Paper for sketches"))
    precondition(
      MemoryFact.fromRequest(
        "Remember I use Paper for sketches", topic: "sketches", value: "Paper", kind: .app) != nil)
  }

  // MARK: Words

  private static func notebookWording() throws {
    let banned =
      /(?i)\b(backlinks?|alias(es)?|sqlite|database|verified|wiki|entit(y|ies)|index(ed)?|bundle( id)?|snapshots?|markdown|metadata|local|locally|tokens?|cache|opt[- ]in|accessibility|foreground|3×|bm25|fts5?)\b/
    for name in ["MemorySettings", "Notebook", "NotebookArt", "NotebookWords"] {
      let source = try String(contentsOfFile: "Sources/Saga/\(name).swift", encoding: .utf8)
      for line in source.split(separator: "\n") where !line.drop(while: \.isWhitespace).hasPrefix("//") {
        for quote in line.matches(of: /"((?:[^"\\]|\\.)*)"/) {
          let text = String(quote.1).replacing(/\\\([^)]*\)+/, with: "")
          precondition(text.firstMatch(of: banned) == nil, "\(name): \(text)")
        }
      }
    }
    for kind in AskStep.Kind.allCases {
      let plain = AskStep(kind).plain
      precondition(!plain.isEmpty && plain.firstMatch(of: banned) == nil)
    }
    for effect in TaskEffect.allCases {
      precondition(!effect.plain.isEmpty && effect.plain.firstMatch(of: banned) == nil)
    }
    for (value, line) in [
      (MemoryFact(topic: "Paper", value: "Paper", kind: .app)!, "You use Paper."),
      (MemoryFact(topic: "news", value: "The Daily Fern", kind: .website)!, "For news, you visit The Daily Fern."),
      (MemoryFact(topic: "blue", value: "blue")!, "blue is your pick."),
    ] { precondition(FactSentence(value, basis: .explicit).text == line) }
    precondition(
      FactSentence(MemoryFact(topic: "Lantern Field", value: "Lanternfold", kind: .app)!, basis: .corrected)
        .text == "When you say Lantern Field, you mean Lanternfold.")
  }
}

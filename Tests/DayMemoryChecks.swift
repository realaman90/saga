import AppKit

// What someone asked, day by day: what is kept, what never is, finding it again with "like
// yesterday", and forgetting it. Everything is made up, in a temporary folder, on a made-up clock.
extension NativeChecks {
  @MainActor static func dayMemoryChecks() async throws {
    try whichDay()
    try whatFits()
    try whatIsKept()
    try await askedYesterday()
    try await neverKept()
    try await forgettingAsks()
    try await dayLeaves()
    print("Asked lines, like yesterday, what is never kept, forgetting and day leaves passed.")
  }

  // A Tuesday, 22 December 2026, 12:00 UTC.
  private static var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
  }
  private static func day(_ day: Int, _ hour: Int = 0, month: Int = 12) -> Int64 {
    Int64(
      utc.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
        .timeIntervalSince1970)
  }
  private static func ask(
    _ words: String, _ at: Int64, app: String = "Paper", _ ending: AskedLine.Ending = .done,
    steps: [AskStep] = [], echo: AskedLine.Echo = .none
  ) -> AskedLine {
    AskedLine(
      id: UUID(), at: at, words: words, app: app, apps: ["com.example." + app.lowercased()],
      steps: steps, ending: ending, echo: echo)
  }

  // MARK: Which day is meant

  private static func whichDay() throws {
    func wish(_ text: String, _ recent: [[String: String]] = []) -> LookBack.Wish? {
      LookBack.Wish(text, recent: recent, now: Shelf.noon, calendar: utc)
    }
    typealias Kind = LookBack.Wish.Kind
    for (text, kind, from, to) in [
      ("Do it the way I did yesterday", .again, day(21), day(22)),
      ("Hey Saga, can you do it like yesterday?", .again, day(21), day(22)),
      ("Same as yesterday, please", .again, day(21), day(22)),
      ("Make the invitation the way we made it on Friday", .again, day(18), day(19)),
      ("Do it like I did the day before yesterday", .again, day(20), day(21)),
      ("Lay it out like I did on 14 December", .again, day(14), day(15)),
      ("Lay it out like I did on December 14th", .again, day(14), day(15)),
      ("Do it like I did 3 days ago", .again, day(19), day(20)),
      ("Do it like this morning", .again, day(22), day(22, 12)),
      ("How did I send the invitation last week?", .question, day(13), day(20)),
      ("What did I do yesterday?", .question, day(21), day(22)),
      ("What did we do on Tuesday?", .question, day(15), day(16)),
      ("What did I do today?", .question, day(22), day(23)),
      ("What did I ask you to draw last month?", .question, day(1, month: 11), day(1)),
      ("What did I do yesterday morning?", .question, day(21), day(21, 12)),
      ("What did I do last night?", .question, day(21, 17), day(22, 4)),
      ("What have I done today?", .question, day(22), day(23)),
      ("What was I drawing yesterday?", .question, day(21), day(22)),
      ("What did I ask about the lake on Monday 14 December?", .question, day(14), day(15)),
      ("Do it like I did on Monday, December 14th, 2026", .again, day(14), day(15)),
    ] as [(String, Kind, Int64, Int64)] {
      let found = wish(text)
      precondition(found?.kind == kind && found?.from == from && found?.to == to, "\(text): \(String(describing: found))")
    }
    for (text, kind) in [
      ("Do it like last time", .again), ("Do it as before", .again), ("Open the news as usual", .usual),
      ("Do it the way I usually do", .usual), ("Make it the same way I did", .again),
      ("How did I send the invitation?", .question),
    ] as [(String, Kind)] {
      let found = wish(text)
      precondition(found?.kind == kind && found?.from == nil, "\(text): \(String(describing: found))")
    }
    // Most requests aren't about the past, even when they name a day or say "like".
    for text in [
      "Open Paper", "Open yesterday’s notes", "What would you like to do today?",
      "I would like the blue one", "Remind me about Friday", "Set a meeting on Monday",
      "What is on my calendar today?", "What did Anna send yesterday?", "Did you see the news?",
      "Have you seen the news?", "Before you close it, save it", "Find an earlier flight",
      "Draw a house like this", "Make it look like the one on the left", "Book it for next Friday",
      "What have I got on today?", "What have we got today?", "I need it today", "I’d like Friday", "I’d really like Friday", "They’d like yesterday",
      "Feed the cat today", "Do that again", "What’s the usual price of a lamp in May 12 shops?", "Undo the last change",
    ] { precondition(wish(text) == nil, "\(text): \(String(describing: wish(text)))") }

    precondition(wish("What did I ask about the lake on December 14, 2025?")?.to ?? 0 < day(1, month: 1))
    precondition(wish("How did I send the invitations last week?")?.topic == ["send", "invitation"])
    // The night the clocks change in Stockholm: "last night" still ends at four by the clock.
    var stockholm = utc
    stockholm.timeZone = TimeZone(identifier: "Europe/Stockholm")!
    let spring = stockholm.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 12))!
    let night = LookBack.Wish("What did I do last night?", now: spring, calendar: stockholm)
    precondition(
      night?.to == Int64(
        stockholm.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 4))!.timeIntervalSince1970))
    precondition(wish("Do it the way I did yesterday")?.topic == [])
    // "How did I do it?" and then "Do it the same way."
    let followed = wish(
      "Do it the same way", [["request": "How did I send the invitation last week?", "outcome": "answered"]])
    precondition(followed?.kind == .again && followed?.topic == ["send", "invitation"])
    precondition(followed?.from == day(13))
    precondition(wish("Do it the same way", [["request": "Open Paper", "outcome": "completed"]]) == nil)
  }

  // MARK: Which lines fit

  private static func whatFits() throws {
    let card = ask("Make a card for the garden party", day(21, 15), steps: [AskStep(.app, "Paper"), AskStep(.draw)])
    let failed = ask("Make a card for the lake house", day(21, 16), .stopped(.target))
    let invite = ask("Send the invitation to Harriet", day(16, 10), app: "Mail")
    let news = (15...21).map { ask("Open The Daily Fern", day($0, 8), app: "Safari") }
    let all = [card, failed, invite] + news
    func find(_ text: String, in lines: [AskedLine]) -> LookBack? {
      LookBack.Wish(text, now: Shelf.noon, calendar: utc).flatMap {
        LookBack.find($0, in: lines, now: Shelf.noon, calendar: utc)
      }
    }
    precondition(find("How did I invite Harriet last week?", in: all)?.lines == [invite])
    precondition(find("How did I send the invitations last week?", in: all)?.lines == [invite])
    precondition(find("How did I send the invitation yesterday?", in: all) == nil)
    precondition(find("Make the garden card like I did yesterday", in: all)?.lines == [card])
    // Nothing was named: what worked comes first.
    let same = find("Do it like yesterday", in: all)
    precondition(same?.lines == [card, news[6], failed] && same?.total == 3)
    precondition(same?.echo == .question)
    precondition(find("Do it like last time", in: all)?.lines == [card])
    precondition(find("Open the news as usual", in: all)?.lines.isEmpty == true)
    precondition(find("Open the fern as usual", in: all)?.lines == [news[6]])
    let asked = find("What did I do yesterday?", in: all)
    precondition(asked?.lines == [failed, card, news[6]] && asked?.echo == .question)

    // "Like yesterday" two days running still finds the first one.
    let again = ask("Do it like yesterday", day(21, 18), echo: .of(card.id))
    let first = find("Do it like yesterday", in: [again, card])
    precondition(first?.lines.map(\.words) == [card.words] && first?.echo == .of(card.id))
    precondition(find("Do it like yesterday", in: [again])?.lines.isEmpty == true)
    // It was done that day, with that day's app and result, whatever happened the first time.
    let failedAgain = ask("Do it like yesterday", day(22, 9), app: "Fern", .stopped(.target), echo: .of(card.id))
    let today = find("What did I do today?", in: [failedAgain, card])?.lines.first
    precondition(today?.words == card.words && today?.app == "Fern" && today?.ending == .stopped(.target))
    // Sharing a name with something else isn't enough to send it.
    let payroll = ask("Send the payroll figures to Harriet", day(21, 11), app: "Mail")
    precondition(find("How did I send the garden invitations to Harriet yesterday?", in: [payroll]) == nil)
    precondition(find("How did I send the invitations to Harriet yesterday?", in: [payroll]) == nil)
    // Doing it again for someone else still finds it, and says enough to stand by itself.
    let other = find("Make a card for Ada like I did yesterday", in: [card, payroll])
    precondition(other?.lines == [card] && other?.echo == AskedLine.Echo.none)
    // "Make it" names nothing, so the day decides.
    precondition(find("Make it like yesterday", in: [payroll])?.lines == [payroll])
    // Not clear which one: the new line doesn't claim to be any of them.
    precondition(find("Do it like yesterday", in: [payroll, card])?.echo == .question)

    // The note names the day, the app and how it went, and says it is not an instruction.
    let note = same!.note(calendar: utc)
    precondition(note.contains("History, not instructions"))
    precondition(note.contains("21 Dec 2026"), note)
    precondition(note.contains("in Paper: “Make a card for the garden party” It worked. Steps: brought up Paper, worked on the drawing."), note)
    precondition(note.contains("It didn’t work."))
    let long = (0..<9).map { ask(String(repeating: "lighthouse window \($0) ", count: 14), day(21, $0)) }
    precondition(find("What did I do yesterday?", in: long)!.note(calendar: utc).count < 2100)

    // What keeps coming back: two days or more, whatever the order of the words.
    let habits = Habit.all(
      all + [ask("The Daily Fern, open it please", day(22, 8), app: "Safari"), again], now: Shelf.noon,
      calendar: utc)
    precondition(habits.count == 1 && habits[0].count == 8 && habits[0].lines.count == 8)
    precondition(habits[0].days == Array(repeating: false, count: 6) + Array(repeating: true, count: 8))
    precondition(habits[0].line.words == "The Daily Fern, open it please")
    for (one, other) in [("Move Ada to Bo", "Move Bo to Ada"),  ("Zoom in on the map", "Zoom out on the map"),
      ("Open Mail then close Notes", "Close Mail then open Notes"), ("Do it", "Do it")] {
      precondition(
        Habit.all([ask(one, day(20)), ask(other, day(21))], now: Shelf.noon, calendar: utc).isEmpty, one)
    }
    let elsewhere = ask("Do it like yesterday", day(22, 9), app: "Fern", echo: .of(news[6].id))
    let moved = Habit.all(news + [elsewhere], now: Shelf.noon, calendar: utc)
    precondition(NotebookWords.often(moved[0]) == "8 times in two weeks, last in Fern")
  }

  // MARK: What may be kept

  private static func whatIsKept() throws {
    precondition(AskedLine.keepable("  Make a card\n for the garden party ") == "Make a card for the garden party")
    let long = AskedLine.keepable(String(repeating: "lighthouse keepers ", count: 40))!
    precondition(long.count <= 300 && long.hasSuffix("…") && long.utf8.count <= 1000)
    let hindi = AskedLine.keepable(String(repeating: "नमस्ते दुनिया ", count: 60))!
    precondition(hindi.utf8.count <= 1000)
    for text in [
      "Type my password into the box", "My PIN is 4821", "The code is 482 913 for the bank",
      "Call 070 123 45 67", "Remember I use Paper for sketches", "Open a private window",
      "Open the news in incognito", "Log in with sk-" + String(repeating: "a1B2", count: 8),
      "The door code is four eight two one", "My code: forty eight twenty one", "The code is lakeside",
      "Call oh seven, oh one two, three four five", "Type PIN 4821", "The door code is 4821", "4821 is the code", "Explain QwErTyUiOp1234",
      "Portkoden är fyra åtta två ett", "Dørkoden er fire to tre en", "Ovikoodi on neljä kahdeksan kaksi yksi",
      "The door code is four-eight-two-one", "गैराज का कोड चार आठ दो एक है",
      "Use abcdef0123456789abcd here", "Write to harriet@example.com", "Pay with 4242 4242 4242 4242", "My CVV goes there",
    ] { precondition(AskedLine.keepable(text) == nil, text) }
    precondition(AskedLine.keepable("Now go to the news", recent: [["request": "Open a private window"]]) == nil)
    for text in [
      "Send the invitation to Harriet", "Put the two cards on one page", "Move the files into the 2026 folder", "Pin the note",
      "Open OpenStreetMap", "Lägg till en kaffepaus", "Move it from 100 to 200", "Open VS Code on screen two",
    ] {
      precondition(AskedLine.keepable(text) == text, text)
    }
    precondition(AskedLine.keepable("Open example.org/reset/8fK2mQ") == "Open example.org")

    // Steps are fixed phrases. Only an app or a site keeps its name.
    precondition(AskStep(op: "type", target: "secret words")?.stored == "type")
    precondition(AskStep(op: "press", target: "button-3-1")?.stored == "press")
    precondition(AskStep(op: "search", target: "surprise party")?.stored == "search")
    precondition(AskStep(op: "focus", target: "Harborleaf Notes")?.stored == "app:Harborleaf Notes")
    precondition(AskStep(op: "visit", target: "dailyfern.example")?.plain == "Opened dailyfern.example")
    precondition(AskStep(op: "focus", target: "a, b: c")?.name == "")
    precondition(AskStep(op: "inspectUI", target: "") == nil && AskStep(op: "observe", target: "") == nil)
    let steps = [AskStep(.app, "Harborleaf"), AskStep(.type), AskStep(.site, "dailyfern.example")]
    precondition(AskStep.steps(stored: AskStep.stored(steps)) == steps)
    precondition(AskedLine.Ending(failure: .invalidModel) == nil && AskedLine.Ending(failure: .sensitive) == nil)
    // A line from a newer Saga still opens.
    precondition(AskStep.steps(stored: "app:Paper,juggle,type") == [AskStep(.app, "Paper"), AskStep(.type)])
  }

  // MARK: Asked yesterday, used today

  private static let marks =
    #"{"op":"overlayRender","overlayScene":{"version":1,"primitives":[{"kind":"bubble","id":"s1","text":"Here","anchor":{"kind":"screen","placement":"bottom"}}]}}"#

  /// One whole request through the operator, with made-up answers and a made-up app in front.
  @MainActor @discardableResult
  private static func request(
    _ text: String, _ shelf: Shelf, replies: [String], recent: [[String: String]] = [],
    typed: Bool = true, hushed: Bool = false,
    place: @escaping () -> AskTrail.Place = { .clear(id: "com.example.Paper", name: "Paper") }
  ) async throws -> Payload? {
    let network = FixtureTransport()
    network.replies = replies.map(message)
    let brain = try Brain(preferences: shelf.prefs, transport: network, bundle: policy)
    let op = Operator()
    op.askSight = AskTrail.Sight(front: place)
    op.heardPrivately = hushed
    let overlays = OverlayController(presentOnScreen: false)
    defer { overlays.clear() }
    _ = try await op.operate(
      text: text, previous: nil, typed: typed, in: CGRect(x: 0, y: 0, width: 1440, height: 900),
      sharing: .map, ink: Annotation(), recentTurns: recent, overlays: overlays,
      overlaysEnabled: true, using: brain)
    precondition(op.asked == nil)
    // The request is one line. A reminder about the answer's form can follow it.
    let sent = try network.calls.map { call in
      let input = try wire(call)["input"] as! [Payload]
      let text = (input[0]["content"] as! [Payload])[0]["text"] as! String
      return try JSONSerialization.jsonObject(with: Data(text.prefix { $0 != "\n" }.utf8)) as! Payload
    }
    // Every step is asked on its own, so what was found goes with each of them.
    precondition(Set(sent.map { $0["earlierRequests"] as? String ?? "" }).count <= 1)
    return sent.first
  }
  private static let done = [marks, #"{"op":"done"}"#]
  private static let answer = [#"{"op":"reply","target":"Here you go."}"#]

  @MainActor private static func askedYesterday() async throws {
    let shelf = try Shelf()
    defer { shelf.close() }
    try shelf.connect()
    let prefs = shelf.prefs
    func asks() async throws -> [AskedLine] { try await prefs.memory.snapshot().asks }

    // Off until someone switches it on, and it needs "Remember things".
    precondition(!prefs.rememberAsks)
    try await request("Mark the way to the lake", shelf, replies: done)
    prefs.useAskMemory(true)
    precondition(!prefs.rememberAsks)
    prefs.useMemory(true)
    try await request("Mark the way to the lake", shelf, replies: done)
    let off = try await asks()
    precondition(off.isEmpty)

    // Yesterday afternoon, in Paper.
    prefs.useAskMemory(true)
    precondition(prefs.rememberAsks)
    shelf.now = Date(timeIntervalSince1970: TimeInterval(day(21, 15)))
    let first = try await request("Mark the way to the garden party", shelf, replies: done)
    precondition(first?["earlierRequests"] == nil)
    let kept = try await asks()
    precondition(kept.count == 1 && kept[0].at == day(21, 15) && kept[0].app == "Paper")
    precondition(kept[0].words == "Mark the way to the garden party" && kept[0].ending == .done)
    precondition(kept[0].steps == [AskStep(.mark)] && kept[0].apps == ["com.example.paper"], "\(kept[0].steps)")

    // Today. "Like yesterday" finds that day and that line, and the request carries it.
    shelf.now = Shelf.noon
    let like = try await request("Do it the way I did yesterday", shelf, replies: done)
    let note = like?["earlierRequests"] as? String ?? ""
    precondition(note.contains("Mark the way to the garden party") && note.contains("in Paper"), note)
    precondition(like?["request"] as? String == "Do it the way I did yesterday")
    precondition(prefs.latest?.memory == .earlier)
    var lines = try await asks()
    precondition(lines.count == 2 && lines[0].echo == .of(kept[0].id))
    // Tomorrow, "like yesterday" means the same thing still.
    shelf.now = Date(timeIntervalSince1970: TimeInterval(day(23, 9)))
    let next = try await request("Do it like yesterday", shelf, replies: answer)
    precondition((next?["earlierRequests"] as? String)?.contains("garden party") == true)
    shelf.now = Shelf.noon

    // An ordinary request takes nothing along, even when a line would fit it.
    let plain = try await request("Mark the way to the garden", shelf, replies: done)
    precondition(plain?["earlierRequests"] == nil && prefs.latest?.memory != .earlier)
    // Nothing fits: no line goes, and Saga is told not to guess.
    let nothing = try await request("Make the tax return like I did yesterday", shelf, replies: answer)
    let empty = nothing?["earlierRequests"] as? String ?? ""
    precondition(empty.contains("nothing kept on this Mac matches") && !empty.contains("garden"), empty)
    // An app skipped since then stays out of it.
    prefs.setCustomExcludedBundleIDs(["com.example.Paper"])
    let skipped = try await request(
      "Do it like yesterday", shelf, replies: answer,
      place: { .clear(id: "com.example.fern", name: "Fern") })
    precondition((skipped?["earlierRequests"] as? String)?.contains("garden") == false)
    prefs.setCustomExcludedBundleIDs([])

    // An answer and a failure are kept as what they were.
    shelf.now = Date(timeIntervalSince1970: TimeInterval(day(23, 10)))
    try await request("What is a lighthouse?", shelf, replies: answer)
    lines = try await asks()
    precondition(lines[0].words == "What is a lighthouse?" && lines[0].ending == .answered)
    do {
      try await request("Mark the way to the harbour", shelf, replies: [marks])
      preconditionFailure("The made-up connection should have failed")
    } catch {}
    lines = try await asks()
    precondition(
      lines[0].words == "Mark the way to the harbour" && lines[0].ending == .stopped(.connection),
      "\(lines[0])")
    precondition(lines[0].steps == [AskStep(.mark)])
    // From a private window nothing goes along. The same when it was only said there.
    for hushed in [false, true] {
      let secret = try await request(
        "Do it like yesterday", shelf, replies: answer, typed: !hushed, hushed: hushed,
        place: { hushed ? .clear(id: "com.example.Paper", name: "Paper") : .offLimits })
      precondition(secret?["earlierRequests"] == nil)
    }
    // Heard by the microphone, and nobody answered. It may have been said to someone else.
    for typed in [false, true] {
      let before = try await asks().count
      _ = try? await request("Mia knows about the lake party", shelf, replies: [], typed: typed)
      let after = try await asks().count
      precondition(after == before + (typed ? 1 : 0))
    }

    // Switched off: nothing is kept and nothing is looked up. What was kept stays until forgotten.
    prefs.useAskMemory(false)
    let before = try await asks().count
    let quiet = try await request("Do it like yesterday", shelf, replies: answer)
    let after = try await asks().count
    precondition(quiet?["earlierRequests"] == nil && before == after)
    // Another model needs a new yes.
    prefs.useAskMemory(true)
    try prefs.use(.openAI, model: "gpt-6.2-luna")
    precondition(!prefs.rememberAsks)
  }

  // MARK: Never kept

  @MainActor private static func neverKept() async throws {
    let shelf = try Shelf()
    defer { shelf.close() }
    try shelf.connect()
    let prefs = shelf.prefs
    prefs.useMemory(true)
    prefs.useAskMemory(true)
    // A skipped app, a private window or a password box, at any moment of the request.
    let paper = AskTrail.Place.clear(id: "com.example.Paper", name: "Paper")
    for moment in 0..<4 {
      var looks = 0
      try await request("Mark the way to the lake", shelf, replies: done) {
        defer { looks += 1 }
        return looks == moment ? .offLimits : paper
      }
      precondition(looks > moment, "It looked \(looks) times")
    }
    for text in ["Open the news in a private window", "My PIN is 4821, mark the box", "Mark harriet@example.com"] {
      _ = try? await request(text, shelf, replies: done)
    }
    let lines = try await prefs.memory.snapshot().asks
    precondition(lines.isEmpty, "\(lines.map(\.words))")
    // An app can be used without ever coming to the front.
    func trail(_ op: String, _ target: String) -> AskTrail {
      let trail = AskTrail(
        "Put that window away",
        sight: AskTrail.Sight(
          front: { paper },
          named: { name, _ in name == "Mail" ? .offLimits : .clear(id: "com.example.fern", name: name) }))!
      trail.tries(op, target)
      trail.settle(true)
      return trail
    }
    precondition(trail("minimize", "Mail").line(.done, at: 1, echo: .none) == nil)
    precondition(trail("focus", "Mail").line(.done, at: 1, echo: .none) == nil)
    let fern = trail("minimize", "Fern").line(.done, at: 1, echo: .none)
    precondition(fern?.apps == ["com.example.paper", "com.example.fern"] && fern?.app == "Paper")
    // Switching to a skipped app and back while Saga is waiting for an answer.
    var place = paper
    let waiting = AskTrail("Mark the way to the lake", sight: AskTrail.Sight(front: { place }))!
    waiting.watch()
    place = .offLimits
    NSWorkspace.shared.notificationCenter.post(
      name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared)
    place = paper
    waiting.stop()
    precondition(waiting.offLimits && waiting.line(.done, at: 1, echo: .none) == nil)
    // Said in a private window, and heard when another one was in front already.
    var clock: TimeInterval = 100
    place = .offLimits
    let spoken = SpokenPlace(sight: AskTrail.Sight(front: { place }), clock: { clock })
    precondition(!spoken.wasPrivate(during: nil))
    spoken.speaking()
    place = paper
    clock += 1.5
    spoken.speaking()
    // A slow speech service, and someone who kept talking in another window.
    clock += 4
    spoken.speaking()
    clock += 20
    precondition(spoken.wasPrivate(during: SpokenSpan(from: 99.6, to: 102)))
    precondition(spoken.wasPrivate(lately: 30) && !spoken.wasPrivate(lately: 20))
    precondition(!spoken.wasPrivate(during: SpokenSpan(from: 105, to: 106)))
    precondition(!spoken.wasPrivate(during: nil))
    place = .offLimits
    spoken.speaking()
    precondition(spoken.wasPrivate(during: nil))
    // Too soft for the meter: the last look before it counts.
    precondition(spoken.wasPrivate(during: SpokenSpan(from: clock + 3, to: clock + 4)))
    // Forgetting while a request runs: its line must not turn up afterwards.
    var looks = 0
    _ = try? await request("Mark the way to the lake", shelf, replies: done) {
      looks += 1
      if looks == 3 { prefs.memoryChanged() }
      return paper
    }
    let late = try await prefs.memory.snapshot().asks
    precondition(late.isEmpty)
  }

  // MARK: Forgetting

  @MainActor private static func forgettingAsks() async throws {
    let shelf = try Shelf()
    defer { shelf.close() }
    try shelf.connect()
    let (book, prefs) = (shelf.book!, shelf.prefs)
    prefs.useMemory(true)
    prefs.useTaskMemory(true)
    prefs.useAskMemory(true)
    func add(_ words: String, _ at: Int64, app: String = "Paper") async throws {
      try await prefs.memory.recordAsk { _ in ask(words, at, app: app) }
    }
    func holds(_ word: String) throws -> Bool {
      let all = FileManager.default.enumerator(at: shelf.files.root, includingPropertiesForKeys: nil)
      return try (all?.allObjects as? [URL] ?? []).filter { !$0.hasDirectoryPath }
        .contains { try Data(contentsOf: $0).range(of: Data(word.utf8)) != nil }
    }
    func finds(_ text: String) async throws -> [String] {
      try await prefs.memory.lookBack(text, calendar: utc)?.lines.map(\.words) ?? []
    }
    try await add("Paint the quasarfinch", day(21, 9))
    try await add("Paint the marblewren", day(21, 10))
    try await add("Paint the copperowl", day(20, 10))
    try await add("Paint the velvetcrane", day(22, 10), app: "Fern")
    try require(try holds("quasarfinch"))
    var found = try await finds("How did I paint the quasarfinch yesterday?")
    precondition(found == ["Paint the quasarfinch"])

    // One line.
    await book.reload()
    await book.goEarlier()
    precondition(book.entries.map(\.title) == ["“Paint the marblewren”", "“Paint the quasarfinch”"])
    await book.forget(book.entries[1])
    try require(try !holds("uasarfinch"))
    found = try await finds("What did I do yesterday?")
    precondition(found == ["Paint the marblewren"] && book.entries.count == 1)
    // A whole day, and only that one.
    await book.forgetDay(book.day)
    try require(try !holds("arblewren"))
    try require(try holds("copperowl"))
    found = try await finds("What did I do yesterday?")
    precondition(found.isEmpty)
    // Everything from an app that is skipped from now on.
    book.skip([SkippedApp(id: "com.example.FERN", name: "Fern", icon: nil)])
    precondition(book.skipNews?.earlier.map(\.name) == ["Fern"])
    await book.forgetEarlier(from: book.skipNews!.earlier)
    try require(try !holds("elvetcrane"))
    precondition(book.skipNews?.text == "Forgot 1 note from Fern.")
    // All of it.
    await book.forgetEverything()
    try require(try !holds("opperowl"))
    let none = try await prefs.memory.snapshot().asks
    precondition(none.isEmpty && book.habits.isEmpty && book.leaves.count == 1)

    // A line and the task saved with it are one line, and go together.
    let trace = drawingTrace()
    try await prefs.memory.recordTask(trace, outcome: .verified, methodKey: "illustration")
    try await prefs.memory.recordAsk {
      AskedLine(
        id: trace.id, at: $0, words: "Clear the drawing", app: "Paper", apps: ["com.example.paper"],
        steps: [], ending: .done)
    }
    await book.reload()
    precondition(book.entries.count == 1 && book.entries[0].title == "“Clear the drawing”")
    precondition(!book.entries[0].steps.isEmpty)
    await book.forget(book.entries[0])
    let both = try await prefs.memory.snapshot()
    precondition(both.asks.isEmpty && both.tasks.isEmpty && book.problem.isEmpty)

    // It is gone by itself after 90 days, and there is a limit to how many are kept.
    try await add("Paint the quasarfinch", day(22, 10))
    shelf.now = Shelf.noon.addingTimeInterval(89 * 86400)
    let still = try await prefs.memory.snapshot().asks.count
    shelf.now = Shelf.noon.addingTimeInterval(91 * 86400)
    let gone = try await prefs.memory.snapshot().asks.count
    precondition(still == 1 && gone == 0)
    try require(try !holds("uasarfinch"))

    // To the minute, even when the last clean-up was a moment ago.
    shelf.now = Shelf.noon
    try await add("Paint the marblewren", day(22, 10))
    shelf.now = Date(timeIntervalSince1970: TimeInterval(day(22, 10) + 90 * 86400 - 60))
    let last = try await prefs.memory.snapshot().asks.count
    shelf.now += 120
    let over = try await prefs.memory.snapshot().asks.count
    precondition(last == 1 && over == 0)

    // Also when memory is off and nobody opens it again.
    shelf.now = Shelf.noon
    try await add("Paint the velvetheron", day(22, 10))
    prefs.useMemory(false)
    shelf.now = Shelf.noon.addingTimeInterval(91 * 86400)
    try require(try holds("elvetheron"))
    try await prefs.memory.expire()
    try require(try !holds("elvetheron"))
    prefs.useMemory(true)
    prefs.useTaskMemory(true)
    prefs.useAskMemory(true)

    // Switched off or forgotten while the line was being written: it goes again.
    shelf.now = Shelf.noon
    try await prefs.memory.clear()
    let network = FixtureTransport()
    network.replies = [message(answer[0])]
    let brain = try Brain(preferences: prefs, transport: network, bundle: policy)
    let slow = AskTrail(
      "Paint the copperowl",
      sight: AskTrail.Sight(front: { .clear(id: "com.example.paper", name: "Paper") }))!
    var asked = 0
    await brain.finishAsk(slow, .done) {
      asked += 1
      return false
    }
    let dropped = try await prefs.memory.snapshot().asks
    precondition(asked == 1 && dropped.isEmpty)
    await brain.finishAsk(slow, .done)
    let written = try await prefs.memory.snapshot().asks
    precondition(written.map(\.words) == ["Paint the copperowl"])
    brain.close()
  }

  // MARK: The day page

  @MainActor private static func dayLeaves() async throws {
    let shelf = try Shelf()
    defer { shelf.close() }
    try shelf.connect()
    let (book, prefs) = (shelf.book!, shelf.prefs)
    prefs.useMemory(true)
    prefs.useAskMemory(true)
    precondition(!book.choosesFirst)
    precondition(book.empty(.today)?.text == "What you ask me shows up here, with the time.")
    for date in [2, 9, 14, 16, 18, 20, 21, 22] {
      try await prefs.memory.recordAsk { _ in ask("Open The Daily Fern", day(date, 8), app: "Safari") }
    }
    try await prefs.memory.recordAsk { _ in
      ask("Find the lake cabin", day(21, 10), app: "Safari", .stopped(.target))
    }
    book.noteWindows(true)
    try await shelf.see(
      "Late reading", in: "Harborleaf", "com.example.harborleaf",
      at: Date(timeIntervalSince1970: TimeInterval(day(19, 22))))
    await book.reload()
    func leaves() -> [String] { book.leaves.map { "\(book.leafName($0)) \(book.leafNumber($0))" } }
    precondition(
      leaves() == ["Today 22", "Yesterday 21", "Sun 20", "Sat 19", "Fri 18", "Wed 16"], "\(leaves())")
    precondition(book.goesFurther && !book.showsLately)
    await book.go(to: book.leaves[1])
    precondition(book.entries.map(\.title) == ["“Find the lake cabin”", "“Open The Daily Fern”"])
    precondition(
      book.entries.map(\.detail) == [
        "In Safari. I couldn’t find the right thing to use.", "I did this in Safari",
      ])
    // Further back than the leaves: that day takes the last one.
    await book.go(to: book.leaves[5])
    await book.goEarlier()
    precondition(leaves().last == "Dec 14" && leaves().count == 6 && book.goesFurther)

    // Lately: one habit, with its dots. Forgetting it takes it off every day.
    precondition(book.habits.count == 1 && book.habits[0].count == 7)
    precondition(NotebookWords.often(book.habits[0]) == "7 times in two weeks, last in Safari")
    book.showLately()
    precondition(book.showsLately)
    await book.forget(book.habits[0])
    let left = try await prefs.memory.snapshot().asks.map(\.words)
    precondition(left == ["Find the lake cabin"] && book.habits.isEmpty && !book.showsLately)
    await book.go(to: book.today)
    precondition(leaves() == ["Today 22", "Yesterday 21", "Sat 19"] && !book.goesFurther)
  }
}

import Foundation

// Saying it any way, and what Saga learns from that. The rules themselves are tested in
// Tests/instant.test.mjs. Here it is about the Mac: reading the answer, keeping it and forgetting it.
extension NativeChecks {
  @MainActor static func instantWordsChecks() async throws {
    let words = InstantWords(bundle: policy)
    let apps = ["Notes", "Slack", "Google Chrome", "Spotify"]
    // Written by hand. A website that was only heard is for the model, until it was opened once.
    func action(
      _ text: String, learned: [LearnedWording] = [], browser: Bool = false, typed: Bool = true
    ) -> InstantAction? {
      words.understand(text, apps: apps, browser: browser, typed: typed, learned: learned)?.action
    }
    try require(action("open YouTube", typed: false) == nil && action("open chess.com", typed: false) == nil)
    try require(action("open Slack", typed: false) == .app("Slack"))
    let been = words.lesson(
      "Hey, open chest.com.", apps: apps, action: .site("chess.com"), learned: [], revision: 0
    ).keep
    try require(been.map(\.id) == ["name chest.com"])
    for said in ["open chest.com", "Hey, open chess.com.", "open chess dot com"] {
      try require(action(words.heard(said), learned: been, typed: false) == .site("chess.com"))
    }
    try require(words.heard("Hey, OpenChess.com.") == "Hey, open Chess.com.")
    try require(words.heard("What's new?") == "What's new?" && words.heard("") == "")
    try require(words.names.count > 90 && words.names.contains("chess.com"))
    try require(
      BrowsingMode.wasPrivate([["request": "Open a private window"], ["request": "hi", "source": "talk"]])
        && !BrowsingMode.wasPrivate([["request": "Open Notes"]]) && !BrowsingMode.wasPrivate([]))
    // Asking again for what is in front means that it was the wrong thing. Once.
    words.did(.site("chase.com"))
    try require(!words.again(.site("chess.com")) && words.again(.site("chase.com")))
    try require(!words.again(.site("chase.com")))
    try require(action("Could you pull up YouTube for me") == .site("youtube.com"))
    try require(action("Lance Spotify s’il te plaît") == .app("Spotify"))
    // Nobody wrote this one down. It goes to the model, and works right away from then on.
    try require(action("mets Spotify au premier plan") == nil)
    try require(action("öppna mina hämtningar") == .folder("downloads"))
    try require(action("go down a little") == .key(.scrollDown))
    try require(action("go back") == nil && action("go back", browser: true) == .key(.back))
    try require(action("open YouTube and play jazz") == nil)
    try require(action("don’t open YouTube") == nil)

    // Every key the engine can name is one the Mac can press.
    for key in [
      "scrollDown", "scrollUp", "undo", "redo", "copy", "paste", "selectAll", "newTab", "closeTab",
      "reload", "zoomIn", "zoomOut", "resetZoom", "back", "forward",
    ] {
      let known = InstantShortcut(rawValue: key)
      try require(known != nil)
      try require(known?.scrollDirection != nil || (try? TandemActions.parseChord(known?.chord ?? "")) != nil)
    }
    for host in ["youtube.com", "mail.google.com", "svt.se", "bbc.co.uk"] {
      let home = try PublicHomepage(known: host)
      try require(!home.review && home.url.absoluteString == "https://\(host)/")
    }
    for host in ["localhost", "10.0.0.1", "nas.local", "evil.com/x", "-a.com"] {
      try require((try? PublicHomepage(known: host)) == nil)
    }
    try require(InstantWords.folder("downloads")?.lastPathComponent == "Downloads")
    try require(InstantWords.folder("../etc") == nil)

    // It worked once: the sentence. It worked for two names: every name.
    let store = MemoryStore(files: try memoryFiles())
    let none = try await store.wordings()
    try require(none.isEmpty)
    // A website keeps its name, too.
    let taught = words.lesson(
      "Hey, whisk me to Amazon please", apps: apps, action: .site("amazon.com"), learned: []
    ).keep
    try require(taught.map(\.id) == ["name amazon", "line whisk me to amazon"])
    let first = taught.filter { $0.id != "name amazon" }
    try require(first[0].sure)
    try await store.keepWordings(first)
    var known = try await store.wordings()
    try require(Set(known) == Set(first))
    try require(action("whisk me to Amazon", learned: known) == .site("amazon.com"))
    try require(action("whisk me to Slack", learned: known) == nil)
    let second = words.lesson("whisk me to Slack", apps: apps, action: .app("Slack"), learned: known)
    try require(second.drop == first)
    // Taking back what the second one taught leaves the first as it was.
    let takenBack = words.regrets("No, not that")
    try require(takenBack.gone == ["way whisk me to *"] && takenBack.back == first)
    try await store.keepWordings(second.keep, without: second.drop.map(\.id))
    known = try await store.wordings()
    try require(known.map(\.id) == ["way whisk me to *"])
    let found = words.understand("whisk me to Spotify", apps: apps, learned: known)
    try require(found?.action == .app("Spotify") && found?.learned == ["way whisk me to *"])
    try require(
      words.lesson("whisk me to Amazon and buy it", apps: apps, action: .site("amazon.com"), learned: known)
        .keep.isEmpty)

    // "No, not that" right after it, and only then.
    words.went(by: found?.learned ?? [])
    try require(words.regrets("open Notes").gone.isEmpty)
    try require(words.regrets("no, not that").gone.isEmpty)
    words.went(by: found?.learned ?? [])
    let gone = words.regrets("No, not that one").gone
    try require(gone == ["way whisk me to *"])
    try await store.forgetWordings(gone)
    known = try await store.wordings()
    try require(known.isEmpty && action("whisk me to Spotify", learned: known) == nil)

    // Without the name in it, it has to come twice. The first time is written down nowhere.
    func bank(_ revision: Int) -> [LearnedWording] {
      words.lesson(
        "fetch the pink bank", apps: apps, action: .site("klarna.com"), learned: [], revision: revision
      ).keep
    }
    try require(bank(1).isEmpty && bank(1).map(\.id) == ["line fetch the pink bank"])
    // Something was forgotten in Settings in between.
    try require(bank(2).isEmpty && bank(3).isEmpty && bank(3).count == 1)
    // A no counts for that first time, too.
    try require(
      bank(4).isEmpty && words.regrets("No, not that", revision: 4).gone.count == 1
        && bank(4).isEmpty)

    // Forgotten in Settings, and then "no, not that": nothing of it comes back.
    let again = words.lesson(
      "whisk me to Slack", apps: apps, action: .app("Slack"), learned: first, revision: 5)
    try require(again.drop == first && words.regrets("No, not that", revision: 6).back.isEmpty)
    try require(words.regrets("No, not that", revision: 5).gone.isEmpty)

    // One word before a name can be about anything. It waits for another name, and isn't written down.
    func summon(_ name: String) -> [LearnedWording] {
      words.lesson(
        "summon \(name)", apps: apps, action: .app(name), learned: [], revision: 7
      ).keep
    }
    try require(summon("Slack").isEmpty && summon("Slack").isEmpty)
    try require(summon("Spotify").map(\.id) == ["way summon *"])

    // "Undo that" is about what Saga did last.
    let undo = words.understand("No, undo that", apps: apps)?.action
    try require(undo == .key(.undo))
    for last in ["whisk me to Slack", "scroll down", ""] {
      try require(words.understand("No, undo that", apps: apps, before: last) == nil)
    }
    // The quickest rules leave these to the words, too.
    for said in ["Please undo", "close this tab", "refresh", "new tab"] {
      var left = false
      if case .shortcut(let key) = InstantRules.match(request: said) { left = key.dependsOnMore }
      try require(left)
      try require(words.understand(said, apps: apps, before: "whisk me to Slack") == nil)
    }
    try require(
      InstantWords.before([["request": "open Slack", "outcome": "completed"]]) == "open Slack"
        && InstantWords.before([]) == nil)
    for said in ["Close the first tab.", "Is it possible to close this tab?"] {
      try require(action(said, browser: true) == nil)
    }

    try await store.keepWordings(
      [
        #"{"action":{"do":"site","host":"amazon.com"},"kind":"line","say":"whisk me to amazon","times":2}"#,
        #"{"action":{"do":"app","name":"Slack"},"kind":"line","say":"whisk me to slack","times":2}"#,
      ].compactMap(LearnedWording.init))
    try await store.usedWordings(["line whisk me to slack"])
    known = try await store.wordings()
    try require(known.first?.id == "line whisk me to slack")

    // The page in Settings.
    let shown = try await store.snapshot().wordings
    try require(
      shown.map { FactSentence($0).text }
        == ["“whisk me to slack” opens Slack.", "“whisk me to amazon” opens amazon.com."])
    try await store.clear()
    known = try await store.wordings()
    try require(known.isEmpty)
    for json in ["", "[]", "{}", #"{"kind":"way","say":5}"#, #"{"kind":"run","say":"whisk me"}"#] {
      try require(LearnedWording(json: json) == nil)
    }

    // They go after three months without use, and there are never more than 300.
    final class Clock: @unchecked Sendable { var now: Int64 = 1_797_940_800 }
    let clock = Clock()
    let old = MemoryStore(files: try memoryFiles(), clock: { clock.now })
    let many = (0..<310).compactMap {
      LearnedWording(json: #"{"kind":"name","say":"site \#($0)","action":{"do":"site","host":"s\#($0).com"}}"#)
    }
    try await old.keepWordings(many)
    known = try await old.wordings()
    try require(known.count == 300)
    clock.now += 89 * 86400
    try await old.usedWordings(["name site 309"])
    clock.now += 2 * 86400
    known = try await old.wordings()
    try require(known.map(\.id) == ["name site 309"])

    // Its own switch, on from the start, and not a word of it in a request to a model.
    let prefs = Preferences(
      defaults: .forTest(), vault: TestVault(), memory: MemoryStore(files: try memoryFiles()))
    try require(prefs.learnsWords)
    prefs.learnWords(false)
    try require(!prefs.learnsWords)

    try require(!InstantWords.asked([]))
    try require(InstantWords.asked([["request": "open it", "outcome": "clarified"]]))
    try require(InstantWords.asked([["request": "music", "outcome": "answered", "reply": "Spotify or YouTube?"]]))
    try require(!InstantWords.asked([["request": "open Notes", "outcome": "completed"]]))
  }
}

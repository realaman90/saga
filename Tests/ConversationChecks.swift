import AppKit
import Foundation

private final class PendingSpeechFixture: Transport {
  private(set) var requests = 0
  private(set) var cancelled = false
  private var resume: CheckedContinuation<Void, Never>?

  @MainActor func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
    guard !hasImage, !cancelled else { throw Stop.changed }
    requests += 1
    let index = requests
    if index == 1 { await withCheckedContinuation { resume = $0 } }
    return ["text": "Synthetic utterance \(index)"]
  }
  func release() {
    let continuation = resume
    resume = nil
    continuation?.resume()
  }
  func cancel() {
    cancelled = true
    release()
  }
}

extension NativeChecks {
  @MainActor static func conversationChecks(_ prefs: Preferences) async throws {
    var memory = Conversation()
    let heard = "Open escalator. I want to draw something."
    let correction = "No, I mean the drawing website."
    let verified = "Opened the homepage of excalidraw.com"
    memory.add(heard, .interrupted, revision: 1, now: 1)
    memory.add(correction, .completed, reply: verified, revision: 1, now: 2)
    let pair = memory.recent(revision: 1, now: 3)
    precondition(
      pair == [
        ["request": heard, "outcome": "interrupted"],
        ["request": correction, "outcome": "completed", "reply": verified],
      ])
    memory.add("What did I ask for?", .answered, reply: "A\n drawing tool", revision: 1, now: 4)
    memory.add("Bring that back", .failed, revision: 1, now: 5)
    memory.add("Which one?", .clarified, reply: "See https://invalid.example", revision: 1, now: 6)
    let last = memory.recent(revision: 1, now: 7)
    precondition(last.count == 5 && Array(last[..<2]) == pair)
    precondition(last.last?["reply"] == "See invalid.example")
    precondition(last[2]["reply"] == "A drawing tool" && last[3]["outcome"] == "failed")
    // Still there after the microphone's five minutes, gone after fifteen.
    precondition(memory.recent(revision: 1, now: 306) == last)
    precondition(memory.recent(revision: 1, now: 903).count == 3)
    precondition(memory.recent(revision: 1, now: 906).isEmpty)
    memory.add("A request", .answered, revision: 1, now: 9)
    precondition(memory.recent(revision: 2, now: 10).isEmpty)
    // Talking about a sign-in page or an address is ordinary, and "click it" needs to know what it was.
    memory.clear()
    for value in ["Where is the login button?", "Open a@b.com", "Did I forget my password?"] {
      memory.add(value, .answered, reply: "Log In is at the top right", revision: 2)
      let kept = memory.recent(revision: 2).last
      precondition(kept?["request"] == value && kept?["reply"] == "Log In is at the top right")
      // What stays for later is held to the word.
      precondition(Conversation.allowed(value) && !Conversation.memorable(value))
    }
    precondition(!Conversation.memorable("See https://invalid.example"))
    precondition(Conversation.memorable("Open Notes and make a list"))
    for value in [
      "my password is hunter2", "sk-proj-abcdefghij1234567890", "one\ntwo",
      "4111 1111 1111 1111", "a\u{0000}b", String(repeating: "a ", count: 751),
    ] {
      memory.clear()
      memory.add("A request", .answered, revision: 2)
      memory.add(value, .failed, revision: 2)
      memory.add("What was it?", .answered, reply: value, revision: 2)
      // Private words are never kept, and don't take the rest of the conversation with them.
      let kept = memory.recent(revision: 2)
      precondition(kept.map { $0["request"] } == ["A request", "What was it?"])
      precondition(value == "one\ntwo" || kept.allSatisfy { $0["reply"]?.hasPrefix("a a") != false })
    }
    memory.clear()
    for word in ["word ", "new ", "old "] {
      memory.add(String(repeating: word, count: 1400 / word.count), .failed, revision: 2)
    }
    precondition(memory.recent(revision: 2).count == 2)
    memory.clear()
    for n in 1...12 { memory.add("Request \(n)", .completed, revision: 2) }
    precondition(memory.recent(revision: 2).map { $0["request"] } == (5...12).map { "Request \($0)" })

    // A long answer keeps its beginning. The engine refuses anything over 500.
    memory.clear()
    memory.add("Read it", .answered, reply: String(repeating: "word ", count: 200), revision: 2)
    let brief = memory.recent(revision: 2)[0]["reply"]!
    precondition(brief.utf16.count <= 500 && brief.utf16.count > 480 && brief.hasSuffix("word…"))

    // What Saga said about the screen comes back marked, and only while the screen is shared.
    memory.clear()
    memory.add("What is open?", .answered, reply: "Two notes: Plan and Trip", fromScreen: true, revision: 2)
    memory.add("Thanks. And mine?", .answered, reply: "The first one", live: true, revision: 2)
    precondition(
      memory.recent(revision: 2)[0] == [
        "request": "What is open?", "outcome": "answered", "reply": "Two notes: Plan and Trip",
        "source": "screen",
      ])
    precondition(memory.recent(revision: 2, screen: false)[0]["reply"] == nil)
    precondition(memory.recent(revision: 2, screen: false)[1]["reply"] == "The first one")
    // A Live voice service gets back only what it heard itself.
    precondition(memory.recent(revision: 2, live: true).map { $0["request"] } == ["Thanks. And mine?"])
    // Talk is marked, also when it was about the screen, and can't stand behind a step.
    memory.clear()
    memory.add(
      "What about Slack or miro.com?", .answered, reply: "Excalidraw is nice", fromScreen: true,
      live: true, talk: true, revision: 2)
    let chat = memory.recent(revision: 2)
    precondition(chat[0]["source"] == "talk" && chat[0]["reply"] == "Excalidraw is nice")
    precondition(memory.recent(revision: 2, screen: false)[0]["reply"] == nil)
    precondition(memory.recent(revision: 2, screen: false)[0]["source"] == "talk")
    for asks in [true, false] {
      var turn = ["request": "Open miro", "outcome": "clarified"]
      if !asks { turn["source"] = "talk" }
      let page = try? PublicHomepage(
        host: "miro.com", request: "I mean the board site", recent: [turn], confirm: false)
      // Without a request to open something, the person is asked first.
      precondition(page?.review == !asks)
    }

    // What was called off allows nothing later. A visit that only failed can be tried again.
    for (outcome, asks) in [("stopped", true), ("failed", false)] {
      let turn = ["request": "Go to chess.com in a private window", "outcome": outcome]
      for text in ["What time is it?", "Try again"] {
        let page = try? PublicHomepage(host: "chess.com", request: text, recent: [turn], confirm: false)
        precondition(page?.review == asks)
      }
      // It stays a private one all the same.
      precondition(BrowsingMode.isPrivate("Try again", recent: [turn]))
    }

    // Talk in between never makes a private visit an ordinary one.
    let hidden = ["request": "Open Wikipedia incognito", "outcome": "completed"]
    let aside = ["request": "What is Reddit?", "outcome": "answered", "source": "talk"]
    precondition(BrowsingMode.isPrivate("Actually, I mean Reddit", recent: [hidden]))
    precondition(BrowsingMode.isPrivate("Actually, I mean Reddit", recent: [hidden, aside]))
    precondition(!BrowsingMode.isPrivate("Actually, I mean Reddit", recent: [aside]))

    // After a move on a board, "and the next one?" is about that board.
    let player = Operator()
    precondition(Conversation.account(player.did) == nil)
    for (op, name) in [
      ("observe", "window"), ("clickAt", ""), ("type", "my own words"), ("clickAt", "pawn on d2"),
      ("clickAt", "square d4"), ("dragAt", "knight g1 to f3"), ("dragAt", "bishop c1 to f4"),
      ("dragAt", String(repeating: "long ", count: 60)),
    ] { player.note(op, name) }
    // Only the last four, nothing that was typed, and never more than fits in one answer.
    precondition(player.did.count == 4 && player.did[0] == "clicked “square d4”")
    let done = Conversation.account(Array(player.did[..<3]))!
    precondition(
      done == "On the screen I clicked “square d4”, then moved “knight g1 to f3”, then moved “bishop c1 to f4”.")
    precondition(Conversation.account(player.did, stopped: "The active window changed.")!.utf16.count < 500)
    precondition(Conversation.account([], stopped: "Why.") == "Stopped: Why.")
    memory.clear()
    memory.add("Make the next move", .completed, reply: done, fromScreen: true, revision: 2)
    memory.add("And now?", .failed, reply: "Stopped: The active window changed.", revision: 2)
    let game = memory.recent(revision: 2)
    precondition(game[0]["reply"] == done && game[0]["source"] == "screen")
    precondition(game[1]["reply"] == "Stopped: The active window changed.")
    // The names came from a picture, so they go nowhere while the screen isn't shared.
    let unseen = memory.recent(revision: 2, screen: false)
    precondition(unseen[0]["reply"] == nil && unseen[1]["reply"] != nil)
    memory.clear()

    // A first picture counts as looking, before any step.
    let glance = Operator()
    precondition(!glance.looked)
    glance.sawScreen = true
    precondition(glance.looked)

    // Two windows of one app are not the same window.
    let shown = TrackedWindowState(
      windowID: 7, bounds: CGRect(x: 10, y: 20, width: 800, height: 600), ownerPID: 1,
      bundleIdentifier: nil, layer: 0, isOnScreen: true, isFrontmostApp: false, alpha: 1)
    precondition(shown.covers(CGRect(x: 11, y: 20, width: 800, height: 601)))
    precondition(!shown.covers(CGRect(x: 40, y: 50, width: 800, height: 600)))
    precondition(!shown.covers(CGRect(x: 10, y: 20, width: 800, height: 400)))

    var talk = LiveTalk()
    let start = ContinuousClock.now
    precondition(talk.heard("What is ", now: start) == nil && talk.heard("a kernel?", now: start) == nil)
    talk.said("The core of ")
    talk.said("a system.")
    let first = LiveTalk.Exchange(asked: "What is a kernel?", answer: "The core of a system.")
    precondition(talk.heard("Open Notes", now: start) == first)
    talk.said("Sure.")
    precondition(talk.became(aTask: true) == nil && talk.take() == nil)
    talk.said("Nobody asked anything.")
    precondition(talk.take() == nil)
    _ = talk.heard("okay", now: start)
    talk.said("Good.")
    precondition(talk.take() == nil)
    _ = talk.heard("Old noise ", now: start)
    _ = talk.heard("What time is it?", now: start.advanced(by: .seconds(20)))
    talk.said("Half past nine.")
    precondition(talk.take()?.asked == "What time is it?")
    memory.clear()
    precondition(memory.recent(revision: 2).isEmpty)

    memory.add("Open a new site", .completed, spokenName: "BoardLeaf", revision: 1, now: 1)
    memory.add("Open it", .completed, spokenName: "BoardLeaf", revision: 1, now: 2)
    memory.add("Try again", .failed, spokenName: "Guess", revision: 1, now: 3)
    memory.add("Open it", .completed, spokenName: "https://private.example", revision: 1, now: 4)
    precondition(memory.speechNames(revision: 1, now: 5) == ["BoardLeaf"])
    precondition(!memory.recent(revision: 1, now: 5).contains { $0.values.contains("BoardLeaf") })
    precondition(memory.speechNames(revision: 1, now: 902).isEmpty)
    memory.add("Open it", .completed, spokenName: "Desk Editor", revision: 1)
    precondition(memory.speechNames(revision: 2).isEmpty)

    var pending = SpokenFollowup()
    pending.append("No,", revision: 1, now: 2)
    pending.append("the drawing tool", revision: 1, now: 4)
    precondition(pending.take(revision: 1, now: 5) == "No, the drawing tool")
    precondition(!pending.pending && pending.take(revision: 1, now: 5) == nil)
    pending.append("Old", revision: 1, now: 0)
    precondition(pending.take(revision: 1, now: 15) == nil)
    pending.append("Replaced", revision: 1)
    precondition(pending.take(revision: 2) == nil)
    pending.append(String(repeating: "too long ", count: 200), revision: 1)
    pending.append("never a partial instruction", revision: 1)
    precondition(pending.pending && pending.take(revision: 1) == nil)
    precondition(!pending.pending)

    // Drive the real command bar's in-flight branch without starting an
    // audio engine, contacting a provider or showing a window.
    NSApplication.shared.setActivationPolicy(.prohibited)
    let writer = Writer()
    writer.configureBar()
    writer.voice = Dictation()
    let revision = Preferences.shared.revision
    writer.lastOperator = Operator()
    writer.run = Task { @MainActor in }
    writer.receiveVoice(OwnWords(typed: "No,"))
    writer.receiveVoice(OwnWords(typed: "the drawing site."))
    precondition(writer.lastOperator?.newerSpeech == true)
    precondition(writer.followupSpeech.take(revision: revision) == "No, the drawing site.")
    writer.lastOperator = Operator()
    writer.lastOperator?.rounds = 1
    writer.receiveVoice(OwnWords(typed: "What did I ask?"))
    precondition(writer.lastOperator?.newerSpeech == false && writer.followupSpeech.pending)
    writer.cancelTask()
    precondition(!writer.followupSpeech.pending && writer.run == nil)
    // What was stopped halfway still counts for "no, the other one".
    let asking = Preferences.shared.talkRevision
    func stop(_ text: String, asked: Int, moved: String? = nil, offLimits: Bool = false) {
      writer.conversation.clear()
      let op = Operator()
      op.sawOffLimits = offLimits
      if let moved { op.note("dragAt", moved) }
      writer.lastOperator = op
      writer.activeRequest = text
      writer.activeRevision = asked
      writer.run = Task { @MainActor in }
      writer.cancelTask()
    }
    let asked = "Make the next move", knight = "knight g1 to f3"
    stop(asked, asked: Preferences.shared.revision, moved: knight)
    precondition(
      writer.conversation.recent(revision: asking) == [
        [
          "request": asked, "outcome": "stopped", "source": "screen",
          "reply": "On the screen I moved “knight g1 to f3”.",
        ]
      ])
    precondition(writer.activeRequest == nil)
    stop(asked, asked: Preferences.shared.revision, moved: knight, offLimits: true)
    precondition(writer.conversation.recent(revision: asking) == [["request": asked, "outcome": "stopped"]])
    // A Live voice service that heard it gets it back, without what was on the screen.
    writer.activeLive = true
    stop(asked, asked: Preferences.shared.revision, moved: knight)
    precondition(
      writer.conversation.recent(revision: asking, screen: false, live: true) == [
        ["request": asked, "outcome": "stopped"]
      ])
    writer.activeLive = false
    // Asked before somebody else was chosen, or meant for the notebook: it isn't kept here.
    stop(asked, asked: Preferences.shared.revision - 1)
    precondition(writer.conversation.recent(revision: asking).isEmpty)
    stop("Remember that my desk is number 12", asked: Preferences.shared.revision)
    precondition(writer.conversation.recent(revision: asking).isEmpty)
    writer.conversation.add(heard, .failed, revision: asking)
    writer.muted = true
    writer.receiveVoice(OwnWords(typed: "This must be ignored"))
    precondition(writer.run == nil && !writer.followupSpeech.pending)
    // The microphone's time is up: it goes off, and the conversation stays.
    let time = Timer(timeInterval: 60, repeats: false) { _ in }
    writer.limit = time
    writer.expireVoice(time)
    precondition(writer.voice == nil)
    precondition(writer.conversation.recent(revision: asking).map { $0["request"] } == [heard])
    writer.reset()
    precondition(writer.voice == nil && !writer.win.isVisible)
    precondition(writer.conversation.recent(revision: asking).isEmpty)

    let domain = "excalidraw.com"
    func home(_ name: String, _ text: String, _ confirm: Bool = false) throws -> PublicHomepage {
      try PublicHomepage(host: name, request: text, recent: [pair[0]], confirm: confirm)
    }
    for text in [heard, correction, "Open it.", "Open Xcode draw.", "Open something else"] {
      try require(try !home(domain, text).review)
    }
    try require(try !home("boardleaf.net", "Open the website BoardLeaf.net").review)
    try require(try !home("boardleaf.org", "Open BoardLeaf").review)
    try require(try !home("board-leaf.com", "Open BoardLeaf").review)
    try require(try home(domain, "Open Excalidraw", true).review)
    // A name that Saga only read on the screen was never asked for.
    let read = ["request": "What is this?", "outcome": "answered", "reply": "It says Excalidraw"]
    for (turn, allowed) in [(read, true), (read.merging(["source": "screen"]) { $1 }, false)] {
      let site = try? PublicHomepage(
        host: domain, request: "Draw a box", recent: [turn], confirm: false, namedEditor: true)
      try require((site != nil) == allowed)
    }
    let direct = try home(domain, "Open Excalidraw.")
    precondition(!direct.review && direct.url.absoluteString == "https://excalidraw.com/")
    for url in [
      "https://excalidraw.com/", "https://www.excalidraw.com", "https://excalidraw.com",
      "https://excalidraw.com/home", "https://excalidraw.com/?key=1", "https://excalidraw.com/#room",
      "https://app.excalidraw.com/",
    ] {
      precondition(direct.matches(URL(string: url)!))
    }
    for url in [
      "http://excalidraw.com", "https://excalidraw.com.evil.example",
      "https://excalidraw.com:443", "https://notexcalidraw.com/", "file:///excalidraw.com",
      "https://example.net@excalidraw.com", "https://excalidraw.com@host.example",
    ] {
      precondition(!direct.matches(URL(string: url)!))
    }
    for name in [
      "localhost", "localhost.com", "demo.home", "demo.local", "demo.lan", "host.onion",
      "demo.internal", "boardleaf.example", "127.0.0.1", "app.tld:80", "app.tld/y",
      "https://site.com", "www.demo.org", "example.org?x", "xn--test.com",
      "excalidraw.com.evil.org", "test@site.org", "board--leaf.com",
    ] {
      do {
        _ = try home(name, "Open it")
        throw Stop.unconfirmed
      } catch Stop.siteName {}
    }
    for text in [
      "Don't open it.", "What did I ask you to open?", "How do I open it?", "No need to open that",
    ] {
      do {
        _ = try home(domain, text)
        throw Stop.unconfirmed
      } catch Stop.siteName {}
    }
    // These may mean something else, so the person says yes first.
    for text in ["Open it and download something", "Open my private site", "Open boardleaf.net"] {
      try require(try home(domain, text).review)
    }
    try require(
      try PublicHomepage(host: domain, request: correction, recent: [], confirm: false).review)
    let named = try PublicHomepage(
      host: "boardleaf.com", request: "BoardLeaf",
      recent: [["request": "Open.", "outcome": "clarified"]],
      confirm: false)
    precondition(!named.review)
    for answer in ["Yes", "Yes, open it.", "Yes please", "Open the website."] {
      var decision = ReviewChoice(website: true)
      decision.hear(answer)
      precondition(decision.accepted == true)
    }
    var decision = ReviewChoice(website: true)
    decision.hear("Yes, open it and delete that.")
    precondition(decision.accepted == nil)
    decision.hear("No.")
    decision.hear("Yes")
    precondition(decision.accepted == false)

    // The full provider and policy bridge must preserve prior wording and use
    // a local receipt as the terminal result, without a second plan.
    let network = FixtureTransport()
    network.replies = [message(#"{"op":"visit","target":"excalidraw.com"}"#)]
    let engine = try Brain(preferences: prefs, transport: network, bundle: policy)
    defer { engine.close() }
    let step = try await engine.ask([
      "mode": "live", "input": "voice", "text": correction, "sharing": "map", "quick": false,
      "recentTurns": [pair[0]],
    ])
    precondition(
      step["op"] == "visit" && step["confirm"] == "false" && step["deferScreen"] == "true")
    let wire = try wire(network.calls[0])
    let rows = wire["input"] as? [Payload]
    let content = rows?.last?["content"] as? [Payload]
    let payload = content?.first?["text"] as? String ?? ""
    precondition(content?.count == 1 && payload.contains(heard) && payload.contains(correction))
    let complete = try await engine.ask([
      "turn": 1, "controls": [String](), "result": "opened",
      "visited": ["host": domain, "approved": false] as Payload,
    ])
    precondition(complete["type"] == "complete" && network.calls.count == 1)
    print(
      "Conversation, correction, privacy, website review and verified one-call completion passed.")
  }

  @MainActor static func pendingSpeechChecks(_ prefs: Preferences, _ choice: SpeechSelection)
    async throws
  {
    for cancel in [false, true] {
      let transport = PendingSpeechFixture()
      let session = try SpeechSession(settings: prefs, selection: choice, client: transport)
      var received = [String]()
      var failed = false
      func speak() {
        for samples in [[Int16](repeating: 1200, count: 6000), [Int16](repeating: 0, count: 20000)]
        {
          session.push(samples, send: { received.append($0) }, failed: { _ in failed = true })
        }
      }
      speak()
      for _ in 0..<100 where transport.requests == 0 { try await Task.sleep(for: .milliseconds(5)) }
      precondition(transport.requests == 1)
      speak()
      precondition(received.isEmpty && transport.requests == 1)
      if cancel {
        session.close()
        try await Task.sleep(for: .milliseconds(20))
        precondition(received.isEmpty && transport.requests == 1 && !failed)
      } else {
        transport.release()
        for _ in 0..<100 where received.count < 2 { try await Task.sleep(for: .milliseconds(5)) }
        precondition(received == ["Synthetic utterance 1", "Synthetic utterance 2"] && !failed)
        precondition(transport.requests == 2)
        session.close()
      }
      precondition(transport.cancelled)
    }
    print("Speech while transcription is pending, ordered delivery and cancellation passed.")
  }
}

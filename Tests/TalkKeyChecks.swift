import AppKit
import Carbon.HIToolbox

extension NativeChecks {
  /// Holding a key to talk, and listening that carries on when something goes wrong.
  @MainActor static func talkKeyChecks() async throws {
    // One press after the other: times, what is down, and what comes of it.
    enum Step {
      case down(Double), up(Double), more(Double), key, wait(Double)
    }
    func play(_ steps: [Step]) -> [TalkKeyWatch.Move] {
      var watch = TalkKeyWatch()
      var moves = [TalkKeyWatch.Move]()
      var now = 10.0
      func run(to end: Double) {
        while now < end {
          now = min(end, now + 0.05)
          if let move = watch.tick(at: now) { moves.append(move) }
        }
      }
      for step in steps {
        var move: TalkKeyWatch.Move?
        switch step {
        case .down(let after):
          run(to: now + after)
          move = watch.keys(alone: true, any: true, at: now)
        case .up(let after):
          run(to: now + after)
          move = watch.keys(alone: false, any: false, at: now)
        case .more(let after):
          run(to: now + after)
          move = watch.keys(alone: false, any: true, at: now)
        case .key: move = watch.other()
        case .wait(let long): run(to: now + long)
        }
        if let move { moves.append(move) }
      }
      return moves
    }
    try require(play([.down(0), .up(2)]) == [.begin, .end])
    // ⌘C, quickly and slowly. The slow one never becomes a request.
    try require(play([.down(0), .wait(0.1), .key, .up(0.1), .wait(1)]) == [])
    try require(play([.down(0), .wait(0.8), .key, .up(0.1), .wait(1)]) == [.begin, .cancel])
    try require(play([.down(0), .wait(0.1), .key, .wait(3), .up(0)]) == [])
    // ⌘⇧4 and letting go of one before the other.
    try require(play([.down(0), .more(0.1), .down(0.2), .wait(1), .up(0)]) == [])
    try require(play([.down(0), .more(0.5), .down(0.1), .wait(1), .up(0)]) == [.begin, .cancel])
    // Two taps, but not one, not three slow ones, and not two shortcuts in a row.
    try require(play([.down(0), .up(0.1), .down(0.15), .up(0.1)]) == [.twice])
    try require(play([.down(0), .up(0.1), .wait(1)]) == [])
    try require(play([.down(0), .up(0.1), .down(0.8), .up(0.1), .down(0.8), .up(0.1)]) == [])
    try require(play([.down(0), .key, .up(0.1), .down(0.1), .key, .up(0.1)]) == [])
    try require(play([.down(0), .up(0.1), .down(0.15), .up(1)]) == [.begin, .end])
    // It works again straight after a shortcut.
    try require(play([.down(0), .key, .up(0.1), .down(0.5), .up(1)]) == [.begin, .end])

    // Which key it is.
    let left = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | 0x08)
    let right = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | 0x10)
    try require(TalkKey.command.isAlone(left) && TalkKey.command.isAlone(right))
    try require(TalkKey.leftCommand.isAlone(left) && !TalkKey.leftCommand.isAlone(right))
    try require(TalkKey.rightCommand.isAlone(right) && !TalkKey.rightCommand.isAlone(left))
    try require(!TalkKey.command.isAlone([.command, .shift]) && !TalkKey.option.isAlone(left))
    try require(TalkKey.command.isAlone(left.union(.capsLock)) && !TalkKey.off.isAlone(left))
    try require(TalkKey.chosen(nil) == .command && TalkKey.chosen("nonsense") == .command)
    try require(TalkKey.chosen("off") == .off)

    // Another app that listens to the same key: Saga moves to the next free one.
    try require(MicUsers.newcomers(before: [1, 2], now: [1, 2, 9], own: 9).isEmpty)
    try require(MicUsers.newcomers(before: [1, 2], now: [1, 2, 7, 5, 9], own: 9) == [5, 7])
    try require(MicUsers.newcomers(before: [7], now: [7, 9], own: 9).isEmpty)
    try require(TalkKey.command.next(taken: [.rightCommand]) == .leftCommand)
    try require(TalkKey.command.next(taken: [.leftCommand]) == .rightCommand)
    try require(TalkKey.leftCommand.next(taken: [.leftCommand, .rightCommand]) == .control)
    try require(TalkKey.control.next(taken: [.command, .control]) == .option)
    try require(TalkKey.option.next(taken: [.command, .control, .option]) == .off)
    // This reads the real list. It must not fail, whatever is listening right now.
    _ = MicUsers.now()

    // Shortcuts of macOS itself. Two apps can share one without anybody being told.
    func own(_ code: Int, _ modifiers: Int, _ on: Bool) -> [String: Any] {
      [
        kHISymbolicHotKeyCode as String: code, kHISymbolicHotKeyModifiers as String: modifiers,
        kHISymbolicHotKeyEnabled as String: on,
      ]
    }
    let list = [own(kVK_ANSI_4, cmdKey | shiftKey, true), own(kVK_ANSI_5, cmdKey | shiftKey, false)]
    try require(MacShortcuts.uses(SagaChord("Command+Shift+4")!, in: list))
    try require(!MacShortcuts.uses(SagaChord("Command+Shift+5")!, in: list))
    try require(!MacShortcuts.uses(SagaChord("Command+Option+4")!, in: list))
    try require(!MacShortcuts.uses(SagaChord(SagaShortcuts.defaultActivateShortcut)!, in: list))

    // Five quiet minutes, not five minutes. Never more than half an hour.
    try require(Writer.voiceLeft(since: 0, used: 0, now: 0) == 300)
    try require(Writer.voiceLeft(since: 0, used: 280, now: 300) == 280)
    try require(Writer.voiceLeft(since: 0, used: 1790, now: 1800) == 0)
    print("Holding a key to talk, tapping it twice, shared keys and quiet minutes passed.")
  }

  /// What is said with the key down, up to the request it becomes.
  @MainActor static func heldTalkChecks() async throws {
    try require(SpeechCoalescer.joined(["Open Notes and.", "write a list"]) == "Open Notes and write a list")
    try require(SpeechCoalescer.joined([" yes ", "", "please"]) == "yes please")
    try require(SpeechCoalescer.joined([]).isEmpty)
    try require(SpeechCoalescer.joined(Array(repeating: "many words", count: 400)).utf16.count == 1500)

    let writer = Writer()
    writer.configureBar()
    defer { writer.reset() }
    func hold(muted: Bool = false) -> Dictation {
      let mic = Dictation(held: true)
      writer.held = HeldTalk(wasMuted: muted)
      writer.voice = mic
      return mic
    }
    // Several sentences while something else runs are one follow-up, and it isn't lost although the
    // microphone is off by then.
    var mic = hold()
    writer.lastOperator = Operator()
    writer.run = Task { @MainActor in }
    writer.receiveVoice(OwnWords(typed: "No, not that one."))
    writer.receiveVoice(OwnWords(typed: "The blue one."))
    try require(writer.held?.words.count == 2 && !writer.followupSpeech.pending)
    writer.deliverHeld()
    try require(writer.voice == nil && mic.finished && writer.held == nil)
    try require(writer.followupSpeech.pending && writer.heldFollowup && writer.run != nil)
    writer.cancelTask()
    try require(!writer.followupSpeech.pending)
    // "Yes" counts for the question that was there when the key went down, and only on release.
    mic = hold()
    let op = Operator()
    writer.lastOperator = op
    writer.run = Task { @MainActor in }
    writer.hearSpoken(OwnWords(typed: "Yes"))
    try require(writer.held?.words.count == 1 && op.newerSpeech == false)
    let late = ActionReview(website: "example.com", voice: true)
    op.review = late
    writer.deliverHeld()
    try require(op.newerSpeech && writer.followupSpeech.pending)
    op.review = nil
    writer.cancelTask()
    // A sentence that was checked later still comes first. One that isn't theirs leaves no gap.
    mic = hold()
    let first = writer.held!.reserve(), second = writer.held!.reserve(), third = writer.held!.reserve()
    writer.hearSpoken(OwnWords(typed: "to Alex"), place: third)
    writer.hearSpoken(OwnWords(typed: "Write a note"), place: first)
    writer.held?.open.subtract([first, second, third])
    try require(OwnWords.joined(writer.held!.words).text == "Write a note to Alex")
    // A part that got lost can turn the rest around, so nothing of it is used.
    writer.held?.lost = true
    writer.deliverHeld()
    try require(writer.run == nil && writer.voice == nil && writer.aside?.contains("missed part") == true)
    try require(!writer.followupSpeech.pending)
    writer.asideTask?.cancel()
    writer.aside = nil
    // "Yes", and then something short without words. That can have been a "no".
    let ask = Operator()
    let question = ActionReview(website: "example.com", voice: true)
    ask.review = question
    writer.lastOperator = ask
    writer.run = Task { @MainActor in }
    mic = hold()
    writer.held = HeldTalk(question: question, wasMuted: false)
    writer.hearSpoken(OwnWords(typed: "Yes"))
    writer.held?.unclear = true
    writer.deliverHeld()
    try require(writer.aside?.contains("missed part") == true && !writer.followupSpeech.pending)
    try require(ask.review === question && !ask.newerSpeech && writer.run != nil)
    ask.review = nil
    writer.cancelTask()
    writer.asideTask?.cancel()
    writer.aside = nil
    // The next press can be a shortcut. It doesn't take back what was said before it.
    mic = hold()
    writer.held?.letGo = true
    writer.dropHeld()
    try require(writer.held != nil && writer.voice === mic)
    writer.held?.letGo = false
    writer.dropHeld()
    try require(writer.held == nil && writer.voice == nil)
    // It was a shortcut after all: nothing is used, and muted stays muted.
    mic = hold(muted: true)
    writer.receiveVoice(OwnWords(typed: "Somebody in the room"))
    writer.dropHeld()
    try require(writer.muted && mic.finished && writer.voice == nil && writer.run == nil)
    try require(!writer.followupSpeech.pending && writer.heard == nil)
    writer.muted = false
    // "Stop" doesn't wait until the key is let go.
    mic = hold()
    writer.lastOperator = Operator()
    writer.run = Task { @MainActor in }
    writer.hearSpoken(OwnWords(typed: "Stop."))
    try require(writer.run == nil && writer.held == nil && mic.finished)

    // The microphone gives up while a task runs. The task doesn't.
    writer.voice = Dictation()
    writer.run = Task { @MainActor in }
    writer.loseMicrophone("Your Mac’s speech recognition stopped.")
    try require(writer.voice == nil && writer.run != nil && writer.sessionActive)
    writer.stopSession()
    writer.callTelling?.cancel()

    // Muting while the last words are still being written down doesn't block the key afterwards.
    mic = hold()
    mic.started = true
    writer.held?.letGo = true
    writer.mute()
    try require(writer.held == nil && writer.heldTask == nil && writer.voice == nil && writer.muted)
    writer.muted = false
    // The screen was only for as long as Saga listens, also when a task goes on after that.
    writer.voice = Dictation()
    writer.universalLive = true
    writer.universalShare = true
    writer.run = Task { @MainActor in }
    writer.toggleListening()
    try require(writer.run != nil && writer.voice == nil && !writer.universalLive && !writer.universalShare)
    writer.stopSession()

    // Words in the bar that go away by themselves.
    writer.whisper("I missed that. Say it again?")
    try require(writer.command.placeholderAttributedString?.string == "I missed that. Say it again?")
    writer.asideTask?.cancel()
    writer.aside = nil
    print("Held talk: one request, follow-ups, shortcuts, stop and a lost microphone passed.")
  }

  /// A sentence that fails is said again. It doesn't end the conversation.
  @MainActor static func speechRescueChecks(_ prefs: Preferences, _ choice: SpeechSelection) async throws {
    var rescue = SpeechRescue()
    try require((0..<6).map { _ in rescue.next() } == [0.2, 0.5, 1, 2, 4, nil])
    rescue.worked()
    try require(rescue.next() == 0.2)

    var gate = SpeechGate()
    let loud = [Int16](repeating: 1200, count: 6000)
    try require(try gate.append(loud) == nil)
    try require(gate.finish()?.isEmpty == false && gate.finish() == nil)

    final class Fails: Transport, @unchecked Sendable {
      var plan: [Result<Payload, Stop>] = []
      var asked = 0
      func cancel() {}
      func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
        asked += 1
        return try (plan.isEmpty ? .success(["text": "Fine"]) : plan.removeFirst()).get()
      }
    }
    @MainActor final class Ear {
      var heard = [String](), missed = 0, ended = 0
    }
    func talk(_ plan: [Result<Payload, Stop>], held: Bool = false, letGo: Bool = false) async throws
      -> (Ear, SpeechSession, Fails)
    {
      let net = Fails()
      net.plan = plan
      let ear = Ear()
      let session = try SpeechSession(settings: prefs, selection: choice, client: net, held: held)
      session.missed = { _ in ear.missed += 1 }
      let quiet = [Int16](repeating: 0, count: 20000)
      for turn in 0..<plan.count {
        session.push(loud, send: { ear.heard.append($0) }, failed: { _ in ear.ended += 1 })
        if !letGo {
          session.push(quiet, send: { ear.heard.append($0) }, failed: { _ in ear.ended += 1 })
        }
        for _ in 0..<100 where net.asked <= turn && ear.ended == 0 && !letGo {
          try await Task.sleep(for: .milliseconds(5))
        }
      }
      if letGo { session.end(send: { ear.heard.append($0) }, failed: { _ in ear.ended += 1 }) }
      for _ in 0..<40 where !(letGo && session.ended) { try await Task.sleep(for: .milliseconds(5)) }
      return (ear, session, net)
    }
    // A hiccup in between, and sentences on lines of their own.
    let (ear, session, _) = try await talk([
      .success(["text": "Open\nNotes"]), .failure(.network), .success(["text": "Write a list"]),
      .failure(.rateLimit), .failure(.timeout), .success(["text": "Thanks"]),
    ])
    try require(ear.heard == ["Open Notes", "Write a list", "Thanks"])
    try require(ear.missed == 3 && ear.ended == 0)
    session.close()
    // Three in a row end it, and a bad key ends it at once.
    let (three, a, _) = try await talk([.failure(.network), .failure(.network), .failure(.network)])
    try require(three.missed == 2 && three.ended == 1)
    a.close()
    let (key, b, _) = try await talk([.failure(.keyUnavailable)])
    try require(key.missed == 0 && key.ended == 1)
    b.close()
    // A long sentence without any words back is missing. A short noise isn't.
    for (length, gap) in [(SpeechGate.rate / 4, 0), (SpeechGate.rate, 1)] {
      let net = Fails()
      net.plan = [.success(["text": ""])]
      let session = try SpeechSession(settings: prefs, selection: choice, client: net, held: true)
      var long = [Bool]()
      session.skipped = { long.append($0) }
      for _ in 0..<(gap == 1 ? 2 : 1) {
        session.push(
          [Int16](repeating: 1200, count: length), send: { _ in }, failed: { _ in })
      }
      session.end(send: { _ in }, failed: { _ in })
      for _ in 0..<100 where !session.ended { try await Task.sleep(for: .milliseconds(5)) }
      try require(session.ended && net.asked == 1 && long == [gap == 1])
      session.close()
    }
    // With the key let go there is no pause to wait for.
    let (one, c, net) = try await talk([.success(["text": "Yes"])], held: true, letGo: true)
    try require(one.heard == ["Yes"] && c.ended && net.asked == 1)
    c.close()
    print("Lost sentences, services that fail and letting go passed.")
  }
}

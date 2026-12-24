import Foundation

extension NativeChecks {
  static func speechCoalescerChecks() throws {
    let t0 = ContinuousClock.now
    var coalescer = SpeechCoalescer()

    // 1. Empty / whitespace chunks are ignored
    try require(coalescer.feed("   ", at: t0) == nil)
    try require(!coalescer.hasPending)
    try require(coalescer.flushReady(at: t0.advanced(by: .seconds(1))) == nil)

    // 2. English clause coalescing inside 550ms grace window
    try require(coalescer.feed("open the browser", at: t0) == nil)
    try require(coalescer.hasPending)
    try require(coalescer.flushReady(at: t0.advanced(by: .milliseconds(400))) == nil)
    try require(
      coalescer.feed("and search for flights", at: t0.advanced(by: .milliseconds(400))) == nil)
    // Timer reset on second chunk: 500ms after t0+400ms is still inside grace window
    try require(coalescer.flushReady(at: t0.advanced(by: .milliseconds(900))) == nil)
    try require(
      coalescer.flushReady(at: t0.advanced(by: .milliseconds(950)))
        == "open the browser and search for flights")
    try require(!coalescer.hasPending)

    // 3. Hindi / Devanagari & Hinglish clause coalescing + flush after 550ms
    try require(coalescer.feed("इस पेज को देखो", at: t0) == nil)
    try require(coalescer.flushReady(at: t0.advanced(by: .milliseconds(500))) == nil)
    try require(
      coalescer.feed("और summary बताओ", at: t0.advanced(by: .milliseconds(300))) == nil)
    try require(coalescer.flushReady(at: t0.advanced(by: .milliseconds(750))) == nil)
    try require(
      coalescer.flushReady(at: t0.advanced(by: .milliseconds(850)))
        == "इस पेज को देखो और summary बताओ")
    try require(!coalescer.hasPending)

    // 4. Immediate flush on terminal punctuation (., !, ?, ।)
    try require(coalescer.feed("पहले नोट्स खोलो", at: t0) == nil)
    try require(
      coalescer.feed("फिर नया पेज बनाओ।", at: t0.advanced(by: .milliseconds(120)))
        == "पहले नोट्स खोलो फिर नया पेज बनाओ।")
    try require(!coalescer.hasPending)
    for punct in [".", "!", "?", "।"] {
      try require(coalescer.feed("check this" + punct, at: t0) == "check this" + punct)
      try require(!coalescer.hasPending)
    }

    // 5. Immediate flush on short crisp commands (Latin & Devanagari)
    for cmd in ["stop", "Stop!", "cancel", "clear", "yes", "no", "undo", "रुको", "रुको।", "बस", "हाँ", "नहीं"] {
      try require(coalescer.feed(cmd, at: t0) == cmd)
      try require(!coalescer.hasPending)
    }

    // A crisp stop command cancels/replaces any stale buffered partial clause immediately
    try require(coalescer.feed("open mail and write a", at: t0) == nil)
    try require(coalescer.feed("stop", at: t0.advanced(by: .milliseconds(100))) == "stop")
    try require(!coalescer.hasPending)
    try require(coalescer.feed("chrome खोलो और", at: t0) == nil)
    try require(coalescer.feed("रुको", at: t0.advanced(by: .milliseconds(100))) == "रुको")
    try require(!coalescer.hasPending)

    // 6. flushNow() and reset()
    try require(coalescer.feed("draft clause", at: t0) == nil)
    try require(coalescer.flushNow() == "draft clause")
    try require(!coalescer.hasPending && coalescer.flushNow() == nil)
    try require(coalescer.feed("discard me", at: t0) == nil)
    coalescer.reset()
    try require(!coalescer.hasPending && coalescer.flushReady(at: t0.advanced(by: .seconds(5))) == nil)

    // 7. Punctuation attaches without stray leading space
    try require(coalescer.feed("hello", at: t0) == nil)
    try require(coalescer.feed(", world!", at: t0.advanced(by: .milliseconds(100))) == "hello, world!")

    // 8. A pause in the middle of a sentence. Speech services end every piece with a full stop.
    try require(coalescer.feed("Open Slack.", at: t0, talking: true) == nil)
    try require(coalescer.flushReady(at: t0.advanced(by: .seconds(3)), talking: true) == nil)
    let later = t0.advanced(by: .seconds(3))
    try require(coalescer.feed("Show me the unread ones.", at: later) == "Open Slack. Show me the unread ones.")
    // Finished and quiet: no waiting at all.
    try require(coalescer.feed("Open Slack.", at: t0) == "Open Slack.")
    // Still talking, but "stop" never waits.
    try require(coalescer.feed("stop", at: t0, talking: true) == "stop")
    // A noisy room can sound like talking. It must not hold a request back for ever.
    try require(coalescer.feed("open notes", at: t0, talking: true) == nil)
    try require(coalescer.flushReady(at: t0.advanced(by: .milliseconds(5900)), talking: true) == nil)
    try require(coalescer.flushReady(at: t0.advanced(by: .seconds(6)), talking: true) == "open notes")

    // Pieces that keep coming don't hold it back for ever either.
    for second in stride(from: 0, to: 20, by: 4) {
      let at = t0.advanced(by: .seconds(second))
      try require(coalescer.feed("and more", at: at, talking: true) == nil)
      try require(coalescer.flushReady(at: at, talking: true) == nil)
    }
    try require(coalescer.flushReady(at: t0.advanced(by: .seconds(20)), talking: true) != nil)
    try require(!coalescer.hasPending)
    // A text that is too long goes in two parts, and the second part is still there to be sent.
    let long = Array(repeating: "word", count: 280).joined(separator: " ")
    try require(coalescer.feed(long, at: t0, talking: true) == nil)
    try require(coalescer.feed(long, at: t0, talking: true) == long && coalescer.hasPending)
    try require(coalescer.flushReady(at: t0.advanced(by: .seconds(1))) == long)

    // 9. A sentence that stops at "and" goes on, also when a full stop was put there.
    for cut in ["Open Slack and.", "Open Slack and", "Open Slack and…"] {
      try require(coalescer.feed(cut, at: t0) == nil)
      try require(coalescer.flushReady(at: t0.advanced(by: .milliseconds(1500))) == nil)
      try require(
        coalescer.feed("show me the unread.", at: t0.advanced(by: .milliseconds(1500)))
          == "Open Slack and show me the unread.")
    }
    try require(coalescer.feed("Take me to the.", at: t0) == nil)
    try require(coalescer.flushReady(at: t0.advanced(by: .milliseconds(1600))) == "Take me to the.")
    try require(coalescer.feed("What is this for?", at: t0) == "What is this for?")
    try require(coalescer.feed("What is this about.", at: t0) == "What is this about.")

    // 10. One click of a key is not talking. A word is.
    var gate = SpeechGate()
    let loud = [Int16](repeating: 1200, count: SpeechGate.rate / 25)
    _ = try gate.append(loud)
    try require(!gate.speaking)
    _ = try gate.append(loud)
    try require(gate.speaking)
    _ = try gate.append([Int16](repeating: 0, count: SpeechGate.rate * 8 / 10))
    try require(!gate.speaking)

    print("Speech coalescer Hindi/Devanagari, English, terminal punctuation and command checks passed.")
  }
}

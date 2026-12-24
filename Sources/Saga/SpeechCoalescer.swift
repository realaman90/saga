import Foundation

// Buffers mid-sentence live speech clauses (English, Hindi/Devanagari, Hinglish)
// inside a short grace window so turn-1 tasks are not cancelled prematurely, while
// crisp control commands and terminal punctuation flush immediately.
struct SpeechCoalescer {
  static let defaultGraceWindow: Duration = .milliseconds(550)
  /// A sentence that stops at "and" or "to the" usually goes on.
  static let unfinishedWindow: Duration = .milliseconds(1600)
  /// The longest wait for somebody who is still talking. A noisy room must not hold a request back.
  static let longestWait: Duration = .seconds(6)
  /// The longest a request is held in all, however many pieces keep coming.
  static let longestHold: Duration = .seconds(20)
  static let maxBufferedUTF16 = 1500
  private static let unfinished: Set<String> = [
    "and", "or", "but", "then", "to", "the", "a", "an", "my", "in", "on", "at", "of", "for", "with",
    "from", "into", "that", "which", "because", "so", "um", "uh", "er", "umm", "uhh", "like",
    "और", "तो", "फिर", "को", "का", "की", "के", "में", "aur", "toh", "phir",
  ]

  static let immediateCommands: Set<String> = [
    "stop",
    "cancel",
    "clear",
    "yes",
    "no",
    "undo",
    "रुको",
    "बस",
    "हाँ",
    "हां",
    "नहीं",
    "नही",
  ]

  let graceWindow: Duration
  private(set) var pendingText = ""
  private var lastFedAt: ContinuousClock.Instant?
  private var startedAt: ContinuousClock.Instant?

  var hasPending: Bool { !pendingText.isEmpty }

  init(graceWindow: Duration = SpeechCoalescer.defaultGraceWindow) {
    self.graceWindow = graceWindow
  }

  /// `talking` is true while more of the sentence is being said or written down.
  mutating func feed(
    _ text: String, at now: ContinuousClock.Instant = .now, talking: Bool = false
  ) -> String? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }

    if Self.isImmediateCommand(trimmed) {
      reset()
      return trimmed
    }

    let candidate = Self.join(pendingText, with: trimmed)
    if candidate.utf16.count > Self.maxBufferedUTF16, !pendingText.isEmpty {
      let flushed = pendingText
      let clamped = Self.clampUTF16(trimmed, maxCount: Self.maxBufferedUTF16)
      pendingText = clamped
      lastFedAt = now
      startedAt = now
      return flushed
    }

    let bounded = Self.clampUTF16(candidate, maxCount: Self.maxBufferedUTF16)
    if Self.hasTerminalPunctuation(bounded), !talking, !Self.isUnfinished(bounded) {
      reset()
      return bounded
    }

    pendingText = bounded
    lastFedAt = now
    if startedAt == nil { startedAt = now }
    return nil
  }

  mutating func flushReady(
    at now: ContinuousClock.Instant = .now, talking: Bool = false
  ) -> String? {
    guard !pendingText.isEmpty, let lastFedAt else { return nil }
    if let startedAt, now - startedAt >= Self.longestHold { return flushNow() }
    let waited = now - lastFedAt
    let enough =
      talking ? Self.longestWait : Self.isUnfinished(pendingText) ? Self.unfinishedWindow : graceWindow
    guard waited >= enough else { return nil }
    return flushNow()
  }

  mutating func flushNow() -> String? {
    let trimmed = pendingText.trimmingCharacters(in: .whitespacesAndNewlines)
    reset()
    return trimmed.isEmpty ? nil : trimmed
  }

  mutating func reset() {
    pendingText = ""
    lastFedAt = nil
    startedAt = nil
  }

  private static func isImmediateCommand(_ text: String) -> Bool {
    let trailingTrimmed = text
      .trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r.,!?।॥;:…'\"’”"))
      .precomposedStringWithCanonicalMapping
      .lowercased()
    return immediateCommands.contains(trailingTrimmed) || Answers.isStopAtOnce(text)
  }

  private static func hasTerminalPunctuation(_ text: String) -> Bool {
    guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else {
      return false
    }
    return last == "." || last == "!" || last == "?" || last == "।" || last == "॥"
  }

  private static func isUnfinished(_ text: String) -> Bool {
    let words = text.lowercased().split { $0.isWhitespace || ".,…".contains($0) }
    return words.count > 1 && words.last.map { unfinished.contains(String($0)) } == true
      && !text.hasSuffix("?") && !text.hasSuffix("!")
  }

  /// Everything that was said while the key was down.
  static func joined(_ pieces: [String]) -> String {
    let all = pieces.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    return clampUTF16(all.reduce("") { join($0, with: $1) }, maxCount: maxBufferedUTF16)
  }

  private static func join(_ existing: String, with next: String) -> String {
    guard !existing.isEmpty else { return next }
    // Speech services end every piece with a full stop, also in the middle of a sentence.
    if isUnfinished(existing) {
      var open = existing
      while let last = open.last, ".,…".contains(last) || last.isWhitespace { open.removeLast() }
      return open + " " + next
    }
    guard let first = next.first else { return existing }
    let attaches = ",.!?;:।॥…’”')".contains(first)
    return attaches ? existing + next : existing + " " + next
  }

  private static func clampUTF16(_ text: String, maxCount: Int) -> String {
    guard text.utf16.count > maxCount else { return text }
    var count = 0
    var end = text.startIndex
    for idx in text.indices {
      let step = String(text[idx]).utf16.count
      if count + step > maxCount { break }
      count += step
      end = text.index(after: idx)
    }
    return String(text[..<end])
  }
}

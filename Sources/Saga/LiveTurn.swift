import Foundation

// Classify spoken input during an active task so backchannels ("okay", "uh huh")
// do not kill in-flight automation, explicit stops cancel cleanly, and new details
// steer the running task.
enum SpeechIntent: Equatable {
  case stop
  case backchannel
  case command(String)
}

// Consume caller speech only once. An action can never originate from a
// provider's proposed text, a video-only event, or a previous tool result.
struct LiveSpeech {
  private var fragment = ""
  private(set) var began: ContinuousClock.Instant?
  private(set) var updated: ContinuousClock.Instant?
  /// The last sentence: what came since a full stop or a pause.
  private(set) var sentence = ""
  private var overflow = false

  private static let stopPattern =
    /(?:hey )?(?:saga[, ]+)?(?:stop|cancel|abort|never ?mind|stop listening|wait stop|रुको|बस)[.!?।]*/
  private static let backchannelPattern =
    /(?:uh[ -]?huh|mm+|hmm+|mhm|ok|okay|k|yeah|yep|yup|yes|nice|cool|great|awesome|good|thanks|thank you|alright|all right|got it|sure|perfect|sounds good|go ahead|keep going)[.!?।,]*/

  static func classify(_ text: String) -> SpeechIntent {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return .backchannel }
    let line = normalized(trimmed)
    if line.wholeMatch(of: stopPattern) != nil || Answers.isStop(trimmed) { return .stop }
    if line.wholeMatch(of: backchannelPattern) != nil || Answers.isNod(trimmed) { return .backchannel }
    return .command(trimmed)
  }

  static let pauseReset: Duration = .seconds(8)
  static let spaceJoinThreshold: Duration = .seconds(1)

  var words: String { fragment.trimmingCharacters(in: .whitespacesAndNewlines) }
  var hasWords: Bool { !words.isEmpty }

  // A delegation can arrive before any usable text. Give that first
  // fragment time to arrive. Each new delta restarts only the short pause.
  var settlement: Duration {
    hasWords ? .milliseconds(350) : .seconds(2)
  }

  /// Not only the task: the microphone goes off as well.
  static func endsListening(_ phrase: String) -> Bool {
    // Without the spaces, because it can come in pieces: "stop", "listen", "ing". "Don’t stop
    // listening" is the opposite.
    let letters = String(normalized(phrase).filter { $0.isLetter })
    return letters.contains("stoplistening")
      && letters.firstMatch(of: /(?:dont|donot|never|not)stoplistening/) == nil
      || Answers.isStopListening(phrase)
  }
  /// Somebody started to talk again, so what comes is a sentence of its own.
  mutating func newSentence() { sentence = "" }

  mutating func append(_ text: String, now: ContinuousClock.Instant = .now) -> Bool {
    let gap = updated.map { now - $0 }
    if let gap, gap > Self.pauseReset { self = Self() }
    let needsSpace =
      gap.map { $0 >= Self.spaceJoinThreshold } == true
      && !fragment.isEmpty
      && !(fragment.last?.isWhitespace ?? true)
      && !(text.first?.isWhitespace ?? true)
      && !(text.first.map { ",.!?;:'’".contains($0) } ?? false)
    updated = now
    if began == nil { began = now }
    let extra = needsSpace ? 1 : 0
    guard !overflow, fragment.utf16.count + extra + text.utf16.count <= 1500 else {
      overflow = true
      return false
    }
    let ended = fragment.trimmingCharacters(in: .whitespaces).last.map { ".!?।".contains($0) } == true
    if ended || gap.map({ $0 >= Self.spaceJoinThreshold }) == true { sentence = "" }
    sentence += text
    if needsSpace { fragment += " " }
    fragment += text
    if normalized(text).wholeMatch(of: /(?:stop|cancel|रुको|बस)[.!?।]*/) != nil
      || Answers.isStopAtOnce(fragment) || Answers.isStopListening(fragment)
    {
      return true
    }
    return normalized(fragment).wholeMatch(
      of: /(?:hey )?(?:saga[, ]+)?(?:stop|cancel|stop listening|रुको|बस)[.!?।]*/) != nil
  }

  mutating func take(now: ContinuousClock.Instant = .now) -> String? {
    defer { self = Self() }
    // An address in it is only cleaned. That is no reason to refuse what was asked.
    let text = PublicHomepage.withoutKeys(fragment).trimmingCharacters(in: .whitespacesAndNewlines)
    guard let updated, now - updated < .seconds(12), !overflow, !text.isEmpty,
      !Sharing.sensitive(text)
    else { return nil }
    return text
  }
}

/// "Arrête" stops at once, and "d’écouter" can still come behind it.
struct SaidStop {
  private var words: String
  private var at: ContinuousClock.Instant

  init(_ words: String, now: ContinuousClock.Instant = .now) {
    self.words = words
    at = now
  }
  /// Whether these words make it a stop for the microphone as well.
  mutating func endsListening(with more: String, now: ContinuousClock.Instant = .now) -> Bool {
    guard now - at < .seconds(2) else { return false }
    at = now
    words += more
    return LiveSpeech.endsListening(words)
  }
}

/// What the Live voice answered by itself, without touching the Mac. It is kept so the next request
/// still makes sense. It is talk: nothing here ever starts a step.
struct LiveTalk {
  struct Exchange: Equatable {
    let asked: String
    let answer: String
  }
  private var asked = ""
  private var answer = ""
  private var at: ContinuousClock.Instant?

  /// More words from the person. Hands back what was said before them, once it was answered.
  mutating func heard(_ text: String, now: ContinuousClock.Instant = .now) -> Exchange? {
    let done = answer.isEmpty ? nil : take()
    if let at, now - at > LiveSpeech.pauseReset { asked = "" }
    at = now
    if asked.utf16.count + text.utf16.count <= 1500 { asked += text }
    return done
  }

  mutating func said(_ text: String) {
    guard !asked.isEmpty, answer.utf16.count < 1000 else { return }
    answer += text
  }

  /// The words were a request for the Mac, which is remembered by itself. A real answer to
  /// something before it stays. A quick "Sure" does not.
  mutating func became(aTask: Bool) -> Exchange? {
    let done = take()
    return aTask && (done?.answer.utf16.count ?? 0) < 40 ? nil : done
  }

  mutating func take() -> Exchange? {
    defer { self = Self() }
    let said = Exchange(
      asked: asked.trimmingCharacters(in: .whitespacesAndNewlines),
      answer: answer.trimmingCharacters(in: .whitespacesAndNewlines))
    guard !said.answer.isEmpty, case .command = LiveSpeech.classify(said.asked) else { return nil }
    return said
  }
}

// A call returns the next planning frame, or a terminal local result. A new
// single-use ticket binds each proposed step to its waiting policy instance.
// Client delegation instead runs the chosen task adapter to completion.
@MainActor final class LiveTurn {
  let model: LiveModel
  let revision: Int
  let client: Bool
  let video: Bool
  let sharesWithTask: Bool
  private(set) var viewStatus: LiveViewStatus
  private(set) var closed = false
  var waitingForPlan: Bool { !closed && !client && pending != nil }
  private var request: String?
  private var ticket: String?
  private var pending: CheckedContinuation<String, Error>?
  private var deadline: Task<Void, Never>?
  private var previousRules: String?
  private let respond: (String, Payload) -> Void
  private let frame: (String) async throws -> Void

  init(
    settings: Preferences, video: Bool, id: String,
    frame: @escaping (String) async throws -> Void, respond: @escaping (String, Payload) -> Void
  ) {
    model = settings.liveModel
    revision = settings.revision
    client = settings.clientDelegation
    self.video = video
    viewStatus = video ? .waiting : .off
    // Their own brain only gets pictures while the switch for every brain is on.
    sharesWithTask = video && (!client || settings.sharing)
    request = id
    self.frame = frame
    self.respond = respond
  }

  func updateView(_ status: LiveViewStatus) {
    if video && !closed { viewStatus = status }
  }

  // Forward an already privacy-checked isolated window frame to the live
  // video track so the voice model stays visually up to date during delegation.
  func shareFrame(_ jpeg: String) {
    guard video, !closed, !jpeg.isEmpty else { return }
    Task { @MainActor [weak self] in
      guard let self, self.video, !self.closed else { return }
      try? await self.frame(jpeg)
    }
  }

  func plan(system: String, data: String, image: String?) async throws -> String {
    guard !client, !closed, pending == nil, let id = request else { throw Stop.changed }
    if let image {
      guard video else { throw Stop.sensitive }
      try await frame(image)
    }
    try Task.checkCancellation()
    guard !closed else { throw Stop.cancelled }
    let key = UUID().uuidString
    var next: Payload = ["status": "next", "ticket": key, "context": data]
    if system != previousRules { next["rules"] = system }
    previousRules = system
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        ticket = key
        pending = continuation
        request = nil
        deadline = Task { [weak self] in
          do { try await Task.sleep(for: .seconds(45)) } catch { return }
          self?.finish(error: .timeout)
        }
        respond(id, next)
      }
    } onCancel: {
      Task { @MainActor [weak self] in self?.finish(error: .cancelled) }
    }
  }

  func accept(_ call: LiveWire.Call) -> Bool {
    guard !closed, !client, let waiting = pending, call.ticket == ticket,
      !call.instruction.isEmpty
    else { return false }
    deadline?.cancel()
    pending = nil
    ticket = nil
    request = call.id
    waiting.resume(returning: call.instruction)
    return true
  }

  // Stream brief non-sensitive status updates to GPT-Live while client delegation
  // is running, without terminating the active delegation turn.
  // Gemini Duplex closes the tool call on its first function_result, so skip mid-task sends there.
  func commentary(_ text: String) {
    guard client, model == .openAI, !closed, let id = request else { return }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.utf16.count <= 200, !Sharing.sensitive(trimmed) else { return }
    respond(id, ["status": "progress", "message": trimmed])
  }

  func finish(verified: Bool = false, message: String? = nil, error: Stop? = nil) {
    guard !closed else { return }
    closed = true
    deadline?.cancel()
    pending?.resume(throwing: error ?? Stop.cancelled)
    pending = nil
    if let id = request {
      var output: Payload = ["status": error != nil ? "stopped" : verified ? "verified" : "reply"]
      if let error { output["reason"] = error.rawValue }
      if let message, !Sharing.sensitive(message) { output["message"] = message }
      respond(id, output)
    }
    request = nil
  }
}

// Decide when background front-window capture should run during a live video
// session. Keep streaming continuously while a task is executing (avoiding a
// blind window), only deferring briefly when a task step just pushed a fresh
// privacy-checked frame.
struct LiveCapturePacing: Equatable {
  enum Decision: Equatable {
    case capture(nextInterval: Duration)
    case deferBriefly(Duration)
  }

  static let idleInterval: Duration = .milliseconds(500)
  static let activeTaskInterval: Duration = .milliseconds(600)
  static let freshFrameWindow: Duration = .milliseconds(400)
  static let deferStep: Duration = .milliseconds(200)

  static func next(
    taskRunning: Bool,
    lastFrameSentAt: ContinuousClock.Instant?,
    now: ContinuousClock.Instant = .now
  ) -> Decision {
    if taskRunning, let lastFrameSentAt, now - lastFrameSentAt < freshFrameWindow {
      return .deferBriefly(deferStep)
    }
    return .capture(nextInterval: taskRunning ? activeTaskInterval : idleInterval)
  }
}

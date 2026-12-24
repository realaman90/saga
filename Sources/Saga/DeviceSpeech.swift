import AVFoundation
import Foundation
import Speech

// The speech engine is selected once, before the microphone opens. Never
// change transcription providers mid-session. No cloud fallback for Mac speech.
enum VoiceSource: String {
  case device
  case unavailable

  /// The language this Mac turns into words. It can be another one than Saga's screens are in.
  @MainActor static let tongue =
    DeviceSpeech.makeRecognizer()?.locale.language.languageCode?.identifier
  @MainActor static let current: Self = tongue == nil ? .unavailable : .device

  var label: String {
    switch self {
    case .device: return translated("Start listening. This Mac transcribes on device.")
    case .unavailable: return translated("On-device transcription is unavailable. Type a request instead.")
    }
  }
}

/// When some words were said, on the Mac's own clock.
struct SpokenSpan: Equatable, Sendable {
  let from: TimeInterval
  let to: TimeInterval
}

/// Turns "so many seconds into the sound" into a time. Sound can arrive late but never early, so
/// the smallest delay so far gives the earliest moment something can have been said, and its own
/// arrival gives the latest. When a piece of sound went missing those two are far apart, and the
/// answer covers all of it.
struct SoundLine {
  private var length: TimeInterval = 0
  private var began = TimeInterval.infinity
  private var pieces = [(end: TimeInterval, arrived: TimeInterval)]()
  private var forgotten: TimeInterval = 0
  mutating func add(_ seconds: TimeInterval, now: TimeInterval = ProcessInfo.processInfo.systemUptime)
  {
    length += seconds
    began = min(began, now - length)
    pieces.append((length, now))
    guard pieces.count > 8_000 else { return }
    forgotten = pieces[3_999].end
    pieces.removeFirst(4_000)
  }
  /// Nil when the times cannot be right.
  func span(from: TimeInterval, to: TimeInterval) -> SpokenSpan? {
    guard began.isFinite, from >= forgotten, to > from, to <= length + 0.5, let last = pieces.last
    else { return nil }
    let piece = pieces.first { $0.end >= to } ?? last
    return SpokenSpan(from: began + from, to: max(began + to, piece.arrived))
  }
}

/// A sentence from the microphone together with its time, so the two cannot be mixed up.
struct SpokenWords: Equatable, Sendable {
  let text: String
  let span: SpokenSpan?
}

/// Remembers when a request got its first sound. The recogniser counts from there.
private final class SpokenClock: @unchecked Sendable {
  private let lock = NSLock()
  private var line = SoundLine()
  func tick(_ seconds: TimeInterval) {
    lock.lock()
    defer { lock.unlock() }
    line.add(seconds)
  }
  func span(_ result: SFTranscription?) -> SpokenSpan? {
    lock.lock()
    defer { lock.unlock() }
    guard let first = result?.segments.first, let last = result?.segments.last else { return nil }
    return line.span(from: first.timestamp, to: last.timestamp + last.duration)
  }
}

/// Tells a pause from the end of a sentence. The Mac sometimes takes a second to write down new
/// words, and the person is still talking then.
struct SpeechPause {
  /// How long it has to be quiet before a sentence is over.
  static let quiet: TimeInterval = 0.6
  /// The longest wait for new words. Music in the room must not hold a request back.
  static let longest: TimeInterval = 2.6
  private var voiceAt: TimeInterval = -.infinity
  private var loudest: Float = 0

  /// Steady noise is much softer than the voice near the Mac, so it doesn't count.
  mutating func hear(_ level: Float, seconds: TimeInterval, at now: TimeInterval) {
    loudest = max(level, loudest * Float(pow(0.5, seconds / 3)))
    if level > max(0.009, loudest * 0.15) { voiceAt = now }
  }
  /// How much longer to wait, or nil when the sentence is over.
  func left(sinceWords words: TimeInterval, now: TimeInterval) -> TimeInterval? {
    let more = min(voiceAt + Self.quiet, words + Self.longest) - now
    return more > 0.01 ? more : nil
  }
}

// Audio engine callbacks can continue briefly after Stop. Only write into the
// request for this turn. Only final text leaves the recognizer.
private final class SpeechFeed: @unchecked Sendable {
  private let lock = NSLock()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var clock: SpokenClock?

  private var lastSound: TimeInterval = -.infinity
  private var pause = SpeechPause()

  func left(sinceWords words: TimeInterval) -> TimeInterval? {
    lock.lock()
    defer { lock.unlock() }
    return pause.left(sinceWords: words, now: ProcessInfo.processInfo.systemUptime)
  }

  @discardableResult
  func accept(
    _ next: SFSpeechAudioBufferRecognitionRequest?, clock: SpokenClock? = nil,
    onlyWhenQuiet: Bool = false
  ) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    if onlyWhenQuiet && ProcessInfo.processInfo.systemUptime - lastSound < 0.9 { return false }
    request = next
    self.clock = clock
    return true
  }

  func append(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    defer { lock.unlock() }
    // Keep an idle request current without cutting off a word that the
    // recognizer has not yet reported. Leave unfamiliar formats alone.
    let now = ProcessInfo.processInfo.systemUptime
    let seconds = Double(buffer.frameLength) / buffer.format.sampleRate
    var level: Float = 0
    if let first = buffer.floatChannelData?[0] {
      for index in stride(from: 0, to: Int(buffer.frameLength) * buffer.stride, by: 4 * buffer.stride) {
        level = max(level, abs(first[index]))
      }
      pause.hear(level, seconds: seconds, at: now)
    }
    if level > 0.009 || buffer.floatChannelData == nil || buffer.format.channelCount != 1 {
      lastSound = now
    }
    request?.append(buffer)
    clock?.tick(seconds)
  }
}

struct SpeechTurn {
  private(set) var version = 0
  private(set) var revision = 0
  private(set) var finishing = false
  private var heard = false
  mutating func begin() -> Int {
    version += 1
    revision = 0
    heard = false
    finishing = false
    return version
  }
  mutating func update(_ text: String, version current: Int) -> Int? {
    guard version == current, !finishing, !text.isEmpty else { return nil }
    revision += 1
    heard = true
    return revision
  }
  mutating func end(version current: Int, after serial: Int) -> Bool {
    guard version == current, !finishing, revision == serial, heard else { return false }
    finishing = true
    return true
  }
  mutating func final(_ raw: String, version current: Int) -> String? {
    guard current == version else { return nil }
    _ = begin()
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, text.utf8.count <= 6000, text.count <= 1500,
      text.rangeOfCharacter(from: .controlCharacters) == nil
    else { return nil }
    return text
  }
}

/// The Mac's own speech recognition can stop at any moment, for example when memory runs out. It
/// starts again by itself. Only when that keeps failing is the microphone switched off.
struct SpeechRescue {
  static let waits: [TimeInterval] = [0.2, 0.5, 1, 2, 4]
  private var tries = 0
  /// How long to wait before the next try, or nil when it is no use.
  mutating func next() -> TimeInterval? {
    guard tries < Self.waits.count else { return nil }
    defer { tries += 1 }
    return Self.waits[tries]
  }
  mutating func worked() { tries = 0 }
}

enum MacMemory {
  /// macOS says that it is running out, and closes what it can.
  static var tight: Bool {
    var level: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 && level >= 2
  }
}

@MainActor
final class DeviceSpeech {
  private var recognizer: SFSpeechRecognizer
  private var rescue = SpeechRescue()
  private var began: TimeInterval = 0
  private var ending = false
  /// Everything that was said before the key was let go is written down.
  var ended: Bool { closed }
  var missed: (String) -> Void = { _ in }
  var unclear: () -> Void = {}
  private var task: SFSpeechRecognitionTask?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var following: SFSpeechAudioBufferRecognitionRequest?
  private var followingClock: SpokenClock?
  /// The words that are being sent, and when they were said. Only there during `send`, so they can
  /// never be taken for the time of another sentence.
  private(set) var lastSpoken: SpokenWords?
  private var turn = SpeechTurn()
  private var endpoint: Task<Void, Never>?
  private var deadline: Task<Void, Never>?
  private var closed = false
  private let feed = SpeechFeed()
  private let send: (String) -> Void
  private let failed: () -> Void

  static func makeRecognizer() -> SFSpeechRecognizer? {
    for name in [Locale.current.identifier] + Locale.preferredLanguages {
      if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: name)),
        recognizer.supportsOnDeviceRecognition
      {
        return recognizer
      }
    }
    return nil
  }

  /// One chosen language, for hearing somebody else. Never falls back to another one.
  static func makeRecognizer(for language: Locale) -> SFSpeechRecognizer? {
    SFSpeechRecognizer(locale: language).flatMap { $0.supportsOnDeviceRecognition ? $0 : nil }
  }

  init?(send: @escaping (String) -> Void, failed: @escaping () -> Void) {
    guard let recognizer = Self.makeRecognizer() else { return nil }
    self.recognizer = recognizer
    self.send = send
    self.failed = failed
  }

  func start() -> @Sendable (AVAudioPCMBuffer) -> Void {
    listen()
    return { [feed] buffer in feed.append(buffer) }
  }

  private func makeRequest() -> SFSpeechAudioBufferRecognitionRequest {
    let next = SFSpeechAudioBufferRecognitionRequest()
    next.requiresOnDeviceRecognition = true
    next.shouldReportPartialResults = true
    return next
  }

  var vocabulary: () -> [String] = { [] }
  /// The next sentence has already begun.
  var stillTalking: Bool { !closed && turn.revision > 0 }

  func updateVocabulary() {
    guard !closed, turn.revision == 0, !turn.finishing, let request,
      request.contextualStrings != vocabulary() else { return }
    // macOS snapshots contextualStrings when it starts recognition.
    listen(onlyWhenQuiet: true)
  }

  private func listen(onlyWhenQuiet: Bool = false) {
    guard !closed else { return }
    guard SFSpeechRecognizer.authorizationStatus() == .authorized,
      recognizer.supportsOnDeviceRecognition
    else {
      fail()
      return
    }
    guard recognizer.isAvailable else {
      hiccup()
      return
    }
    began = ProcessInfo.processInfo.systemUptime
    let next = following ?? makeRequest()
    let clock = followingClock ?? SpokenClock()
    next.contextualStrings = vocabulary()
    guard feed.accept(next, clock: clock, onlyWhenQuiet: onlyWhenQuiet) else { return }
    let version = turn.begin()
    endpoint?.cancel()
    deadline?.cancel()
    following = nil
    followingClock = nil
    task?.cancel()
    request = next
    task = recognizer.recognitionTask(with: next) { [weak self] result, error in
      let text = result?.bestTranscription.formattedString ?? ""
      let final = result?.isFinal == true
      let hasError = error != nil
      let spoken = final ? clock.span(result?.bestTranscription) : nil
      Task { @MainActor in
        self?.receive(text, final: final, error: hasError, version: version, spoken: spoken)
      }
    }
    // Renew an idle request before the operating system ends it. The outer
    // session timer still bounds microphone use, even after renewal.
    deadline = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 50_000_000_000)
      guard !Task.isCancelled, let self, self.turn.version == version else { return }
      if self.turn.revision == 0 {
        self.listen()
      } else {
        self.finish(version: version, serial: self.turn.revision)
      }
    }
  }

  private func receive(
    _ text: String, final: Bool, error: Bool, version: Int, spoken: SpokenSpan?
  ) {
    guard !closed, version == turn.version else { return }
    if error {
      ending ? wrapped(lost: turn.revision > 0) : hiccup()
      return
    }
    if final {
      let words = turn.revision > 0
      if let value = turn.final(text, version: version) {
        lastSpoken = SpokenWords(text: value, span: spoken)
        send(value)
        lastSpoken = nil
        rescue.worked()
      } else if words || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        // There were words a moment ago, and they never became final.
        missed(translated("I missed that. Say it again?"))
      }
      guard !closed else { return }
      if ending, following == nil {
        close()
        return
      }
      listen()
      if ending { wrapUp() }
    } else if let serial = turn.update(text, version: version), !ending {
      endpoint?.cancel()
      let words = ProcessInfo.processInfo.systemUptime
      endpoint = Task { [weak self] in
        var wait: TimeInterval? = 1.1
        while let more = wait {
          try? await Task.sleep(for: .seconds(more))
          guard !Task.isCancelled, let self else { return }
          wait = self.feed.left(sinceWords: words)
        }
        self?.finish(version: version, serial: serial)
      }
    }
  }

  private func finish(version: Int, serial: Int) {
    guard !closed, turn.end(version: version, after: serial) else { return }
    // Continue capturing into the next local request while Apple
    // finalizes this one. Only one recognition task runs at a time.
    let next = makeRequest()
    let clock = SpokenClock()
    following = next
    followingClock = clock
    feed.accept(next, clock: clock)
    request?.endAudio()
    // Never dispatch an unfinished hypothesis if the recognizer times out.
    deadline?.cancel()
    deadline = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 4_000_000_000)
      guard !Task.isCancelled, let self, self.turn.version == version else { return }
      self.ending ? self.wrapped(lost: true) : self.hiccup()
    }
  }

  /// The key was let go. The last words are still written down.
  func end() {
    guard !closed, !ending else { return }
    ending = true
    // A sentence is being finished right now, and the next one may already have begun. Or
    // recognition is just starting again, and still has to hear what was said meanwhile.
    if !turn.finishing { wrapUp() }
  }

  private func wrapUp() {
    // Without a request it is still starting again. It comes back here after that.
    guard !closed, request != nil else { return }
    endpoint?.cancel()
    request?.endAudio()
    let version = turn.version
    deadline?.cancel()
    deadline = Task { [weak self] in
      // Nothing was said, or it takes a little longer.
      try? await Task.sleep(for: .milliseconds(1500))
      guard !Task.isCancelled, let self, self.turn.version == version else { return }
      if self.turn.revision > 0 { try? await Task.sleep(for: .milliseconds(2500)) }
      guard !Task.isCancelled, self.turn.version == version else { return }
      // No words and no answer either. So nobody knows whether something was said.
      if self.turn.revision == 0 { self.unclear() }
      self.wrapped(lost: self.turn.revision > 0)
    }
  }

  private func wrapped(lost: Bool) {
    guard !closed else { return }
    close()
    if lost { missed(translated("I missed that. Say it again?")) }
  }

  /// Recognition stopped. What is said from now on waits for the next one.
  private func hiccup() {
    guard !closed else { return }
    if began > 0, ProcessInfo.processInfo.systemUptime - began >= 10 { rescue.worked() }
    began = 0
    guard let wait = rescue.next() else {
      fail()
      return
    }
    let lost = turn.revision > 0
    let version = turn.begin()
    endpoint?.cancel()
    task?.cancel()
    task = nil
    request = nil
    // The next sentence may already have begun while this one was being finished.
    if following == nil {
      let next = makeRequest()
      let clock = SpokenClock()
      following = next
      followingClock = clock
      feed.accept(next, clock: clock)
    }
    if lost { missed(translated("I missed that. Say it again?")) }
    deadline?.cancel()
    deadline = Task { [weak self] in
      try? await Task.sleep(for: .seconds(wait))
      guard !Task.isCancelled, let self, !self.closed, self.turn.version == version else { return }
      if let fresh = Self.makeRecognizer() { self.recognizer = fresh }
      self.listen()
      if self.ending { self.wrapUp() }
    }
  }

  private func fail() {
    guard !closed else { return }
    if ending {
      // What was said meanwhile never got written down.
      wrapped(lost: true)
      return
    }
    close()
    failed()
  }

  func close() {
    guard !closed else { return }
    closed = true
    _ = turn.begin()
    feed.accept(nil)
    endpoint?.cancel()
    deadline?.cancel()
    task?.cancel()
    task = nil
    following = nil
    followingClock = nil
    request = nil
  }
}

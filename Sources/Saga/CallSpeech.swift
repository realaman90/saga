import AVFoundation
import Foundation
import Speech

// Turns a call's sound into words to read. Every recogniser here takes `CallSound` and gives back
// `CallWords`, so none of them can be mixed up with the microphone's.

/// A language somebody on a call speaks.
struct CallLanguage: Hashable, Sendable, Identifiable {
  let id: String

  init(_ identifier: String) { id = Locale(identifier: identifier).identifier(.bcp47) }

  var locale: Locale { Locale(identifier: id) }
  var code: String { locale.language.languageCode?.identifier ?? id }
  var name: String { Locale(identifier: "en").localizedString(forLanguageCode: code) ?? id }
  /// `name` is English, because a model reads it. This is for the person.
  var shown: String {
    Locale(identifier: SagaLanguage.code).localizedString(forLanguageCode: code) ?? name
  }

  static var mine: CallLanguage {
    CallLanguage(Locale.preferredLanguages.first ?? Locale.current.identifier)
  }

  /// "French" becomes French as spoken in France, or as spoken here when that is on the list.
  static func best(_ code: String, in list: [CallLanguage], region: Locale.Region? = nil)
    -> CallLanguage?
  {
    let same = list.filter { $0.code == code }
    let here = region ?? Locale.current.region
    let home = Locale(identifier: Locale.Language(identifier: code).maximalIdentifier).region
    return same.first { $0.locale.region == here } ?? same.first { $0.locale.region == home }
      ?? same.first
  }

  enum Readiness: Equatable { case ready, needsDownload, unsupported }

  @MainActor static func onThisMac() async -> [CallLanguage] {
    var all = Set<CallLanguage>()
    if #available(macOS 26, *) {
      if SpeechTranscriber.isAvailable {
        all.formUnion(await SpeechTranscriber.supportedLocales.map { CallLanguage($0.identifier) })
      }
      all.formUnion(await DictationTranscriber.supportedLocales.map { CallLanguage($0.identifier) })
    } else {
      all.formUnion(
        SFSpeechRecognizer.supportedLocales().filter {
          DeviceSpeech.makeRecognizer(for: $0) != nil
        }.map { CallLanguage($0.identifier) })
    }
    return all.filter { $0.code != "mul" }.sorted { ($0.name, $0.id) < ($1.name, $1.id) }
  }

  @MainActor func readiness() async -> Readiness {
    if #available(macOS 26, *) { return await LiveTranscriber.readiness(self) }
    return DeviceSpeech.makeRecognizer(for: locale) == nil ? .unsupported : .ready
  }

  /// Only after the person pressed a button that says so.
  @MainActor func download() async throws {
    if #available(macOS 26, *) { try await LiveTranscriber.download(self) }
  }
}

struct CallListenerEvents {
  let words: @MainActor (CallWords, _ final: Bool) -> Void
  /// Some speech was skipped. Captions show "…" and carry on.
  let gap: @MainActor () -> Void
  let failed: @MainActor (CallEnding) -> Void
}

@MainActor protocol CallListener: AnyObject {
  func hear(_ sound: CallSound)
  func close()
}

enum CallHearing: Equatable { case thisMac, provider }

enum CallListening {
  /// Speech without a pause is cut here, so a caption never waits longer than this.
  static let longest: TimeInterval = 12

  @MainActor static func make(
    _ language: CallLanguage, _ hearing: CallHearing, settings: Preferences,
    events: CallListenerEvents
  ) async throws -> CallListener {
    if hearing == .provider { return try CloudCallSpeech(settings: settings, events: events) }
    if #available(macOS 26, *) { return try await LiveTranscriber(language, events: events) }
    return try await OlderTranscriber(language, events: events)
  }
}

/// Changes the sound to what a recogniser wants.
private struct Resampler {
  let source: AVAudioFormat
  let target: AVAudioFormat
  private let converter: AVAudioConverter

  init(to target: AVAudioFormat) throws {
    source = try LivePCM.inputFormat()
    self.target = target
    guard let converter = AVAudioConverter(from: source, to: target) else { throw Stop.unreadable }
    self.converter = converter
  }

  func callAsFunction(_ sound: CallSound) -> AVAudioPCMBuffer? {
    let count = AVAudioFrameCount(sound.samplesForCaptions.count)
    let room = AVAudioFrameCount(Double(count) * target.sampleRate / source.sampleRate) + 128
    guard count > 0, let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: count),
      let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: room)
    else { return nil }
    input.frameLength = count
    sound.samplesForCaptions.withUnsafeBufferPointer {
      input.int16ChannelData?.pointee.update(from: $0.baseAddress!, count: $0.count)
    }
    var given = false
    var problem: NSError?
    let result = converter.convert(to: output, error: &problem) { _, status in
      status.pointee = given ? .noDataNow : .haveData
      defer { given = true }
      return given ? nil : input
    }
    return result == .error || output.frameLength == 0 ? nil : output
  }
}

// MARK: - macOS 26 and later

/// Apple's recogniser for long speech. It runs on this Mac and shows words while they are said.
@available(macOS 26, *)
@MainActor final class LiveTranscriber: CallListener {
  private enum Engine {
    case speech(SpeechTranscriber), dictation(DictationTranscriber)
    var module: any SpeechModule {
      switch self {
      case .speech(let m): return m
      case .dictation(let m): return m
      }
    }
  }

  private let analyzer: SpeechAnalyzer
  private let input: AsyncStream<AnalyzerInput>.Continuation
  private let resample: Resampler
  private let events: CallListenerEvents
  private var reader: Task<Void, Never>?
  private var closed = false
  private var openSince: TimeInterval?
  private var cutting = false

  /// Better for conversation first. The dictation one knows more languages, Swedish among them.
  private static func engine(_ language: CallLanguage) async -> (Engine, Locale)? {
    if SpeechTranscriber.isAvailable,
      let found = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale)
    {
      let module = SpeechTranscriber(
        locale: found, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
        attributeOptions: [])
      return (.speech(module), found)
    }
    if let found = await DictationTranscriber.supportedLocale(equivalentTo: language.locale) {
      return (.dictation(DictationTranscriber(locale: found, preset: .progressiveLongDictation)), found)
    }
    return nil
  }

  /// macOS counts a language as ready for an app only once the app has claimed it. An app can
  /// claim a few at a time, so an old one makes room.
  private static func claim(_ locale: Locale) async throws {
    if (try? await AssetInventory.reserve(locale: locale)) != nil { return }
    for old in await AssetInventory.reservedLocales where old != locale {
      await AssetInventory.release(reservedLocale: old)
      if (try? await AssetInventory.reserve(locale: locale)) != nil { return }
    }
    throw CallEnding.speechFailed
  }

  static func readiness(_ language: CallLanguage) async -> CallLanguage.Readiness {
    guard let (engine, locale) = await engine(language) else { return .unsupported }
    guard (try? await claim(locale)) != nil else { return .unsupported }
    switch await AssetInventory.status(forModules: [engine.module]) {
    case .installed: return .ready
    case .unsupported: return .unsupported
    default: return .needsDownload
    }
  }

  static func download(_ language: CallLanguage) async throws {
    guard let (engine, locale) = await engine(language) else {
      throw CallEnding.noLanguage(language.shown)
    }
    try await claim(locale)
    try await AssetInventory.assetInstallationRequest(supporting: [engine.module])?
      .downloadAndInstall()
  }

  init(_ language: CallLanguage, events: CallListenerEvents) async throws {
    guard let (engine, _) = await Self.engine(language) else {
      throw CallEnding.noLanguage(language.shown)
    }
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine.module])
    else { throw CallEnding.needsLanguage(language.shown) }
    self.events = events
    resample = try Resampler(to: format)
    analyzer = SpeechAnalyzer(modules: [engine.module])
    let (sounds, input) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(600))
    self.input = input
    do { try await analyzer.start(inputSequence: sounds) } catch { throw CallEnding.speechFailed }
    reader = Task { [weak self] in
      do {
        switch engine {
        case .speech(let module):
          for try await part in module.results {
            self?.receive(String(part.text.characters), final: part.isFinal)
          }
        case .dictation(let module):
          for try await part in module.results {
            self?.receive(String(part.text.characters), final: part.isFinal)
          }
        }
      } catch {}
      // The results only end by themselves when something went wrong.
      self?.fail()
    }
  }

  func hear(_ sound: CallSound) {
    guard !closed, let buffer = resample(sound) else { return }
    if case .dropped = input.yield(AnalyzerInput(buffer: buffer)) { events.gap() }
    guard let openSince, !cutting, sound.end - openSince > CallListening.longest else { return }
    cutting = true
    Task { [weak self, analyzer] in
      try? await analyzer.finalize(through: nil)
      self?.cutting = false
    }
  }

  private func receive(_ text: String, final: Bool) {
    guard !closed else { return }
    if final { openSince = nil } else if openSince == nil {
      openSince = ProcessInfo.processInfo.systemUptime
    }
    if let words = CallWords(heard: text) { events.words(words, final) }
  }

  private func fail() {
    guard !closed else { return }
    close()
    events.failed(.speechFailed)
  }

  func close() {
    guard !closed else { return }
    closed = true
    input.finish()
    reader?.cancel()
    Task { [analyzer] in await analyzer.cancelAndFinishNow() }
  }
}

// MARK: - macOS 14 and 15

/// When to end one stretch of speech and start the next, for the older recogniser.
struct CallTurns {
  private(set) var began: TimeInterval?
  private var changed: TimeInterval?
  private var text = ""

  mutating func update(_ next: String, at now: TimeInterval) {
    guard !next.isEmpty, next != text else { return }
    text = next
    changed = now
    if began == nil { began = now }
  }

  func finished(at now: TimeInterval) -> Bool {
    guard let began, let changed else { return false }
    return now - changed >= 0.8 || now - began >= CallListening.longest
  }

  /// What was heard so far. For a caption this is good enough when no final text arrives.
  mutating func take() -> String {
    defer { self = Self() }
    return text
  }
}

/// The recogniser from before macOS 26. It is made for short commands, so it is restarted after
/// every stretch of speech. Not hearing anything is normal on a call and never ends the captions.
@MainActor final class OlderTranscriber: CallListener {
  private let recognizer: SFSpeechRecognizer
  private let events: CallListenerEvents
  private var resample: Resampler?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var turns = CallTurns()
  private var round = 0
  private var started: TimeInterval = 0
  private var closed = false
  private var faults = 0

  init(_ language: CallLanguage, events: CallListenerEvents) async throws {
    guard let recognizer = DeviceSpeech.makeRecognizer(for: language.locale) else {
      throw CallEnding.noLanguage(language.shown)
    }
    var allowed = SFSpeechRecognizer.authorizationStatus()
    if allowed == .notDetermined {
      allowed = await withCheckedContinuation { reply in
        SFSpeechRecognizer.requestAuthorization { reply.resume(returning: $0) }
      }
    }
    guard allowed == .authorized else { throw CallEnding.needsSpeechAccess }
    self.recognizer = recognizer
    self.events = events
    listen()
  }

  private func listen() {
    guard !closed else { return }
    round += 1
    let mine = round
    let next = SFSpeechAudioBufferRecognitionRequest()
    next.requiresOnDeviceRecognition = true
    next.shouldReportPartialResults = true
    if resample == nil { resample = try? Resampler(to: next.nativeAudioFormat) }
    request = next
    started = ProcessInfo.processInfo.systemUptime
    task = recognizer.recognitionTask(with: next) { [weak self] result, error in
      let text = result?.bestTranscription.formattedString ?? ""
      let failed = error != nil
      Task { @MainActor in self?.receive(text, failed: failed, round: mine) }
    }
  }

  func hear(_ sound: CallSound) {
    guard !closed, let buffer = resample?(sound) else { return }
    request?.append(buffer)
    let now = ProcessInfo.processInfo.systemUptime
    // An idle request is renewed before macOS ends it by itself.
    if turns.finished(at: now) || (turns.began == nil && now - started > 45) { finish() }
  }

  private func receive(_ text: String, failed: Bool, round mine: Int) {
    guard !closed, mine == round else { return }
    if failed {
      let quick = ProcessInfo.processInfo.systemUptime - started < 1
      faults = quick ? faults + 1 : 0
      guard faults < 5 else {
        close()
        events.failed(.speechFailed)
        return
      }
      finish()
      return
    }
    turns.update(text, at: ProcessInfo.processInfo.systemUptime)
    if let words = CallWords(heard: text) { events.words(words, false) }
  }

  private func finish() {
    let words = CallWords(heard: turns.take())
    request?.endAudio()
    task?.cancel()
    if let words {
      faults = 0
      events.words(words, true)
    }
    listen()
  }

  func close() {
    guard !closed else { return }
    closed = true
    round += 1
    request?.endAudio()
    task?.cancel()
    task = nil
    request = nil
    turns = CallTurns()
  }
}

// MARK: - The person's own speech provider

/// Used only after a separate yes, because it sends other people's voices. It hears whole clips, so
/// words appear at each pause. A slow connection drops old clips and never ends the captions.
@MainActor final class CloudCallSpeech: CallListener {
  static let mostFaults = 6
  private let session: SpeechSession
  private let events: CallListenerEvents
  private var gate = SpeechGate(splitAt: Int(CallListening.longest), level: 120)
  private var queued = [SpeechAudio]()
  private var worker: Task<Void, Never>?
  private var faults = 0
  private var closed = false

  init(settings: Preferences, events: CallListenerEvents, client: Transport = Network()) throws {
    guard let choice = settings.speech else { throw CallEnding.settingsChanged }
    do {
      session = try SpeechSession(settings: settings, selection: choice, client: client, call: true)
    } catch { throw CallEnding.settingsChanged }
    self.events = events
  }

  func hear(_ sound: CallSound) {
    guard !closed, let clip = try? gate.append(sound.samplesForCaptions),
      let audio = try? SpeechAudio(clip)
    else { return }
    if queued.count >= 2 {
      queued.removeFirst()
      events.gap()
    }
    queued.append(audio)
    guard worker == nil else { return }
    worker = Task { [weak self] in await self?.work() }
  }

  private func work() async {
    defer { worker = nil }
    while !queued.isEmpty, !closed, !Task.isCancelled {
      do {
        let text = try await session.recognize(queued.removeFirst())
        guard !closed else { return }
        faults = 0
        if let words = text.flatMap(CallWords.init(heard:)) { events.words(words, true) }
      } catch {
        guard !closed, !Task.isCancelled else { return }
        faults += 1
        switch error as? Stop {
        case .changed, .keyUnavailable, .paymentRequired, .invalidModel, .notConfigured:
          fail(.settingsChanged)
          return
        default:
          guard faults < Self.mostFaults else {
            fail(.speechFailed)
            return
          }
          events.gap()
        }
      }
    }
  }

  private func fail(_ reason: CallEnding) {
    close()
    events.failed(reason)
  }

  func close() {
    guard !closed else { return }
    closed = true
    worker?.cancel()
    queued.removeAll()
    gate = SpeechGate()
    session.close()
  }
}

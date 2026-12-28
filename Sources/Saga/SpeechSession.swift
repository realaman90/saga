import Foundation

// A provider is pinned when the microphone starts. Changing an account,
// provider, model or sharing consent invalidates every pending response.
@MainActor final class SpeechSession {
  private let settings: Preferences
  private var revision: Int
  /// A call can last hours. Changing something else in Settings does not end it, but another key
  /// or another provider does.
  private let call: Bool
  /// "Try it" in Settings: the person listens with somebody before choosing them.
  private let trial: Bool
  private let choice: SpeechSelection
  private let credential: Credential?
  private let client: Transport
  private var closed = false
  private var gate = SpeechGate()
  private var pending: Task<Void, Never>?
  private var queued = [(samples: [Int16], spoken: SpokenSpan?)]()
  /// One sentence that can't be written down doesn't switch the microphone off. Three in a row do.
  private var misses = 0
  static let patience = 3
  var missed: (String) -> Void = { _ in }
  /// Something was heard, and there are no words for it. True when it was too long for a cough or
  /// a key.
  var skipped: (Bool) -> Void = { _ in }
  private var ending = false
  /// Everything that was said before the key was let go is written down.
  var ended: Bool { closed || (ending && pending == nil && queued.isEmpty) }
  private var line = SoundLine()
  private var writing = false
  /// More words are being said, or are still being turned into text.
  var stillTalking: Bool { !closed && (gate.speaking || writing || !queued.isEmpty) }
  /// The words that are being sent, and when they were said. Only there during `send`, so they can
  /// never be taken for the time of another sentence.
  private(set) var lastSpoken: SpokenWords?
  /// Asked before the microphone's sound goes to a provider. During a call somebody else can be in
  /// it. Nil sends everything, as always.
  var mayLeave: ((SpokenSpan?) async -> Bool)?
  init(
    settings: Preferences, selection: SpeechSelection, client: Transport = Network(),
    call: Bool = false, trial: Bool = false, held: Bool = false
  ) throws {
    guard trial || settings.speech == selection else { throw Stop.changed }
    self.call = call
    self.trial = trial
    self.settings = settings
    revision = settings.revision
    // With a key held down, somebody can talk for as long as they like.
    if held { gate = SpeechGate(splitAt: 20) }
    choice = selection
    credential = try selection.provider.map { try settings.credential(for: $0) }
    self.client = client
  }
  func close() {
    closed = true
    gate = SpeechGate()
    pending?.cancel()
    pending = nil
    queued.removeAll()
    client.cancel()
  }
  private func check() throws {
    guard !closed, !Task.isCancelled else { throw Stop.cancelled }
    if call, settings.revision != revision {
      let key = try choice.provider.map { try settings.credential(for: $0).key }
      guard settings.speech == choice, key == credential?.key else { throw Stop.changed }
      revision = settings.revision
    }
    guard settings.revision == revision, trial || settings.speech == choice else {
      throw Stop.changed
    }
  }
  func recognize(_ audio: SpeechAudio) async throws -> String? {
    try check()
    let raw: String
    if choice.provider == .soniox, let credential {
      raw = try await SonioxStream(choice, credential: credential, conversation: call)
        .recognize(audio)
    } else {
      if choice.source == .local {
        // Re-check right before each upload. A previously local tag may now
        // point at an upstream model. Never send a provider key to loopback.
        let current = try await SpeechCatalog.load(
          source: .local, settings: settings, client: client)
        try check()
        guard current.contains(where: { $0.id == choice.model }) else { throw Stop.invalidModel }
      }
      let request = try audio.upload(
        choice, credential: credential, names: call ? [] : InstantWords.shared.names)
      let response = try await client.send(request, hasImage: false)
      guard let text = response["text"] as? String, response.providerSucceeded else {
        throw Stop.model
      }
      raw = text
    }
    try check()
    guard credential.map({ !raw.contains($0.key) }) != false else { throw Stop.model }
    // Some services put every sentence on a line of its own.
    let line = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if line.isEmpty { return nil }
    var turn = SpeechTurn()
    let version = turn.begin()
    guard let text = turn.final(line, version: version) else { throw Stop.model }
    return text
  }
  func push(
    _ samples: [Int16], send: @escaping (String) -> Void, failed: @escaping (String) -> Void
  ) {
    guard !closed, !ending else { return }
    do {
      try check()
      line.add(Double(samples.count) / Double(SpeechGate.rate))
      if let clip = try gate.append(samples) { take(clip, send: send, failed: failed) }
    } catch Stop.timeout {
      missed(translated("That was too long for me. Try it in shorter pieces."))
    } catch {
      failed(errorText(error))
    }
  }

  /// The key was let go. The last words are still written down.
  func end(send: @escaping (String) -> Void, failed: @escaping (String) -> Void) {
    guard !closed, !ending else { return }
    if let clip = gate.finish() { take(clip, send: send, failed: failed) }
    ending = true
  }

  /// Another moment may get it. A key, a model or the money for it does not come back by itself.
  private static func passes(_ reason: Error) -> Bool {
    switch reason as? Stop {
    case .network, .timeout, .rateLimit, .model, .providerRejected, .providerJSON, .providerEnvelope:
      return true
    default: return false
    }
  }

  // Keep listening while the previous clip is being transcribed.
  // Deliver completed sentences in order, never as parallel uploads.
  private func take(
    _ clip: [Int16], send: @escaping (String) -> Void, failed: @escaping (String) -> Void
  ) {
      let rate = Double(SpeechGate.rate)
      let spoken = line.span(
        from: Double(gate.lastClip.lowerBound) / rate, to: Double(gate.lastClip.upperBound) / rate)
      if queued.count >= 2, let last = queued.last {
        // The person is faster than the service. These words join the ones that wait.
        guard last.samples.count + clip.count <= SpeechGate.maxSamples else {
          close()
          failed(translated("Speech recognition fell behind. Start voice again to continue."))
          return
        }
        let both = last.spoken.flatMap { first in spoken.map { SpokenSpan(from: first.from, to: $0.to) } }
        queued[queued.count - 1] = (last.samples + clip, both)
      } else {
        queued.append((clip, spoken))
      }
      guard pending == nil else { return }
      pending = Task { @MainActor [weak self] in
        guard let self, !self.closed else { return }
        defer { self.pending = nil }
        while !self.queued.isEmpty, !self.closed, !Task.isCancelled {
          do {
            let next = self.queued.removeFirst()
            if let mayLeave = self.mayLeave, await !mayLeave(next.spoken) {
              self.skipped(true)
              continue
            }
            self.writing = true
            defer { self.writing = false }
            let heard = try await self.recognize(try SpeechAudio(next.samples))
            self.writing = false
            self.misses = 0
            if let text = heard {
              self.lastSpoken = SpokenWords(text: text, span: next.spoken)
              send(text)
              self.lastSpoken = nil
            } else {
              self.skipped(next.samples.count >= SpeechGate.rate * 2)
            }
          } catch {
            guard !self.closed, !Task.isCancelled else { return }
            self.misses += 1
            if Self.passes(error), self.misses < Self.patience {
              self.missed(translated("I missed that. Say it again?"))
              continue
            }
            self.queued.removeAll()
            failed(self.errorText(error))
            return
          }
        }
      }
  }
  func errorText(_ reason: Error) -> String {
    let source = translated(kept: choice.source.id)
    switch reason as? Stop {
    case .keyUnavailable: return translated("Check the \(source) key in Saga Settings.")
    case .changed, .cancelled: return translated("Settings changed. Start the microphone again.")
    case .invalidModel: return translated("Check the selected speech model for \(source).")
    case .paymentRequired:
      return translated("\(source) declined transcription (402). Check credits and the key’s spending limit, or type instead.")
    case .rateLimit:
      return translated("\(source) rate-limited transcription (429). Wait before trying again or type instead.")
    default: return translated("\(source) couldn’t transcribe that request. Check Speech in Saga Settings.")
    }
  }
}

import AVFoundation
import AppKit
import Foundation
import Speech

@MainActor final class Dictation {
  let engine = AVAudioEngine()
  var started = false, finished = false
  let meter = LevelMeter()
  private var device: DeviceSpeech?
  var vocabulary: () -> [String] = { [] }
  func updateVocabulary() {
    guard !finished, revision == Preferences.shared.revision else { return }
    device?.updateVocabulary()
  }
  private var session: SpeechSession?
  /// The words being handed over right now, with the time they were said.
  var lastSpoken: SpokenWords? { device?.lastSpoken ?? session?.lastSpoken }
  /// The person hasn't finished, or their last words are still being written down.
  var stillTalking: Bool {
    !finished && (session?.stillTalking ?? device?.stillTalking ?? false)
  }
  /// Asked before sound goes to a speech service.
  var mayLeave: ((SpokenSpan?) async -> Bool)?
  private let selection: SpeechSelection?
  private let revision: Int
  /// One sentence with somebody who isn't chosen yet, from Settings.
  private let trial: Bool
  /// Only while a key is held down.
  let held: Bool
  /// A sentence was lost, and the microphone stays on.
  var missed: (String) -> Void = { _ in }
  /// A short sound without words. It can be a cough, or a “no”.
  var unclear: () -> Void = {}
  private var tapped = false
  private var told: (send: (String) -> Void, failed: (String) -> Void)?
  /// Nothing more is coming.
  var ended: Bool { finished || (session?.ended ?? device?.ended ?? true) }
  init(held: Bool = false) {
    selection = Preferences.shared.speech
    revision = Preferences.shared.revision
    trial = false
    self.held = held
  }
  init(trying selection: SpeechSelection?) {
    self.selection = selection
    revision = Preferences.shared.revision
    trial = true
    held = false
  }

  func requestAccess(_ reply: @escaping @MainActor (String?) -> Void) {
    guard selection != nil || VoiceSource.current != .unavailable else {
      reply(VoiceSource.current.label)
      return
    }
    Task { @MainActor [weak self] in
      let audio = await AVCaptureDevice.requestAccess(for: .audio)
      guard self?.finished == false else { return }
      guard audio else {
        reply(translated("Allow microphone access in System Settings → Privacy & Security."))
        return
      }
      if self?.selection == nil {
        let status = await withCheckedContinuation { resume in
          SFSpeechRecognizer.requestAuthorization { resume.resume(returning: $0) }
        }
        guard self?.finished == false else { return }
        guard status == .authorized else {
          reply(translated("Allow Speech Recognition in System Settings, or type your request."))
          return
        }
      }
      reply(nil)
    }
  }
  func record(send: @escaping (String) -> Void, failed: @escaping (String) -> Void) throws {
    guard !started && !finished else { return }
    let input = engine.inputNode
    let fmt = input.outputFormat(forBus: 0)
    let convert = try LivePCM.inputConverter(from: fmt)
    let mono = convert.outputFormat
    let meter = self.meter
    guard revision == Preferences.shared.revision else { throw Stop.changed }
    let consume: (@Sendable (AVAudioPCMBuffer) -> Void)?
    let stream: (@Sendable ([Int16]) -> Void)?
    if let selection {
      let active = try SpeechSession(
        settings: .shared, selection: selection, trial: trial, held: held)
      active.missed = { [weak self] in self?.missed($0) }
      // Without the key there is no whole that a part could be missing from.
      if held {
        active.skipped = { [weak self] long in
          long ? self?.missed(translated("I missed part of that. Say it again?")) : self?.unclear()
        }
      }
      if selection.provider != nil { active.mayLeave = mayLeave }
      session = active
      consume = nil
      stream = { [weak active] samples in
        Task { @MainActor in active?.push(samples, send: send, failed: failed) }
      }
    } else {
      guard
        let speech = DeviceSpeech(
          send: send,
          failed: {
            failed(
              MacMemory.tight
                ? translated("Your Mac is running out of memory, so its speech recognition stopped. Close something big, then try again.")
                : translated("Your Mac’s speech recognition stopped. Try again, or type."))
          })
      else { throw Stop.model }
      speech.missed = { [weak self] in self?.missed($0) }
      speech.unclear = { [weak self] in self?.unclear() }
      speech.vocabulary = vocabulary
      device = speech
      consume = speech.start()
      stream = nil
    }
    guard !finished else { throw Stop.model }
    told = (send, failed)
    input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { buffer, _ in
      consume?(buffer)
      guard
        let dest = AVAudioPCMBuffer(
          pcmFormat: mono,
          frameCapacity: AVAudioFrameCount(
            ceil(Double(buffer.frameLength) * 24000 / fmt.sampleRate) + 128))
      else { return }
      var got = false
      var err: NSError?
      let result = convert.convert(to: dest, error: &err) { _, status in
        if got {
          status.pointee = .noDataNow
          return nil
        }
        got = true
        status.pointee = .haveData
        return buffer
      }
      if result != .error, dest.frameLength > 0, let raw = dest.int16ChannelData {
        let samples = UnsafeBufferPointer(start: raw.pointee, count: Int(dest.frameLength))
        meter.push(samples)
        stream?(Array(samples))
      }
    }
    started = true
    tapped = true
    engine.prepare()
    try engine.start()
  }
  /// The key was let go. People often do that on their last syllable, so listen a moment longer.
  func end() async {
    try? await Task.sleep(for: .milliseconds(180))
    guard !finished else { return }
    if tapped {
      tapped = false
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
      // The last sound is still on its way.
      try? await Task.sleep(for: .milliseconds(60))
      guard !finished else { return }
    }
    if let told { session?.end(send: told.send, failed: told.failed) }
    device?.end()
  }
  func finish() {
    if finished { return }
    finished = true
    session?.close()
    session = nil
    device?.close()
    device = nil
    told = nil
    missed = { _ in }
    unclear = {}
    if tapped {
      tapped = false
      engine.inputNode.removeTap(onBus: 0)
      engine.stop()
    }
  }
  func close() { finish() }
}

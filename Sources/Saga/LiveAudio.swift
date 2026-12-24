import AVFoundation
import CoreAudio
import Foundation

// GPT-Live voice-only sessions exchange signed little-endian 24 kHz mono
// samples continuously. No WAV headers, files, local speech gate or transcript
// recognizer are involved. Both Mac architectures use little-endian Int16.
enum LivePCM {
  static let rate = 24_000
  static func inputFormat() throws -> AVAudioFormat {
    guard
      let format = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: Double(rate), channels: 1, interleaved: true)
    else { throw Stop.unreadable }
    return format
  }

  static func inputConverter(from source: AVAudioFormat) throws -> AVAudioConverter {
    guard source.sampleRate > 0, source.channelCount > 0,
      let converter = AVAudioConverter(from: source, to: try inputFormat())
    else { throw Stop.unreadable }
    // Discrete mic inputs have no standard downmix. Core Audio can return
    // valid-length, entirely silent buffers for them. Take the primary
    // channel without mixing in other inputs on a multi-device interface.
    if source.channelCount > 1, source.channelLayout?.layoutTag != kAudioChannelLayoutTag_Stereo {
      converter.channelMap = [0]
    }
    return converter
  }

  static func convert(_ buffer: AVAudioPCMBuffer, using converter: AVAudioConverter) throws -> Data
  {
    let source = converter.inputFormat
    // Audio taps can omit the device's channel labels. Match the PCM
    // layout that the converter consumes, including its interleaving.
    guard buffer.format.sampleRate == source.sampleRate,
      buffer.format.channelCount == source.channelCount,
      buffer.format.commonFormat == source.commonFormat,
      buffer.format.isInterleaved == source.isInterleaved,
      source.sampleRate > 0, source.channelCount > 0,
      Double(buffer.frameLength) <= source.sampleRate,
      converter.outputFormat == (try inputFormat()),
      let output = AVAudioPCMBuffer(
        pcmFormat: converter.outputFormat,
        frameCapacity:
          AVAudioFrameCount(
            ceil(Double(buffer.frameLength) * Double(rate) / source.sampleRate) + 128))
    else { throw Stop.unreadable }
    if buffer.frameLength == 0 { return Data() }
    var supplied = false
    var error: NSError?
    let result = converter.convert(to: output, error: &error) { _, flag in
      if supplied {
        flag.pointee = .noDataNow
        return nil
      }
      flag.pointee = .haveData
      supplied = true
      return buffer
    }
    guard result != .error, error == nil, let samples = output.int16ChannelData?.pointee
    else { throw Stop.unreadable }
    return Data(bytes: samples, count: Int(output.frameLength) * MemoryLayout<Int16>.size)
  }

  static func playback(_ pcm: Data) throws -> AVAudioPCMBuffer {
    guard !pcm.isEmpty, pcm.count.isMultiple(of: 2), pcm.count <= rate * 2 * 6,
      let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1),
      let buffer = AVAudioPCMBuffer(
        pcmFormat: format, frameCapacity: AVAudioFrameCount(pcm.count / 2)),
      let samples = buffer.floatChannelData?.pointee
    else { throw Stop.providerEnvelope }
    buffer.frameLength = buffer.frameCapacity
    pcm.withUnsafeBytes { bytes in
      for index in 0..<Int(buffer.frameLength) {
        let value = bytes.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)
        samples[index] = Float(value) / 32768
      }
    }
    return buffer
  }
}

// Without active system echo cancellation, take turns. Preserve
// the sample clock with silence through playback and its acoustic tail.
struct LiveAudioGate {
  let echoCancelled: Bool
  private var quietUntil: ContinuousClock.Instant?
  private(set) var voicedBuffers = 0
  init(echoCancelled: Bool) { self.echoCancelled = echoCancelled }
  // The provider may keep sending silence while the user is speaking.
  // A nonempty playback queue alone must never mute the microphone.
  static func audible(_ pcm: Data) -> Bool {
    guard !pcm.isEmpty, pcm.count.isMultiple(of: 2) else { return false }
    return pcm.withUnsafeBytes { bytes in
      // Check short windows so a leading or trailing pause doesn't hide
      // speech. Ignore digital silence and sub-audible padding.
      var energy: Int64 = 0
      var frames = 0
      for i in stride(from: 0, to: bytes.count, by: 2) {
        let value = Int64(bytes.loadUnaligned(fromByteOffset: i, as: Int16.self))
        energy += value * value
        frames += 1
        if frames == LivePCM.rate / 100 || i + 2 == bytes.count {
          if energy >= Int64(frames) * 64 * 64 { return true }
          frames = 0
          energy = 0
        }
      }
      return false
    }
  }
  mutating func scheduled(_ pcm: Data) -> Bool {
    guard Self.audible(pcm) else { return false }
    voicedBuffers += 1
    return true
  }
  mutating func completed(audible: Bool, at now: ContinuousClock.Instant = .now) {
    guard audible, voicedBuffers > 0 else { return }
    voicedBuffers -= 1
    if voicedBuffers == 0 { quietUntil = now.advanced(by: .milliseconds(350)) }
  }
  mutating func interrupted(at now: ContinuousClock.Instant = .now) {
    if voicedBuffers > 0 { quietUntil = now.advanced(by: .milliseconds(350)) }
    voicedBuffers = 0
  }
  func holdingInput(at now: ContinuousClock.Instant = .now) -> Bool {
    !echoCancelled && (voicedBuffers > 0 || quietUntil.map({ now < $0 }) == true)
  }
  func input(_ data: Data, at now: ContinuousClock.Instant = .now) -> Data {
    holdingInput(at: now) ? Data(count: data.count) : data
  }
}

// macOS can post a configuration notification for the
// new engine during startup, even when neither default device has changed.
struct LiveAudioRoute: Equatable {
  let input: AudioDeviceID
  let output: AudioDeviceID

  static func current() -> Self? {
    func device(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
      var value = AudioDeviceID(kAudioObjectUnknown)
      var size = UInt32(MemoryLayout.size(ofValue: value))
      var property = AudioObjectPropertyAddress(
        mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
      guard AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &value) == noErr,
        value != kAudioObjectUnknown else { return nil }
      return value
    }
    guard let input = device(kAudioHardwarePropertyDefaultInputDevice),
      let output = device(kAudioHardwarePropertyDefaultOutputDevice) else { return nil }
    return Self(input: input, output: output)
  }

  func stable(_ current: Self?, started: Duration, running: Bool) -> Bool {
    running && current == self && started < .seconds(1)
  }
}

// Created only after microphone consent and session.started. Stop
// invalidates pending buffer deliveries, including a failed engine's tap.
@MainActor final class LiveAudio {
  private var engine: AVAudioEngine?
  private var player: AVAudioPlayerNode?
  private var playbackID = 0
  private var queued = 0
  private var gate = LiveAudioGate(echoCancelled: true)
  var speaking: Bool { gate.holdingInput() }
  private var generation = 0
  private var routeObserver: NSObjectProtocol?

  func start(
    send: @escaping @MainActor (Data) -> Void,
    failure: @escaping @MainActor () -> Void
  ) throws {
    guard engine == nil else { throw Stop.changed }
    // Keep the Mac's existing device format. Forcing voice processing
    // can replace both devices, fail initialization, and then stop a
    // freshly created replacement engine when the route settles.
    let engine = AVAudioEngine()
    let input = engine.inputNode
    gate = LiveAudioGate(echoCancelled: input.isVoiceProcessingEnabled)
    let token = generation
    let source = input.outputFormat(forBus: 0)
    let converter = try LivePCM.inputConverter(from: source)
    guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(LivePCM.rate), channels: 1)
    else { throw Stop.unreadable }
    let player = AVAudioPlayerNode()
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: format)
    self.player = player
    self.engine = engine
    input.installTap(onBus: 0, bufferSize: 1024, format: source) { [weak self] buffer, _ in
      do {
        let data = try LivePCM.convert(buffer, using: converter)
        if !data.isEmpty {
          Task { @MainActor [weak self] in
            guard let self, self.generation == token else { return }
            send(self.gate.input(data))
          }
        }
      } catch {
        Task { @MainActor [weak self] in
          if self?.generation == token { failure() }
        }
      }
    }
    do {
      let route = LiveAudioRoute.current()
      engine.prepare()
      try engine.start()
      player.play()
      let start = ContinuousClock.now
      routeObserver = NotificationCenter.default.addObserver(
        forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
      ) { [weak self] _ in
        Task { @MainActor in
          guard let self, self.generation == token else { return }
          if route?.stable(LiveAudioRoute.current(), started: start.duration(to: .now),
            running: self.engine?.isRunning == true) == true { return }
          failure()
        }
      }
    } catch {
      stop()
      throw error
    }
  }

  func play(_ data: Data) throws {
    guard let player, engine?.isRunning == true else { throw Stop.changed }
    let buffer = try LivePCM.playback(data)
    let count = Int(buffer.frameLength)
    guard queued + count <= LivePCM.rate * 8 else { throw Stop.timeout }
    let audible = gate.scheduled(data)
    if !audible && queued == 0 { return }
    queued += count
    let generation = playbackID
    player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
      Task { @MainActor in
        if let self, self.playbackID == generation {
          self.queued -= count
          self.gate.completed(audible: audible)
        }
      }
    }
    if !player.isPlaying { player.play() }
  }

  func interrupt() {
    guard queued > 0 else { return }
    playbackID += 1
    queued = 0
    gate.interrupted()
    player?.stop()
  }

  func stop() {
    generation += 1
    if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
    routeObserver = nil
    engine?.inputNode.removeTap(onBus: 0)
    interrupt()
    engine?.stop()
    player = nil
    engine = nil
  }
}

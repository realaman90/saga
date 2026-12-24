import AVFoundation
import Foundation

extension NativeChecks {
  static func liveAudioChecks() throws {
    let encoded = Data([0, 128, 255, 255, 0, 0, 255, 127])
    let route = LiveAudioRoute(input: 45, output: 81)
    precondition(route.stable(route, started: .milliseconds(90), running: true))
    precondition(!route.stable(route, started: .seconds(2), running: true))
    precondition(!route.stable(route, started: .milliseconds(1), running: false))
    precondition(!route.stable(nil, started: .milliseconds(1), running: true))
    precondition(!route.stable(.init(input: 44, output: 81), started: .milliseconds(2), running: true))
    precondition(!route.stable(.init(input: 45, output: 82), started: .milliseconds(2), running: true))
    let now = ContinuousClock.now
    let padding = Data(count: 2400)
    var quiet = Data(repeating: 0, count: 2400)
    for i in stride(from: 0, to: quiet.count, by: 2) {quiet[i] = 12}
    precondition(!LiveAudioGate.audible(quiet))
    precondition(!LiveAudioGate.audible(Data()) && !LiveAudioGate.audible(Data([0])))
    precondition(LiveAudioGate.audible(padding + encoded + padding))
    for processed in [false, true] {
      var gate = LiveAudioGate(echoCancelled: processed)
      // Continuous downlink, including a transcript interruption, must
      // not be mistaken for spoken output even over a long stream.
      for n in 0..<650 {
        let clock = now + .milliseconds(50*n)
        let audible = gate.scheduled(n % 2 == 0 ? padding : quiet)
        if n % 17 == 0 { gate.interrupted(at: clock) }
        gate.completed(audible: audible, at: clock)
        precondition(gate.input(encoded, at: clock) == encoded)
      }
      let reply = gate.scheduled(encoded)
      let replyTail = gate.scheduled(encoded)
      let gap = gate.scheduled(quiet)
      precondition(reply && replyTail && !gap && gate.voicedBuffers == 2)
      let during = processed ? encoded : Data(count: encoded.count)
      precondition(gate.input(encoded, at: now) == during)
      gate.completed(audible: reply, at: now)
      precondition(gate.input(encoded, at: now + .seconds(2)) == during)
      gate.completed(audible: replyTail, at: now)
      gate.completed(audible: gap, at: now + .milliseconds(320))
      precondition(gate.input(encoded, at: now + .milliseconds(120)) == during)
      precondition(gate.input(encoded, at: now + .milliseconds(400)) == encoded)
      _ = gate.scheduled(encoded)
      gate.interrupted(at: now)
      precondition(gate.voicedBuffers == 0)
      precondition(gate.input(encoded, at: now + .milliseconds(420)) == encoded)
    }
    let output = try LivePCM.playback(encoded)
    let samples = output.floatChannelData![0]
    precondition(output.format.sampleRate == 24000 && output.format.channelCount == 1)
    precondition(output.frameLength == 4 && samples[0] == -1 && samples[1] < 0 && samples[2] == 0)
    precondition(samples[3] > 0.999 && samples[3] < 1)
    precondition((try? LivePCM.playback(Data())) == nil)
    precondition((try? LivePCM.playback(Data([0]))) == nil)
    precondition((try? LivePCM.playback(Data(repeating: 0, count: 300000))) == nil)

    for (rate, channels) in [(16000, 1), (24000, 1), (44100, 2), (48000, 1), (48000, 2)] {
      let frames = rate / 5
      let format = AVAudioFormat(
        standardFormatWithSampleRate: Double(rate), channels: AVAudioChannelCount(channels))!
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
      buffer.frameLength = buffer.frameCapacity
      for channel in 0..<channels {
        for index in 0..<frames {
          buffer.floatChannelData![channel][index] = Float(
            0.35 * sin(2 * .pi * Double(index) * 440 / Double(rate)))
        }
      }
      let converter = try LivePCM.inputConverter(from: format)
      var data = Data()
      for _ in 0..<5 { data += try LivePCM.convert(buffer, using: converter) }
      precondition((47000...48100).contains(data.count) && data.count.isMultiple(of: 2))
      let converted = try LivePCM.playback(data)
      let tone = UnsafeBufferPointer(
        start: converted.floatChannelData![0], count: Int(converted.frameLength))
      let peak = tone.map(abs).max()!
      precondition(peak > 0.3 && peak < 0.4)
      if rate == 48000 && channels == 1 { try renderLiveReply(converted) }
    }

    // A Mac route can expose more than a stereo pair. Feed 100 ms
    // packets at the cadence seen on-device, without using a microphone.
    for channels: UInt32 in [2, 3, 9] {
      let layout = AVAudioChannelLayout(
        layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)!
      let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
        interleaved: false, channelLayout: layout)
      let converter = try LivePCM.inputConverter(from: format)
      let packet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800)!
      packet.frameLength = packet.frameCapacity
      for channel in 0..<Int(channels) {
        for index in 0..<Int(packet.frameLength) {
          packet.floatChannelData![channel][index] = channel == 0
            ? Float(0.25 * sin(2 * .pi * Double(index) * 440 / 48_000)) : 0
        }
      }
      var stream = Data()
      for _ in 0..<10 {
        let data = try LivePCM.convert(packet, using: converter)
        precondition(LiveAudioGate.audible(data))
        stream += data
      }
      precondition((47_000...48_100).contains(stream.count) && stream.count.isMultiple(of: 2))
      // Secondary inputs on an aggregate device must not be added.
      let other = try LivePCM.inputConverter(from: format)
      for i in 0..<Int(packet.frameLength) {
        packet.floatChannelData![1][i] = packet.floatChannelData![0][i]
        packet.floatChannelData![0][i] = 0
      }
      let silent = try LivePCM.convert(packet, using: other)
      precondition(!silent.isEmpty && !LiveAudioGate.audible(silent))
    }

    let fake = "fixture-" + UUID().uuidString
    let open = try ProviderAPI(.openAI, Credential(fake, for: .openAI))
    let other = try ProviderAPI(.ollama, Credential(fake, for: .ollama))
    let request = try open.liveSocketRequest()
    precondition(request.url?.absoluteString == "wss://api.openai.com/v1/live/sessions")
    precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + fake)
    precondition(
      request.httpBody == nil && !request.httpShouldHandleCookies && request.httpMethod == "GET")
    precondition((try? other.liveSocketRequest()) == nil)

    typealias Message = URLSessionWebSocketTask.Message
    func message(_ payload: Payload) throws -> Message {
      .string(String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self))
    }
    for client in [true, false] {
      var stream = LiveStream()
      let first = try stream.begin(client: client)
      precondition(first["type"] as? String == "session.start")
      let session = first["session"] as! Payload
      let config = session["audio"] as! Payload
      precondition((config["format"] as! Payload)["rate"] as? Int == 24000)
      precondition((config["format"] as! Payload)["type"] as? String == "audio/pcm")
      precondition(
        (session["delegation"] as! Payload)["type"] as? String == (client ? "client" : "responses"))
      precondition((session["instructions"] as! String).contains("Screen sharing is off"))
      let data = try JSONSerialization.data(withJSONObject: first)
      precondition(!String(decoding: data, as: UTF8.self).contains(fake))
      precondition(
        (try? stream.input(encoded)) == nil && (try? stream.begin(client: client)) == nil)
      let voice = try message([
        "type": "session.output_audio.delta", "delta": encoded.base64EncodedString(),
      ])
      guard case .ignore = try stream.receive(voice) else {
        preconditionFailure("Played before ready")
      }
      let start = try message(["type": "session.started"])
      guard case .start = try stream.receive(start) else { preconditionFailure("No startup event") }
      precondition((try? stream.receive(start)) == nil)
      let input = try stream.input(encoded)
      precondition(input["type"] as? String == "session.input_audio.append")
      precondition(input["audio"] as? String == encoded.base64EncodedString())
      precondition((try? stream.input(Data([0]))) == nil)
      guard case .audio(let sound) = try stream.receive(voice), sound == encoded else {
        preconditionFailure("Audio changed")
      }
      let speech = try message(["type": "session.input_transcript.delta", "delta": "Zoom out."])
      guard case .event(let event) = try stream.receive(speech) else {
        preconditionFailure("No transcript")
      }
      var decoder = LiveWire.Decoder(.openAI, client: client)
      precondition(decoder.receive(event) == .words("Zoom out."))
      for bad in ["", "bad base64", "AQ=="] {
        let invalid = try message(["type": "session.output_audio.delta", "delta": bad])
        precondition((try? stream.receive(invalid)) == nil)
      }
      precondition((try? stream.receive(.string("not json"))) == nil)
      precondition((try? stream.receive(.data(Data(repeating: 65, count: 512001)))) == nil)
      let error = try message(["type": "error", "error": ["message": "never displayed"]])
      do {
        _ = try stream.receive(error)
        preconditionFailure("Ignored a rejected startup")
      } catch Stop.providerRejected {}
      precondition(stream.close()?["type"] as? String == "session.close")
      precondition((try? stream.input(encoded)) == nil)
      guard case .ignore = try stream.receive(speech) else {
        preconditionFailure("Late delegation allowed")
      }
      guard case .end = try stream.receive(message(["type": "session.closed"])) else {
        preconditionFailure("No close")
      }
      precondition(stream.close() == nil && stream.state == .closed)
    }
    print(
      "Live audio, eight input formats, stream handshake, malformed events, interruptions and shutdown passed."
    )
  }

  // Use the real Mac mixer and player in offline mode, with no input node
  // or hardware output. Check that returned samples survive resampling.
  private static func renderLiveReply(_ reply: AVAudioPCMBuffer) throws {
    let player = AVAudioPlayerNode()
    let engine = AVAudioEngine()
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: reply.format)
    guard engine.isInManualRenderingMode, engine.manualRenderingMode == .offline else {
      throw Stop.unsupported
    }
    try engine.start()
    defer {
      player.stop()
      engine.stop()
    }
    player.scheduleBuffer(reply)
    player.play()
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)!
    let status = try engine.renderOffline(4096, to: buffer)
    precondition(status == .success && buffer.frameLength == 4096)
    for channel in 0..<2 {
      let output = UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: 4096)
      precondition(output.allSatisfy(\.isFinite) && output.contains(where: { abs($0) > 0.05 }))
    }
  }
}

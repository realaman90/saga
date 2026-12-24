import Foundation

extension NativeChecks {
  static func audioChecks() throws -> SpeechAudio {
    let silent = Array(repeating: Int16(0), count: 1200)
    let loud = Array(repeating: Int16(1000), count: 1200)
    var gate = SpeechGate()
    for _ in 0..<80 { try require(try gate.append(silent) == nil) }
    try require(try gate.append(loud) == nil)
    for _ in 0..<16 { try require(try gate.append(silent) == nil) }
    for _ in 0..<6 { try require(try gate.append(loud) == nil) }
    for _ in 0..<14 { try require(try gate.append(silent) == nil) }
    guard let clip = try gate.append(silent) else { throw Stop.model }
    precondition(clip.contains(1000) && clip.count < 17_000)
    try require(try gate.append(silent) == nil)
    var overlong = false
    do { for _ in 0..<502 { _ = try gate.append(loud) } } catch Stop.timeout { overlong = true }
    precondition(overlong)
    for _ in 0..<16 { try require(try gate.append(silent) == nil) }
    precondition((try? SpeechAudio([])) == nil)
    let sample = try SpeechAudio([-1, 256, 1])
    let wave = sample.wav
    precondition(wave.count == 50 && wave.prefix(4) == Data("RIFF".utf8))
    precondition(wave[8..<16] == Data("WAVEfmt ".utf8) && wave[36..<40] == Data("data".utf8))
    precondition(wave[24..<28] == Data([192, 93, 0, 0]) && wave[40] == 6)
    precondition(wave.suffix(6) == Data([255, 255, 0, 1, 1, 0]))
    print(
      "Silence, brief tap, automatic utterance boundary, overlong rejection and in-memory WAV passed."
    )
    return try SpeechAudio(clip)
  }

  static func speechLists() throws {
    let all = ModelSource.list(.speech)
    precondition(all.count == 7 && all.contains(.device) && all.contains(.local))
    for p in [Provider.soniox, .fish] {
      precondition(all.contains(.provider(p)) && !p.allows("new-model"))
      precondition(
        !ModelSource.list(.decision).contains(.provider(p))
          && !ModelSource.list(.task).contains(.provider(p)))
      let api = try ProviderAPI(p, Credential("fixture-" + UUID().uuidString, for: p))
      precondition((try? api.plan(model: "x", system: "y", data: "z", image: nil)) == nil)
    }
    let ids = [
      "future-transcribe-11", "whisper-9", "speed-live-transcribe", "camera-transcribe-realtime",
      "example-tts", "image-3", "example-voice", "audio-output", "transcribe-diarize",
      "media-embed", "sora-5", "a-video-8", "chat-future-42",
    ]
    let openAI: Payload = [
      "data": ids.map { ["id": $0] } + [
        ["id": "sample-2030", "endpoints": ["/v1/audio/transcriptions"]] as Payload
      ]
    ]
    let speech = try SpeechCatalog.entries(openAI, source: .provider(.openAI))
    precondition(speech.map(\.id) == ["future-transcribe-11", "sample-2030", "whisper-9"])
    let task = try Catalog.entries(openAI, provider: .openAI, decision: false)
    precondition(task.map(\.id) == ["chat-future-42"])
    let router: Payload = [
      "data": [
        [
          "id": "sample/next",
          "architecture": ["input_modalities": ["audio"], "output_modalities": ["transcription"]],
          "endpoints": ["/api/v1/audio/transcriptions"],
        ] as Payload,
        [
          "id": "sample/tts",
          "architecture": ["input_modalities": ["text"], "output_modalities": ["audio"]],
        ] as Payload,
        [
          "id": "sample/notes",
          "architecture": ["input_modalities": ["audio"], "output_modalities": ["transcription"]],
          "endpoints": ["/api/v1/chat/completions"],
        ] as Payload,
      ]
    ]
    try require(
      try SpeechCatalog.entries(router, source: .provider(.openRouter)).map(\.id) == ["sample/next"]
    )
    let rows: Payload = [
      "models": [
        ["name": "speech-test:1", "capabilities": ["audio"]] as Payload,
        ["name": "speech-test:cloud", "capabilities": ["audio"]] as Payload,
        ["name": "upstream", "capabilities": ["audio"], "remote_host": "https://example.org"]
          as Payload,
        ["name": "other", "capabilities": ["completion", "vision"]] as Payload,
        ["name": "future-speed-450", "capabilities": ["decision"]] as Payload,
      ]
    ]
    try require(try SpeechCatalog.entries(rows, source: .local).map(\.id) == ["speech-test:1"])
    try require(try SpeechCatalog.entries(rows, source: .provider(.ollama)).count == 3)
    try require(
      try Catalog.entries(rows, provider: .ollama, decision: true).map(\.id) == ["future-speed-450"]
    )
    let models: Payload = [
      "models": [
        ["id": "new-model", "transcription_mode": "real_time"],
        ["id": "another", "transcription_mode": "async"],
        ["id": "archive", "transcription_mode": "real_time", "status": "deprecated"],
        ["id": "another-voice", "type": "tts"],
      ]
    ]
    try require(
      try SpeechCatalog.entries(models, source: .provider(.soniox)).map(\.id) == ["new-model"])
    precondition((try? SpeechSelection(.provider(.fish), "transcribe-stream-2")) == nil)
    precondition((try? SpeechSelection(.provider(.fish), "voice-123")) == nil)
    precondition((try? SpeechSelection(.provider(.fish), "transcribe-9-new")) != nil)
    precondition((try? SpeechSelection(.provider(.fish), "transcribe-2\r\nextra")) == nil)
    precondition((try? SpeechSelection(.provider(.anthropic), "future")) == nil)
    precondition((try? SpeechSelection(.local, "remote:cloud")) == nil)
    print(
      "Dynamic role filters, supported transfer formats and local-only model restrictions passed.")
  }

  static func sonioxChecks() throws {
    let credential = try Credential("fixture-" + UUID().uuidString, for: .soniox)
    let source = try SpeechSelection(.provider(.soniox), "test-real-time")
    let api = try ProviderAPI(.soniox, credential)
    let list = try api.catalog()
    precondition(
      list.httpMethod == "GET" && list.url?.absoluteString == "https://api.soniox.com/v1/models")
    let stream = try SonioxStream(source, credential: credential)
    precondition(
      stream.request.url?.absoluteString == "wss://stt-rt.soniox.com/transcribe-websocket")
    for request in [list, stream.request] {
      precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + credential.key)
      precondition(!request.httpShouldHandleCookies && request.httpBody == nil)
    }
    precondition(
      !stream.config.contains(credential.key) && stream.config.contains("test-real-time"))
    let config = try JSONSerialization.jsonObject(with: Data(stream.config.utf8)) as! Payload
    precondition(Set(config.keys) == ["model", "audio_format", "context"])
    let context = config["context"] as! [String: [[String: String]]]
    precondition(context.count == 1 && context["general"]?.map { $0["key"] } == ["setting", "topic"])
    let other = try SonioxStream(
      SpeechSelection(.provider(.soniox), "different-real-time"),
      credential: Credential("another-" + UUID().uuidString, for: .soniox))
    let alternate = try JSONSerialization.jsonObject(with: Data(other.config.utf8)) as! Payload
    precondition(alternate["context"] as? [String: [[String: String]]] == context)
    var result = SonioxResult()
    func receive(_ s: String) throws -> String? { try result.receive(Data(s.utf8)) }
    try require(
      try receive(
        #"{"tokens":[{"text":"Open","is_final":true},{"text":" anything","is_final":false}]}"#)
        == nil)
    try require(
      try receive(
        #"{"tokens":[{"text":" Notes","is_final":true},{"text":"<end>","is_final":true}]}"#) == nil)
    try require(try receive(#"{"tokens":[],"finished":true}"#) == "Open Notes")
    precondition((try? receive(#"{"tokens":[],"finished":true}"#)) == nil)
    var rejected = false
    result = SonioxResult()
    do { _ = try receive(#"{"error_code":401,"error_message":"bad auth"}"#) } catch Stop
      .keyUnavailable
    { rejected = true }
    precondition(rejected)
    print("Soniox model discovery, private handshake and final-only transcript parsing passed.")
  }
}

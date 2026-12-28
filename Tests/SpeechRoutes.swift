import Foundation

private final class DelayedSpeech: Transport {
  var beforeReply: (@MainActor () -> Void)?
  func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
    await beforeReply?()
    return ["text": "Late transcript"]
  }
  func cancel() {}
}

extension NativeChecks {
  @MainActor static func speechChecks() async throws {
    let audio = try audioChecks()
    try speechLists()
    try sonioxChecks()
    let defaults = UserDefaults.forTest()
    let vault = TestVault()
    let prefs = Preferences.forTest(defaults: defaults, vault: vault)
    try prefs.save(.fish, credential: Credential("fixture-" + UUID().uuidString, for: .fish))
    precondition(prefs.sharingStep == .key)
    prefs.share(true)
    precondition(!prefs.sharing)
    let fish = try SpeechSelection(.provider(.fish), "transcribe-2-pro")
    try prefs.useSpeech(fish)
    try await pendingSpeechChecks(prefs, fish)
    try await speechRescueChecks(prefs, fish)
    precondition(Preferences.forTest(defaults: defaults, vault: vault).speech == fish)
    let other = try Credential("fixture-" + UUID().uuidString, for: .openAI)
    try prefs.save(.openAI, credential: other)
    precondition(prefs.sharingStep == .model && prefs.speech == fish)
    try prefs.use(.openAI, model: "future-01", support: .text)
    precondition(prefs.sharingStep == .imageModel)
    prefs.share(true)
    precondition(!prefs.sharing)
    try prefs.use(.openAI, model: "future-02", support: .images)
    // One switch for every brain, so that yes counts for this one too.
    precondition(prefs.sharingStep == .ready && prefs.sharing)
    precondition(prefs.sharing)
    let destinations: [(Provider, String, String)] = [
      (.openAI, "future-transcribe-11", "https://api.openai.com/v1/audio/transcriptions"),
      (.ollama, "future-asr", "https://ollama.com/v1/audio/transcriptions"),
      (.openRouter, "provider/speech", "https://openrouter.ai/api/v1/audio/transcriptions"),
      (.fish, "transcribe-2-pro", "https://api.fish.audio/v1/asr"),
    ]
    for (provider, id, url) in destinations {
      let key = try Credential("fixture-" + UUID().uuidString, for: provider)
      try prefs.save(provider, credential: key)
      let selection = try SpeechSelection(.provider(provider), id)
      try prefs.useSpeech(selection)
      let network = FixtureTransport()
      network.replies = [["text": "  नमस्ते Saga  ", "error": NSNull()], ["text": " "], ["text": key.key]]
      let channel = try SpeechSession(settings: prefs, selection: selection, client: network)
      for status in [402, 429] {
        do {
          try Network.check(status: status, hasImage: false)
          preconditionFailure("Accepted a rejected speech request")
        } catch let reason as Stop {
          let message = channel.errorText(reason)
          precondition(message.contains(provider.id) && message.contains("transcription"))
          precondition(message.contains("(\(status))") && !message.contains(key.key))
          precondition(message.contains("credits") == (status == 402))
          precondition(message.contains("Wait") == (status == 429))
        }
      }
      precondition(network.calls.isEmpty)
      let response = try await channel.recognize(audio)
      precondition(response == "नमस्ते Saga" && network.calls.count == 1)
      let request = network.calls[0]
      precondition(request.httpMethod == "POST" && request.url?.absoluteString == url)
      precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + key.key)
      guard let data = request.httpBody else { throw Stop.model }
      precondition(!request.httpShouldHandleCookies && data.range(of: Data(key.key.utf8)) == nil)
      if provider == .openRouter {
        let wire = try wire(request)
        let input = wire["input_audio"] as? Payload
        precondition(
          wire["model"] as? String == id && input?["format"] as? String == "wav"
            && input?["data"] as? String == audio.wav.base64EncodedString())
      } else {
        precondition(data.range(of: audio.wav) != nil)
        let body = String(decoding: data, as: UTF8.self)
        precondition(
          request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix(
            "multipart/form-data; boundary=") == true)
        if provider == .fish {
          precondition(body.contains("name=\"audio\"") && !body.contains("name=\"model\""))
          precondition(request.value(forHTTPHeaderField: "model") == id)
        } else {
          precondition(
            body.contains("name=\"file\"") && body.contains("name=\"model\"\r\n\r\n" + id + "\r\n"))
        }
      }
      let silence = try await channel.recognize(audio)
      precondition(silence == nil)
      do {
        _ = try await channel.recognize(audio)
        throw Stop.unreadable
      } catch Stop.model {}
      try prefs.save(provider, credential: key)
      precondition(prefs.speech == nil)
      do {
        _ = try await channel.recognize(audio)
        throw Stop.unreadable
      } catch Stop.changed {}
      precondition(network.calls.count == 3)
      channel.close()
      precondition(network.cancelled)
    }
    // The newest OpenAI listener gets well-known names, so that "open chess.com" isn't one word. They
    // are the same for everybody. No other listener gets them.
    let key = try Credential("fixture-" + UUID().uuidString, for: .openAI)
    func body(_ provider: Provider, _ model: String) throws -> String {
      let key = try Credential("fixture-" + UUID().uuidString, for: provider)
      let request = try audio.upload(
        SpeechSelection(.provider(provider), model), credential: key, names: ["open", "chess.com"])
      return String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    }
    let told = try body(.openAI, "gpt-transcribe")
    precondition(told.contains("name=\"keywords[]\"\r\n\r\nchess.com\r\n") && told.contains("name=\"prompt\""))
    for (provider, model) in [
      (Provider.openAI, "whisper-1"), (.fish, "transcribe-2-pro"), (.ollama, "gpt-transcribe"),
      (.openRouter, "openai/gpt-transcribe"),
    ] {
      let plain = try body(provider, model)
      precondition(!plain.contains("chess.com") && !plain.contains("name=\"prompt\""))
    }
    let silent = try audio.upload(SpeechSelection(.provider(.openAI), "gpt-transcribe"), credential: key)
    precondition(!String(decoding: silent.httpBody ?? Data(), as: UTF8.self).contains("name=\"prompt\""))
    let choice = try SpeechSelection(.local, "voice-fixture")
    try prefs.useSpeech(choice)
    let net = FixtureTransport()
    let local: Payload = ["name": choice.model, "capabilities": ["audio"]]
    var remote = local
    remote["remote_model"] = "upstream"
    net.replies = [["models": [local]], ["text": "Hello"], ["models": [remote]]]
    let session = try SpeechSession(settings: prefs, selection: choice, client: net)
    let result = try await session.recognize(audio)
    precondition(result == "Hello" && net.calls.count == 2)
    do {
      _ = try await session.recognize(audio)
      throw Stop.unreadable
    } catch Stop.invalidModel {}
    precondition(net.calls.count == 3 && net.calls.last?.httpMethod == "GET")
    precondition(
      net.calls.allSatisfy {
        $0.url?.host == "127.0.0.1" && $0.value(forHTTPHeaderField: "Authorization") == nil
      })
    session.close()
    do {
      _ = try await session.recognize(audio)
      throw Stop.unreadable
    } catch Stop.cancelled {}
    try prefs.useSpeech(fish)
    let delayed = DelayedSpeech()
    let stop = try SpeechSession(settings: prefs, selection: fish, client: delayed)
    delayed.beforeReply = { [weak stop] in stop?.close() }
    do {
      _ = try await stop.recognize(audio)
      throw Stop.unreadable
    } catch Stop.cancelled {}
    let changed = try SpeechSession(settings: prefs, selection: fish, client: delayed)
    delayed.beforeReply = { try? prefs.useSpeech(nil) }
    do {
      _ = try await changed.recognize(audio)
      throw Stop.unreadable
    } catch Stop.changed {}
    changed.close()
    try prefs.useSpeech(fish)
    try prefs.remove(.fish)
    precondition(
      prefs.speech == nil && Preferences.forTest(defaults: defaults, vault: vault).speech == nil)
    print(
      "Mock speech uploads, scoped keys, provider revocation, stale responses, local recheck and sharing steps passed."
    )
  }
}

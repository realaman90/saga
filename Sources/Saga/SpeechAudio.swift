import Foundation

// Segment locally before any speech provider sees audio. Keep a little onset
// context, discard brief clicks, and never submit part of an overlong command.
struct SpeechGate {
  static let rate = 24_000
  static let maxSamples = rate * 25
  private let startPadding = rate * 18 / 100
  private let endSilence = rate * 72 / 100
  private let minSpeech = rate * 14 / 100
  private var clip = [Int16]()
  private var voiced = 0, quiet = 0
  /// Where the last clip was, counted in samples since the start.
  private(set) var lastClip = 0..<0
  private var seen = 0
  /// A command that is too long is refused. A call is cut at a quiet moment and carries on.
  private let splitAt: Int?
  private let level: Double
  /// Somebody is in the middle of saying something. One click of a key is not enough.
  var speaking: Bool { voiced >= Self.rate * 8 / 100 }
  init(splitAt seconds: Int? = nil, level: Double = 360) {
    splitAt = seconds.map { min($0 * Self.rate, Self.maxSamples) }
    self.level = level
  }
  mutating func append(_ samples: [Int16]) throws -> [Int16]? {
    guard !samples.isEmpty else { return nil }
    guard samples.count <= Self.rate else { throw Stop.unreadable }
    let energy = samples.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(samples.count)
    let loud = energy >= level * level
    clip.append(contentsOf: samples)
    seen += samples.count
    if loud {
      voiced += samples.count
      quiet = 0
    } else if voiced == 0 {
      if clip.count > startPadding { clip.removeFirst(clip.count - startPadding) }
      return nil
    } else {
      quiet += samples.count
    }
    if let splitAt, clip.count > splitAt { return split() }
    if clip.count > Self.maxSamples {
      reset()
      throw Stop.timeout
    }
    guard quiet >= endSilence else { return nil }
    return finish()
  }

  /// What was said so far is all of it: a pause came, or the key was let go.
  mutating func finish() -> [Int16]? {
    defer { reset() }
    guard voiced >= minSpeech else { return nil }
    let done = Array(clip.dropLast(max(0, quiet - Self.rate / 6)))
    lastClip = seen - clip.count..<seen - clip.count + done.count
    return done
  }

  private mutating func reset() {
    clip.removeAll()
    voiced = 0
    quiet = 0
  }

  /// Cuts where the last two seconds are quietest, so a word is less likely to be cut in half. The
  /// rest starts the next clip.
  private mutating func split() -> [Int16] {
    let step = Self.rate / 20
    var best = (at: clip.count - step, energy: Double.infinity)
    for start in stride(
      from: max(step, clip.count - Self.rate * 2), through: clip.count - step, by: step / 2)
    {
      let energy = clip[start..<start + step].reduce(0.0) { $0 + Double($1) * Double($1) }
      if energy < best.energy { best = (start + step / 2, energy) }
    }
    let done = Array(clip[..<best.at])
    lastClip = seen - clip.count..<seen - clip.count + done.count
    let rest = Array(clip[best.at...])
    reset()
    clip = rest
    voiced = rest.count
    return done
  }
}

struct SpeechAudio {
  let pcm: Data
  init(_ samples: [Int16]) throws {
    guard !samples.isEmpty, samples.count <= SpeechGate.maxSamples else { throw Stop.unreadable }
    // Both supported Mac architectures store Int16 PCM in little-endian order.
    pcm = samples.withUnsafeBytes { Data($0) }
  }
  var wav: Data {
    var data = Data()
    func field<T: FixedWidthInteger>(_ x: T) {
      withUnsafeBytes(of: x.littleEndian) { data.append(contentsOf: $0) }
    }
    data.append(contentsOf: "RIFF".utf8)
    field(UInt32(36 + pcm.count))
    data.append(contentsOf: "WAVEfmt ".utf8)
    field(UInt32(16))
    field(UInt16(1))
    field(UInt16(1))
    field(UInt32(SpeechGate.rate))
    field(UInt32(2 * SpeechGate.rate))
    field(UInt16(2))
    field(UInt16(16))
    data.append(contentsOf: "data".utf8)
    field(UInt32(pcm.count))
    data.append(pcm)
    return data
  }

  /// `names`: well-known ones that may be said, so that "open chess.com" isn't heard as one word. They
  /// are the same for everybody. No app inventory, personal context or expected answers.
  func upload(
    _ selection: SpeechSelection, credential: Credential?, names: [String] = []
  ) throws -> URLRequest {
    let path: String
    switch selection.source {
    case .local: path = SpeechCatalog.local + "/v1/audio/transcriptions"
    case .provider(.openAI): path = "https://api.openai.com/v1/audio/transcriptions"
    case .provider(.ollama): path = "https://ollama.com/v1/audio/transcriptions"
    case .provider(.openRouter): path = "https://openrouter.ai/api/v1/audio/transcriptions"
    case .provider(.fish): path = "https://api.fish.audio/v1/asr"
    default: throw Stop.unsupported
    }
    guard let url = URL(string: path) else { throw Stop.network }
    var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 22)
    r.httpShouldHandleCookies = false
    r.httpMethod = "POST"
    r.setValue("application/json", forHTTPHeaderField: "Accept")
    if let provider = selection.provider {
      guard let credential, !selection.model.contains(credential.key) else {
        throw Stop.keyUnavailable
      }
      let checked = try Credential(credential.key, for: provider)
      r.setValue("Bearer " + checked.key, forHTTPHeaderField: "Authorization")
    } else if credential != nil {
      throw Stop.keyUnavailable
    }
    if selection.provider == .openRouter {
      let payload: Payload = [
        "model": selection.model,
        "input_audio": ["format": "wav", "data": wav.base64EncodedString()],
      ]
      r.httpBody = try JSONSerialization.data(withJSONObject: payload)
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
      return r
    }
    var data = Data()
    let boundary = "Saga-" + UUID().uuidString
    func line(_ value: String) { data.append(contentsOf: (value + "\r\n").utf8) }
    let fish = selection.provider == .fish
    if fish {
      r.setValue(selection.model, forHTTPHeaderField: "model")
    } else {
      line("--" + boundary)
      line("Content-Disposition: form-data; name=\"model\"")
      line("")
      line(selection.model)
    }
    if selection.source == .provider(.openAI), selection.model.hasPrefix("gpt-transcribe"),
      !names.isEmpty
    {
      let setting =
        "Short spoken instructions to a voice assistant on a computer, such as opening an app or a website, and questions about what is on the screen."
      for (field, value) in [("prompt", setting)] + names.map({ ("keywords[]", $0) }) {
        line("--" + boundary)
        line("Content-Disposition: form-data; name=\"\(field)\"")
        line("")
        line(value)
      }
    }
    line("--" + boundary)
    let name = fish ? "audio" : "file"
    line("Content-Disposition: form-data; name=\"\(name)\"; filename=\"speech.wav\"")
    line("Content-Type: audio/wav")
    line("")
    data.append(wav)
    line("")
    line("--" + boundary + "--")
    r.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
    r.httpBody = data
    return r
  }
}

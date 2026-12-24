import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation

enum LevelKind: String, Sendable { case volume, brightness }

/// What is asked: louder, quieter, exactly this much, off, or only how much it is now.
enum LevelWish: Equatable, Sendable {
  case read
  /// Quietly leaves the sound off when it is off.
  case set(Int, quietly: Bool = false)
  case by(Int, quietly: Bool = false)
  case mute(Bool)

  init?(wire: String) {
    switch wire.split(separator: ":").map(String.init) {
    case ["read"]: self = .read
    case ["mute"]: self = .mute(true)
    case ["unmute"]: self = .mute(false)
    case let parts where parts.count == 2 || parts.count == 3 && parts[2] == "quiet":
      guard let number = Int(parts[1]), (-100...100).contains(number) else { return nil }
      switch parts[0] {
      case "set" where number >= 0: self = .set(number, quietly: parts.count == 3)
      case "by" where number != 0: self = .by(number, quietly: parts.count == 3)
      default: return nil
      }
    default: return nil
    }
  }
}

/// How it is afterwards.
struct LevelNow: Equatable, Sendable {
  /// Nil when this speaker or screen can only be set with its own buttons.
  var percent: Int?
  var muted = false
  /// A screen that stayed as it was, because a Mac can't set that one.
  var others: Others?
  enum Others: String, Sendable { case here, elsewhere }

  func wire(_ kind: LevelKind) -> Payload {
    var out: Payload = ["of": kind.rawValue]
    if let percent { out["percent"] = percent } else { out["fixed"] = true }
    if muted { out["muted"] = true }
    if let others { out["others"] = others.rawValue }
    return out
  }

  /// How loud it is now. Often nothing is playing, so they can't hear it.
  var sound: String? {
    guard let percent else { return nil }
    if muted { return translated("The sound is off.") }
    let amount = (Double(percent) / 100).formatted(
      .percent.precision(.fractionLength(0)).locale(SagaLanguage.locale))
    return translated("Volume \(amount)")
  }

  /// What a Mac can't set.
  func problem(_ kind: LevelKind) -> String? {
    switch (kind, percent) {
    case (.volume, nil):
      translated("The sound of this speaker or screen can only be set on the device itself.")
    case (.brightness, nil): translated("This screen can only be set with its own buttons.")
    case (.brightness, _) where others == .here:
      translated("I changed your Mac’s own screen. This one can only be set with its own buttons.")
    default: nil
    }
  }
}

/// Something with a level: a speaker or a screen. The tests bring their own.
struct LevelDevice: Sendable {
  var value: @Sendable () -> Float?
  var set: @Sendable (Float) -> Bool
  var muted: @Sendable () -> Bool? = { nil }
  var mute: @Sendable (Bool) -> Bool = { _ in false }
  /// The lowest it goes. A screen at nothing is black, and then nobody can find the way back.
  var lowest: Float = 0

  /// Nil when it can't be set.
  func apply(_ wish: LevelWish) -> LevelNow? {
    guard let before = value(), before.isFinite else { return nil }
    let isMuted = muted()
    func reach(_ wanted: Float) -> Float? {
      let goal = min(max(wanted, lowest), 1)
      guard abs(goal - before) > 0.004 else { return before }
      return set(goal) ? value() : nil
    }
    // A speaker with only a few steps may need a bit more before it moves at all. One that doesn't
    // move then can't be set. What is said is read back either way.
    func move(to wanted: Float, up: Bool) -> Bool {
      stride(from: Float(0), through: 0.1, by: 0.02).contains { extra in
        reach(wanted + (up ? extra : -extra)).map { ($0 - before) * (up ? 1 : -1) > 0.004 } == true
      }
    }
    func move(to wanted: Float) -> Bool {
      let goal = min(max(wanted, lowest), 1)
      return abs(goal - before) > 0.02 ? move(to: goal, up: goal > before) : reach(goal) != nil
    }
    func change(by step: Float) -> Bool {
      if step > 0 ? before > 0.996 : before - lowest < 0.004 { return true }
      return move(to: before + step, up: step > 0)
    }
    var done = true
    switch wish {
    case .read: break
    case .set(let percent, let quietly):
      done = move(to: Float(percent) / 100)
      if done, percent > 0, !quietly, isMuted == true { done = mute(false) }
    case .by(let step, let quietly):
      done = change(by: Float(step) / 100)
      if done, step > 0, !quietly, isMuted == true { done = mute(false) }
    case .mute(let off):
      if isMuted != nil {
        done = isMuted == off || mute(off) && muted() == off
      } else if off {
        done = move(to: 0) && value().map { $0 < 0.02 } == true
      } else if before < 0.01 {
        done = move(to: 0.3)
      }
    }
    guard done, let after = value() else { return nil }
    return LevelNow(percent: Int((after * 100).rounded()), muted: muted() == true)
  }
}

/// The sound and the brightness, set directly like the keys on the keyboard do it. No menu opens,
/// nothing on the screen is touched, and it needs no permission.
enum Levels {
  /// `screen`: only this one, counted like the list of screens the model gets.
  static func apply(_ wish: LevelWish, to kind: LevelKind, screen: Int? = nil) async -> LevelNow {
    // The screen the person is on, as far as the pointer tells.
    let (here, only) = await MainActor.run {
      func number(_ screen: NSScreen?) -> CGDirectDisplayID? {
        screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
      }
      let all = NSScreen.screens
      return (
        number(all.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }),
        screen.flatMap { all.indices.contains($0 - 1) ? number(all[$0 - 1]) : nil }
      )
    }
    if screen != nil, only == nil { return LevelNow() }
    return await Task.detached(priority: .userInitiated) {
      switch kind {
      case .volume: return all(wish, speaker().map { [$0] } ?? [])
      case .brightness:
        let found = screens(here: here, only: only)
        return all(wish, found.devices, others: found.others)
      }
    }.value
  }

  /// The first one tells how it is now.
  static func all(
    _ wish: LevelWish, _ devices: [LevelDevice], others: LevelNow.Others? = nil
  ) -> LevelNow {
    let states = devices.map { $0.apply(wish) }
    guard var now = states.compactMap({ $0 }).first else { return LevelNow() }
    now.others = others ?? (states.contains(nil) ? .elsewhere : nil)
    return now
  }

  // MARK: The speaker in use

  private static func address(
    _ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope
  ) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: what, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }
  private static func get<T: BitwiseCopyable>(
    _ id: AudioObjectID, _ what: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ empty: T
  ) -> T? {
    var place = address(what, scope)
    var value = empty
    var size = UInt32(MemoryLayout<T>.size)
    guard AudioObjectHasProperty(id, &place),
      AudioObjectGetPropertyData(id, &place, 0, nil, &size, &value) == noErr
    else { return nil }
    return value
  }
  private static func put<T: BitwiseCopyable>(
    _ id: AudioObjectID, _ what: AudioObjectPropertySelector, _ value: T
  ) -> Bool {
    var place = address(what, kAudioDevicePropertyScopeOutput)
    var settable: DarwinBoolean = false
    var value = value
    guard AudioObjectHasProperty(id, &place),
      AudioObjectIsPropertySettable(id, &place, &settable) == noErr, settable.boolValue
    else { return false }
    return AudioObjectSetPropertyData(id, &place, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
  }
  private static func speaker() -> LevelDevice? {
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard
      let id = get(
        system, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal,
        AudioDeviceID(0)), id != 0
    else { return nil }
    let level = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    let output = kAudioDevicePropertyScopeOutput
    return LevelDevice(
      value: { get(id, level, output, Float32(0)) },
      set: { put(id, level, Float32($0)) },
      muted: { get(id, kAudioDevicePropertyMute, output, UInt32(0)).map { $0 != 0 } },
      mute: { put(id, kAudioDevicePropertyMute, UInt32($0 ? 1 : 0)) })
  }

  // MARK: The screens

  private typealias CanSet = @convention(c) (CGDirectDisplayID) -> Bool
  private typealias Read = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
  private typealias Write = @convention(c) (CGDirectDisplayID, Float) -> Int32

  /// macOS has no public way to set the brightness. This is the one its own keys use. If it is ever
  /// gone, Saga says that the screen has to be set by hand.
  private static func screens(here: CGDirectDisplayID?, only: CGDirectDisplayID?)
    -> (devices: [LevelDevice], others: LevelNow.Others?)
  {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return ([], nil) }
    let shown = ids.prefix(Int(count)).filter { only == nil || $0 == only }
    let library = dlopen(
      "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    guard let library, let can = dlsym(library, "DisplayServicesCanChangeBrightness"),
      let read = dlsym(library, "DisplayServicesGetBrightness"),
      let write = dlsym(library, "DisplayServicesSetBrightness")
    else { return ([], nil) }
    let canSet = unsafeBitCast(can, to: CanSet.self)
    let get = unsafeBitCast(read, to: Read.self)
    let set = unsafeBitCast(write, to: Write.self)
    let able = shown.filter { canSet($0) }.sorted { CGDisplayIsBuiltin($0) > CGDisplayIsBuiltin($1) }
    let devices = able.map { id in
      LevelDevice(
        value: {
          var value: Float = 0
          return get(id, &value) == 0 ? value : nil
        },
        set: { set(id, $0) == 0 }, lowest: 0.03)
    }
    guard able.count < shown.count else { return (devices, nil) }
    return (devices, here.map { !able.contains($0) } == true ? .here : .elsewhere)
  }
}

/// The plain ways to say it, understood without a model, so it happens at once. Everything else,
/// "turn it down" included, goes to the model, because "it" can be anything.
enum LevelWords {
  static func match(_ request: String) -> (LevelKind, LevelWish)? {
    guard request.utf16.count <= 80 else { return nil }
    var line = normalized(request)
      .replacing(/^[¡¿]+/, with: "")
      .replacing(/^(?:(?:hey saga|saga|please|ok|okay)[, ]+)+/, with: "")
    // "Sound on?" asks. "Can you turn the sound on?" doesn't.
    let politely = line.replacing(/^(?:can|could|will|would) you (?:please )?/, with: "")
    if line.hasSuffix("?"), politely == line { return nil }
    line = politely.replacing(/[ .!?।]+$/, with: "").replacing(/[, ]+(?:please|now|for me)$/, with: "")
    if let known = phrases[line] { return known }
    let sound = "(?:the |my )?(?:volume|sound|audio)(?: on my mac)?"
    let light = "(?:the |my )?(?:(?:screen|display) )?brightness(?: on my mac)?"
    let off = "(?:mute|silence) (?:(?:the |my )?(?:mac|computer|speakers?)|\(sound))|turn off \(sound)|(?:turn )?\(sound) off"
    let on = "unmute (?:(?:the |my )?(?:mac|computer|speakers?)|\(sound))|turn on \(sound)|(?:turn )?\(sound) on"
    if groups("^(?:\(off))$", in: line) != nil { return (.volume, .mute(true)) }
    if groups("^(?:\(on))$", in: line) != nil { return (.volume, .mute(false)) }
    let number = "(\\d{1,3}) ?(?:%|percent)?"
    let amount = "(?: (a (?:little|tiny) bit|a little|a bit|slightly|a lot|much)| (?:by )?\(number))?"
    let goal = "(?:\(number)|(half|max|maximum|full|zero|min|minimum))"
    for (kind, noun) in [(LevelKind.volume, sound), (.brightness, light)] {
      for (up, verbs, way) in [(true, "raise|increase|boost", "up"), (false, "lower|decrease|reduce", "down")] {
        let ways = [
          "(?:turn|put|bring) \(noun) \(way)", "(?:turn|bring) \(way) \(noun)", "(?:\(verbs)) \(noun)",
          "\(noun) \(way)",
        ].joined(separator: "|")
        // "Down 10" goes down by 10, "down to 10" goes to 10.
        if let found = groups("^(?:\(ways))\(amount)$", in: line) {
          let step = found[1].flatMap(Int.init) ?? size(found[0])
          guard (1...100).contains(step) else { return nil }
          return (kind, .by(up ? step : -step))
        }
        if let found = groups("^(?:\(ways)) (?:to|at) \(goal)$", in: line) { return exact(kind, found) }
      }
      if let found = groups("^(?:(?:set|turn|put|bring|change) )?\(noun)(?: to| at)? \(goal)$", in: line) {
        return exact(kind, found)
      }
    }
    return nil
  }

  private static func exact(_ kind: LevelKind, _ found: [String?]) -> (LevelKind, LevelWish)? {
    let named = ["half": 50, "zero": 0, "min": 0, "minimum": 0]
    let value = found[0].flatMap(Int.init) ?? found[1].map { named[$0] ?? 100 }
    return value.flatMap { (0...100).contains($0) ? (kind, .set($0)) : nil }
  }
  private static func size(_ word: String?) -> Int {
    switch word {
    case nil: 15
    case "a lot", "much": 30
    default: 8
    }
  }
  private static func groups(_ pattern: String, in line: String) -> [String?]? {
    guard let rule = try? NSRegularExpression(pattern: pattern),
      let found = rule.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
    else { return nil }
    return (1..<found.numberOfRanges).map { Range(found.range(at: $0), in: line).map { String(line[$0]) } }
  }

  private static let phrases: [String: (LevelKind, LevelWish)] = {
    var all = [String: (LevelKind, LevelWish)]()
    for (kind, wish, lines) in table {
      for line in lines { all[normalized(line)] = (kind, wish) }
    }
    return all
  }()
  private static let table: [(LevelKind, LevelWish, [String])] = [
    (
      .volume, .by(15),
      [
        "louder", "make the sound louder", "höj volymen", "höj ljudet", "skruva upp volymen",
        "skruva upp ljudet", "lisää äänenvoimakkuutta", "nosta äänenvoimakkuutta", "ääntä kovemmalle",
        "skru op for lyden", "skru op for lydstyrken", "monte le son", "monte le volume",
        "augmente le son", "augmente le volume", "sube el volumen", "sube el sonido", "आवाज़ बढ़ाओ",
        "आवाज बढ़ाओ", "वॉल्यूम बढ़ाओ", "आवाज़ तेज़ करो",
      ]
    ),
    (
      .volume, .by(-15),
      [
        "quieter", "make the sound quieter", "sänk volymen", "sänk ljudet", "skruva ner volymen",
        "skruva ner ljudet", "laske äänenvoimakkuutta", "vähennä äänenvoimakkuutta",
        "ääntä hiljemmalle", "skru ned for lyden", "skru ned for lydstyrken", "baisse le son",
        "baisse le volume", "diminue le son", "diminue le volume", "baja el volumen", "baja el sonido",
        "आवाज़ कम करो", "आवाज कम करो", "वॉल्यूम कम करो", "आवाज़ धीमी करो",
      ]
    ),
    (
      .volume, .mute(true),
      [
        "stäng av ljudet", "mykistä ääni",
        "mykistä äänet", "slå lyden fra", "coupe le son", "quita el sonido", "silencia el sonido",
        "आवाज़ बंद करो", "आवाज बंद करो",
      ]
    ),
    (
      .volume, .mute(false),
      [
        "slå på ljudet", "sätt på ljudet",
        "ääni päälle", "laita ääni päälle", "slå lyden til", "remets le son", "rétablis le son",
        "activa el sonido", "आवाज़ चालू करो", "आवाज चालू करो",
      ]
    ),
    (
      .brightness, .by(15),
      [
        "make the screen brighter", "make my screen brighter", "brighten the screen", "brighten my screen",
        "höj ljusstyrkan", "gör skärmen ljusare", "lisää kirkkautta", "nosta kirkkautta",
        "skru op for lysstyrken", "gør skærmen lysere", "augmente la luminosité", "monte la luminosité",
        "sube el brillo", "aumenta el brillo", "चमक बढ़ाओ", "स्क्रीन की चमक बढ़ाओ", "ब्राइटनेस बढ़ाओ",
      ]
    ),
    (
      .brightness, .by(-15),
      [
        "make the screen darker", "make my screen darker", "make the screen dimmer",
        "make my screen dimmer", "dim the screen", "dim my screen", "sänk ljusstyrkan",
        "gör skärmen mörkare", "vähennä kirkkautta", "laske kirkkautta", "skru ned for lysstyrken",
        "gør skærmen mørkere", "baisse la luminosité", "diminue la luminosité", "baja el brillo",
        "reduce el brillo", "चमक कम करो", "स्क्रीन की चमक कम करो", "ब्राइटनेस कम करो",
      ]
    ),
  ]
}

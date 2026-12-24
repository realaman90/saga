import AppKit
import Synchronization

extension NativeChecks {
  /// A speaker or a screen that isn't there. `steps`: some only have a few levels.
  private final class Pretend: @unchecked Sendable {
    var level: Float?, muted: Bool?, settable = true, steps: Float?
    init(_ level: Float?, muted: Bool? = false, settable: Bool = true, steps: Float? = nil) {
      (self.level, self.muted, self.settable, self.steps) = (level, muted, settable, steps)
    }
    func device(lowest: Float = 0) -> LevelDevice {
      LevelDevice(
        value: { self.level },
        set: { wanted in
          guard self.settable else { return false }
          self.level = self.steps.map { (wanted * $0).rounded() / $0 } ?? wanted
          return true
        },
        muted: { self.muted },
        mute: { off in
          guard self.muted != nil else { return false }
          self.muted = off
          return true
        }, lowest: lowest)
    }
  }

  @MainActor static func levelChecks() throws {
    // 1. What the rules send.
    try require(LevelWish(wire: "by:15") == .by(15) && LevelWish(wire: "by:-8") == .by(-8))
    try require(LevelWish(wire: "set:40") == .set(40) && LevelWish(wire: "set:0") == .set(0))
    try require(LevelWish(wire: "mute") == .mute(true) && LevelWish(wire: "unmute") == .mute(false))
    try require(LevelWish(wire: "read") == .read)
    for odd in ["", "40", "set:", "set:-4", "set:140", "by:0", "by:x", "set:4:5", "loud"] {
      try require(LevelWish(wire: odd) == nil)
    }

    // 2. Louder, quieter, exactly, and never past the ends.
    func after(_ start: Float, _ wish: LevelWish, lowest: Float = 0) -> Int? {
      Pretend(start).device(lowest: lowest).apply(wish)?.percent
    }
    try require(after(0.4, .by(15)) == 55 && after(0.4, .by(-15)) == 25)
    try require(after(0.95, .by(15)) == 100 && after(0.05, .by(-15)) == 0)
    try require(after(1, .by(15)) == 100 && after(0.4, .set(40)) == 40 && after(0.4, .read) == 40)
    // A black screen helps nobody.
    try require(after(0.1, .by(-30), lowest: 0.03) == 3 && after(0.5, .set(0), lowest: 0.03) == 3)

    // 3. The sound comes back when it is turned up, not when it is turned down.
    let quiet = Pretend(0.4, muted: true)
    try require(quiet.device().apply(.by(-10)) == LevelNow(percent: 30, muted: true))
    try require(quiet.device().apply(.by(10)) == LevelNow(percent: 40, muted: false))
    try require(quiet.device().apply(.mute(true)) == LevelNow(percent: 40, muted: true))
    try require(quiet.device().apply(.mute(true)) == LevelNow(percent: 40, muted: true))
    // "Set it to 20% but keep it muted."
    try require(LevelWish(wire: "set:30:quiet") == .set(30, quietly: true) && LevelWish(wire: "by:10:quiet") == .by(10, quietly: true))
    try require(quiet.device().apply(.set(30, quietly: true)) == LevelNow(percent: 30, muted: true))
    try require(quiet.device().apply(.by(10, quietly: true)) == LevelNow(percent: 40, muted: true))
    try require(quiet.device().apply(.set(20)) == LevelNow(percent: 20, muted: false))
    try require(quiet.device().apply(.mute(false)) == LevelNow(percent: 20, muted: false))
    // Some speakers have no mute.
    let plain = Pretend(0.4, muted: nil)
    try require(plain.device().apply(.mute(true))?.percent == 0)
    try require(plain.device().apply(.mute(false))?.percent == 30)

    // 4. What can't be set is never claimed.
    try require(Pretend(0.4, settable: false).device().apply(.by(15)) == nil)
    try require(Pretend(nil).device().apply(.by(15)) == nil && Pretend(.nan).device().apply(.read) == nil)
    let stuck = LevelDevice(value: { 0.4 }, set: { _ in true })
    try require(stuck.apply(.set(80)) == nil)
    try require(Pretend(0.5, steps: 4).device().apply(.by(15))?.percent == 75)
    // A step too small for it becomes a bigger one, and one that never moves isn't louder.
    try require(Pretend(0.5, steps: 5).device().apply(.by(8))?.percent == 60)
    try require(Pretend(0.5, steps: 20).device().apply(.by(1))?.percent == 55)
    try require(Pretend(0.5, steps: 20).device().apply(.by(-1))?.percent == 45)
    try require(stuck.apply(.set(45)) == nil && stuck.apply(.set(41))?.percent == 40)
    try require(stuck.apply(.by(5)) == nil && stuck.apply(.by(-5)) == nil)
    try require(LevelDevice(value: { 0.05 }, set: { _ in true }).apply(.mute(true)) == nil)
    try require(Levels.all(.by(15), []) == LevelNow())
    let two = Levels.all(
      .by(15), [Pretend(0.4).device(), Pretend(0.4, settable: false).device()])
    try require(two == LevelNow(percent: 55, others: .elsewhere))
    try require(LevelNow().problem(.volume) != nil && LevelNow().problem(.brightness) != nil)
    try require(LevelNow(percent: 40, others: .here).problem(.brightness) != nil)
    try require(LevelNow(percent: 40, others: .elsewhere).problem(.brightness) == nil)
    try require(LevelNow(percent: 40).problem(.volume) == nil && LevelNow().sound == nil)
    try require(LevelNow(percent: 40).sound?.contains("40") == true)
    try require(LevelNow(percent: 40, muted: true).sound?.contains("40") == false)
    let wire = LevelNow(percent: 40, muted: true, others: .here).wire(.volume)
    try require(wire["of"] as? String == "volume" && wire["percent"] as? Int == 40)
    try require(wire["muted"] as? Bool == true && wire["others"] as? String == "here" && wire["fixed"] == nil)
    try require(LevelNow().wire(.brightness)["fixed"] as? Bool == true)

    // 5. Said plainly, it happens without a model.
    let said: [(String, LevelKind, LevelWish)] = [
      ("Turn up the volume", .volume, .by(15)), ("Hey Saga, turn the volume down please.", .volume, .by(-15)),
      ("Can you turn the volume down a little bit?", .volume, .by(-8)), ("volume up", .volume, .by(15)),
      ("Increase the volume a lot", .volume, .by(30)), ("Lower my volume by 20 percent", .volume, .by(-20)),
      ("Set the volume to 40%", .volume, .set(40)), ("Volume 40", .volume, .set(40)),
      ("Turn the volume down to 10", .volume, .set(10)), ("Turn the volume down 10%", .volume, .by(-10)),
      ("Increase volume 10 percent", .volume, .by(10)), ("Turn brightness up 5%", .brightness, .by(5)),
      ("Lower the volume 80%", .volume, .by(-80)), ("Turn down the volume 10%", .volume, .by(-10)),
      ("Raise the brightness to 90", .brightness, .set(90)), ("Mute sound", .volume, .mute(true)),
      ("Unmute volume", .volume, .mute(false)), ("Turn off audio", .volume, .mute(true)),
      ("Sound on", .volume, .mute(false)), ("Set volume to zero", .volume, .set(0)),
      ("Set brightness to minimum", .brightness, .set(0)), ("Can you mute the sound?", .volume, .mute(true)), ("Put the sound at half", .volume, .set(50)),
      ("Mute the sound", .volume, .mute(true)), ("Unmute my Mac", .volume, .mute(false)),
      ("Louder!", .volume, .by(15)), ("Turn the sound off", .volume, .mute(true)),
      ("Brightness up", .brightness, .by(15)), ("Dim the screen", .brightness, .by(-15)),
      ("Increase the screen brightness to max", .brightness, .set(100)),
      ("Turn the brightness to 70 percent", .brightness, .set(70)),
      ("Could you please make my screen brighter?", .brightness, .by(15)),
      ("Höj volymen", .volume, .by(15)), ("Sänk ljusstyrkan!", .brightness, .by(-15)),
      ("Laske äänenvoimakkuutta", .volume, .by(-15)), ("Skru op for lyden", .volume, .by(15)),
      ("Baisse le son", .volume, .by(-15)), ("Sube el brillo", .brightness, .by(15)),
      ("¡Baja el volumen!", .volume, .by(-15)), ("आवाज़ बढ़ाओ", .volume, .by(15)),
      ("चमक कम करो।", .brightness, .by(-15)),
    ]
    for (text, kind, wish) in said {
      let found = LevelWords.match(text)
      precondition(found?.0 == kind && found?.1 == wish, "\(text): \(String(describing: found))")
    }
    // Anything that could mean something else is left to the model.
    for text in [
      "Sound on?", "Sound off?", "Volume at 40%?", "Brightness at half?", "Volume up?", "mute my microphone",
      "turn it up", "mute", "unmute", "mute the call", "mute Erik", "turn off the light", "how loud is it",
      "What is the volume?", "how do I turn up the volume", "don't turn up the volume", "volume 140",
      "turn up the volume in Spotify", "turn up the volume and play music", "write turn up the volume",
      "make the picture brighter", "make the text darker", "increase the brightness of this photo",
      "turn the volume down on YouTube", "dim my monitor", "", "is the volume up or down",
      "calculate the volume", "the volume of a sphere", "turn up at nine",
    ] {
      precondition(LevelWords.match(text) == nil, "\(text): \(String(describing: LevelWords.match(text)))")
    }

    // 6. What is kept about it is only that it happened.
    try require(AskStep(op: "level", target: "volume")?.stored == "volume")
    try require(AskStep(op: "level", target: "brightness")?.stored == "brightness")
    // 7. A page without known tools is looked at again instead of giving up.
    try require(TandemActions.isRecoverable(.drawingTools) && Stop.drawingTools.note.contains("dragAt"))
    try require(LiveWire.instructions(video: true).contains("volume"))
    try require(LiveWire.openAIActionRule.contains("volume"))
    print("Volume and brightness checks passed.")
  }

  /// Really changes this Mac's volume and brightness a little, and puts both back.
  static func levelsLive() async throws {
    let sound = await Levels.apply(.read, to: .volume)
    let light = await Levels.apply(.read, to: .brightness)
    print("before: volume", sound, "brightness", light)
    if let was = sound.percent {
      print("louder:", await Levels.apply(.by(6), to: .volume))
      print("quieter:", await Levels.apply(.by(-6), to: .volume))
      print("mute:", await Levels.apply(.mute(true), to: .volume))
      print("unmute:", await Levels.apply(.mute(false), to: .volume))
      _ = await Levels.apply(.set(was), to: .volume)
      if sound.muted { _ = await Levels.apply(.mute(true), to: .volume) }
    }
    // Each screen on its own, and each goes back to exactly what it was.
    for screen in NSScreen.screens.indices.map({ $0 + 1 }) {
      guard let was = await Levels.apply(.read, to: .brightness, screen: screen).percent else {
        print("screen \(screen): only with its own buttons")
        continue
      }
      print("screen \(screen):", await Levels.apply(.by(was > 80 ? -10 : 10), to: .brightness, screen: screen))
      try await Task.sleep(for: .milliseconds(600))
      print("and back:", await Levels.apply(.set(was), to: .brightness, screen: screen))
    }
    print("after: volume", await Levels.apply(.read, to: .volume), "brightness", await Levels.apply(.read, to: .brightness))
  }
}

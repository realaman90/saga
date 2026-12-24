import Foundation

// The Language menu in Settings: what it keeps, and when Saga has to start again.
@MainActor extension NativeChecks {
  static func languageChecks() throws {
    final class Kept {
      var list: [String]?
      var writes = 0, starts = 0
    }
    let mac = ["en-SE", "sv-SE", "fr-SE"]
    func menu(_ kept: Kept, _ shown: String = "en", mac: [String] = mac, starts: Bool = true) -> LanguageChoice {
      LanguageChoice(
        mac: mac, saved: kept.list, shown: shown,
        keep: {
          kept.list = $0
          kept.writes += 1
        },
        restart: {
          kept.starts += 1
          return starts
        })
    }

    // Nothing changes before the yes.
    var kept = Kept()
    var choice = menu(kept)
    precondition(choice.kept == nil)
    choice.pick("sv")
    precondition(choice.asked == .init(kept: "sv", code: "sv") && choice.kept == nil && kept.writes == 0)
    choice.cancel()
    precondition(choice.asked == nil && kept.writes == 0 && kept.starts == 0)
    // The Mac's own Swedish is used, and its other languages stay, because it may only hear those.
    choice.pick("sv")
    choice.switchNow()
    precondition(kept.list == ["sv-SE", "en-SE", "fr-SE"] && kept.starts == 1 && choice.kept == "sv")
    // One the Mac doesn't have.
    choice = menu(kept, "sv")
    precondition(choice.kept == "sv")
    choice.pick("fi")
    choice.switchNow()
    precondition(kept.list == ["fi", "en-SE", "sv-SE", "fr-SE"])
    // Back to the language of the Mac.
    choice = menu(kept, "fi")
    choice.pick(nil)
    precondition(choice.asked == .init(kept: nil, code: "en"))
    choice.switchNow()
    precondition(kept.list == nil && kept.starts == 3)

    // What is on the screen already needs no new start.
    kept = Kept()
    choice = menu(kept)
    choice.pick("en")
    precondition(choice.asked == nil && kept.list == mac && kept.starts == 0 && choice.kept == "en")
    choice.pick(nil)
    precondition(choice.asked == nil && kept.list == nil && kept.starts == 0)
    // A Mac in a language Saga doesn't have shows English, or the next one it does have.
    choice = menu(kept, "sv", mac: ["nb-NO", "sv-SE"])
    choice.pick("da")
    choice.cancel()
    precondition(choice.kept == nil && choice.asked == nil)
    choice = menu(kept, "da", mac: ["nb-NO", "sv-SE"])
    choice.pick("fi")
    precondition(choice.asked?.code == "fi")
    // It couldn't start again: everything is as it was, and it says so.
    kept = Kept()
    kept.list = ["sv-SE", "en-SE"]
    choice = menu(kept, "sv", starts: false)
    choice.pick("es")
    choice.switchNow()
    precondition(choice.failed && choice.kept == "sv" && kept.list?.first == "sv-SE" && choice.asked != nil)
    choice.cancel()
    precondition(!choice.failed)

    // Every bit of what was stored comes back, also what Saga can't show.
    kept.list = ["fr-CA", "de-DE", "en-US"]
    choice = menu(kept, "fr", starts: false)
    choice.pick("es")
    choice.switchNow()
    precondition(kept.list == ["fr-CA", "de-DE", "en-US"] && choice.kept == "fr")
    // German comes first there, so Saga is in French, and the menu says so.
    kept.list = ["de-DE", "fr-FR"]
    choice = menu(kept, "fr")
    precondition(choice.kept == "fr")
    choice.pick(nil)
    choice.switchNow()
    precondition(kept.list == nil)
    // Nothing Saga can show. "Same as my Mac" still takes it away.
    kept.list = ["de-DE"]
    choice = menu(kept, mac: ["sv-SE"])
    choice.pick(nil)
    precondition(choice.asked?.code == "sv")
    choice.switchNow()
    precondition(kept.list == nil)

    precondition(
      LanguageChoice.all.map(\.name)
        == ["Dansk", "English", "Español", "Français", "Suomi", "Svenska", "हिन्दी"], "\(LanguageChoice.all)")
    print("The Language menu keeps, asks and goes back.")
  }
}

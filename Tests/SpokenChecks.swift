import Foundation

// What people say back to Saga in the languages it is shown in.
extension NativeChecks {
  static func spokenChecks() throws {
    // Asked in Swedish, answered in Swedish. English always counts.
    let send = ButtonOffer(label: "Send", role: .button, effect: .act, review: true)
    for (language, yes, no) in [
      ("sv", ["Ja", "ja tack!", "Ja, gör det.", "Okej"], ["Nej", "Nej tack.", "Avbryt", "gör det inte"]),
      ("fi", ["Kyllä", "Joo!", "Joo, tee se"], ["Ei", "Ei kiitos", "Peruuta", "Älä"]),
      ("da", ["Ja", "Ja tak", "Gør det"], ["Nej", "Annuller", "Lad være"]),
      ("fr", ["Oui", "Oui, vas-y !", "D'accord", "D’accord."], ["Non", "Non merci", "Annule", "Arrête !"]),
      ("hi", ["हाँ", "हां।", "जी हाँ", "ठीक है", "haan", "Kar do"], ["नहीं", "रहने दो", "nahi", "मत करो"]),
      ("es", ["Sí", "¡Sí, por favor!", "Vale", "Adelante"], ["No", "No, gracias", "Cancela", "Déjalo"]),
      ("en", ["Yes", "Yeah, go ahead"], ["No", "Never mind"]),
    ] {
      for (said, wanted) in yes.map({ ($0, true) }) + no.map({ ($0, false) }) + [("yes", true), ("no", false)] {
        var choice = ReviewChoice(send, language: language)
        precondition(choice.hearConversational(said) && choice.accepted == wanted, "\(language): \(said)")
        var site = ReviewChoice(website: true, language: language)
        site.hear(said)
        precondition(
          site.accepted == wanted || language == "en" && said != "yes" && said != "no", "\(language), site: \(said)")
      }
    }
    // Part of an answer is not an answer, and a yes in a language that isn't on the screen isn't one.
    for (language, said) in [
      ("sv", "Ja, men ändra ämnet först"), ("fr", "Oui, mais attends"), ("es", "No sé"), ("fi", "Kyllä sinä tiedät"),
      ("en", "ja"), ("en", "oui"), ("sv", "oui"), ("fr", "kyllä"), ("hi", "ja"), ("sv", ""),
    ] {
      var choice = ReviewChoice(send, language: language)
      precondition(!choice.hearConversational(said) && choice.accepted == nil, "\(language): \(said)")
    }
    // "Open it" opens, and never deletes or pays. "Si" is "if", unless somebody typed it.
    for (language, said) in [("sv", "Öppna den"), ("fr", "Ouvre-le"), ("es", "Ábrelo"), ("hi", "खोल दो"), ("en", "Open it")] {
      for label in ["Delete document", "Radera dokument", "Betala"] {
        var risky = ReviewChoice(ButtonOffer(label: label, role: .button, effect: .act, review: true), language: language)
        precondition(!risky.hearConversational(said) && risky.accepted == nil, "\(label): \(said)")
      }
      var tab = ReviewChoice(ButtonOffer(label: "Notes", role: .button, effect: .reveal, review: true), language: language)
      precondition(tab.hearConversational(said) && tab.accepted == true, said)
      var site = ReviewChoice(website: true, language: language)
      site.hear(said)
      precondition(site.accepted == true, said)
      for (label, shown) in [("run", nil), ("pay $49.99", nil), ("continue", "Delete account")] {
        let offer = ButtonOffer(label: label, role: .button, effect: .act, review: true, shown: shown)
        var other = ReviewChoice(offer, language: language)
        precondition(!other.hearConversational(said) && other.accepted == nil, "\(label): \(said)")
      }
      let browser = ButtonOffer(label: "open in browser", role: .button, effect: .act, review: true)
      var link = ReviewChoice(browser, language: language)
      precondition(link.hearConversational(said) && link.accepted == true, said)
    }
    var maybe = ReviewChoice(send, language: "es")
    precondition(maybe.hearConversational("Si") && maybe.accepted == nil)
    precondition(maybe.hearConversational("si", typed: true) && maybe.accepted == true)
    // Clearing a whole drawing without the bubble still takes the whole sentence.
    var clear = ReviewChoice(ButtonOffer(label: "Clear", role: .button, effect: .clear, review: true), language: "sv")
    clear.hear("Ja")
    precondition(clear.accepted == nil)
    clear.hear("Nej")
    precondition(clear.accepted == false)

    // A stop stops in every language. A sentence that only begins like one doesn't.
    for said in [
      "Stopp!", "Saga, stopp", "Hej Saga, sluta.", "avbryt", "Lopeta", "Annuller", "Hold op", "Arrête !",
      "arrêtez", "Basta", "रुको", "रुक जाओ", "ruko", "बंद करो", "Stop", "never mind",
    ] { precondition(LiveSpeech.classify(said) == .stop, said) }
    for said in ["Ja", "Okej", "tack", "Joo", "Oui", "merci", "Vale", "gracias", "हाँ", "अच्छा", "Uh-huh"] {
      precondition(LiveSpeech.classify(said) == .backchannel, said)
    }
    for said in [
      "Öppna den", "Ouvre-le", "Stoppa in bilden i brevet", "Para abrir la carta", "Lopeta musiikki", "Perú", "Basta de fotos",
      "Oui, la deuxième", "बस स्टॉप दिखाओ",
    ] { precondition(LiveSpeech.classify(said) == .command(said), said) }
    var live = LiveSpeech()
    precondition(!live.append("Para") && !live.append(" abrir la carta"))
    precondition(Answers.isStopAtOnce("Arrête", in: "fr") && !Answers.isStopAtOnce("Para", in: "es"))
    precondition(Answers.isStopAtOnce("Stopp", in: "sv") && !Answers.isStopAtOnce("Stopp", in: "fr"))
    // "Seis" stops a Finn and is only six to a Spaniard.
    for (said, theirs, others) in [("Seis", "fi", "es"), ("Para", "es", "sv"), ("Bas", "hi", "fr"), ("Détente", "es", "fr")] {
      precondition(Answers.isStop(said, in: [theirs]) && !Answers.isStop(said, in: [others, "en"]), said)
      precondition(!Answers.isStopAtOnce(said, in: others), said)
    }
    for said in [
      "Sluta lyssna", "Saga, lopeta kuuntelu", "Hold op med at lytte", "Arrête d'écouter !", "Deja de escuchar.",
      "सुनना बंद करो", "Stop listening",
    ] {
      var talk = LiveSpeech()
      precondition(LiveSpeech.endsListening(said) && LiveSpeech.classify(said) == .stop && talk.append(said), said)
    }
    // The rest of it can come after the task has stopped.
    for (first, more) in [("Arrête", " d’écouter"), ("Arrête", "d'écouter"), ("Stop", " med at lytte"), ("Stop", "listening"), ("Sluta", " lyssna.")] {
      var stop = SaidStop(first)
      precondition(stop.endsListening(with: more), first + more)
    }
    var stopped = SaidStop("Stop")
    precondition(!stopped.endsListening(with: " med") && stopped.endsListening(with: " at lytte"))
    var pieces = SaidStop("Stop")
    precondition(!pieces.endsListening(with: "listen") && pieces.endsListening(with: "ing"))
    var letters = SaidStop("Stop")
    for piece in [" l", "i", "s", "t", "en"] { precondition(!letters.endsListening(with: piece)) }
    precondition(letters.endsListening(with: "ing"))
    var polite = SaidStop("Okay, stop")
    precondition(polite.endsListening(with: " listening please"))
    precondition(!LiveSpeech.endsListening("Please don’t stop listening"))
    var opposite = SaidStop("Stop")
    precondition(!opposite.endsListening(with: "Don’t stop listening"))
    // "Avbryt" is a stop as a sentence, and a word at the end of another one.
    var idle = LiveSpeech()
    _ = idle.append("Skriv ordet")
    _ = idle.append(" avbryt")
    precondition(LiveSpeech.classify(idle.sentence) != .stop)
    idle.newSentence()
    _ = idle.append("Avbryt")
    precondition(LiveSpeech.classify(idle.sentence) == .stop)
    _ = idle.append(".")
    _ = idle.append(" Avbryt")
    precondition(LiveSpeech.classify(idle.sentence) == .stop)
    var late = SaidStop("Stop", now: .now - .seconds(5))
    precondition(!late.endsListening(with: " listening"))
    precondition(!LiveSpeech.endsListening("Sluta") && !LiveSpeech.endsListening("Lyssna på musik"))
    // An answer that arrives in pieces is only one when all of it is there.
    var answer = LiveSpeech()
    precondition(!answer.append("Si") && !answer.append(" no estás seguro, cancela"))
    precondition(Answers.isUnfinished("Si,", in: "es") && !Answers.isUnfinished("Sí", in: "es"))
    var unsure = ReviewChoice(send, language: "es")
    precondition(!unsure.hearConversational(answer.take()!) && unsure.accepted == nil)
    // Only a yes in the language on the screen opens the site Saga offered.
    let offer = [["request": "Can I play chess?", "outcome": "answered", "reply": "Would you like me to open chess.com?"]]
    for (said, asks) in [("Yes", false), ("Jo", SagaLanguage.code != "sv" && SagaLanguage.code != "da")] {
      let site = try PublicHomepage(host: "chess.com", request: said, recent: offer, confirm: false)
      precondition(site.review == asks, said)
    }

    // "Remember I use Paper for sketches", as the notebook suggests it.
    for (text, topic) in [
      ("Kom ihåg att jag använder Paper för skisser", "skisser"),
      ("Hej Saga, kom ihåg att jag använder Paper för skisser.", "skisser"),
      ("Muista, että käytän luonnoksiin Paper-ohjelmaa", "luonnoksiin"),
      ("Kom ihåg att jag använder Paper-appen för skisser", "skisser"),
      ("Husk, at jeg bruger Paper til skitser", "skitser"),
      ("Retiens que j’utilise Paper pour les croquis", "croquis"),
      ("याद रखो कि मैं स्केच के लिए Paper इस्तेमाल करूँ", "स्केच"),
      ("Recuerda que uso Paper para los bocetos", "bocetos"),
    ] {
      precondition(MemoryFact.wantsWrite(text), text)
      let fact = MemoryFact.fromRequest(text, topic: topic, value: "Paper", kind: .preference)
      precondition(fact?.value == "Paper" && fact?.topic == topic, text)
    }
    for text in [
      "Kom ihåg vad jag sa", "Kommer du ihåg det?", "Muista mitä sanoin", "Husk hvad jeg sagde", "Retiens ce que j’ai dit",
      "Recuerda dónde está", "याद रखो क्या कहा", "De sa kom ihåg Paper", "Huske",
    ] { precondition(!MemoryFact.wantsWrite(text), text) }
    for (text, topic, value) in [
      ("Kom ihåg att jag inte använder Paper för skisser", "skisser", "Paper"),
      ("Kom ihåg att mitt konto hos Paper heter Skiss", "Skiss", "Paper"),
      ("Recuerda que no uso Paper para bocetos", "bocetos", "Paper"),
      ("Retiens que mon adresse est Paper Studio", "Studio", "Paper"),
      ("Muista, että en käytä Paper luonnos", "luonnos", "Paper"),
      ("Kom ihåg att jag gillar Paper-tunna skisser", "skisser", "Paper"),
      ("Muista, että käytän luonnoksiin Paper-appium", "luonnoksiin", "Paper"),
      ("Recuerda que mi clave para Netflix es girasol", "Netflix", "girasol"),
    ] {
      precondition(MemoryFact.fromRequest(text, topic: topic, value: value, kind: .preference) == nil, text)
    }

    for text in ["Recuerda que no uso Paper para bocetos", "Remember I don’t use Paper for sketches"] {
      precondition(MemoryFact.wantsWrite(text) && !MemoryFact.isClear(text), text)
    }
    precondition(
      MemoryFact.fromRequest(
        "Remember I use Paper-apple for sketches", topic: "sketches", value: "Paper", kind: .preference) == nil)

    // "Like yesterday" means the same day in all of them.
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = TimeZone(identifier: "UTC")!
    let noon = Date(timeIntervalSince1970: 1_798_000_000)
    func wish(_ text: String) -> LookBack.Wish? { LookBack.Wish(text, now: noon, calendar: utc) }
    let same = wish("Do it like yesterday")!
    for text in [
      "Gör det som igår", "Gör det precis som i går, tack", "Tee se kuten eilen", "Gør det ligesom i går",
      "Fais-le comme hier", "Hazlo como ayer", "कल की तरह करो", "इसे कल की तरह कर दो", "kal ki tarah karo",
    ] {
      let found = wish(text)
      precondition(
        found?.kind == .again && found?.from == same.from && found?.to == same.to && found?.names == false,
        "\(text): \(String(describing: found))")
    }
    for text in ["Vad gjorde jag igår?", "Mitä tein eilen?", "Hvad lavede jeg i går?", "Qu’est-ce que j’ai fait hier ?", "¿Qué hice ayer?", "मैंने कल क्या किया?"] {
      let found = wish(text), asked = wish("What did I do yesterday?")!
      precondition(found?.kind == .question && found?.from == asked.from && found?.asks == true, text)
    }
    let card = wish("Rita ett kort till Ada som igår")
    precondition(card?.kind == .again && card?.topic.contains("ada") == true && card?.names == true)
    precondition(wish("Öppna nyheterna som vanligt")?.kind == .usual)
    for text in ["Tidningen från igår", "Eilen satoi", "कल मीटिंग है", "Como siempreviva", "Öppna DN"] {
      precondition(wish(text) == nil, text)
    }
    try spokenOnScreen()
    print("Answers, stops, things to remember and earlier days in seven languages passed.")
  }

  /// Whatever a screen tells people to say has to work when they say it.
  private static func spokenOnScreen() throws {
    let marks = /[“”«]\s?(.+?)[.]?\s?[”»]/
    for language in ["da", "es", "fi", "fr", "hi", "sv"] {
      let file = "Resources/\(language).lproj/Localizable.strings"
      guard let words = NSDictionary(contentsOfFile: file) as? [String: String] else { throw Stop.screen }
      func example(_ key: String) -> String {
        guard let text = words[key], let found = text.firstMatch(of: marks) else {
          preconditionFailure("\(language) has no example in: \(key)")
        }
        return String(found.1)
      }
      for key in [
        "I couldn’t identify one preference. Try “Remember I use the Paper app for sketches.”",
        "Say “Remember I use Paper for sketches” and it shows up here. I may also pick up an app or site you keep asking for.",
      ] {
        let said = example(key)
        let topic = said.split(separator: " ").map(String.init).last { word in
          ["skitse", "boceto", "piirro", "luonno", "croquis", "स्केच", "skiss"].contains { word.hasPrefix($0) }
        }
        precondition(topic != nil, "\(language): \(said)")
        let fact = MemoryFact.fromRequest(said, topic: topic!, value: "Paper", kind: .preference)
        precondition(fact != nil, "\(language): \(said)")
      }
      let again = example("Say “like yesterday” and %@ gets the lines that fit.")
      precondition(LookBack.Wish(again, now: Date(), calendar: .current)?.kind == .again, "\(language): \(again)")
      for key in words.keys where key.hasPrefix("Yes, ") {
        let first = String(words[key]!.prefix { $0 != "," && $0 != " " })
        precondition(Answers.isYes(first, in: language), "\(language): \(words[key]!)")
      }
    }
  }
}

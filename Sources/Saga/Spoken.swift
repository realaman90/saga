import Foundation

// Short answers in the languages Saga is shown in. When Saga asks in Swedish, "ja" has to count.
//
// A yes lets something happen, so only English and the language on the screen count. A stop only
// ever stops, so that one counts in every language where it can't be another word. A whole answer has to fit, never a part of it:
// "ja, men vänta" is something new to do.
enum Answers {
  private static let yes = plain([
    "da": [
      "ja", "jo", "jep", "ok", "okay", "ja tak", "gør det", "ja gør det", "bare gør det", "åbn", "åbn den",
      "ja åbn den", "fortsæt", "ja fortsæt", "godkend", "bekræft", "selvfølgelig", "kør",
    ],
    "es": [
      "sí", "sí sí", "vale", "sí vale", "ok", "claro", "claro que sí", "por supuesto", "hazlo", "sí hazlo",
      "sí por favor", "adelante", "sí adelante", "ábrelo", "ábrela", "sí ábrelo", "sí ábrela", "de acuerdo",
      "continúa", "sí continúa", "confirma", "confirmo",
    ],
    "fi": [
      "kyllä", "joo", "juu", "jep", "ok", "okei", "selvä", "tee se", "tee niin", "joo tee se", "kyllä tee se",
      "kyllä kiitos", "joo kiitos", "anna mennä", "avaa", "avaa se", "joo avaa se", "kyllä avaa se", "jatka",
      "joo jatka", "kyllä jatka", "hyväksy", "vahvista", "totta kai",
    ],
    "fr": [
      "oui", "ouais", "oui oui", "ok", "d’accord", "oui d’accord", "vas-y", "oui vas-y", "allez-y",
      "oui allez-y", "fais-le", "oui fais-le", "faites-le", "oui faites-le", "oui s’il te plaît",
      "oui s’il vous plaît", "ouvre", "ouvre-le", "oui ouvre-le", "ouvrez-le", "oui ouvrez-le", "continue",
      "oui continue", "continuez", "confirme", "je confirme", "bien sûr",
    ],
    "hi": [
      "हाँ", "हां", "हाँ जी", "जी हाँ", "हां जी", "जी हां", "ठीक है", "हाँ ठीक है", "ओके", "कर दो", "कर दीजिए",
      "हाँ कर दो", "हां कर दो", "हाँ कर दीजिए", "हां कर दीजिए", "खोलो", "खोल दो", "खोलिए", "हाँ खोलो",
      "हां खोलो", "हाँ खोल दो", "हां खोल दो", "ok", "haan", "haan ji", "ji haan", "theek hai", "thik hai",
      "kar do", "haan kar do", "khol do", "haan khol do", "kholo",
    ],
    "sv": [
      "ja", "japp", "jo", "jodå", "jadå", "ok", "okej", "visst", "absolut", "gärna", "ja gärna", "ja tack",
      "gör det", "ja gör det", "kör", "ja kör", "öppna", "öppna den", "ja öppna", "ja öppna den", "fortsätt",
      "ja fortsätt", "godkänn", "bekräfta", "självklart",
    ],
  ])
  private static let no = plain([
    "da": ["nej", "nej tak", "annuller", "stop", "lad være", "gør det ikke", "nej gør det ikke", "glem det", "spring over", "ikke nu"],
    "es": ["no", "no gracias", "cancela", "cancelar", "para", "detente", "déjalo", "no déjalo", "olvídalo", "no lo hagas", "ahora no"],
    "fi": ["ei", "ei kiitos", "peruuta", "peru", "lopeta", "seis", "älä", "älä tee", "älä tee sitä", "ei älä", "anna olla", "jätä väliin", "ei nyt"],
    "fr": [
      "non", "non merci", "annule", "annuler", "annulez", "stop", "arrête", "arrêtez", "laisse tomber",
      "laissez tomber", "ne fais pas ça", "ne faites pas ça", "pas maintenant",
    ],
    "hi": [
      "नहीं", "नही", "जी नहीं", "मत करो", "मत कीजिए", "रहने दो", "रहने दीजिए", "रुको", "रुकिए", "रुक जाओ", "बस",
      "रद्द करो", "रद्द करें", "कैंसल", "कैंसिल", "अभी नहीं", "nahi", "nahin", "ji nahi", "mat karo", "rehne do",
      "ruko", "bas",
    ],
    "sv": ["nej", "nä", "nej tack", "avbryt", "stopp", "stoppa", "sluta", "låt bli", "nej låt bli", "gör det inte", "nej gör det inte", "strunta i det", "hoppa över", "inte nu"],
  ])
  /// Clear enough to act on while somebody is still talking, in the language on the screen.
  private static let stopsAtOnce = plain([
    "es": ["detente"], "fi": ["seis"], "fr": ["arrête", "arrêtez"], "hi": ["रुको", "रुकिए", "रुक जाओ", "बस"],
    "sv": ["stopp"],
  ])
  private static let stops = plain([
    "da": ["annuller", "hold op", "stop nu"],
    "es": ["detente", "para", "para ya", "cancela", "basta"],
    "fi": ["seis", "lopeta", "peruuta", "keskeytä"],
    "fr": ["arrête", "arrêtez", "annule", "annulez"],
    "hi": [
      "रुको", "रुकिए", "रुक जाओ", "रुक जा", "बस", "बंद करो", "बंद कीजिए", "ruko", "ruk jao", "bas", "band karo",
    ],
    "sv": ["stopp", "stoppa", "avbryt", "sluta"],
  ])
  /// Another word in one of the other languages: "seis" is six in Spanish, and "bas" is low in French.
  /// These need their own language on this Mac, and never count while Saga is in one of those others.
  private static let onlyThere = [
    "seis": ["es"], "para": [], "detente": ["fr"], "bas": ["da", "fr", "sv"],
  ]
  /// The task and the microphone.
  private static let stopsListening = Set(plain([
    "sluta lyssna", "sluta lyssna på mig", "lopeta kuuntelu", "lopeta kuunteleminen", "älä kuuntele",
    "stop med at lytte", "hold op med at lytte", "lad være med at lytte", "arrête d’écouter",
    "arrêtez d’écouter", "arrête de m’écouter", "arrêtez de m’écouter", "n’écoute plus", "n’écoutez plus",
    "deja de escuchar", "deja de escucharme", "para de escuchar", "no escuches más", "सुनना बंद करो",
    "सुनना बंद कीजिए", "सुनना बंद कर दो", "सुनना बंद करें", "sunna band karo",
  ]))
  /// "Open it" answers a question about opening something, and nothing else.
  private static let opening = plain([
    "open", "öppna", "avaa", "åbn", "ouvre", "ouvrez", "ouvrir", "ábrelo", "ábrela", "abre", "abrir",
    "खोलो", "खोल", "खोलिए", "खोलें", "khol", "kholo",
  ]) as Set<String>
  /// Said along the way, while Saga works. "Open it" is something to do, so that isn't one.
  private static let nods = Set(yes.values.joined()).union(plain([
    "bra", "tack", "toppen", "perfekt", "fint", "hyvä", "kiitos", "hienoa", "tak", "godt", "super", "merci",
    "parfait", "très bien", "c’est bon", "gracias", "perfecto", "muy bien", "bien", "genial", "अच्छा",
    "बढ़िया", "धन्यवाद", "शुक्रिया", "सही है", "accha", "shukriya",
  ])).filter { !opens($0) }

  static func isYes(_ said: String, in language: String = SagaLanguage.code) -> Bool {
    yes[language]?.contains(plain(said)) == true
  }
  /// It is about opening something.
  static func opens(_ said: String) -> Bool {
    plain(said).split(separator: " ").contains { opening.contains(String($0)) }
  }
  /// "Si" without its accent is "if". Said out loud, the rest may still be on its way: "Si no estás seguro …"
  static func isUnfinished(_ said: String, in language: String = SagaLanguage.code) -> Bool {
    language == "es" && plain(said) == "si"
      && !said.precomposedStringWithCanonicalMapping.lowercased().contains("í")
  }
  static func isNo(_ said: String, in language: String = SagaLanguage.code) -> Bool {
    no[language]?.contains(plain(said)) == true
  }
  static func isStop(_ said: String, in languages: [String] = SagaLanguage.theirs) -> Bool {
    let words = withoutName(said)
    return stopsListening.contains(words)
      || stops.contains { language, list in
        guard list.contains(words) else { return false }
        guard let others = onlyThere[words] else { return true }
        return languages.contains(language) && !others.contains(languages.first ?? "")
      }
  }
  static func isStopAtOnce(_ said: String, in language: String = SagaLanguage.code) -> Bool {
    stopsAtOnce[language]?.contains(withoutName(said)) == true
  }
  /// With or without the spaces, because it can come in pieces.
  static func isStopListening(_ said: String) -> Bool {
    stopsListeningTogether.contains(withoutName(said).filter { $0 != " " })
  }
  private static let stopsListeningTogether = Set(stopsListening.map { $0.filter { $0 != " " } })
  static func isNod(_ said: String) -> Bool { nods.contains(plain(said)) }

  /// The words alone: no capitals, accents, commas or full stops.
  static func plain(_ text: String) -> String {
    normalized(text.precomposedStringWithCanonicalMapping)
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
  }
  private static func plain(_ list: [String]) -> Set<String> { Set(list.map(plain)) }
  private static func plain(_ lists: [String: [String]]) -> [String: Set<String>] {
    lists.mapValues { plain($0) }
  }
  private static func withoutName(_ said: String) -> String {
    plain(said).replacing(/^(?:(?:hey|hej|hei|salut|hola|अरे) )?saga\x20/, with: "")
  }
}

// MARK: - "Remember that …"

/// "Kom ihåg att jag använder Paper för skisser." Engine/spoken.ts has the same words.
enum Remembering {
  private struct Tongue {
    let start: [String]
    /// "Remember what I said" asks for something and tells nothing.
    let asks: Set<String>
    /// "Not", "without", "if": too easy to get wrong for something that is kept.
    let unsure: Set<String>
    /// Nobody needs these kept to get their things done.
    let personal: Set<String>
    init(start: [String], asks: [String], unsure: [String], personal: [String]) {
      self.start = start.map { Answers.plain($0) }
      self.asks = Set(asks.map { Answers.plain($0) })
      self.unsure = Set(unsure.map { Answers.plain($0) })
      self.personal = Set(personal.map { Answers.plain($0) })
    }
  }
  private static let tongues: [String: Tongue] = [
    "da": Tongue(
      start: ["husk"],
      asks: ["hvad", "hvilken", "hvilket", "hvilke", "hvornår", "hvem", "hvorfor", "hvordan", "hvor", "om"],
      unsure: ["ikke", "aldrig", "uden", "undtagen", "hvis", "medmindre", "i stedet"],
      personal: ["privat", "inkognito", "hemmelig", "adresse", "telefon", "mail", "bank", "konto", "kort", "besked"]),
    "es": Tongue(
      start: ["recuerda", "acuérdate de", "acuérdate", "ten en cuenta"],
      asks: ["cuál", "cuándo", "quién", "por qué", "cómo", "dónde", "si", "lo que"],
      unsure: ["no", "nunca", "jamás", "sin", "salvo", "excepto", "si", "en vez"],
      personal: ["privado", "privada", "incógnito", "secreto", "dirección", "teléfono", "correo", "banco", "cuenta", "tarjeta", "mensaje"]),
    "fi": Tongue(
      start: ["muista", "pidä mielessä"],
      asks: ["mitä", "mikä", "milloin", "kuka", "miksi", "miten", "missä", "mihin"],
      unsure: ["ei", "en", "et", "älä", "ilman", "paitsi", "jos", "sen sijaan"],
      personal: ["yksityinen", "yksityisesti", "salainen", "osoite", "osoitteeni", "puhelin", "puhelinnumeroni", "sähköposti", "sähköpostini", "pankki", "tili", "tilini", "kortti", "korttini", "viesti"]),
    "fr": Tongue(
      start: ["retiens", "retenez", "souviens-toi", "souvenez-vous", "rappelle-toi", "rappelez-vous", "n’oublie pas", "n’oubliez pas"],
      asks: ["ce que", "ce qui", "quoi", "quel", "quelle", "quand", "pourquoi", "comment", "où", "si", "qui"],
      unsure: ["ne", "n", "pas", "jamais", "sans", "sauf", "si", "au lieu"],
      personal: ["privé", "privée", "secret", "adresse", "téléphone", "mail", "e-mail", "banque", "compte", "carte", "message"]),
    "hi": Tongue(
      start: ["याद रखो", "याद रखना", "याद रखिए", "याद रखिएगा", "yaad rakho", "yaad rakhna"],
      asks: ["क्या", "कब", "कौन", "क्यों", "कैसे", "कहाँ", "kya", "kab", "kaun", "kyun", "kaise", "kahan"],
      unsure: ["नहीं", "मत", "कभी", "बिना", "अगर", "सिवाय", "nahi", "nahin", "mat", "bina", "agar"],
      personal: ["निजी", "प्राइवेट", "गुप्त", "पता", "फ़ोन", "फोन", "ईमेल", "बैंक", "खाता", "कार्ड", "मैसेज"]),
    "sv": Tongue(
      start: ["kom ihåg", "lägg på minnet"],
      asks: ["vad", "vilken", "vilket", "vilka", "när", "vem", "varför", "hur", "var", "om"],
      unsure: ["inte", "aldrig", "utan", "förutom", "ifall", "såvida", "istället", "i stället"],
      personal: ["privat", "inkognito", "hemlig", "hemligt", "adress", "telefon", "mejl", "mail", "bank", "konto", "kort", "meddelande"]),
  ]
  private static let politely =
    /^(?:(?:hey|hej|hei|salut|hola|saga|please|snalla|por favor|s il te plait|s il vous plait|कृपया|प्लीज़|प्लीज) )+/

  /// "-appia", "-appen", "-ohjelmaa": the word for app, tied to the app's name.
  static let appWord =
    /-(?:app(?:en|ens|ar|arna)|appi(?:a|n|in|lla|lle|lta|ssa|sta|ksi|t)?|(?:ohjelm|sovellu)\p{L}{1,8}|program(?:met|mets)?)(?![\p{L}\p{M}\p{N}\-+])/
    .ignoresCase()

  /// What comes after "remember", and in which language. Nil when it isn't that.
  private static func split(_ text: String) -> (rest: String, tongue: Tongue)? {
    let line = Answers.plain(text).replacing(politely, with: "")
    for tongue in tongues.values {
      for start in tongue.start where line.hasPrefix(start + " ") {
        let rest = String(line.dropFirst(start.count + 1))
        return tongue.asks.contains { (rest + " ").hasPrefix($0 + " ") } ? nil : (rest, tongue)
      }
    }
    return nil
  }
  static func isAsked(_ text: String) -> Bool { split(text) != nil }
  /// Clear, and nothing somebody would rather keep to themselves.
  static func isPlain(_ text: String) -> Bool {
    guard let (rest, tongue) = split(text) else { return true }
    let line = " " + rest + " "
    return !tongue.unsure.union(tongue.personal).contains { line.contains(" " + $0 + " ") }
  }
}

// MARK: - "Like yesterday"

/// The ways to point at an earlier day, put into the English that LookBack reads.
enum PointingBack {
  private static let phrases: [(english: String, said: [String])] = [
    ("like yesterday", [
      "som igår", "som i går", "ligesom i går", "ligesom igår", "kuten eilen", "niin kuin eilen",
      "comme hier", "como ayer", "कल की तरह", "कल जैसा", "कल जैसे", "kal ki tarah", "kal jaisa",
    ]),
    ("like last week", [
      "som förra veckan", "som i sidste uge", "som sidste uge", "ligesom i sidste uge",
      "kuten viime viikolla", "comme la semaine dernière", "como la semana pasada",
      "पिछले हफ़्ते की तरह", "पिछले हफ्ते की तरह",
    ]),
    ("like last time", [
      "som förra gången", "som sist", "som sidst", "som sidste gang", "ligesom sidst",
      "ligesom sidste gang", "kuten viimeksi", "kuten viime kerralla", "comme la dernière fois",
      "como la última vez", "पिछली बार की तरह", "pichli baar ki tarah",
    ]),
    ("as usual", [
      "som vanligt", "som sædvanlig", "som altid", "ligesom altid", "kuten yleensä", "kuten aina",
      "comme d’habitude", "como siempre", "como de costumbre", "हमेशा की तरह", "hamesha ki tarah",
    ]),
    ("what did i do yesterday", [
      "vad gjorde jag igår", "vad gjorde jag i går", "mitä tein eilen", "hvad lavede jeg i går",
      "qu’est-ce que j’ai fait hier", "qué hice ayer", "मैंने कल क्या किया", "kal maine kya kiya",
    ]),
  ].map { ($0.0, $0.1.map(Answers.plain)) }
  /// Words that name nothing: "do it", "the same", "please".
  static let empty = Set([
    "gör", "göra", "det", "den", "så", "precis", "likadant", "samma", "sak", "igen", "på", "sätt", "tack", "en", "ett",
    "gør", "ligesom", "lige", "samme", "igen", "måde", "tak", "et",
    "tee", "se", "sama", "samalla", "tavalla", "ihan", "samoin", "uudelleen", "kiitos",
    "fais", "faites", "le", "la", "les", "fais-le", "faites-le", "ça", "même", "chose", "pareil", "encore", "un", "une",
    "hazlo", "haz", "lo", "mismo", "igual", "otra", "vez", "el", "los", "las", "una",
    "यह", "ये", "इसे", "वैसा", "वैसे", "ही", "करो", "कर", "दो", "कीजिए", "बिल्कुल", "yeh", "ise", "waisa", "hi", "karo",
  ].map { Answers.plain($0) }.flatMap { $0.split(separator: " ").map { Words.stem(String($0)) } })

  /// Nil when nobody said any of it.
  static func english(_ text: String) -> String? {
    let line = " " + Answers.plain(text) + " "
    // The longest one, so "som sidste gang" isn't cut short.
    let found = phrases.flatMap { phrase in phrase.said.map { (english: phrase.english, said: $0) } }
      .filter { line.contains(" " + $0.said + " ") }.max { $0.said.count < $1.said.count }
    return found.map {
      line.replacingOccurrences(of: " " + $0.said + " ", with: " " + $0.english + " ")
        .trimmingCharacters(in: .whitespaces)
    }
  }
}

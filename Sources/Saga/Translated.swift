import Foundation

// Saga's own words, in the person's language. The English text is the key, so the code reads as it
// looks on screen. The others are in Resources/<language>.lproj/Localizable.strings.
//
// SwiftUI looks up Text("…") and Button("…") by itself. Everything else that a person reads or
// hears goes through `translated`. Words for a model, a server, a file or the log never do.

func translated(_ words: String.LocalizationValue) -> String {
  String(localized: words, bundle: .main)
}

/// For words that come from the engine or were kept by name. They are listed where they are made.
func translated(kept words: String) -> String {
  Bundle.main.localizedString(forKey: words, value: words, table: nil)
}

enum SagaLanguage {
  /// The folders in Resources. A test compares them.
  static let all = ["da", "en", "es", "fi", "fr", "hi", "sv"]
  /// The texts of one of them, for the question in that language.
  static func words(in code: String) -> Bundle {
    Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
  }
  /// The language Saga shows, not the first one of the Mac. English when it has none of theirs.
  static let code = Bundle.main.preferredLocalizations.first ?? "en"
  /// That one, and the ones this person set up on the Mac.
  static let theirs: [String] = [code] + Locale.preferredLanguages.compactMap {
    Locale.Language(identifier: $0).languageCode?.identifier
  }
  /// Dates and numbers in the same language as the words around them, the way this Mac writes them.
  static let locale: Locale = {
    let here = Locale.current
    return here.language.languageCode == Locale.Language(identifier: code).languageCode
      ? here : Locale(identifier: code == "en" ? "en_GB" : code)
  }()
  /// For "a, b and c". Without this, English on many Macs gets one more comma.
  static let lists = code == "en" ? Locale(identifier: "en_GB") : locale
}

extension String {
  /// For the middle of a sentence. Only the first letter, so "Found on this Mac" keeps its Mac.
  var startingSmall: String { prefix(1).lowercased() + dropFirst() }
}

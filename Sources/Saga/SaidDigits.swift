import Foundation

/// "Four eight two one" is a number, too, and so is "fyra åtta två ett". A code that opens a door is
/// often only said. `Desktop/core/src/memory/asked.rs` has the same words.
enum SaidDigits {
  private static let english = [
    "zero": "0", "oh": "0", "one": "1", "two": "2", "three": "3", "four": "4", "five": "5", "six": "6",
    "seven": "7", "eight": "8", "nine": "9", "ten": "10", "eleven": "11", "twelve": "12",
    "thirteen": "13", "fourteen": "14", "fifteen": "15", "sixteen": "16", "seventeen": "17",
    "eighteen": "18", "nineteen": "19", "twenty": "20", "thirty": "30", "forty": "40", "fifty": "50",
    "sixty": "60", "seventy": "70", "eighty": "80", "ninety": "90", "hundred": "00", "double": "0",
  ]
  /// Zero to nine in the other languages. One of these alone is often another word, in the same
  /// language or in English: "from 100 to 200" has a Danish two in it. So only three in a row count.
  private static let others: [[String: String]] = [
    "noll ett/en två tre fyra fem sex sju åtta nio",
    "nul en/et to tre fire fem seks syv otte ni",
    "nolla yksi kaksi kolme neljä viisi kuusi seitsemän kahdeksan yhdeksän",
    "zéro un/une deux trois quatre cinq six sept huit neuf",
    "cero uno/una dos tres cuatro cinco seis siete ocho nueve",
    "शून्य एक दो तीन चार पांच/पाँच छह/छः सात आठ नौ",
  ].map { names in
    var digits = [String: String]()
    for (digit, words) in names.split(separator: " ").enumerated() {
      for word in words.split(separator: "/") { digits[bare(normalized(String(word)))] = String(digit) }
    }
    return digits
  }

  private static func bare(_ word: some StringProtocol) -> String {
    let isPart: (Character) -> Bool = { $0.isLetter || $0.isNumber }
    guard let first = word.firstIndex(where: isPart), let last = word.lastIndex(where: isPart) else { return "" }
    return String(word[first...last])
  }

  /// The same text with those words as digits.
  static func inDigits(_ text: String) -> String {
    // "Four-eight-two-one", too.
    var letters = Array(normalized(text))
    for at in letters.indices.dropFirst().dropLast()
    where "-‐‑–".contains(letters[at]) && letters[at - 1].isLetter && letters[at + 1].isLetter {
      letters[at] = " "
    }
    var words = String(letters).split(separator: " ").map(String.init)
    for names in others {
      let digits = words.map { names[bare($0)] }
      var at = 0
      while at < words.count {
        var end = at
        while end < words.count, digits[end] != nil { end += 1 }
        if end - at >= 3 { for here in at..<end { words[here] = digits[here]! } }
        at = max(end, at + 1)
      }
    }
    return words.map { english[bare($0)] ?? $0 }.joined(separator: " ")
  }

  private static let harmless =
    #/
      \b(?:(?:postal|post|zip|area|country|error|status|exit|source|qr|bar|dress|colou?r|paint|promo|discount|vs
      |studio|claude|visual)[\ \-]{0,2}codes?|code\ (?:postal|erreur|d.erreur|source|barres?|promo|oss|of|review)
      |(?:post|fel|fejl|kall|kilde|streck|streg|farg|farve|rabatt?|lands|qr-?)kod(?:e|er|en|erna)?
      |(?:posti|virhe|lahde|viiva|vari|maa|alennus|qr-?)koodi(?:n|ni)?
      |codigos?\ (?:postal|de\ error|fuente|de\ barras|promocional|qr))\b
    /#
  private static let code =
    #/
      \b(?:pin|codes?|passcode|combination|otp|cvv|cvc|\w*kod(?:e|er|en|erna)?|\w*koodi(?:n|ni)?|codigos?|पिन|कोड)\b
    /#

  /// It says that something is a code that opens something, such as "door code" or "CVV". A postal code
  /// opens nothing, and neither does the code of a program.
  static func namesCode(_ text: String) -> Bool {
    let line = normalized(text)
    return line.firstMatch(of: code) != nil && line.firstMatch(of: harmless) == nil
  }
  /// And there is a number with it. `line` is from `inDigits`.
  static func hasCode(_ line: String) -> Bool {
    line.firstMatch(of: /(?:\d[ -]?){3}/) != nil && namesCode(line)
  }
  /// Four digits said one by one, or a shorter code that says it is one.
  static func hasNumber(_ text: String) -> Bool {
    let line = inDigits(text)
    return hasCode(line) || runs(line).contains { run in
      run.split { $0.count != 1 }.contains { $0.count >= 4 }
    }
  }
  /// "Forty eight twenty one" is a code more often than not, but "Eighteen Twelve" is a year or a piece
  /// of music, and "one hundred twenty" is how many. This is for what is new. Nothing is deleted for it.
  static func mayBeCode(_ text: String) -> Bool {
    let line = inDigits(text)
    return hasNumber(text) || runs(line).contains { run in
      run.joined().count >= 4 && !run.contains("00") && !isYear(run)
    }
  }
  /// The numbers that stand next to each other.
  private static func runs(_ line: String) -> [[String]] {
    line.split(separator: " ").map { bare($0) }
      .split { $0.isEmpty || !$0.allSatisfy(\.isNumber) }.map(Array.init)
  }
  private static func isYear(_ run: [String]) -> Bool {
    guard let century = Int(run[0]), run[0].count == 2, (10...20).contains(century) else { return false }
    let rest = run.dropFirst().map(\.count)
    return rest == [2] || rest == [2, 1] && run[1].hasSuffix("0") || rest == [1, 1] && run[1] == "0"
  }
}

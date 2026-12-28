import AppKit
import Carbon
import CoreGraphics

// What is private is the value, never the word. A page with a Log In button or "Forgot password?"
// says nothing secret, and Saga has to be able to see it and talk about it. A real key, card number
// or password does. Engine/safety.ts keeps the same rule.
extension Sharing {
  private static let keys =
    /\b(?:(?:sk[-_]|gh[pousr]_|github_pat_|xox[abprs]-|eyj)[a-z0-9._-]{10,}|akia[0-9a-z]{12,}|aiza[a-z0-9_-]{20,}|bearer [a-z0-9._-]{10,})|-----begin [a-z ]*private key/
  static let secretName =
    "(?:pass(?:word|code|[ -]?phrase)s?|pin(?: code| number)?|security code|cvv|cvc|(?:one.time|verification|authentication|2fa|login|recovery|backup) (?:pass)?(?:code|key|phrase)|seed phrase|access token|api[ _-]?key|(?:client |private |secret )(?:key|secret|token)|losenord(?:et)?|card number|account number)"
  // Also without the space behind it, as text read from a picture may be. "Password issue" says nothing.
  private static let says =
    #"(?:is(?!su(?:e|ing)|n['’]?t|ola|land)|are(?!as?\b|n['’]?t|nde)|was(?!n['’]?t|h|te)|ar\b)"#
  private static let told = try! Regex(
    #"\b"# + secretName + #"\s*(?:"# + says + #"(?:\s*:)?|[:=])\s*["“”'‘’]?([^\s"“”'‘’,;!?]+)"#,
    as: (Substring, Substring).self)
  private static let numbered = try! Regex(
    #"\b"# + secretName
      + #"[ #:]*\d(?:[ -]?\d){2,}|pass(?:word|code)[^\s\p{L}]*\d|pass(?:word|code) (?=\S*\d)(?=\S*[a-z])\S{5,}"#,
    as: Substring.self)
  // "482913 is your login code", "your code is 482913" and "type my password sunflower" say it
  // another way round. A zip code or a promo code opens nothing.
  private static let otherCode =
    #"(?!(?:zip|postal|post|area|promo\p{L}*|discount|coupon|voucher|country|dress|source|error|status|product|referral|colou?r|bar|qr|order|booking|tracking|reservation)\b)"#
  // "My code is 1000 lines long." What an SMS says behind its code is not that: "482913 Tokens expire".
  private static let measure =
    #"(?:[.,]\d+)?\s*(?:%|(?:times|percent|lines?|rows?|words?|characters?|chars?|bytes?|kb|mb|files?|functions?|tokens?)(?= (?:long|of|in|and|or|but|now|too|so|at|for|with|per|after|before|because|that|which|already|right|larger|smaller|bigger|shorter|longer)\b|\s*(?:[.,;:!?)]|$))|(?:x|ms|seconds?|minutes?) (?:slower|faster|quicker|long|longer|late|behind|ahead)\b)"#
  private static let sentCode = try! Regex(
    #"\b(?:\d{4}[ -]\d{4}|\d{3}[ -]?\d{1,5}|\d{2}(?:[ -]\d{2}){2,15}) (?:is|ar) (?:(?:your|din) (?:"# + otherCode
      + #"\S+ ){0,3}(?:pass)?(?:code|kod|pin)|(?:my|the|your) "# + secretName
      + #")\b|\b(?:your|my) (?:"# + otherCode + #"\S+ ){0,3}code\s*(?:is|:)\s*\d{3}[ -]?\d{1,5}(?!\d|x\b|"# + measure + ")",
    as: Substring.self)
  // "Your OTP is 482913", "482913 is your OTP", and a button that says "Copy code 482 913".
  private static let onceCode = try! Regex(
    #"\b(?:\#(once)(?:(?: (?:for|to|from|at|on)(?: [^\s\d:]+){1,4}?)?\s*(?:is|ar|[:=])|)[\s:=#]*\#(sixDigits)|copy (?:(?:the|this|your) )?(?:(?:login|sms|security) )?code[\s:=#]*\#(copied))|\b\#(sixDigits) (?:is|ar) (?:(?:your|my|the|din) )?(?:\S+ ){0,2}\#(once)\b"#,
    as: Substring.self)
  private static let once = "(?:otp|one.time (?:pass)?(?:code|word))(?: (?:code|number|pin))?"
  // Not the beginning of a date or a phone number.
  private static let sixDigits = #"(?:\d{4}[ -]\d{4}|\d{3}[ -]?\d{1,5})\b(?![-.:/]\d)"#
  // A phone number and a date have spaces in them, too: "Copy code 415 555 0123".
  private static let copied =
    #"(?:\d{5,8}\b(?![-.:/]\d)|\#(sixDigits)(?! \d{2,4}(?![:\d])))(?!\#(measure))"#
  private static let spoken =
    /\b(?:type|enter|use|write|put|paste|fill|input|try|add)(?: in)? (?:(?:my|the|this|his|her|our|their) )?(?:\S+ )?(?:password|passcode|pass[ -]?phrase|pin|losenord(?:et)?) ["“'‘]?([^\s"“”'‘’,;.!?]+)/
  private static let notSpoken =
    /(?:fields?|box(?:es)?|managers?|page|screen|section|prompt|input|please|again|now|then|into|instead|hint|rules?|policy|generator|settings|code|number|tab|button|link|option|autofill|help|you|i|we|it|that|this|which|saved|as|one|once|after|before|because|using|via|while|until|since|first|last|twice|automatically|manually|correctly|protection|reset|over|out|up|so)/
  // "Your password is wrong" tells nobody the password.
  private static let saysNothing =
    /(?:wrong|incorrect|invalid|required|needed|necessary|mandatory|optional|too|not|no|missing|expired|weak|strong|reset|saved|stored|correct|right|hidden|empty|blank|safe|secure|protected|the|an?|in|on|at|for|from|with|by|of|to|never|always|used|case|different|same|gone|forgotten|being|been|set|changed|updated|sent|shown|displayed|here|there|below|above|under|next|asked|entered|accepted|what|where|when|why|how|if|and|or|but|fel|inte|sparat|pa|sa|en|ett|[•●∙·*.…_-]+)/

  // Words that make a line a sentence. "Correct horse battery staple" has none of them, and "wrong,
  // please try again" does. English and Swedish, without their accents.
  private static let inSentence = Set(
    (
      "the an and or but for are is was were been being not no from its our your my his her their how has have had " +
      "to of in on by at be do does did if we you as with than then that this these those when while after before " +
      "until since because though although however unless unlike instead according consider please try tries again " +
      "enough yet only every each any all must should can cannot will would could may might so too very really " +
      "quite here there now later first also just still already always never sometimes often maybe anymore longer " +
      "shorter least more less most both another other same different somewhere somehow anywhere everywhere inside " +
      "outside below above under next back despite behind during within without around between against about into " +
      "onto over out off up down through near beyond except either neither nor which who what where why whether " +
      "even ever once twice due character characters letter letters number numbers digit digits symbol symbols " +
      "uppercase lowercase minutes account page field screen user username email browser keychain manager attempt " +
      "attempts remaining left administrator support contact working works keeps getting going entered saved stored " +
      "sent shown shows expired reset required needed rejected accepted changed updated blocked locked written " +
      "typed marked used using use show hide forgot remember autofill copy edit change save cancel click press tap " +
      "enter type choose open sign log login continue submit och for din ditt min mitt sin inte ar minst med till " +
      "som eller ett en det den de pa av att kan maste ska skall vill om nar dar har nu igen forsok senare sen " +
      "sedan innan efter redan aldrig alltid fran hos vid utan bara aven ocksa men sa valdigt lite mer mycket " +
      "tecken siffror bokstaver konto kontot sidan faltet sparat sparad andrat bytt skickat glomt fungerar funkar " +
      "behover behovs kravs samma annat"
    ).split(separator: " "))
  // "Easier to remember", "Passphrase: enter your passphrase". In quotes, "easier" is the password.
  private static let compares =
    /(?:(?:safer|stronger|better|longer|shorter|easier|easy|harder|hard) (?:than|to|for|if|when|and|with|now)|(?:enter|type|choose|create|repeat|confirm) (?:your|the|an?|it|new|old|current|my|this|again|pin|code|pass[a-z]*))\b/
  /// Four or more such words in a row can be a password, also when the first one says something about it.
  static func passphrase(_ rest: Substring) -> Bool {
    let clause = rest.prefix(200).prefix { !#".,;:!?"“”'‘’()"#.contains($0) }
    let words = clause.split(separator: " ", maxSplits: 4).prefix(4)
    return words.count == 4
      && words.allSatisfy { $0.count >= 3 && $0.allSatisfy(\.isLetter) && !inSentence.contains($0) }
  }

  // Counted from the end: a pattern would try every dot of a long row of them.
  static func withoutEnd(_ text: Substring, _ marks: String) -> Substring {
    var text = text
    while let last = text.last, marks.contains(last) { text.removeLast() }
    return text
  }

  /// The text holds a key, a card number or a password somebody could use.
  static func sensitive(_ value: String) -> Bool {
    guard value.utf8.count > 5 else { return false }
    let line = normalized(value)
    if line.firstMatch(of: keys) != nil || line.firstMatch(of: numbered) != nil
      || line.firstMatch(of: sentCode) != nil || line.firstMatch(of: onceCode) != nil || GuardWords.tellsSecret(value)
    {
      return true
    }
    if line.matches(of: spoken).contains(where: { match in
      match.output.1.wholeMatch(of: notSpoken) == nil
        && (match.output.1.wholeMatch(of: saysNothing) == nil || passphrase(line[match.output.1.startIndex...]))
    }) {
      return true
    }
    if line.matches(of: told).contains(where: { match in
      let word = withoutEnd(match.output.1, ".…")
      let quoted = line[..<match.output.1.startIndex].last.map { #""“”'‘’"#.contains($0) } ?? false
      return word.wholeMatch(of: saysNothing) == nil
        && (quoted || line[match.output.1.startIndex...].prefixMatch(of: compares) == nil)
        && !(match.output.0.contains("losenord") && GuardWords.isNothing(String(word)))
        || passphrase(line[match.output.1.startIndex...])
    }) {
      return true
    }
    return cardNumber(line) || tellsSetting(value) || PrivacyFilter.containsCredentialPattern(value)
  }
  static func isNothing(_ word: String) -> Bool { GuardWords.fold(word).wholeMatch(of: saysNothing) != nil }
  static func isEveryday(_ word: String) -> Bool { inSentence.contains(GuardWords.fold(word)[...]) }

  // The check digit every real card number carries. Order numbers and dates rarely fit it, and no card
  // starts like a year.
  private static func fitsCard(_ digits: String) -> Bool {
    guard digits.prefixMatch(of: /[456]|3\d|2[2-7]|8[12]|9792/) != nil, Set(digits).count > 1 else {
      return false
    }
    let sum = digits.compactMap(\.wholeNumberValue).reversed().enumerated().reduce(0) { sum, item in
      let (place, digit) = item
      return sum + (place % 2 == 0 ? digit : digit * 2 - (digit > 4 ? 9 : 0))
    }
    return sum % 10 == 0
  }
  private static let numberRow = /\b\d+\b(?:[ \/-]\d+\b)*/
  // A date, a year or the code on the back: "4111 1111 1111 1111 12/27 123". Another amount is not that.
  private static let besideCard = /\d{1,3}|(?:0[1-9]|1[0-2])(?:2[4-9]|3\d)|\d{5,}/
  private static let year = /20[2-4]\d/
  private static let month = /0?[1-9]|1[0-2]/
  private static let hyphenated = /(?:^|[^\w-])(\d{4}-\d{4}-\d{4}-\d{4})\b(?!-)/
  private static let named =
    /\b(?:card|kort\p{L}*|carte|tarjeta|visa|master ?card|maestro|amex|american express)\b\P{N}{0,24}$|कार्ड\P{N}{0,24}$/
  private static func cardNumber(_ line: String) -> Bool {
    if line.matches(of: hyphenated).contains(where: { fitsCard($0.output.1.filter(\.isNumber)) }) { return true }
    return line.matches(of: numberRow).contains { match in
      guard match.output.count > 12 else { return false }
      if match.output.split(separator: "/").contains(where: { part in
        let digits = part.filter(\.isNumber)
        return (13...19).contains(digits.count) && fitsCard(digits)
      }) { return true }
      let groups = match.output.split { " -/".contains($0) }
      func group(_ at: Int) -> Substring { groups.indices.contains(at) ? groups[at] : "" }
      func written(_ from: Int, _ sizes: Int...) -> Bool {
        let part = groups[from...].prefix(sizes.count)
        return part.map(\.count) == sizes && fitsCard(part.joined())
      }
      // Amounts are four digits long at times. Nothing else is written like these.
      if groups.indices.contains(where: { from in
        (13...19).contains(groups[from].count) && fitsCard(String(groups[from]))
          || groups[from].first == "3" && (written(from, 4, 6, 5) || written(from, 4, 6, 4))
          || group(from - 1).count != 4 && group(from + 5).count != 4 && written(from, 4, 4, 4, 4, 3)
      }) { return true }
      let cards = Set(groups.indices.filter { written($0, 4, 4, 4, 4) })
      func isYear(_ at: Int) -> Bool { group(at).wholeMatch(of: year) != nil }
      func free(_ at: Int) -> Bool { group(at).isEmpty || group(at).wholeMatch(of: besideCard) != nil }
      if !cards.isEmpty, line[..<match.output.startIndex].suffix(40).firstMatch(of: named) != nil { return true }
      // Right behind one card another one may begin. A year belongs to a card only with its month
      // before it, or when the row ends there: tables have years beside their amounts.
      return cards.contains { from in
        (free(from - 1) || isYear(from - 1) && group(from - 2).wholeMatch(of: month) != nil
          || cards.contains(from - 4))
          && (free(from + 4) || cards.contains(from + 4)
            || isYear(from + 4)
              && (group(from + 5).isEmpty || group(from + 5).count == 3 && group(from + 6).isEmpty))
      }
    }
  }

  /// macOS only says that some app is taking secret typing. One in the background that forgot to let
  /// go says nothing about the window in front.
  static func secureTyping(in front: NSRunningApplication?) -> Bool {
    guard IsSecureEventInputEnabled() else { return false }
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    guard let front, let pid = (session?["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value,
      let other = NSRunningApplication(processIdentifier: pid)
    else { return true }
    return !elsewhere(
      typist: other.processIdentifier, front: front.processIdentifier,
      ordinary: other.activationPolicy == .regular && !other.isActive,
      protected: protectedApp(other.bundleIdentifier ?? ""))
  }
  static func elsewhere(typist: pid_t, front: pid_t, ordinary: Bool, protected: Bool) -> Bool {
    typist != front && typist != ProcessInfo.processInfo.processIdentifier && ordinary && !protected
  }
  static var secureTyping: Bool { secureTyping(in: NSWorkspace.shared.frontmostApplication) }
}

// The spots to cover in a picture before it leaves this Mac. A sign-in page is fine to look at once
// the password that shows in it is covered.
enum PrivateSpots {
  private static let field =
    /(?:(?:your|current|new|old|confirm|re-?enter|repeat|enter|type|choose|create|temporary|the|account|master|wi-?fi|network|credit|debit|client|app|signing|personal) )*(?:password|passcode|passwort|pin|pin code|card (?:number|no\.?)|cvc|cvv|cvv2|cvc ?\/ ?cvv|security code|ver[ir]fication code|authentication code|one.time (?:code|password)|recovery (?:code|key)|backup codes?|secret|(?:secret |priva[tl]e |api |access )key|(?:access |api |auth |bearer )?token|account number|iban|ssn|social security number|losenord|sakerhetskod|kortnummer|personnummer)/
  private static let phrase =
    /\b(?:recovery|seed|backup|secret|mnemonic) (?:phrase|words)\b|\bmnemonic\b|\b(?:12|18|24)[- ]words?\b/
  // None of these is in the list such a phrase is made from, and hardly a sentence does without.
  private static let sentence =
    /\b(?:your|the|and|for|are|not|from|was|its|our|but|how|has|were|their|is|to|of|in|on|it|or|by|at|be|do|if|we|as|an)\b/
  private static let row = /(?:(?:\d{1,2}[.):]? ?)?[a-z]{3,8}(?: |$)){1,8}/
  private static let locked = /(?:password|passcode|passwort|losenord) (\S+)/
  private static let afterLock =
    /(?:managers?|settings|protected|protection|hint|strength|fields?|rules?|policy|generator|history|help|changed|less|autofill|options?|updated|expired|saved|wrong|incorrect|must|reminder|recovery|security|requirements?|confirmation|again|too|should|can|will)/
  private static let wording =
    /(?:show|hide|forgot|forgotten|continue|next|submit|login|signin|cancel|edit|change|reset|copy|reveal|required|optional|update|save|email|username|name|expires|expiry|today|new|paste|generate|help|ok|done|back|close|learn|more|weak|strong|[•●∙·*.…_\-|]+)[?:.…]*/

  static func label(_ text: String) -> Bool {
    let line = normalized(text).replacing(/\s*(?:\([^)]*\))?\s*[:*]*\s*$/, with: "")
    return line.wholeMatch(of: field) != nil || GuardWords.field(line)
  }
  /// The same, on a page in one of these languages: "salasana" beside "Password" is a password.
  private static func label(_ text: String, in languages: Set<String>) -> Bool {
    label(text)
      && (normalized(text).firstMatch(of: field) != nil
        || !GuardWords.languages(ofField: text).isDisjoint(with: languages))
  }

  /// What stands in or beside a password box, unless it is plainly part of the page itself. The page
  /// speaks English or the language of the box's label.
  static func value(_ text: String, in languages: Set<String> = []) -> Bool {
    let line = normalized(text)
    guard line.count >= 3, line.wholeMatch(of: wording) == nil, !label(text, in: languages),
      !GuardWords.isPage(line, in: languages)
    else { return false }
    let words = line.split(separator: " ")
    return words.count < 2 || words.contains { $0.contains(where: \.isNumber) && $0.count > 2 }
      || passphrase(text, in: languages)
  }
  /// "correct horse battery staple". What a page itself says starts with a capital or is a sentence.
  private static func passphrase(_ text: String, in languages: Set<String>) -> Bool {
    text.wholeMatch(of: /\s*\p{Ll}+(?:[ -]\p{Ll}+){1,8}\s*/) != nil
      && normalized(text).firstMatch(of: sentence) == nil && !GuardWords.isSentence(text, in: languages)
      && normalized(text).split(separator: " ").allSatisfy { $0.wholeMatch(of: wording) == nil }
  }
  /// The label and what stands beside it, read as one line.
  private static func together(_ text: String) -> Bool {
    if GuardWords.fieldAndValue(text) { return true }
    guard let match = normalized(text).wholeMatch(of: locked),
      text.split(separator: " ").last?.first?.isUppercase == false
    else { return false }
    let rest = String(match.output.1)
    let languages = GuardWords.languages(ofField: String(text.dropLast(rest.count)))
    return rest.wholeMatch(of: afterLock) == nil && value(rest, in: languages)
  }

  private static func beside(_ label: CGRect, _ box: CGRect) -> Bool {
    let row = abs(box.midY - label.midY) < 0.7 * max(box.height, label.height)
    if row { return box.minX >= label.maxX - 3 && box.minX - label.maxX < 420 }
    return box.minY >= label.midY && box.minY <= label.maxY + 2.6 * label.height
      && box.maxX > label.minX - 14 && box.minX < label.minX + max(label.width, 320)
  }

  /// Nil when covering is not enough and the whole picture has to stay here.
  static func find(in words: [Reading]) -> [CGRect]? {
    let lines = words.map { normalized($0.text) }
    if lines.contains(where: { $0.firstMatch(of: phrase) != nil }) {
      // One word a line, all in one line, or in rows of three or four.
      let shown = lines.reduce(0) { sum, line in
        guard line.wholeMatch(of: row) != nil, line.firstMatch(of: sentence) == nil,
          line.firstMatch(of: phrase) == nil
        else { return sum }
        return sum + line.split(separator: " ").count { $0.contains(where: \.isLetter) }
      }
      let together = lines.contains { $0.wholeMatch(of: /(?:[a-z]{3,8} ){7,}[a-z]{3,8}/) != nil }
      if shown >= 11 || together { return nil }
    }
    var spots = words.filter { Sharing.staysHere($0.text) || together($0.text) }.map(\.box)
    for name in words where label(name.text) {
      let languages = GuardWords.languages(ofField: name.text)
      spots += words.filter { beside(name.box, $0.box) && value($0.text, in: languages) }.map(\.box)
    }
    return spots.map { $0.insetBy(dx: -4, dy: -3) }
  }

  /// Draws over the spots in a picture of `bounds`, whose origin is at the top left.
  static func cover(_ spots: [CGRect], of bounds: CGRect, in context: CGContext) {
    guard !spots.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
    let x = CGFloat(context.width) / bounds.width
    let y = CGFloat(context.height) / bounds.height
    context.setFillColor(CGColor(srgbRed: 0.55, green: 0.56, blue: 0.58, alpha: 1))
    for spot in spots {
      context.fill(
        CGRect(
          x: (spot.minX - bounds.minX) * x, y: (bounds.maxY - spot.maxY) * y,
          width: spot.width * x, height: spot.height * y
        ).integral)
    }
  }
}

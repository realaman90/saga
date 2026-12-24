import AppKit
import Carbon
import CoreGraphics

// What is private is the value, never the word. A page with a Log In button or "Forgot password?"
// says nothing secret, and Saga has to be able to see it and talk about it. A real key, card number
// or password does. Engine/safety.ts keeps the same rule.
extension Sharing {
  private static let keys =
    /\b(?:(?:sk[-_]|gh[pousr]_|github_pat_|xox[abprs]-|eyj)[a-z0-9._-]{10,}|akia[0-9a-z]{12,}|aiza[a-z0-9_-]{20,}|bearer [a-z0-9._-]{10,})|-----begin [a-z ]*private key/
  private static let longNumber = /\b\d(?:[ -]?\d){12,18}\b/
  private static let secretName =
    "(?:pass(?:word|code)s?|pin(?: code| number)?|security code|cvv|cvc|(?:one.time|verification|authentication|2fa|login|recovery|backup) (?:pass)?(?:code|key|phrase)|seed phrase|access token|api[ _-]?key|(?:client |private |secret )(?:key|secret|token)|losenord(?:et)?|card number|account number)"
  private static let told = try! Regex(
    #"\b"# + secretName + #"\s*(?:(?:is|are|was|ar)\s*:?|[:=])\s*["“”'‘’]?([^\s"“”'‘’,;!?]+)"#,
    as: (Substring, Substring).self)
  private static let numbered = try! Regex(
    #"\b"# + secretName
      + #"[ #:]*\d(?:[ -]?\d){2,}|pass(?:word|code)[^\s\p{L}]*\d|pass(?:word|code) (?=\S*\d)(?=\S*[a-z])\S{5,}"#,
    as: Substring.self)
  // "482913 is your login code", "your code is 482913" and "type my password sunflower" say it
  // another way round. A zip code or a promo code opens nothing.
  private static let otherCode =
    #"(?!(?:zip|postal|post|area|promo\p{L}*|discount|coupon|voucher|country|dress|source|error|status|product|referral|colou?r|bar|qr|order|booking|tracking|reservation)\b)"#
  private static let sentCode = try! Regex(
    #"\b(?:\d{3}[ -]?\d{1,5}|\d{2}(?:[ -]\d{2}){2,}) (?:is|ar) (?:(?:your|din) (?:"# + otherCode
      + #"\S+ ){0,3}(?:pass)?(?:code|kod|pin)|(?:my|the|your) "# + secretName
      + #")\b|\byour (?:"# + otherCode + #"\S+ ){0,3}code\s*(?:is|:)\s*\d{3}[ -]?\d{1,5}\b"#,
    as: Substring.self)
  private static let spoken =
    /\b(?:type|enter|use|write|put|paste|fill|input|try|add)(?: in)? (?:(?:my|the|this|his|her|our|their) )?(?:\S+ )?(?:password|passcode|pin|losenord(?:et)?) ["“'‘]?([^\s"“”'‘’,;.!?]+)/
  private static let notSpoken =
    /(?:fields?|box(?:es)?|managers?|page|screen|section|prompt|input|please|again|now|then|into|instead|hint|rules?|policy|generator|settings|code|number|tab|button|link|option|autofill|help|you|i|we|it|that|this|which|saved|as|one|once|after|before|because|using|via|while|until|since|first|last|twice|automatically|manually|correctly|protection|reset|over|out|up|so)/
  // "Your password is wrong" tells nobody the password.
  private static let saysNothing =
    /(?:wrong|incorrect|invalid|required|needed|necessary|mandatory|optional|too|not|no|missing|expired|weak|strong|reset|saved|stored|correct|right|hidden|empty|blank|safe|secure|protected|the|an?|in|on|at|for|from|with|by|of|to|never|always|used|case|different|same|gone|forgotten|being|been|set|changed|updated|sent|shown|displayed|here|there|below|above|under|next|asked|entered|accepted|what|where|when|why|how|if|and|or|but|fel|inte|sparat|pa|sa|en|ett|[•●∙·*.…_-]+)/

  /// The text holds a key, a card number or a password somebody could use.
  static func sensitive(_ value: String) -> Bool {
    guard value.utf8.count > 5 else { return false }
    let line = normalized(value)
    if line.firstMatch(of: keys) != nil || line.firstMatch(of: numbered) != nil
      || line.firstMatch(of: sentCode) != nil || GuardWords.tellsSecret(value)
    {
      return true
    }
    if line.matches(of: spoken).contains(where: { match in
      match.output.1.wholeMatch(of: notSpoken) == nil && match.output.1.wholeMatch(of: saysNothing) == nil
    }) {
      return true
    }
    if line.matches(of: told).contains(where: { match in
      let word = match.output.1.replacing(/[.…]+$/, with: "")
      return word.wholeMatch(of: saysNothing) == nil && !(match.output.0.contains("losenord") && GuardWords.isNothing(String(word)))
    }) {
      return true
    }
    return line.matches(of: longNumber).contains { cardNumber($0.output) }
      || PrivacyFilter.containsCredentialPattern(value)
  }

  // The check digit every real card number carries. Order numbers and dates rarely fit it.
  private static func cardNumber(_ text: Substring) -> Bool {
    let digits = text.compactMap(\.wholeNumberValue).reversed()
    guard Set(digits).count > 1 else { return false }
    let sum = digits.enumerated().reduce(0) { sum, item in
      let (place, digit) = item
      return sum + (place % 2 == 0 ? digit : digit * 2 - (digit > 4 ? 9 : 0))
    }
    return sum % 10 == 0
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
    var spots = words.filter { Sharing.sensitive($0.text) || together($0.text) }.map(\.box)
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

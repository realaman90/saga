import Foundation

// "password": "sunflower7" in a settings text, and a web address that opens something for whoever has
// it. Engine/safety.ts keeps the same two rules.
extension Sharing {
  private static func rule(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
    try! NSRegularExpression(pattern: pattern, options: options)
  }
  private static func fits(_ rule: NSRegularExpression, _ text: String) -> Bool {
    rule.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }
  private static func found(_ rule: NSRegularExpression, in text: String) -> [[String?]] {
    rule.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
      (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }
  }

  // Also 'db_password' => '…' and "apiKey": "…". The value is only looked at, not used up: a whole
  // settings text can be in there, {"data": "{\"password\": …}"}.
  private static let setting = rule(
    #"["'“”‘’`]([\p{L}\p{N}_][\p{L}\p{M}\p{N}_ .:-]{0,60}?)\\{0,3}["'“”‘’`]\s{0,40}(?:\]\s{0,40})?(?::|=>|=)\s{0,40}(?=\\{1,3}["“”]([^"“”\n]{1,200})|\\{1,3}['‘’`]([^'‘’`\n]{1,200})|["“”]((?:\\.|[^"“”\\\n]){1,200})|['‘’`]((?:\\.|[^'‘’`\\\n]){1,200})|(\p{Nd}{3,12})(?![\p{L}\p{N}_.]))"#)
  private static let camel = rule(#"([\p{Ll}\p{N}])(?=\p{Lu})"#)
  private static let joints = rule(#"[_.:-]+"#)
  private static let passwordName = rule(
    #"(?:pass ?(?:words?|codes?|wd|phrase)|pwd|passwort|kennwort|losenord(?:et)?|(?:recovery|backup|seed) ?(?:phrase|code|key)|mnemonic)$"#)
  private static let keyName = rule(
    #"(?:^| )(?:api|access|secret|private|client|auth|refresh|bearer|signing|encryption|session|webhook|bot|license|consumer|master|app) ?(?:key|secret|token)$|^(?:secret|token|pass)$|(?:apikey|accesstoken|authtoken|clientsecret|secretkey|accesskey|privatekey|refreshtoken)$"#)
  private static let numberName = rule(
    #"(?:^| )(?:pin(?: ?(?:code|number|no))?|otp|cvv2?|cvc2?|security ?code|(?:card|account|konto|kort) ?(?:number|no|nummer)|(?:verification|auth|authentication|login|sms|one ?time|2fa|totp) ?code)$"#)
  private static let shortNumber = rule(#"cv[vc]2?$|security ?code$"#)
  private static let numberValue = rule(#"^(?:[A-Z]{2})?\p{Nd}[\p{Nd} -]*$"#)
  // "forgotPassword" and "showPassword" name a button.
  private static let aboutIt = rule(
    #"^(?:forgot|forgotten|reset|show|hide|toggle|change|update|needs?|has|have|is|uses?|requires?|no|with|without|invalid|wrong|incorrect|missing|empty|weak|enter|label|error|min|max|allow|enable|disable|remember|save|send|on|view)(?: |$)"#)
  // "${DB_PASSWORD}", "<your password>", "••••" and "string" stand where the password would be.
  private static let standIn = rule(
    #"^(?:\$?\{.*\}|<[^<>]*>|\[.*\]|%[^%]*%|%(?:[0-9]+\$)?[sd@]|\$[A-Z_]+|\$\(.*\)|(?:process\.env|env|os\.environ|secrets|vault|op|ssm)[.:\[(/].*|[•●∙·*.…xX_#?-]+)$|^[•●∙·*]{3,}(?=\s)"#)
  private static let kindOfValue = rule(
    #"^(?:string|text|str|varchar|char|null|none|nil|true|false|undefined|redacted|masked|removed|filtered|value|n/a|todo|tbd|unknown|default|plain|bcrypt|scrypt|argon2(?:id)?|sha-?[0-9]+|md5|hash(?:ed)?|encrypted|input|type|number|boolean|object|any)(?:\([0-9]+\)|\[\]|\?)?(?:\s*[|(].*|(?:\s+(?:not null|null|unique|required|optional|primary key|collate [A-Za-z0-9_]+|default(?: (?:null|''|""))?))+[\s,;]*)?$"#,
    .caseInsensitive)
  private static let example = rule(
    #"^(?:your|example|sample|dummy|insert|replace|change)(?![\p{L}\p{N}])|placeholder|^\P{Nd}*x{4,}\P{Nd}*$"#, .caseInsensitive)
  private static let mine = rule(#"^my(?![\p{L}\p{N}])"#, .caseInsensitive)
  private static let passwordWord = rule(
    #"(?<![\p{L}\p{N}])(?:pass ?(?:words?|codes?|wd|phrase)|losenord(?:et)?)(?![\p{L}\p{N}])"#)
  // What it is called in the languages Saga doesn't speak. Translations have those, too.
  private static let passwordAbroad = [
    "passwort", "kennwort", "wachtwoord", "senha", "parola", "hasło", "heslo", "jelszó", "lozinka", "şifre",
    "пароль", "κωδικός", "mật khẩu", "kata sandi", "كلمة المرور", "סיסמה", "密码", "密碼", "パスワード", "비밀번호",
    "รหัสผ่าน",
  ].map(GuardWords.fold)
  // Nobody has a password in these letters. A translation has no spaces there.
  private static let withoutSpaces = rule(
    #"[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}\p{Script=Thai}]"#)
  private static let glued = rule(#"[A-Za-z]\p{Nd}|\p{Nd}[A-Za-z]|[!#$%&*+=?@^_~]"#)
  // A sentence, also in a language Saga doesn't speak: one capital at the start, or letters that have none.
  private static let oneSentence = rule(#"^[^\p{Ll}\p{Lu}]*(?:\p{Lu}[^\p{Lu}]*)?$"#)
  private static let mixedWord = rule(#"^(?=.*\p{Nd})(?=.*\p{L}).{5,}$|^\p{Nd}{4,}$"#)
  private static let digit = rule("[0-9]"), letter = rule(#"\p{L}"#)

  /// "clientSecret", "client_secret" and "CLIENT-SECRET" are "client secret".
  private static func spaced(_ name: String) -> String {
    GuardWords.fold(with(joints, with(camel, name, "$1 "), " ")).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  // DB_PASSWORD=… and mail.password: …, but not in an address, where only the code is left out.
  private static let variable = rule(
    #"(?<![\p{L}\p{N}?&#=/._-])\p{L}[\p{L}\p{N}_.]{0,60}?[_.]"# + secretName
      + #"\s{0,40}[:=]\s{0,40}["“”'‘’]?([^\s"“”'‘’,;!?]+)"#)

  private static let escaped = rule(#"\\(.)"#)
  private static func with(_ rule: NSRegularExpression, _ text: String, _ put: String) -> String {
    rule.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: put)
  }
  /// Every letter and digit in its usual form, and no joiners that would hide a word. "…" ends an address,
  /// and the three dots it would turn into don't.
  private static func usual(_ text: String) -> String {
    text.components(separatedBy: "…").map(\.precomposedStringWithCompatibilityMapping).joined(separator: "…")
      .replacingOccurrences(of: "[\u{200C}\u{200D}]", with: "", options: .regularExpression)
  }

  static func tellsSetting(_ raw: String) -> Bool {
    let text = usual(raw)
    if found(variable, in: normalized(text)).contains(where: { !isNothing(String(withoutEnd(($0[1] ?? "")[...], ".…"))) }) {
      return true
    }
    guard text.contains(where: { ":=".contains($0) }), text.contains(where: { #""'“”‘’`"#.contains($0) })
    else { return false }
    return found(setting, in: text).contains { parts in
      let name = spaced(parts[1] ?? "")
      // "\"Horse789" is one, too: its first letter is a quotation mark.
      let quoted = (parts[4] ?? parts[5]).map { text in
        rewrite(escaped, in: text) { sign, _ in sign[1].map { "nrt".contains($0) ? " " : $0 } }
      }
      let given = (parts[2] ?? parts[3] ?? quoted ?? parts[6] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let value = String(withoutEnd(given[...], "\\"))
      if fits(aboutIt, name) { return false }
      let digits = value.unicodeScalars.count { $0.properties.numericType == .decimal }
      if fits(numberName, name) { return fits(numberValue, value) && digits >= (fits(shortNumber, name) ? 3 : 4) }
      let password = fits(passwordName, name) || GuardWords.namesPassword(name, atEnd: true)
      if parts[6] != nil { return password && digits > 3 }
      if value.isEmpty || fits(standIn, value) || fits(kindOfValue, value) { return false }
      let words = value.split(whereSeparator: \.isWhitespace).map(String.init)
      if words.count == 1 && fits(example, value) { return false }
      guard password else {
        return fits(keyName, name) && words.count == 1 && !value.contains("://")
          && (value.utf16.count >= 8 && digits > 0 && fits(letter, value) || value.utf16.count >= 20
            || value.utf16.count >= 16 && found(hump, in: value).count > 3) && !fits(mine, value)
      }
      // A translation has words for it there: "Enter your password", "Mot de passe".
      if fits(passwordWord, spaced(value)) || GuardWords.namesPassword(value) { return false }
      let line = GuardWords.fold(value)
      let named = passwordAbroad.contains { line.unicodeScalars.contains($0.unicodeScalars) }
      if digits == 0, named { return false }
      let native = found(withoutSpaces, in: value).count, foreign = found(latin, in: value).count
      let abroad = native > 9 || native > 5 && named
      if native > 0, foreign == 0 || abroad && native >= foreign + digits && !fits(glued, value) { return false }
      if words.count == 1 {
        return !isNothing(String(withoutEnd(value[...], ".…!:"))) && !isEveryday(value)
          && !GuardWords.isNothingAnywhere(value)
      }
      if words.contains(where: { fits(mixedWord, $0) }) { return true }
      // "Too short" and "Must have 8 characters" are about it. "The blue horse 77" is one.
      let everyday = words.map { String(withoutEnd($0[...], ".,:;!?…")) }.count { isEveryday($0) || isNothing($0) }
      return everyday * 2 < words.count
        && !(words.count > 2 && fits(letter, value) && fits(oneSentence, value) && !passphrase(line[...]))
    }
  }

  private static let ends = #"\s"'“”‘’`<>()…«»„、。，；：！？「」『』"#, marks = ".,;:!?…—–"
  // "/verify?code=482913!Never click Save": what stands right behind an address belongs to the sentence.
  // Behind a dot, "index.html", and behind a password, "Sun!Flower", only an ordinary word does. Chinese
  // and Japanese need no space or mark.
  private static let behind = rule(
    #"(?:[,;!?—–]|\.(?=[*_]|[¡¿]?[\p{Lu}\p{Lo}]))([*_~]{0,3})[¡¿]?\p{L}(?:[\p{Ll}\p{Lo}\p{M}]{0,14}(?:-\p{Ll}{1,14}){0,3}|\p{Lu}{1,14})(?:\1)?$|\.\p{Ll}{1,15}$|(?<=[A-Za-z0-9])[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}ー\p{Script=Hangul}\p{Script=Thai}]{1,40}$"#)
  private static let behindMark = rule(#"^\P{L}"#), behindDot = rule(#"^\.\p{Ll}"#)
  private static let noLetter = rule(#"[^\p{L}\p{M}-]"#)
  private static let goesOn = Set((
    "i don dont doesn won shouldn mustn yes go stop wait close klicka tryck öppna stoppa vänta nicht kein "
      + "keine keinen nie niemals nur non ne pas jamais sans seulement nunca jamás sin solo não niet geen nooit "
      + "alleen ikke aldri aldrig kun bare bara endast inga ingen inget ei älä ilman vain не нет никогда только "
      + "nigdy tylko mai नहीं मत"
  ).split(separator: " ").map { GuardWords.fold(String($0)) })
  private static func saidBehind(_ address: String, everyday: Bool = false) -> String {
    // No code and no address has such a line, but a password may.
    let line = everyday ? nil : address.firstIndex(of: "—")
    let bare = withoutEnd(address[..<(line ?? address.endIndex)], marks)
    var head = bare
    for _ in 0..<8 {
      guard let word = found(behind, in: String(head.suffix(67))).last?[0] else { break }
      if fits(everyday ? behindMark : behindDot, word) {
        let parts = with(noLetter, GuardWords.fold(word), "").split(separator: "-").map(String.init)
        guard parts.contains(where: { isEveryday($0) || goesOn.contains($0) }) else { break }
      }
      head = head.dropLast(word.count)
    }
    return head.endIndex < bare.endIndex || line != nil ? String(address[head.endIndex...]) : ""
  }
  /// Right behind "example.org/a", ".de" and ",name" would make it another site or page.
  private static func apart(_ more: String) -> String { with(stuck, more, "$1 ") }
  private static let stuck = rule(#"^([.,;!?–])(?=[^\s.,;!?—–])"#)
  // A name and a password in front of the site stay, so that the request is refused.
  private static let links = rule(
    #"(?<![\p{L}\p{N}.-])(https?://(?![^\s/?#@:]*:[^\s/?#@]*@))?(www\.)?"#
      + #"((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,24}(?::[0-9]{1,5}(?![0-9]))?)"#
      + #"((?:/[^?#\#(ends)]*)?)((?:[?#][^\#(ends)]*)?)"#, .caseInsensitive)
  private static func siteNames(_ text: String) -> String {
    rewrite(links, in: text) { parts, place in
      let whole = parts[0] ?? "", scheme = parts[1] ?? "", www = parts[2] ?? "", host = parts[3] ?? ""
      let path = parts[4] ?? "", query = parts[5] ?? ""
      // "www.alex@example.org" and "alex@www.example.org" are people, and "user.profile?.name" is code.
      let mail = text[..<place.lowerBound].last == "@"
      if scheme.isEmpty, text[place.upperBound...].first == "@" { return nil }
      if path.isEmpty, scheme.isEmpty, www.isEmpty || mail,
        !query.contains(where: { !"?#.,!".contains($0) })
          || query.hasPrefix("?.") && !query.contains(where: { "=&#".contains($0) })
      { return nil }
      let more = saidBehind(path + query)
      let way = PublicHomepage.plainPath(String(path.prefix(path.count + query.count - more.count)))
      let all = way.utf16.count + more.utf16.count == path.utf16.count + query.utf16.count
      return (mail ? www : "") + host + way + (more.isEmpty ? end(of: whole, ".,!?") : all ? more : apart(more))
    }
  }
  private static func end(of address: String, _ marks: String) -> String {
    address.last.map { marks.contains($0) ? String($0) : "" } ?? ""
  }

  // "example.org/verify?code=482913" on a button or in a line. In what somebody says only the code is
  // left out. A name with one in it stays here.
  private static let run = rule("[^\(ends)]+")
  private static let parameterName =
    #"([?&#]|&amp;)([A-Za-z0-9_.-]{1,60})(?:\[[A-Za-z0-9_]*\]|%5b[A-Za-z0-9_]*%5d)?="#
  private static let parameter = rule(
    parameterName + #"((?:(?!\?[A-Za-z0-9_.-]{1,60}=)[^&#\#(ends)])+)(?=(&)?)"#, .caseInsensitive)
  // "?otp=4829 1307" is one code, but "4829 2026-12-24" has a date behind it.
  private static let inTwo = rule(
    "(" + parameterName + #")([0-9]{2,4}(?: [0-9]{2,4}){1,3})(?![\p{L}\p{N}]|[-/.:,][0-9])"#, .caseInsensitive)
  private static let codeName = rule(
    #"(?:^| )(?:code|otp|pin|token|key|secret|pass(?:word|code|wd)?|pwd|sig(?:nature)?|auth|jwt|sid|ticket|nonce|hash|invite|credential|session(?: ?id)?)$|(?:token|secret|password|passcode|signature|apikey|sess(?:ion)?id|(?:oob|auth|otp|pin|login|verify|verification|activation|invite|access|reset|confirm|confirmation)(?:code|key))$"#)
  private static let otherName = rule(
    #"(?:^| )(?:zip|post(?:al)?|area|promo[a-z0-9_]*|discount|coupon|voucher|country|lang(?:uage)?|status|error|product|source|colou?r|currency|airport|region|state|store|sort|order|item|page|next|cursor|continuation|sync|foreign|primary|map|cache|group|tracking|referral) ?(?:code|key|token|hash)$"#)
  private static let discount = rule("^(?:[A-Z]{3,}[0-9]{1,3}|[A-Z]{4}-[A-Z]{4})$")
  private static let strongName = rule(#"(?:token|secret|pass(?:word|code|wd)?|pwd)$"#)
  private static let addresses = rule(
    #"(?:(?<![\p{L}\p{N}@.-])(?:(?:[a-z0-9-]{1,63}\.){1,8}[a-z]{2,24}|localhost|[0-9]{1,3}(?:\.[0-9]{1,3}){3})(?::[0-9]{1,5})?|(?<![^\#(ends).—–]))/([^?#\#(ends)]*)([?#][^=&\#(ends)]*(?=[\#(ends)]|$))?"#,
    .caseInsensitive)
  private static let shortCode = rule("^(?!20[0-9]{2}$)[0-9]{4,10}$"), wordCode = rule("^[A-Za-z0-9_~]{8,}$")
  private static let latin = rule("[A-Za-z]"), hump = rule("[a-z][A-Z]")

  private static func bareValue(_ part: String) -> String {
    let text = part.replacing(/%([0-9A-Fa-f]{2})/) { match in
      let letter = UInt8(match.output.1, radix: 16).map { String(UnicodeScalar($0)) } ?? ""
      return fits(plainSign, letter) ? letter : ""
    }
    return String(withoutEnd(text[...], marks)).replacing(/[‐‑–]/, with: "-")
  }
  private static let plainSign = rule("^[A-Za-z0-9_~-]$")
  // "482-913", "12-3456", "WDJB-MJHT" and "Q7B-3FK9", but no years or dates and no "HTTP-401".
  private static let inGroups = rule(
    "^(?!20[0-9]{2}-20[0-9]{2}$|(?:HTTPS?|ERROR|STATUS|RFC|ISO|STEP|PART|PAGE|UTF|SHA|TLS|SSL|ORDER|CASE|TASK|ITEM|ROOM)-[0-9]+$)"
      + "(?:[A-Z]{4}-[A-Z]{4}|(?=[A-Z-]*[0-9])(?:[A-Z0-9]{3}(?:-[A-Z0-9]{3}){1,5}|[A-Z0-9]{4}(?:-[A-Z0-9]{4}){1,5}"
      + "|[A-Z0-9]{5}(?:-[A-Z0-9]{5}){1,5}|[A-Z0-9]{6}(?:-[A-Z0-9]{6}){1,5})"
      + "|(?!20[0-9]{2}-[0-9]+$)(?=[A-Z]*[0-9])[A-Z0-9]{3,6}(?:-(?=[A-Z]*[0-9])[A-Z0-9]{3,6}){1,5}"
      + "|(?!20[0-9]{2}-|[0-9]{1,2}-[0-9]{1,2}-20[0-9]{2}$)(?=(?:-?[0-9]){6,10}$)[0-9]{1,6}(?:-[0-9]{1,6})+)$")
  private static let version = rule("^v[0-9]+(?:p[0-9]+)?(?:[Aa]lpha|[Bb]eta|rc|RC|[Dd]ev|[Pp]re|[Pp]review|[Ff]inal|[Ss]table)[0-9]*$")
  // "4c1f9a" and "bcf4a9", but not "step12" or "utf8mb4".
  private static let shortMix = rule(
    "^(?!(?:utf|sha|step|part|page|base|level|oauth)[0-9])(?=[^0-9]*[0-9][^0-9]*[0-9])(?=.*[0-9][a-z])[a-z0-9]{6,7}$",
    .caseInsensitive)
  /// A code, and not the next step of a page: "/verify/482913", "/invite/aB3xY9Qz", but "/auth/oauth2/v2.0".
  private static func handedOut(_ part: String) -> Bool {
    let value = bareValue(part)
    if fits(version, value) { return false }
    if value.contains("-") { return PublicHomepage.looksLikeKey(value[...]) || fits(inGroups, value) }
    return fits(shortCode, value) || fits(shortMix, value)
      || fits(wordCode, value) && fits(latin, value)
        && (value.count { $0.isASCII && $0.isNumber } > 1 || value.utf16.count >= 24 && fits(hump, value))
  }
  // "?code=SAVE20" and "?code=FREE-SHIP" are discounts in a shop, and not where somebody signs in.
  private static let opening = rule(
    #"oauth|callback|log-?in|sign-?in|auth|verif|confirm|activat|invit|reset|/(?:cb|device)(?![\p{L}\p{N}])|[?&]state="#,
    .caseInsensitive)
  private static let signsIn = rule(
    #"log[ -]?in(?!\p{L})|sign[ -]?in(?!\p{L})|verif|passcode|(?<!\p{L})otp(?!\p{L})|2fa"#, .caseInsensitive)
  // "Verify the discount on /shop?code=SAVE20" is about a shop all the same.
  private static let shopping = rule(
    #"discount|coupon|voucher|promo|rabat|kupong|gutschein|remise|descuento|cup[oó]n|price|/(?:shop|store|cart|basket|checkout|offers?|deals?|sale)(?!\p{L})"#,
    .caseInsensitive)
  private static func aboutSignIn(_ text: String) -> Bool { fits(signsIn, text) && !fits(shopping, text) }
  private static func carried(_ called: String, _ given: String, _ opens: Bool) -> Bool {
    let name = spaced(called), value = bareValue(given)
    guard fits(codeName, name), !fits(otherName, name), !value.contains(where: { "{}$".contains($0) })
    else { return false }
    if name == "code", fits(discount, value), !opens { return false }
    return value.utf16.count >= 4 && fits(digit, value) || fits(inGroups, value) || value.utf16.count >= (fits(strongName, name) ? 6 : 16)
  }
  /// What stands behind the code there, if there is one. With more of the address behind it, nothing does.
  private static func behindCode(_ parts: [String?], _ opens: Bool) -> String? {
    let called = parts[2] ?? "", given = parts[3] ?? ""
    if parts[4] != nil { return carried(called, given, opens) ? "" : nil }
    let strong = fits(strongName, spaced(called)), said = saidBehind(given, everyday: strong)
    let more = strong && said == given ? "" : said
    return carried(called, String(given.dropLast(more.count)), opens) || strong && carried(called, given, opens)
      ? more : nil
  }
  private static func inOne(_ text: String) -> String {
    rewrite(inTwo, in: text) { parts, _ in
      let groups = (parts[4] ?? "").split(separator: " "), code = groups.joined()
      guard code.count > 5, groups.allSatisfy({ $0.count == groups[0].count }), carried(parts[3] ?? "", code, true)
      else { return nil }
      return (parts[1] ?? "") + code
    }
  }
  /// The path up to where a code begins, if there is one.
  private static func beforeCode(_ path: String, _ rest: String) -> String? {
    let parts = path.split(separator: "/").map(String.init)
    let at = parts.indices.first {
      guard PublicHomepage.opens(parts[$0]) else { return false }
      let next = $0 + 1 < parts.count ? parts[$0 + 1] : String(rest.dropFirst())
      return handedOut(String(next.dropLast(saidBehind(next).count)))
    }
    return at.map { parts[...$0].joined(separator: "/") }
  }
  static func carriesCode(_ text: String) -> Bool { hasCode(usual(text)) }
  private static func hasCode(_ text: String) -> Bool {
    guard text.contains(where: { "/?&#".contains($0) }) else { return false }
    let line = inOne(text), about = aboutSignIn(text)
    return found(run, in: line).contains { parts in
      guard let address = parts[0], address.contains("=") else { return false }
      let opens = about || fits(opening, address)
      return found(parameter, in: String(withoutEnd(address[...], marks))).contains { parts in
        behindCode(parts, opens) != nil
      }
    } || found(addresses, in: line).contains { beforeCode($0[1] ?? "", $0[2] ?? "") != nil }
  }
  private static let word = rule(#"\S+"#)
  // "?code=482913&lang=en" is "?lang=en" without it.
  private static let gap = rule(#"([?&#]|&amp;)\uFFFF(?:(?:&amp;|[?&#])\uFFFF)*(&amp;|&)?"#, .caseInsensitive)
  /// "/verify?code=482913" and "localhost:3000/cb?code=4c1f9a" keep all but the code.
  private static func withoutCodes(_ text: String) -> String {
    let about = aboutSignIn(text)
    let line = rewrite(run, in: inOne(text)) { parts, _ in
      guard let address = parts[0], address.contains("=") else { return nil }
      let bare = String(withoutEnd(address[...], marks)), opens = about || fits(opening, address)
      let holes = rewrite(parameter, in: bare) { parts, _ in
        behindCode(parts, opens).map { (parts[1] ?? "") + "\u{FFFF}" + apart($0) }
      }
      return rewrite(gap, in: holes) { parts, _ in parts[2] == nil ? "" : parts[1] } + address.dropFirst(bare.count)
    }
    return rewrite(addresses, in: line) { parts, _ in
      let whole = parts[0] ?? "", path = parts[1] ?? "", rest = parts[2] ?? ""
      guard let kept = beforeCode(path, rest) else { return nil }
      let more = saidBehind(path + rest)
      return (String(whole.utf16.dropLast(path.utf16.count + rest.utf16.count)) ?? "") + kept
        + (more.isEmpty ? end(of: whole, ".,!?—–") : apart(more))
    }
  }
  /// What somebody asks, without what can hold a key to an account: what follows ? or # in the address of
  /// a site, and the part of a path that is one. Other addresses keep all but the code.
  static func withoutKeys(_ text: String) -> String {
    let clean = siteNames(withoutCodes(text))
    guard hasCode(usual(clean)) else { return clean }
    // In other digits, "code=４８２９１３", it is one, too. The rest of the text stays as it was written.
    let parts = rewrite(word, in: clean) { parts, _ in
      let part = usual(parts[0] ?? "")
      return hasCode(part) ? siteNames(withoutCodes(part)) : nil
    }
    return hasCode(usual(parts)) ? siteNames(withoutCodes(usual(parts))) : parts
  }
  /// `nil` leaves a match as it is.
  private static func rewrite(
    _ rule: NSRegularExpression, in text: String, _ put: ([String?], Range<String.Index>) -> String?
  ) -> String {
    var line = "", from = text.startIndex
    for match in rule.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      let parts = (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
      guard let range = Range(match.range, in: text), let new = put(parts, range) else { continue }
      line += text[from..<range.lowerBound] + new
      from = range.upperBound
    }
    return line + text[from...]
  }

  /// A name or a line on the screen that no model may get.
  static func staysHere(_ name: String) -> Bool { sensitive(name) || carriesCode(name) }
}

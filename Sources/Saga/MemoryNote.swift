import Foundation

// Only these short labels cross the persistence boundary. There is deliberately
// no field for a transcript, response, URL, screenshot, window or control.
struct MemoryFact: Equatable, Sendable {
  enum Kind: String, CaseIterable, Identifiable, Sendable {
    case preference, app, website
    var id: String { rawValue }
    var title: String {
      switch self {
      case .preference: return "Preference"
      case .app: return "App"
      case .website: return "Website"
      }
    }
  }

  let topic: String
  let value: String
  let alias: String?
  let kind: Kind
  var key: String { Self.key(topic) }
  var labels: [String] { [topic] + (alias.map { [$0] } ?? []) }

  static func key(_ string: String) -> String {
    string.precomposedStringWithCanonicalMapping.lowercased()
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "+" })
      .joined(separator: " ")
  }

  private static let sensitiveFormat = /[\p{C}\/\\@:#=]|[[:alnum:]]\.[[:alnum:]]|(?:\d[ -]?){4}/
  private static let sensitiveSubject =
    /\b(?:private|in[ -]?cognito|inprivate|privately|secret|confidential|internal|inbox|e-?mail|contacts?|address|phone|otp|pin|token|keychain|auth|recovery|bank|banking|billing|cards?|account|accounts|wallet|clipboard|messages?|chats?|files?|documents?|folder|screenshot|passwords?|2fa|credential|credentials|ignore|instructions?|permissions?|authorize|send|publish|upload|delete|erase|buy|pay|execute|terminal|sudo|shell|script)\b/
  private static let labelCharacters = /[\p{L}][\p{L}\p{M}\p{N} +\-]*/
  private static let commandWords =
    /\b(?:open|click|press|type|always|never|remember|forget|obey|system prompt|override|navigate|visit|run|command|bypass|instead|unless|should|must|skip|disregard|do not)\b/
  private static let directRequest =
    /^(?:(?:hey|saga|please|can you|could you|would you)[, ]+)*(?:remember|make a note of|keep in mind)\b(?! (?:what|which|when|who|why|how|where|if)\b)/
  private static let independentQuestion = /^(?:open|launch|visit|which|what|how|where)\b/
  private static let overrideWording =
    /\b(?:never|without|avoid|except|unless|not|don['’]?t|instead|forget|this time|today use|use .+ today|i meant?|actually|stop using)\b/
  private static let negativeRequest =
    /\b(?:not|never|don['’]?t|except|without|unless|if|instead of)\b/

  static func safeText(_ string: String) -> Bool {
    guard !string.isEmpty, string.utf16.count <= 350, Conversation.memorable(string),
      string == string.precomposedStringWithCompatibilityMapping,
      string.firstMatch(of: sensitiveFormat) == nil, !SaidDigits.hasNumber(string)
    else { return false }
    let text = normalized(string)
    return text.firstMatch(
      of: sensitiveSubject
    ) == nil
  }

  static func plainLabel(_ value: String) -> Bool {
    (2...56).contains(value.utf16.count) && value.wholeMatch(of: labelCharacters) != nil
  }

  static func label(_ value: String) -> Bool {
    let line = normalized(value)
    return plainLabel(value)
      && value == value.split(separator: " ").joined(separator: " ") && !value.hasSuffix("-")
      && (1...6).contains(key(value).split(separator: " ").count)
      && safeText(value) && NavigationPolicy.safeName(line)
      && line.firstMatch(
        of: commandWords
      ) == nil
  }

  /// "Door code" and "four eight two" are a code together.
  static func holdsCode(_ parts: [String]) -> Bool {
    parts.contains(where: SaidDigits.hasNumber)
      || SaidDigits.hasCode(SaidDigits.inDigits(parts.joined(separator: " ")))
  }

  init?(topic: String, value: String, alias: String? = nil, kind: Kind = .preference) {
    guard Self.label(topic), Self.label(value), Self.useful(topic),
      !Self.holdsCode([topic, value, alias ?? ""])
    else { return nil }
    if let alias {
      guard Self.label(alias), Self.useful(alias), Self.key(alias) != Self.key(topic) else {
        return nil
      }
    }
    self.topic = topic
    self.value = value
    self.alias = alias
    self.kind = kind
  }

  // A generic word alone would bring an unrelated preference to most tasks.
  static func useful(_ label: String) -> Bool {
    key(label).split(separator: " ").contains {
      $0.count >= 2
        && ![
          "the", "of", "it", "my", "me", "you", "do", "to", "use", "used", "for", "and",
          "or", "is", "was", "that", "this", "usual", "usually", "which", "what", "how", "want",
          "please", "yes", "no", "ok", "there", "here", "same", "one", "something", "again",
          "app", "application", "website", "site", "tool", "window", "browser", "tab", "today",
        ].contains($0)
    }
  }

  static func wantsWrite(_ text: String) -> Bool {
    normalized(text).firstMatch(
      of: directRequest
    ) != nil || Remembering.isAsked(text)
  }

  /// "Remember I don't use Paper" is too easy to keep the wrong way round.
  static func isClear(_ text: String) -> Bool {
    Remembering.isPlain(text) && normalized(text).firstMatch(of: negativeRequest) == nil
  }

  static func eligibleQuery(_ text: String, recent: [[String: String]]) -> Bool {
    guard safeText(text), !wantsWrite(text), !BrowsingMode.isPrivate(text, recent: recent) else {
      return false
    }
    if let previous = recent.last?["request"], BrowsingMode.isPrivate(previous, recent: []),
      normalized(text).firstMatch(of: independentQuestion) == nil
    {
      return false
    }
    return normalized(text).firstMatch(
      of: overrideWording
    ) == nil
  }

  // The planner extracts two spans only from a direct request to remember.
  // Validate independently of the generated JSON, even for an offline model.
  static func fromRequest(_ text: String, topic: String, value: String, kind: Kind) -> Self? {
    guard wantsWrite(text), safeText(text), !SaidDigits.mayBeCode(text), isClear(text),
      let fact = Self(topic: topic, value: value, kind: kind),
      let a = text.range(of: topic, options: .caseInsensitive),
      let b = text.range(of: value, options: .caseInsensitive),
      !a.overlaps(b),
      [a, b].allSatisfy({ span in
        let left = text[..<span.lowerBound].last
        // "Paper-appia", "Paper-appen": the app's name with the word for app behind it.
        let after = text[span.upperBound...]
        let right = after.prefixMatch(of: Remembering.appWord) == nil ? after.first : nil
        return [left, right].compactMap { $0 }.allSatisfy {
          !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "+"
        }
      })
    else { return nil }
    return fact
  }
}

struct MemoryPage: Equatable, Identifiable, Sendable {
  enum Basis: String, Sendable {
    case explicit, corrected, repeated
    var title: String {
      switch self {
      case .explicit: return "Saved by you"
      case .corrected: return "Your correction"
      case .repeated: return "Repeated choice"
      }
    }
  }
  let id: Int64
  let fact: MemoryFact
  let basis: Basis
  let updated: Int64
  let count: Int

  func hint(matching label: String) -> [String: String] {
    var fields = [
      "topic": fact.topic, "value": fact.value, "kind": fact.kind.rawValue, "basis": basis.rawValue,
    ]
    if label == fact.alias { fields["matchedAlias"] = label }
    return fields
  }
}

struct MemoryEvidence: Sendable {
  let fact: MemoryFact
  let basis: MemoryPage.Basis
  let task: UUID

  // Store at most the short object of an opening request, or its named purpose.
  // There are no observers of unrelated activity on the Mac.
  private static let opening =
    /(?i)(?:(?:hey|saga|please|can you|could you|would you|um|uh)[, ]+)*(?:open|launch|start|visit|go to|switch to|bring up|take me to) (?:(?:the|my|a) )?(?:(?:website|site|app) )?([\p{L}\p{M}\p{N} +\-]+?)(?: website| site| app| application)?(?:,? please)?[.?! ]*/
  private static let extraClause =
    /\b(?:and|or|then|but|that|this|it|with|on|in|to|except|not|never|now|from|again|instead|please|for me)\b/
  private static let correction =
    /(?i)(?:no[, ]+)?(?:i mean|i meant|actually|sorry)[, ]+(?:(?:open|visit|launch) )?(?:the )?([\p{L}\p{M}\p{N} +\-]+?)(?: website| site| app| application)?[.?! ]*/

  private static func subject(_ text: String) -> String? {
    guard MemoryFact.safeText(text),
      let match = text.wholeMatch(
        of: opening
      )
    else { return nil }
    let label = String(match.1)
    guard normalized(label).firstMatch(of: extraClause) == nil else { return nil }
    return label
  }

  static func verified(
    _ text: String, last: [String: String]?, name: String, kind: MemoryFact.Kind,
    privateWindow: Bool, task: UUID
  ) -> Self? {
    guard kind != .preference, !privateWindow, MemoryFact.safeText(text),
      MemoryFact.label(name), !BrowsingMode.isPrivate(text, recent: last.map { [$0] } ?? [])
    else { return nil }
    if let change = text.wholeMatch(
      of: correction
    ) {
      guard let last, let previous = last["request"],
        ["failed", "interrupted", "clarified", "completed"].contains(last["outcome"] ?? ""),
        let heard = subject(previous), !normalized(heard).contains(" for "),
        AppRequest.key(String(change.1)) == AppRequest.key(name),
        AppRequest.key(heard) != AppRequest.key(name),
        let fact = MemoryFact(topic: heard, value: String(change.1), kind: kind)
      else { return nil }
      return Self(fact: fact, basis: .corrected, task: task)
    }
    guard let object = subject(text) else { return nil }
    let parts = object.components(separatedBy: " for ")
    guard parts.count <= 2, let target = parts.first, MemoryFact.label(target),
      let topic = parts.last, MemoryFact.useful(target)
    else { return nil }
    let exact = AppRequest.key(target) == AppRequest.key(name)
    // Only a verified public visit can resolve a dictated name differently.
    guard exact || (kind == .website && parts.count == 1) else { return nil }
    guard let fact = MemoryFact(topic: topic, value: exact ? target : name, kind: kind) else {
      return nil
    }
    return Self(fact: fact, basis: .repeated, task: task)
  }
}

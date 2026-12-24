import Foundation

// Pure 1-2 character short-ID indexer (`A`–`Z`, `a`–`z`, `A1`–`Z9`) for Saga's
// fast Decision control picker. Excludes hidden, risky, sensitive, and ambiguous
// controls while supporting 1-token picks (`"A"` / `{"pick":"A"}`) and full JSON fallback.
struct CompactControlIndex: Equatable, Sendable {
  struct ControlCandidate: Equatable, Sendable {
    let key: String
    let label: String
    let role: String
    let action: String
    let visible: Bool

    init(
      key: String,
      label: String,
      role: String = "",
      action: String = "",
      visible: Bool = true
    ) {
      self.key = key
      self.label = label
      self.role = role
      self.action = action
      self.visible = visible
    }
  }

  struct Entry: Equatable, Sendable {
    let shortID: String
    let key: String
    let label: String
    let role: String
    let action: String
    let risk: ActionRisk
  }

  enum PickResolution: Equatable, Sendable {
    case matched(Entry)
    case jsonFallback(String)
    case none
  }

  static let maxCapacity = 26 + 26 + (26 * 9)  // 286 codes: A-Z, a-z, A1-Z9

  let entries: [Entry]
  private let byShortID: [String: Entry]
  private let byKey: [String: Entry]

  var isEmpty: Bool { entries.isEmpty }
  var count: Int { entries.count }

  // Deterministic code sequence:
  //   0..<26   -> "A"..."Z"
  //   26..<52  -> "a"..."z"
  //   52..<286 -> "A1"..."Z1", "A2"..."Z2", ..., "A9"..."Z9"
  static func shortID(for index: Int) -> String? {
    guard index >= 0, index < maxCapacity else { return nil }
    if index < 26 {
      return String(UnicodeScalar(65 + index)!)
    }
    if index < 52 {
      return String(UnicodeScalar(97 + (index - 26))!)
    }
    let offset = index - 52
    let digit = (offset / 26) + 1
    let letter = UnicodeScalar(65 + (offset % 26))!
    return "\(letter)\(digit)"
  }

  init(candidates: [ControlCandidate]) {
    // Reject ambiguous duplicate keys (same key pointing to conflicting labels).
    var labelsByKey = [String: Set<String>]()
    for candidate in candidates where candidate.visible {
      let key = candidate.key.trimmingCharacters(in: .whitespacesAndNewlines)
      let label = candidate.label.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !key.isEmpty, !label.isEmpty else { continue }
      labelsByKey[key, default: []].insert(label)
    }

    var built = [Entry]()
    var idMap = [String: Entry]()
    var keyMap = [String: Entry]()
    var seenKeys = Set<String>()

    for candidate in candidates {
      guard candidate.visible else { continue }
      let key = candidate.key.trimmingCharacters(in: .whitespacesAndNewlines)
      let label = candidate.label.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !key.isEmpty, !label.isEmpty, label.count <= 100 else { continue }
      guard label.rangeOfCharacter(from: .controlCharacters) == nil else { continue }
      guard (labelsByKey[key]?.count ?? 0) == 1 else { continue }
      guard seenKeys.insert(key).inserted else { continue }

      let risk = NavigationPolicy.risk(label)
      guard risk == .readOnly || risk == .reversible else { continue }
      guard !Sharing.sensitive(label) else { continue }
      guard let code = Self.shortID(for: built.count) else { break }

      let entry = Entry(
        shortID: code,
        key: key,
        label: label,
        role: candidate.role.trimmingCharacters(in: .whitespacesAndNewlines),
        action: candidate.action.trimmingCharacters(in: .whitespacesAndNewlines),
        risk: risk
      )
      built.append(entry)
      idMap[code] = entry
      keyMap[key] = entry
    }

    self.entries = built
    self.byShortID = idMap
    self.byKey = keyMap
  }

  init(cachedControls: [CachedAXControl]) {
    var countsByLabel = [String: Int]()
    for control in cachedControls {
      let clean = control.label.trimmingCharacters(in: .whitespacesAndNewlines)
      if !clean.isEmpty { countsByLabel[clean, default: 0] += 1 }
    }
    // Only index uniquely labelled visible controls so picks stay unambiguous.
    let candidates = cachedControls.compactMap { control -> ControlCandidate? in
      let clean = control.label.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !clean.isEmpty, countsByLabel[clean] == 1 else { return nil }
      return ControlCandidate(key: clean, label: clean, role: control.role, visible: true)
    }
    self.init(candidates: candidates)
  }

  private static func normalizeSeparator(_ raw: String) -> String {
    raw
      .replacingOccurrences(of: " · ", with: " - ")
      .replacingOccurrences(of: "·", with: "-")
  }

  init(decisionOptions: [[String: String]]) {
    let candidates = decisionOptions.compactMap { row -> ControlCandidate? in
      guard let key = row["key"], let description = row["description"] else { return nil }
      return ControlCandidate(
        key: key,
        label: Self.normalizeSeparator(description),
        role: row["role"] ?? "",
        action: row["action"] ?? "",
        visible: true
      )
    }
    self.init(candidates: candidates)
  }

  init(adviceOptions: [ControlAdvice.Option]) {
    let candidates = adviceOptions.enumerated().compactMap { index, option -> ControlCandidate? in
      guard !option.review else { return nil }
      let rawLabel = option.title.isEmpty ? option.target : option.title
      let label = Self.normalizeSeparator(rawLabel)
      let key = option.target.isEmpty ? "\(option.action)-\(index)" : option.target
      return ControlCandidate(
        key: key,
        label: label,
        action: option.action,
        visible: true
      )
    }
    self.init(candidates: candidates)
  }

  // Ultra-compact prompt table:
  //   A: Export
  //   B: Cancel
  func promptTable(includeRole: Bool = false) -> String {
    entries.map { entry in
      if includeRole && !entry.role.isEmpty {
        return "\(entry.shortID): \(entry.label) [\(entry.role)]"
      }
      return "\(entry.shortID): \(entry.label)"
    }.joined(separator: "\n")
  }

  func entry(for shortID: String) -> Entry? {
    byShortID[shortID]
  }

  func shortID(forKey key: String) -> String? {
    byKey[key]?.shortID
  }

  func resolve(_ rawResponse: String) -> Entry? {
    if case .matched(let entry) = resolvePick(rawResponse) {
      return entry
    }
    return nil
  }

  // Resolves a 1-2 token pick (`"A"`, `"a"`, `"A1"`, or `{"pick":"A"}`) back to the
  // exact control, rejects unknown/ambiguous picks cleanly as `.none`, and returns
  // `.jsonFallback` for full JSON action payloads (e.g. `{"op":"click","target":"..."}`).
  func resolvePick(_ rawResponse: String) -> PickResolution {
    let cleaned = Self.stripCodeFence(rawResponse).trimmingCharacters(in: .whitespacesAndNewlines)
    guard !cleaned.isEmpty, cleaned.utf8.count <= 16_384 else { return .none }

    // 1. JSON object form: `{"pick":"A"}` / `{"choice":"A"}` / full JSON fallback.
    if cleaned.hasPrefix("{") {
      guard let data = cleaned.data(using: .utf8),
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
      else {
        return .none
      }

      let pickKeys = ["pick", "choice", "id"].filter { object.keys.contains($0) }
      if !pickKeys.isEmpty {
        // Reject ambiguous responses providing multiple pick fields.
        guard pickKeys.count == 1, let field = pickKeys.first else { return .none }
        // Only accept pure compact pick envelopes; extra action fields are ambiguous.
        let unexpected = Set(object.keys).subtracting([field, "reason", "confidence"])
        guard unexpected.isEmpty else { return .none }
        guard let rawValue = object[field] as? String else { return .none }
        return resolveBareToken(rawValue)
      }

      // Not a compact pick wrapper: allow caller's full JSON parser to evaluate it.
      return .jsonFallback(cleaned)
    }

    // 2. JSON string literal form: `"A"` or `"none"`.
    if cleaned.hasPrefix("\"") && cleaned.hasSuffix("\"") {
      guard let data = cleaned.data(using: .utf8),
        let decoded = try? JSONDecoder().decode(String.self, from: data)
      else {
        return .none
      }
      return resolveBareToken(decoded)
    }

    // 3. Bare 1-2 char short ID token: `A`, `a`, `A1`.
    return resolveBareToken(cleaned)
  }

  private func resolveBareToken(_ raw: String) -> PickResolution {
    let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !token.isEmpty else { return .none }
    if token.lowercased() == "none" || token.lowercased() == "null" { return .none }
    // Reject multi-token / punctuated ambiguous strings (e.g. "A B", "A or B", "A, B").
    guard token.wholeMatch(of: /[A-Za-z][1-9]?/) != nil else { return .none }
    guard let matched = byShortID[token] else { return .none }
    return .matched(matched)
  }

  private static func stripCodeFence(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasPrefix("```") else { return trimmed }
    var lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard lines.count >= 2 else { return trimmed }
    if lines.first?.hasPrefix("```") == true { lines.removeFirst() }
    if lines.last?.trimmingCharacters(in: .whitespaces) == "```" { lines.removeLast() }
    return lines.joined(separator: "\n")
  }
}

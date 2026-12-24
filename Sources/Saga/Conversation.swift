import Foundation

// Only user wording and short replies belong to this conversation. UI targets,
// permissions, images and action receipts must be obtained anew on every turn.
struct Conversation {
  /// `interrupted` made way for more of their own words. `stopped` was called off: it explains "the
  /// other one" and allows nothing any more.
  enum Outcome: String { case answered, clarified, completed, failed, interrupted, stopped }
  private struct Entry {
    let request: String
    let reply: String?
    let fromScreen: Bool
    let live: Bool
    let talk: Bool
    let outcome: Outcome
    let spokenName: String?
    let at: TimeInterval
  }
  // The engine checks the same numbers in Engine/conversation.ts.
  static let lifetime: TimeInterval = 900
  static let limit = 8
  static let budget = 4000
  /// How an answer starts when Saga drew. The engine looks for these words.
  static let drew = "Drew on the screen"
  private var turns = [Entry]()
  private var revision: Int?

  private static let privateContent =
    /(?:https?|file|javascript|data):|www\.|[\w.+-]+@[\w.-]+\.[a-z]{2,}|\b(?:secret|credential|sign[ -]?in|login|log in|private key|pin code|account number)\b/

  /// What may go along with a task: anything but a real secret. The engine shortens a link to the
  /// name of its site.
  static func allowed(_ text: String) -> Bool {
    !text.isEmpty && text.utf16.count <= 1500 && !Sharing.sensitive(text)
      && text.rangeOfCharacter(from: .controlCharacters) == nil
  }

  /// What Saga may remember for later: nothing about accounts, passwords, addresses or links.
  static func memorable(_ text: String) -> Bool {
    allowed(text) && !Sharing.personal(text)
      && text.lowercased().firstMatch(
        of: privateContent
      ) == nil
  }

  /// What Saga did for a request that is over, so "and the next move?" makes sense. The names of
  /// things come from the screen. The reason is always one of Saga's own sentences.
  static func account(_ did: [String], stopped: String? = nil) -> String? {
    let acts = did.isEmpty ? nil : "On the screen I " + did.joined(separator: ", then ") + "."
    let parts = [acts, stopped.map { "Stopped: " + $0 }].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: " ")
  }

  /// Only these can stand behind a step now. Talk with the Live voice and what was called off can't.
  static func requests(_ recent: [[String: String]]) -> [[String: String]] {
    recent.filter { $0["source"] != "talk" && $0["outcome"] != Outcome.stopped.rawValue }
  }

  mutating func clear() { self = Self() }

  private mutating func expire(_ now: TimeInterval, _ current: Int) {
    if revision != current { clear() }
    revision = current
    turns.removeAll { !(0..<Self.lifetime).contains(now - $0.at) }
  }

  mutating func add(
    _ text: String, _ outcome: Outcome, reply: String? = nil, fromScreen: Bool = false,
    live: Bool = false, talk: Bool = false, spokenName: String? = nil, revision: Int,
    now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) {
    expire(now, revision)
    // A link keeps the name of its site and page, never what can hold a key to an account.
    let text = PublicHomepage.withoutKeys(text)
    let reply = reply.map(PublicHomepage.withoutKeys)
    // Private words are left out. What was said before them still counts.
    guard Self.allowed(text) else { return }
    let short = (reply?.split(whereSeparator: \.isWhitespace).joined(separator: " ")).map(Self.brief)
    turns.append(
      Entry(
        request: text,
        reply: short.flatMap { Self.allowed($0) ? $0 : nil }, fromScreen: fromScreen,
        live: live, talk: talk,
        outcome: outcome,
        spokenName: spokenName.flatMap { name in
          outcome == .completed && (3...40).contains(name.utf16.count)
            && name.wholeMatch(of: /[\p{L}][\p{L}\p{M}\p{N} -]+/) != nil && Self.allowed(name)
            ? name : nil
        }, at: now))
    if turns.count > Self.limit { turns.removeFirst(turns.count - Self.limit) }
  }

  /// A long answer keeps its beginning, cut between two words.
  private static func brief(_ text: String) -> String {
    guard text.utf16.count > 500 else { return text }
    var kept = ""
    for word in text.split(separator: " ") {
      guard kept.utf16.count + word.utf16.count + 3 <= 500 else { break }
      kept += (kept.isEmpty ? "" : " ") + word
    }
    return kept + "…"
  }

  // Only names confirmed by a completed visit or app launch. They are
  // recognition hints on this device and never serialized as model input.
  mutating func speechNames(
    revision: Int, now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) -> [String] {
    expire(now, revision)
    var names = [String]()
    for entry in turns.reversed() {
      if let name = entry.spokenName, !names.contains(name) { names.append(name) }
    }
    return names
  }

  /// `screen` is off while the screen isn't shared. Then nothing read from it is repeated.
  /// `live` asks only for what a Live voice service heard itself. Something it answered without the
  /// Mac is marked as talk: it was never a request, so it can't allow a step later.
  mutating func recent(
    revision: Int, screen: Bool = true, live: Bool = false,
    now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) -> [[String: String]] {
    expire(now, revision)
    var remaining = Self.budget
    var items = [[String: String]]()
    for entry in turns.reversed() where entry.live || !live {
      remaining -= entry.request.utf16.count
      guard remaining >= 0 else { break }
      var item = ["request": entry.request, "outcome": entry.outcome.rawValue]
      if entry.talk { item["source"] = "talk" }
      if let reply = entry.reply, reply.utf16.count <= remaining, screen || !entry.fromScreen {
        item["reply"] = reply
        if entry.fromScreen, !entry.talk { item["source"] = "screen" }
        remaining -= reply.utf16.count
      }
      items.append(item)
    }
    return items.reversed()
  }
}

// A second sentence spoken while the previous one is being considered must
// never execute concurrently with the prior task. Combine adjacent fragments
// and expire old speech instead of delivering a stale command.
struct SpokenFollowup {
  private var text = ""
  private var started: TimeInterval = 0
  private var revision: Int?
  private var overflow = false
  var pending: Bool { !text.isEmpty || overflow }

  mutating func append(
    _ next: String, revision current: Int, now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) {
    if revision != current { self = Self() }
    if !pending {
      started = now
      revision = current
    }
    guard !overflow, !next.isEmpty else { return }
    let combined = text.isEmpty ? next : text + " " + next
    guard combined.utf16.count <= 1500 else {
      text = ""
      overflow = true
      return
    }
    text = combined
  }

  mutating func take(
    revision current: Int, now: TimeInterval = ProcessInfo.processInfo.systemUptime
  ) -> String? {
    defer { self = Self() }
    guard revision == current, !overflow, (0..<15).contains(now - started), !text.isEmpty else {
      return nil
    }
    return text
  }
}

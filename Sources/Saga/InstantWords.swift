import AppKit
import Foundation

/// One thing Saga can do right away. The same as `Action` in Engine/instant.ts.
enum InstantAction: Equatable, Sendable {
  case app(String)
  case site(String)
  case folder(String)
  case key(InstantShortcut)

  init?(_ wire: Any?) {
    guard let wire = wire as? [String: String] else { return nil }
    switch (wire["do"], wire["name"], wire["host"]) {
    case ("app", let name?, nil): self = .app(name)
    case ("site", nil, let host?): self = .site(host)
    case ("folder", let name?, nil): self = .folder(name)
    case ("key", let name?, nil):
      guard let key = InstantShortcut(rawValue: name) else { return nil }
      self = .key(key)
    default: return nil
    }
  }

  var wire: [String: String] {
    switch self {
    case .app(let name): ["do": "app", "name": name]
    case .site(let host): ["do": "site", "host": host]
    case .folder(let name): ["do": "folder", "name": name]
    case .key(let key): ["do": "key", "name": key.rawValue]
    }
  }
}

/// A way of saying something that worked before. The engine writes `json` and is the only one that
/// reads all of it.
struct LearnedWording: Equatable, Hashable, Sendable, Identifiable {
  enum Kind: String, Sendable { case way, name, line }
  let kind: Kind
  /// "hop over to *", where * is the name.
  let say: String
  let json: String
  var id: String { kind.rawValue + " " + say }

  init?(json: String) {
    guard json.utf8.count <= 1000, let wire = Self.wire(json),
      let kind = Kind(rawValue: wire["kind"] as? String ?? ""),
      let say = wire["say"] as? String, (2...80).contains(say.count)
    else { return nil }
    self.kind = kind
    self.say = say
    self.json = json
  }

  private static func wire(_ json: String) -> Payload? {
    (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? Payload
  }
  var wire: Payload { Self.wire(json) ?? [:] }
  var action: InstantAction? { InstantAction(wire["action"]) }
  /// Something seen once needs a second time before it counts, and is only written down then.
  var sure: Bool { kind != .line || wire["times"] as? Int == 2 }
}

/// What somebody plainly wants, in whatever words they say it, without asking a model. The rules are
/// in Engine/instant.ts and are the same on Windows and Linux.
@MainActor final class InstantWords {
  static let shared = InstantWords()

  private let bundle: URL?
  private var engine: Policy?
  /// What the last request went by or taught. "No, not that" takes it back.
  /// `old` comes back when it is taken back: it was needless only because of the new one.
  private var latest:
    (
      says: [LearnedWording.ID], old: [LearnedWording], revision: Int, at: ContinuousClock.Instant
    )?
  /// What was seen once. Good until something is forgotten in Settings, or Saga ends.
  private var once: (revision: Int, all: [LearnedWording]) = (0, [])

  init(bundle: URL? = Bundle.main.url(forResource: "policy", withExtension: "js")) {
    self.bundle = bundle
  }

  private func ask(_ method: String, _ input: String) -> String {
    if engine == nil { engine = try? Policy(bundle: bundle) }
    return (try? engine?.call(method, input).toString()) ?? ""
  }

  private func ask(_ method: String, _ input: Payload) -> Any? {
    guard let data = try? JSONSerialization.data(withJSONObject: input) else { return nil }
    let answer = ask(method, String(decoding: data, as: UTF8.self))
    return answer.isEmpty
      ? nil : try? JSONSerialization.jsonObject(with: Data(answer.utf8), options: .fragmentsAllowed)
  }

  /// The first time takes a moment. Later ones don't.
  func warm() { _ = understand("Open Saga", apps: []) }

  /// What a listener heard, with the addresses in it as they are written: "Hey, OpenChess.com." is
  /// "Hey, open Chess.com."
  func heard(_ text: String) -> String {
    ask("heard", ["text": text, "apps": apps()]) as? String ?? text
  }

  /// Well-known names, for the listener. The same for everybody, and nothing from this Mac.
  private(set) lazy var names: [String] = {
    if engine == nil { engine = try? Policy(bundle: bundle) }
    let list = (try? engine?.call("names").toString()) ?? ""
    return (try? JSONDecoder().decode([String].self, from: Data(list.utf8))) ?? []
  }()

  /// What was opened last without a model. Asking for it again while it is in front says that it was
  /// the wrong thing.
  private var opened: (action: InstantAction, at: ContinuousClock.Instant)?
  func did(_ action: InstantAction) { opened = (action, .now) }
  func again(_ action: InstantAction) -> Bool {
    guard let opened, opened.action == action, opened.at.duration(to: .now) < .seconds(60)
    else { return false }
    self.opened = nil
    return true
  }

  func understand(
    _ text: String, apps: [String], asked: Bool = false, browser: Bool = false,
    typed: Bool = false, before: String? = nil, learned: [LearnedWording] = []
  ) -> (action: InstantAction, learned: [LearnedWording.ID])? {
    var about: Payload = [
      "text": text, "apps": apps, "asked": asked, "browser": browser, "typed": typed,
      "learned": learned.filter(\.sure).map(\.wire),
    ]
    about["before"] = before
    guard let answer = ask("instant", about) as? Payload, let action = InstantAction(answer["action"])
    else { return nil }
    let say = answer["learned"] as? String
    return (action, learned.filter { $0.say == say }.map(\.id))
  }

  /// What to keep, once the Mac has checked that `action` is what happened, and which ones that makes
  /// needless.
  func lesson(
    _ text: String, apps: [String], action: InstantAction, learned: [LearnedWording],
    revision: Int = 0
  ) -> (keep: [LearnedWording], drop: [LearnedWording]) {
    if once.revision != revision { once = (revision, []) }
    let answer =
      ask(
        "learn",
        [
          "text": text, "apps": apps, "action": action.wire,
          "learned": (learned + once.all).map(\.wire),
        ]) as? Payload
    let new = (answer?["keep"] as? [Payload] ?? []).compactMap { entry in
      (try? JSONSerialization.data(withJSONObject: entry, options: .sortedKeys)).flatMap {
        LearnedWording(json: String(decoding: $0, as: UTF8.self))
      }
    }
    let ids = Set(new.map(\.id))
    once.all = Array((new.filter { !$0.sure } + once.all.filter { !ids.contains($0.id) }).prefix(50))
    let drop = answer?["drop"] as? [[String: String]] ?? []
    let old = drop.compactMap { entry in
      learned.first { $0.wire["kind"] as? String == entry["kind"] && $0.say == entry["say"] }
    }
    once.all.removeAll { one in
      drop.contains { $0["kind"] == one.kind.rawValue && $0["say"] == one.say }
    }
    went(by: new.map(\.id), instead: old, revision: revision)
    return (new.filter(\.sure), old)
  }

  func went(by says: [LearnedWording.ID], instead old: [LearnedWording] = [], revision: Int = 0) {
    latest = says.isEmpty ? nil : (says, old, revision, .now)
  }

  /// What to forget and what to put back, when somebody says no right after it. Anything else means it was fine.
  /// Nothing comes back that was forgotten in Settings since then.
  func regrets(_ text: String, revision: Int = 0) -> (
    gone: [LearnedWording.ID], back: [LearnedWording]
  ) {
    defer { latest = nil }
    guard let latest, latest.revision == revision, latest.at.duration(to: .now) < .seconds(60),
      ask("unwanted", text) == "true"
    else { return ([], []) }
    once.all.removeAll { latest.says.contains($0.id) }
    return (latest.says, latest.old)
  }

  // MARK: What is on this Mac

  private var guarded = [String: Bool]()

  /// The apps that are open and the ones that could be, without those that keep secrets.
  func apps() -> [String] {
    let open = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
      guard app.activationPolicy == .regular, !app.isTerminated, app != .current,
        !Sharing.protectedApp(app.bundleIdentifier ?? "")
      else { return nil }
      return NavigationPolicy.appName(app)
    }
    let there = InstalledApplication.files().map { $0.deletingPathExtension().lastPathComponent }
    var seen = Set<String>()
    return (open + there).filter { name in
      guard seen.insert(name).inserted else { return false }
      let kept = guarded[name] ?? InstantRules.isProtectedAppName(name)
      guarded[name] = kept
      return !kept
    }
  }

  /// The name it goes by in `apps` when it isn't open either.
  static func name(of app: NSRunningApplication, among apps: [String]) -> String? {
    let file = app.bundleURL?.deletingPathExtension().lastPathComponent
    return [file, NavigationPolicy.appName(app)].compactMap { $0 }.first(where: apps.contains)
  }

  static func folder(_ name: String) -> URL? {
    let place: FileManager.SearchPathDirectory
    switch name {
    case "downloads": place = .downloadsDirectory
    case "documents": place = .documentDirectory
    case "desktop": place = .desktopDirectory
    case "pictures": place = .picturesDirectory
    default: return nil
    }
    return FileManager.default.urls(for: place, in: .userDomainMask).first
  }

  /// The last thing they asked Saga to do, also when they called it off. "Undo that" is about it.
  static func before(_ recent: [[String: String]]) -> String? {
    recent.last { $0["source"] != "talk" }?["request"]
  }

  /// Saga asked something back, so a name alone is an answer to that.
  static func asked(_ recent: [[String: String]]) -> Bool {
    guard let last = recent.last else { return false }
    return last["outcome"] == Conversation.Outcome.clarified.rawValue
      || last["reply"]?.contains("?") == true
  }
}

extension Brain {
  /// "No, not that" right after Saga went by words it learned: it forgets them. `true`: it was that.
  func heard(_ text: String) async -> Bool {
    let (gone, back) = InstantWords.shared.regrets(text, revision: revision)
    guard !gone.isEmpty else { return false }
    try? await wordMemory.keepWordings(learnsWords && isCurrent ? back : [], without: gone)
    return true
  }

  /// They ask for the same again, and it is in front. So it was the wrong thing, and so were the words.
  func doubts(_ says: [LearnedWording.ID]) async {
    guard learnsWords, isCurrent, !says.isEmpty else { return }
    try? await wordMemory.keepWordings([], without: says)
  }

  /// The words that worked before. They never go to a model.
  func wordings() async -> [LearnedWording] {
    learnsWords ? (try? await wordMemory.wordings()) ?? [] : []
  }

  func used(_ says: [LearnedWording.ID]) async {
    InstantWords.shared.went(by: says, revision: revision)
    guard learnsWords, !says.isEmpty else { return }
    try? await wordMemory.usedWordings(says)
  }

  /// Nothing was forgotten in Settings, or switched off, since this task began.
  private var current: Bool { learnsWords && isCurrent }

  /// `action` is the one thing the model did for these words, and the Mac saw that it worked.
  func learnWords(_ text: String, _ action: InstantAction, recent: [[String: String]]) async {
    guard learnsWords, !memoryReply, !InstantWords.asked(recent), !MemoryFact.wantsWrite(text),
      !BrowsingMode.isPrivate(text, recent: recent)
    else { return }
    let words = InstantWords.shared
    guard let known = try? await wordMemory.wordings(), current, !Task.isCancelled else { return }
    let (new, old) = words.lesson(
      text, apps: words.apps(), action: action, learned: known, revision: revision)
    guard !new.isEmpty else { return }
    try? await wordMemory.keepWordings(new, without: old.map(\.id))
  }
}

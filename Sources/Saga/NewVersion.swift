import AppKit
import Foundation

/// Asks Saga's own website once a day which Saga is the newest, and says so when it isn't this one.
/// Only the number in the answer is used. Where to get it is written down here, so nothing that
/// comes back can send anybody somewhere else.
@MainActor final class NewVersion: ObservableObject {
  static let shared = NewVersion()
  static let page = URL(string: "https://heysaga.app")!
  static let source = URL(string: "https://heysaga.app/version.json")!
  static let day: TimeInterval = 86_400

  /// Three numbers and nothing else, so a word in the answer can never end up on the screen.
  struct Number: Comparable, CustomStringConvertible {
    let parts: [Int]
    init?(_ text: String) {
      guard let found = text.wholeMatch(of: /v?(\d{1,4})\.(\d{1,4})(?:\.(\d{1,4}))?/) else { return nil }
      parts = [Int(found.1) ?? 0, Int(found.2) ?? 0, found.3.flatMap { Int($0) } ?? 0]
    }
    var description: String { parts.map(String.init).joined(separator: ".") }
    static func < (a: Number, b: Number) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
  }

  /// False in a copy somebody else built. Then nothing about this is shown or sent.
  let offered: Bool
  /// The newer version, when there is one.
  @Published private(set) var number: String?
  @Published private(set) var looks: Bool

  private let current: Number?
  private let defaults: UserDefaults
  private let now: () -> Date
  private let transport: () -> Transport
  private var work: Task<Void, Never>?

  init(
    offered: Bool = Bundle.main.object(forInfoDictionaryKey: "SagaNewVersions") as? Bool == true,
    current: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
    defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() },
    transport: @escaping () -> Transport = { Network() }
  ) {
    self.offered = offered
    self.current = Number(current)
    self.defaults = defaults
    self.now = now
    self.transport = transport
    looks = defaults.object(forKey: "looksForNewVersions") as? Bool ?? true
    show(defaults.string(forKey: "newestVersion"))
  }

  static func request() -> URLRequest {
    var request = URLRequest(url: source, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
    request.httpShouldHandleCookies = false
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    // Otherwise macOS adds its own version and the languages of this Mac.
    request.setValue("Saga", forHTTPHeaderField: "User-Agent")
    request.setValue("en", forHTTPHeaderField: "Accept-Language")
    return request
  }

  /// Looks every day for as long as Saga is open.
  func start(_ found: @escaping () -> Void) {
    guard offered, work == nil else { return }
    work = Task { [weak self] in
      while !Task.isCancelled {
        await self?.look()
        if self?.number != nil { found() }
        try? await Task.sleep(for: .seconds(3600))
      }
    }
  }

  func look() async {
    guard offered, looks, current != nil else { return }
    guard let last = defaults.object(forKey: "lookedForVersions") as? Date else {
      // Somebody just got this one. That can wait a day.
      return defaults.set(now(), forKey: "lookedForVersions")
    }
    let past = now().timeIntervalSince(last)
    guard past >= Self.day || past < 0 else { return }
    let wire = transport()
    do {
      let reply = try await wire.send(Self.request(), hasImage: false)
      guard looks else { return }
      if let newest = Self.newest(in: reply) { keep(newest.description) }
    } catch Stop.network, Stop.timeout, Stop.cancelled {
      // No internet, so nobody was asked. It tries again within the hour.
      if !wire.answered { return }
    } catch {}
    defaults.set(now(), forKey: "lookedForVersions")
  }

  /// The website names a version only once its file is there to download.
  static func newest(in reply: Payload) -> Number? { (reply["version"] as? String).flatMap(Number.init) }

  func setLooks(_ on: Bool) {
    looks = on
    defaults.set(on, forKey: "looksForNewVersions")
    if !on { keep(nil) }
  }

  /// Said once for each version. After that it stays in Settings and in the menu.
  var unsaid: String? { defaults.string(forKey: "saidVersion") == number ? nil : number }
  func said() { defaults.set(number, forKey: "saidVersion") }

  private func keep(_ newest: String?) {
    defaults.set(newest, forKey: "newestVersion")
    show(newest)
  }

  private func show(_ newest: String?) {
    guard offered, looks, let current, let newest = newest.flatMap(Number.init), newest > current else {
      return number = nil
    }
    number = newest.description
  }

  static func open() { NSWorkspace.shared.open(page) }
}

extension Writer {
  /// A short note at the notch, when nothing else is going on.
  func mentionNewVersion(_ version: NewVersion = .shared) {
    guard version.unsaid != nil else { return }
    Task { @MainActor [weak self] in
      // An answer may be on its way to the screen. It goes first, and then this waits for another time.
      await self?.presentation?.value
      guard let self, let number = version.unsaid, run == nil, voice == nil, native == nil,
        replies.isEmpty, !captionsOn, Preferences.shared.configured
      else { return }
      display(
        translated("Saga \(number) is out. Quit me before you drag the new one into Applications."),
        offer: ReplyOffer(title: translated("Download"), action: NewVersion.open))
      let mine = presentation
      await mine?.value
      if mine?.isCancelled == false { version.said() }
    }
  }
}

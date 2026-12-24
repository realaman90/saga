import AppKit
import SwiftUI

/// The language of Saga's screens: the one of the Mac, or one that was picked for Saga alone. It is kept
/// where System Settings → Language & Region keeps it, so both always show the same.
@MainActor final class LanguageChoice: ObservableObject {
  static let shared = LanguageChoice()
  static let key = "AppleLanguages"

  struct Pick: Equatable {
    /// Nil follows the Mac.
    let kept: String?
    /// What Saga is in after that.
    let code: String
  }
  /// Waits for a yes, because Saga has to start again.
  @Published private(set) var asked: Pick?
  @Published private(set) var kept: String?
  /// Exactly what is stored, so a failed start puts every bit of it back.
  private var saved: [String]?
  @Published private(set) var failed = false

  private let mac: [String]
  private let shown: String
  private let keep: ([String]?) -> Void
  private let restart: () -> Bool

  init(
    mac: [String] = macLanguages, saved: [String]? = saved, shown: String = SagaLanguage.code,
    keep: @escaping ([String]?) -> Void = { UserDefaults.standard.set($0, forKey: key) },
    restart: @escaping () -> Bool = startAgain
  ) {
    self.mac = mac
    self.shown = shown
    self.keep = keep
    self.restart = restart
    self.saved = saved
    kept = saved.flatMap(Self.best)
  }

  /// Every language under its own name, so people find theirs whatever is on the screen.
  static let all = SagaLanguage.all.map { (code: $0, name: name($0)) }
    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  static func name(_ code: String) -> String {
    let here = Locale(identifier: code)
    let name = here.localizedString(forLanguageCode: code) ?? code
    return name.prefix(1).uppercased(with: here) + name.dropFirst()
  }

  func pick(_ code: String?) {
    // Something Saga can't show may be stored, and then "Same as my Mac" still has work to do.
    guard code != kept || code == nil && saved != nil else { return }
    failed = false
    let next = code ?? Self.best(mac) ?? "en"
    if next == shown { save(code) } else { asked = Pick(kept: code, code: next) }
  }
  func cancel() {
    asked = nil
    failed = false
  }
  func switchNow() {
    guard let asked else { return }
    let before = (kept, saved)
    save(asked.kept)
    guard !restart() else { return }
    // Still here, so everything stays as it was.
    (kept, saved) = before
    keep(saved)
    failed = true
  }

  /// The others of the Mac stay behind it: they are what this Mac may be able to hear.
  private func save(_ code: String?) {
    kept = code
    saved = code.map { code in
      let own = mac.first { Self.best([$0]) == code } ?? code
      return [own] + mac.filter { $0 != own }
    }
    keep(saved)
  }

  /// "sv-SE" is Swedish to Saga. Nil for a language it doesn't have.
  private static func best(_ wanted: [String]) -> String? {
    wanted.lazy.compactMap { Locale.Language(identifier: $0).languageCode?.identifier }
      .first { SagaLanguage.all.contains($0) }
  }
  private nonisolated static var macLanguages: [String] {
    CFPreferencesCopyValue(
      key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
      as? [String] ?? []
  }
  private nonisolated static var saved: [String]? {
    Bundle.main.bundleIdentifier.flatMap { UserDefaults.standard.persistentDomain(forName: $0) }?[key]
      as? [String]
  }

  // MARK: Starting again

  private static let back = "openSettingsOnce"
  /// Saga was started again from Settings, so that is where the person still is. True once.
  static func cameBack() -> Bool {
    guard let left = UserDefaults.standard.object(forKey: back) as? Date else { return false }
    UserDefaults.standard.removeObject(forKey: back)
    // Much later it is just another start.
    return abs(left.timeIntervalSinceNow) < 60
  }
  /// Waits until this Saga is gone, so there are never two of them.
  private static func startAgain() -> Bool {
    guard FileManager.default.isExecutableFile(atPath: Bundle.main.executablePath ?? "") else { return false }
    let waiter = Process()
    waiter.executableURL = URL(filePath: "/bin/sh")
    waiter.arguments = [
      "-c",
      #"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; for i in 1 2 3 4 5; do /usr/bin/open "$2" && exit; sleep 1; done"#,
      "saga",
      String(getpid()), Bundle.main.bundlePath,
    ]
    waiter.standardInput = FileHandle.nullDevice
    waiter.standardOutput = FileHandle.nullDevice
    waiter.standardError = FileHandle.nullDevice
    do { try waiter.run() } catch { return false }
    UserDefaults.standard.set(Date(), forKey: back)
    NSApp.terminate(nil)
    return true
  }
}

/// On every page of Settings. The globe and the names say what it is, also to somebody who can't read
/// the rest.
struct LanguageMenu: View {
  @ObservedObject var choice: LanguageChoice
  var shown = SagaLanguage.code

  var body: some View {
    Menu {
      Picker("Language", selection: Binding(get: { choice.kept }, set: { choice.pick($0) })) {
        Text("Same as my Mac").tag(String?.none)
        Divider()
        ForEach(LanguageChoice.all, id: \.code) { Text(verbatim: $0.name).tag(Optional($0.code)) }
      }.pickerStyle(.inline).labelsHidden()
    } label: {
      HStack(spacing: 7) {
        Image(systemName: "globe").font(.system(size: 13, weight: .semibold))
        Text(verbatim: LanguageChoice.name(shown)).font(.system(size: 13, weight: .bold))
        Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .heavy))
          .foregroundStyle(NotebookColor.quiet)
      }
      .foregroundStyle(NotebookColor.ink).contentShape(Rectangle())
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    .accessibilityLabel("Language").accessibilityValue(Text(verbatim: LanguageChoice.name(shown)))
  }
}

/// Asks in the language that was picked. Whoever can read it picked the right one.
struct LanguageCard: View {
  @ObservedObject var choice: LanguageChoice

  var body: some View {
    HangingCard(card: choice.asked) { pick, low in
      let words = SagaLanguage.words(in: pick.code)
      let name = Locale(identifier: pick.code).localizedString(forLanguageCode: pick.code) ?? pick.code
      VStack(spacing: 15) {
        if !low { LiveFace(amber: choice.failed, gaze: CGPoint(x: 0, y: 0.8), width: 116) }
        CardTitle(
          title: String(localized: "Switch to \(name)?", bundle: words),
          text: choice.failed
            ? String(localized: "I couldn’t start again. Quit me, open me and try once more.", bundle: words)
            : String(localized: "I’ll close and be right back.", bundle: words))
        VStack(spacing: 9) {
          Button(String(localized: "Switch", bundle: words)) { choice.switchNow() }
            .buttonStyle(BigButton(look: .night)).keyboardShortcut(.defaultAction)
          Button(String(localized: "Cancel", bundle: words)) { choice.cancel() }
            .buttonStyle(BigButton(look: .nightSoft)).keyboardShortcut(.cancelAction)
        }
      }
    }
  }
}

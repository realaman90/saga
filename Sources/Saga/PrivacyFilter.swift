import AppKit
import ApplicationServices
import Carbon
import Foundation
import os

// Pure and OS-backed privacy gate for passive local context capture and indexing.
// Fails closed on secure keyboard entry, protected/excluded apps, private windows,
// sensitive terms, and credential/token patterns so secrets never enter RAM or SQLite.
enum PrivacyFilter {
  static let defaultExcludedBundleIDs: [String] = [
    // Password managers & authenticators
    "com.1password.1password",
    "com.agilebits.onepassword7",
    "com.agilebits.onepassword4",
    "com.apple.Passwords",
    "com.apple.keychainaccess",
    "com.bitwarden.desktop",
    "com.dashlane.Dashlane",
    "com.enpass.Enpass",
    "com.lastpass.LastPass",
    "com.nordpass.macos",
    "ch.protonmail.pass",
    "org.keepassxc.keepassxc",
    "com.keepassx.keepassx",
    "com.authy.desktop",
    "com.yubico.yubioath",
    // System security & settings
    "com.apple.systempreferences",
    "com.apple.SecurityAgent",
    "com.apple.loginwindow",
    "com.apple.ScreenSaver.Engine",
    // Wallet, finance & health
    "com.apple.Wallet",
    "com.apple.Passbook",
    "com.apple.Health",
    "com.ledger.live",
    "io.trezor.TrezorSuite",
    "com.exodus.desktop",
  ]

  private static let defaultExcludedLowercased: Set<String> = Set(
    defaultExcludedBundleIDs.map { $0.lowercased() }
  )

  private static let protectedBundleKeywords: [String] = [
    "1password", "onepassword", "enpass", "nordpass", "protonpass",
    "authy", "yubioath", "banking", "mobilebank", "turbotax",
    "ledger", "trezor", "metamask", "phantom", "exodus",
    "com.apple.health", "com.apple.wallet", "com.apple.passbook",
    "screenlocking", "screensaver",
  ]

  private static let privateWindowTitleRegex =
    /(?i)\b(?:in[ -]?cognito|inprivate|private browsing|private window|private tab|private mode)\b|(?:[-–—|]\s*private|\(private\))\s*$/

  private static let credentialPatterns: [Regex<Substring>] = [
    // Provider / API / OAuth / personal access tokens
    /(?i)\b(?:sk-(?:proj-|ant-|live-|test-)?|pk_(?:live|test)_|rk_(?:live|test)_|gh[pousr]_|github_pat_|glpat-|hf_|gsk_|pplx-|cfat_|xox[baprs]-|ya29\.|npm_)[A-Za-z0-9._\-]{8,}/,
    // Google API keys (AIza...)
    /\bAIza[0-9A-Za-z\-_]{20,}/,
    // AWS access key IDs
    /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/,
    // JWTs (three base64url segments starting with eyJ)
    /\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\b/,
    // PEM private key headers
    /-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----/,
    // Embedded basic-auth credentials in URLs
    /(?i)\bhttps?:\/\/[^\/\s:@]+:[^\/\s@]+@/,
    // Authorization headers or inline secret assignments
    /(?i)\b(?:authorization\s*:\s*(?:bearer|basic|token)\s+\S+|(?:api[_-]?key|client[_-]?secret|aws_secret_access_key|secret[_-]?key|private[_-]?key|private[_-]?token|refresh[_-]?token|access[_-]?token|auth[_-]?token|db[_-]?password|database_url)\s*[=:]\s*\S+)/,
    // US SSN pattern
    /\b\d{3}-\d{2}-\d{4}\b/,
  ]

  static func isExcludedBundle(_ bundleID: String, customExcluded: [String] = []) -> Bool {
    let cleaned = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !cleaned.isEmpty else { return true }
    if Sharing.protectedApp(cleaned) { return true }
    if defaultExcludedLowercased.contains(cleaned) { return true }
    if protectedBundleKeywords.contains(where: { cleaned.contains($0) }) { return true }
    for entry in customExcluded {
      let item = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if !item.isEmpty && cleaned == item { return true }
    }
    return false
  }

  static func isPrivateWindowTitle(_ title: String) -> Bool {
    saysPrivate(title) || PrivateWords.end(title, browser: nil)
  }

  /// In English, anywhere in the name.
  private static func saysPrivate(_ title: String) -> Bool {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return false }
    if BrowsingMode.indicator(trimmed) { return true }
    return trimmed.firstMatch(of: privateWindowTitleRegex) != nil
  }

  /// A browser puts its own name and the private sign after the name of the page. Nil when only the
  /// page is about private browsing, such as a search for "incognito": then the toolbar tells.
  static func browserSaysPrivate(_ title: String, browser: String?) -> Bool? {
    if PrivateWords.end(title, browser: browser) { return true }
    guard saysPrivate(title) else { return false }
    // Between brackets at the very end it is always the browser that says so.
    if title.firstMatch(
      of: /(?i)[(\[]\s*(?:in[ -]?cognito|inprivate|private(?: browsing| window| mode)?)\s*[)\]]\s*$/) != nil
    {
      return true
    }
    let parts = title.split(separator: /\s+[-–—|]\s+/).map(String.init)
    guard let last = parts.last, parts.count > 1 else {
      let own = browser.map { !$0.isEmpty && title.localizedCaseInsensitiveContains($0) } ?? true
      return own || BrowsingMode.indicator(title) ? true : nil
    }
    return saysPrivate("- " + last) ? true : nil
  }

  static func containsCredentialPattern(_ text: String) -> Bool {
    for pattern in credentialPatterns {
      if text.firstMatch(of: pattern) != nil { return true }
    }
    return false
  }

  // Pure testable capture gate. Defaults `secureInput` to the live macOS
  // `IsSecureEventInputEnabled()` state for production callers while letting
  // tests inject deterministic values.
  static func shouldCapture(
    bundleID: String,
    windowTitle: String,
    isPrivate: Bool = false,
    secureInput: Bool = IsSecureEventInputEnabled(),
    excludedBundleIDs: [String] = [],
    forTask: Bool = false,
    looked: Bool = false
  ) -> Bool {
    guard !secureInput else { return false }
    guard !isPrivate else { return false }
    let normalizedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !normalizedBundle.isEmpty else { return false }
    guard !Sharing.protectedApp(normalizedBundle) else { return false }
    guard !isExcludedBundle(normalizedBundle, customExcluded: excludedBundleIDs) else {
      return false
    }
    guard looked || !isPrivateWindowTitle(windowTitle) else { return false }
    if !windowTitle.isEmpty {
      // "Reset your password" in a title is only a page. It still never goes into memory.
      guard !Sharing.sensitive(windowTitle), forTask || !Sharing.personal(windowTitle)
      else { return false }
      guard !containsCredentialPattern(windowTitle) else { return false }
    }
    return true
  }

  // Hard-rejects empty text, real secrets, `Sharing.personal` content, or credential/token
  // patterns by returning `nil`. With `forTask`, words about passwords may stay
  // and only real secrets are rejected. Otherwise strips control characters, normalizes
  // whitespace, and bounds length safely.
  static func sanitizeText(
    _ text: String, maxLength: Int = 12_000, forTask: Bool = false
  ) -> String? {
    guard maxLength > 0 else { return nil }
    let normalizedLines = text
      .replacingOccurrences(of: "\r\n", with: "\n")
      .replacingOccurrences(of: "\r", with: "\n")

    var scalars = String.UnicodeScalarView()
    scalars.reserveCapacity(min(normalizedLines.unicodeScalars.count, maxLength))
    for scalar in normalizedLines.unicodeScalars {
      // Allow newline and tab; drop other C0/C1 control chars and zero-width format chars.
      if scalar == "\n" || scalar == "\t" {
        scalars.append(scalar)
        continue
      }
      let value = scalar.value
      if value < 0x20 || value == 0x7F || (value >= 0x80 && value <= 0x9F) { continue }
      if value == 0x200B || value == 0x200C || value == 0x200D || value == 0xFEFF { continue }
      scalars.append(scalar)
    }

    let cleaned = String(scalars)
      .split(separator: "\n", omittingEmptySubsequences: false)
      .map { line in
        line.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ")
      }
      .joined(separator: "\n")
      .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)

    guard !cleaned.isEmpty else { return nil }
    guard !Sharing.sensitive(cleaned), forTask || !Sharing.personal(cleaned) else { return nil }
    guard !containsCredentialPattern(cleaned) else { return nil }

    if cleaned.count <= maxLength { return cleaned }
    return String(cleaned.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// What the notebook may keep of a text: no secrets, and of an address only the site.
  static func noteText(_ text: String, maxLength: Int = 12_000) -> String? {
    guard let clean = sanitizeText(text, maxLength: maxLength) else { return nil }
    let short = sitesOnly(clean)
    return short.isEmpty ? nil : short
  }

  /// "example.org/reset/8fK2" becomes "example.org". What comes after the site can open something by
  /// itself, for whoever has it: a new password, an invitation, somebody's document.
  static func sitesOnly(_ text: String) -> String {
    guard text.contains(where: { "/?#%".contains($0) }) else { return text }
    return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
      line.split(separator: " ").map { siteOnly($0) }.filter { !$0.isEmpty }.joined(separator: " ")
    }.joined(separator: "\n")
  }

  private static func siteOnly(_ word: Substring) -> String {
    if let mark = word.range(of: "://") {
      var start = mark.lowerBound
      while start > word.startIndex {
        let before = word.index(before: start)
        guard isName(word[before]) || "+.".contains(word[before]) else { break }
        start = before
      }
      // A file, or an address only one app knows, has no site. "localhost" is one.
      let host = word[mark.upperBound...].prefix { isName($0) || $0 == "." }
      let isWeb = ["http", "https"].contains(word[start..<mark.lowerBound].lowercased())
      return siteOnly(word[..<start]) + (isWeb || isSite(host) ? host : "")
    }
    guard let end = word.firstIndex(where: { "/?#".contains($0) }), word.index(after: end) < word.endIndex
    else {
      // A whole address packed into another one, without its first half.
      return word.range(of: "%2F", options: .caseInsensitive) == nil ? String(word) : ""
    }
    var host = word[..<end]
    var port = false
    if let colon = host.lastIndex(of: ":"), colon < host.index(before: host.endIndex),
      host[host.index(after: colon)...].allSatisfy(\.isNumber)
    {
      host = host[..<colon]
      port = true
    }
    let site = String(host.reversed().prefix { isName($0) || $0 == "." }.reversed())
    // "README.md/CHANGELOG.md" are two files, and "10:30/11:00" is a time.
    if word[end] == "/", let kind = fileKind(site[...]), kind == fileKind(word[word.index(after: end)...]) {
      return String(word)
    }
    let isName = port && site.first?.isLetter == true
    return isSite(site[...]) || isName ? String(host) : String(word)
  }

  /// "md" for "README.md", also when a comma follows.
  private static func fileKind(_ name: Substring) -> String? {
    var name = name
    while let last = name.last, !isName(last) { name.removeLast() }
    guard let dot = name.lastIndex(of: "."), dot > name.startIndex,
      name.allSatisfy({ isName($0) || "._".contains($0) })
    else { return nil }
    let kind = name[name.index(after: dot)...].lowercased()
    return files.contains(kind) ? kind : nil
  }
  private static let files: Set<String> = [
    "md", "txt", "ts", "tsx", "js", "jsx", "mjs", "py", "rs", "sh", "pl", "c", "cc", "cpp", "h", "hpp", "cs", "go", "java",
    "kt", "rb", "php", "swift", "json", "yml", "yaml", "toml", "html", "css", "pdf", "doc", "docx", "xls", "xlsx", "csv",
    "ppt", "pptx", "key", "png", "jpg", "jpeg", "gif", "svg", "zip", "mp3", "mp4", "mov",
  ]
  private static func isName(_ letter: Character) -> Bool {
    letter.isLetter || letter.isNumber || letter == "-"
  }

  private static func isSite(_ host: Substring) -> Bool {
    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count > 1, let last = parts.last, !parts.contains(where: \.isEmpty) else { return false }
    // "Budget.xlsx" is a file. "docs.rs" is a site, though many files end like that.
    if files.contains(last.lowercased()), !["md", "sh", "py", "rs", "pl", "cc", "zip", "mov"].contains(last.lowercased()) {
      return false
    }
    return last.count > 1 && last.allSatisfy(\.isLetter)
      || parts.count == 4 && parts.allSatisfy { $0.allSatisfy(\.isNumber) }
  }

  // Live macOS foreground check combining secure input, protected/excluded
  // bundles, secure text field subrole, and browser private-window detection.
  // A browser that takes too long to show its toolbar gets a no. `strictly`: every other app too.
  @MainActor static func shouldCaptureForeground(
    app: NSRunningApplication,
    window: AXUIElement,
    windowTitle: String,
    excludedBundleIDs: [String] = [],
    forTask: Bool = false,
    strictly: Bool = false
  ) -> Bool {
    var may = false
    var slow = false
    defer { if slow || !may { note(untold: slow) } }
    func secureTyping() -> Bool {
      forTask ? Sharing.secureTyping(in: app) : IsSecureEventInputEnabled()
    }
    guard !secureTyping() else { return false }
    guard !app.isTerminated,
      app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
      let bundleID = app.bundleIdentifier, !bundleID.isEmpty
    else { return false }

    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.15)
    if let focused = child(root, kAXFocusedUIElementAttribute),
      (axValueOf(focused, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
    {
      return false
    }

    let side = side(
      of: window, in: app, title: windowTitle, strictly: strictly, until: .now + .milliseconds(500))
    slow = side == .young || side == .unsure && WindowSide.isBrowser(app)
    // Whoever asks next has the answer.
    if slow { Task { await WindowSide.settle(window, of: app) } }
    may = shouldCapture(
      bundleID: bundleID,
      windowTitle: windowTitle,
      isPrivate: side == .hidden || slow || side == .unsure && strictly,
      secureInput: secureTyping(),
      excludedBundleIDs: excludedBundleIDs,
      forTask: forTask,
      looked: true
    )
    return may
  }

  /// What a browser says about one of its windows, by its name and its toolbar.
  @MainActor static func side(
    of window: AXUIElement, in app: NSRunningApplication, title: String, strictly: Bool = true,
    until end: ContinuousClock.Instant
  ) -> WindowSide {
    if isPrivateWindowTitle(title) {
      guard WindowSide.isBrowser(app) else { return .hidden }
      if browserSaysPrivate(title, browser: app.localizedName) == true {
        WindowSide.doubt(window, of: app)
        return .hidden
      }
      // The page is about private browsing. Only a toolbar without the sign makes that harmless.
    }
    return WindowSide.tell(window, of: app, strictly: strictly, until: end)
  }

  /// The last no to a picture was only because the browser hadn't told yet if its window is private.
  /// "Something private is in front" would be the wrong thing to say then.
  static var couldNotTell: Bool {
    untold.withLock { at in at.map { .now - $0 < .seconds(5) } ?? false }
  }
  static var privateInFront: String {
    translated(
      "Something private is in front, like a password box, a private window or a password app, so I’m not looking. Ask me again when it’s closed.")
  }
  static var notToldYet: String {
    translated(
      "Your browser hasn’t told me yet if this window is private, so I’m not looking. Ask me again in a moment.")
  }
  private static func note(untold: Bool) { Self.untold.withLock { $0 = untold ? .now : nil } }
  private static let untold = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
}

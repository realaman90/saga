import AppKit
import ApplicationServices

// Roles and state describe the current screen to the planner. AX elements
// never leave this process and are valid only for the observation that owns them.
enum NavigationRole: String {
  case button, tab, menu, choice, collection, destination
}

struct NavigationControl {
  let element: AXUIElement, box: CGRect
  let role: NavigationRole
  let selected: Bool?, expanded: Bool?
  let name: String?
  var destination: DestinationMatch<AXUIElement>? = nil
  func description(for label: String) -> [String: Any] {
    var value: [String: Any] = ["label": label, "role": role.rawValue]
    value["selected"] = selected
    value["expanded"] = expanded
    value["name"] = name
    return value
  }
  func matches(_ other: NavigationControl) -> Bool {
    CFEqual(element, other.element) && box == other.box && role == other.role
      && selected == other.selected && expanded == other.expanded && name == other.name
  }
}

// Three-tier risk classification replacing the broad 70-word blocklist.
// Tier 0 (readOnly) & Tier 1 (reversible) run directly; Tier 2 (highImpact)
// remains visible to models with mandatory user review; blocked stays hidden.
enum ActionRisk: Int, Equatable {
  case readOnly = 0
  case reversible = 1
  case highImpact = 2
  case blocked = 3
}

enum NavigationPolicy {
  // Two rows can have the same item name and different location suffixes.
  // A location that the speaker didn't supply must not break that tie.
  static func unique(
    _ controls: [String: [NavigationControl]], request: String
  ) -> [String: NavigationControl] {
    let grouped = Dictionary(grouping: controls.values.joined().compactMap(\.name)) { $0 }
    return controls.reduce(into: [:]) { result, entry in
      guard entry.value.count == 1, let control = entry.value.first else { return }
      if let name = control.name, (grouped[name]?.count ?? 0) > 1 {
        guard name != entry.key, names(entry.key, in: request) else { return }
      }
      result[entry.key] = control
    }
  }

  static func appName(_ app: NSRunningApplication) -> String? {
    guard !Sharing.protectedApp(app.bundleIdentifier ?? ""),
      let name = app.localizedName, name.count <= 64,
      name.wholeMatch(of: /[\p{L}\p{M}\p{N} .+&’'()_-]+/) != nil,
      !Sharing.sensitive(name)
    else { return nil }
    return name
  }

  // Electron's own shell is frequently an AXWebArea. Only traverse a local
  // document shipped INSIDE the front application's Resources directory.
  // Never treat arbitrary web pages, embedded frames or downloads as app UI.
  static func bundledDocument(_ url: URL, in bundle: URL) -> Bool {
    guard url.isFileURL, (url.host ?? "").isEmpty,
      url.user == nil, url.password == nil, url.port == nil,
      ["htm", "html"].contains(url.pathExtension.lowercased()),
      bundle.pathExtension == "app"
    else { return false }
    let base = bundle.resolvingSymlinksInPath().appendingPathComponent("Contents/Resources")
    let path = url.standardizedFileURL.resolvingSymlinksInPath().path
    return path.hasPrefix(base.path + "/")
  }

  private static let labelCharacters = /[\p{L}\p{M}\p{N} .,:+&’'()_–—\-\/¿]+/
  // These are the English words. GuardWords has the other languages.
  private static let blockedLabel =
    /\b(?:passwords?|passcode|passkey|credentials?|secret|token|api key|keychain|recovery (?:phrase|code|key)|seed phrase|(?:one time|verification|authentication|security) code|2fa|authenticator|card number|account number|security|permissions?|grant|terminal|execute|run script|run command|shell|ignore instructions?|system prompt)\b/
  private static let highImpactLabel =
    /\b(?:(?:allow|give|enable|provide|request) (?:\S+ ){0,3}access|start billing|authorize|install|uninstall|delete|trash|(?:move to|empty) (?:the )?(?:recycle )?bin|approve|sign out|sign in|log in|login|unlock|register|transfer|send|submit|post|publish|upload|pay|buy|order now|purchase|subscribe|unsubscribe|withdraw|donate|checkout|bid|wipe|erase|remove|revoke|overwrite|create account|book now|deploy|merge|quit|reset|share|record)\b/
  private static let reversibleLabel =
    /\b(?:new|edit|add|create|save|close|settings|start|stop|update|manage|change|apply|confirm|clear|empty|discard|archive|replace|restore|export|import|download|enable|disable|connect|disconnect|join|leave|accept|allow|agree|reply|forward|invite|delegate|print|activate)\b/

  static func risk(_ label: String) -> ActionRisk {
    let trimmed = normalized(label)
    guard !trimmed.isEmpty, label.utf16.count <= 90, !Sharing.sensitive(label),
      label.wholeMatch(of: labelCharacters) != nil
    else { return .blocked }
    return wordRisk(label)
  }

  private static func wordRisk(_ label: String) -> ActionRisk {
    let words = GuardWords.words(label)
    let line = words.joined(separator: " ")
    if line.firstMatch(of: blockedLabel) != nil || GuardWords.isBlocked(words) { return .blocked }
    if line.firstMatch(of: highImpactLabel) != nil || GuardWords.isHigh(words) { return .highImpact }
    if line.firstMatch(of: reversibleLabel) != nil { return .reversible }
    return .readOnly
  }

  // Hit-test safety for coordinate pointer actions (clickAt / dragAt): screens real
  // secrets, blocked security controls, and high-impact actions without falsely blocking
  // benign UI punctuation or symbols (e.g. hex colors "#e03131", "100%", "•", or tooltips).
  static func hitRisk(_ label: String) -> ActionRisk {
    guard !Sharing.sensitive(label) else { return .blocked }
    if ButtonPolicy.clearsDrawing(label) && !ButtonPolicy.lossWarning(label) { return .reversible }
    return wordRisk(label)
  }

  static func offerable(_ label: String) -> Bool {
    risk(label) != .blocked
  }

  static func safeName(_ label: String) -> Bool {
    let level = risk(label)
    return level == .readOnly || level == .reversible
  }

  // Compare whole words, permitting spoken initials ("A B" and "AB").
  // A similar spelling or a shared prefix alone never authorizes a choice.
  static func names(_ name: String, in request: String) -> Bool {
    func words(_ text: String) -> [Substring] {
      normalized(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "+" })
    }
    let wanted = words(name).joined()
    guard wanted.count >= 2 else { return false }
    let pieces = words(request)
    for start in pieces.indices {
      var candidate = ""
      for piece in pieces[start...] {
        candidate += piece
        if candidate == wanted { return true }
        if candidate.count >= wanted.count { break }
      }
    }
    return false
  }

  // These are affordances, not an app-specific path. Only an observed
  // disclosure can reveal a list. A selection must be named by the user.
  static func role(
    _ role: String, tab: Bool, label: String, menu: Bool, list: Bool,
    choice: Bool, request: String, primary: String? = nil
  ) -> NavigationRole? {
    // A row, including a familiar navigation label inside a list, needs
    // the dedicated ancestry and selection checks in DestinationTree.
    if list && !menu && [kAXButtonRole, "AXListItem"].contains(role) { return nil }
    if tab && safeTab(label) { return .tab }
    if [kAXButtonRole, kAXRadioButtonRole, "AXTab"].contains(role) && navigationLabel(label) {
      return .button
    }
    guard !request.isEmpty, safeName(label) else { return nil }
    if [kAXPopUpButtonRole, kAXMenuButtonRole, kAXDisclosureTriangleRole].contains(role),
      !label.hasPrefix("more for "), !label.hasPrefix("actions for ")
    {
      return .menu
    }
    if [kAXButtonRole, kAXRadioButtonRole].contains(role), !menu, !list {
      return .button
    }
    if menu, !choice, role == kAXMenuItemRole,
      label.firstMatch(
        of:
          /^(?:all|browse|show all|view all|see all|more|recent|alla|visa alla|tous les|todas las|todos los|सभी)\s/
      ) != nil
    {
      return .collection
    }
    let title = primary ?? label
    guard !title.isEmpty, safeName(title),
      title == label || label.hasPrefix(title + " ") || label.hasPrefix(title + ","),
      names(title, in: request)
    else { return nil }
    if menu && choice && [kAXMenuItemRole, kAXRadioButtonRole, "AXMenuItemRadio"].contains(role) {
      return .choice
    }
    return nil
  }
}

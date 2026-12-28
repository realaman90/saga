import AppKit
import CoreGraphics

enum InstantScrollDirection: String, Equatable, Sendable {
  case down, up, left, right
}

enum InstantShortcut: String, Equatable, CaseIterable, Sendable {
  case scrollDown
  case scrollUp
  case scrollLeft
  case scrollRight
  case pageDown
  case pageUp
  case undo
  case redo
  case copy
  case paste
  case selectAll
  case save
  case find
  case newTab
  case closeTab
  case reload
  case zoomIn
  case zoomOut
  case resetZoom
  case back
  case forward

  /// Standard macOS keyboard chord (for key-based shortcuts), nil for wheel scrolls.
  var chord: String? {
    switch self {
    case .scrollDown, .scrollUp, .scrollLeft, .scrollRight: return nil
    case .pageDown: return "pagedown"
    case .pageUp: return "pageup"
    case .undo: return "command+z"
    case .redo: return "command+shift+z"
    case .copy: return "command+c"
    case .paste: return "command+v"
    case .selectAll: return "command+a"
    case .save: return "command+s"
    case .find: return "command+f"
    case .newTab: return "command+t"
    case .closeTab: return "command+w"
    case .reload: return "command+r"
    case .zoomIn: return "command+="
    case .zoomOut: return "command+-"
    case .resetZoom: return "command+0"
    // Not command+[. On many keyboards that is no single key.
    case .back: return "command+left"
    case .forward: return "command+right"
    }
  }

  /// Scroll direction for scroll/page commands, nil for non-scroll shortcuts.
  var scrollDirection: InstantScrollDirection? {
    switch self {
    case .scrollDown, .pageDown: return .down
    case .scrollUp, .pageUp: return .up
    case .scrollLeft: return .left
    case .scrollRight: return .right
    default: return nil
    }
  }

  var isPageScroll: Bool {
    self == .pageDown || self == .pageUp
  }

  /// Where it is said, or what Saga did just before, decides whether these keys are the right ones.
  var dependsOnMore: Bool { [.undo, .redo, .newTab, .closeTab, .reload].contains(self) }

  /// macOS virtual key code for non-printing navigation keys (Page Down = 121, Page Up = 116).
  var nonPrintingKeyCode: CGKeyCode? {
    switch self {
    case .pageDown: return 121
    case .pageUp: return 116
    default: return nil
    }
  }
}

struct InstantControl: Equatable, Sendable {
  let id: String
  let label: String
  let role: String
  let box: CGRect

  init(id: String = "", label: String, role: String = "button", box: CGRect = .zero) {
    self.id = id
    self.label = label
    self.role = role
    self.box = box
  }
}

enum InstantRuleMatch: Equatable, Sendable {
  case shortcut(InstantShortcut)
  case openApp(name: String, isRunning: Bool)
  case clickControl(InstantControl)
}

// Deterministic 0–1 ms fast-path for unambiguous, single-step, non-risky macOS commands.
// Anything ambiguous, multi-step, conversational, risky, or unverified returns nil so the
// normal planner + verification pipeline handles it.
enum InstantRules {
  private static let maxRequestUTF16 = 120

  // Multi-step connectors that always defer to the planner.
  private static let multiStepPattern =
    /\b(?:and|then|after|before|also|while|until|plus|twice|three times|again)\b/

  // Questions, advisory prompts, and negations that must never fire an instant action.
  private static let questionOrNegationPattern =
    /\b(?:what|why|how|who|where|when|which|explain|summarize|describe|tell|should|would|could|can i|could i|don['’]?t|do not|never|not|without|instead|except|whether)\b/

  // Extra conservative deny-list on top of NavigationPolicy.risk(_:) so instant button clicks
  // never auto-fire destructive, financial, submission, confirmation, or state-clearing actions.
  private static let instantBlockedControlPattern =
    /\b(?:delete|remove|trash|erase|wipe|send|pay|buy|purchase|checkout|order|submit|confirm|approve|authorize|publish|post|upload|transfer|withdraw|donate|subscribe|unsubscribe|revoke|install|uninstall|overwrite|clear|empty|discard|reset|quit|sign out|log out|logout|sign in|log in|login|register|share|record|deploy|merge|format|shutdown|restart|grant|unlock|password|passcode|passkey|keychain|permission|permissions|security|terminal|execute|run script|run command|shell)\b/

  // Protected app names that should never be fast-opened without full policy checks.
  private static let protectedAppNamePattern =
    /\b(?:passwords?|keychain|1password|bitwarden|lastpass|dashlane|keepass|enpass|nordpass|proton\s*pass|authenticator|authy|yubico|system\s*settings|system\s*preferences|wallet|security\s*agent)\b/

  private static let politePrefixPattern =
    /^(?:(?:hey\s+saga|saga|please|ok|okay)\s+)+/

  private static let politeSuffixPattern =
    /(?:\s+please)+$/

  private static let shortcutTable: [String: InstantShortcut] = [
    "scroll down": .scrollDown,
    "scroll up": .scrollUp,
    "scroll left": .scrollLeft,
    "scroll right": .scrollRight,
    "page down": .pageDown,
    "page up": .pageUp,
    "undo": .undo,
    "redo": .redo,
    "copy": .copy,
    "paste": .paste,
    "select all": .selectAll,
    "save": .save,
    "find": .find,
    "new tab": .newTab,
    "open new tab": .newTab,
    "close tab": .closeTab,
    "close this tab": .closeTab,
    "reload": .reload,
    "reload page": .reload,
    "reload tab": .reload,
    "refresh": .reload,
    "refresh page": .reload,
    "zoom in": .zoomIn,
    "zoom out": .zoomOut,
    "reset zoom": .resetZoom,
    "zoom reset": .resetZoom,
  ]

  /// Returns true if a control label must NEVER be clicked by the zero-LLM instant fast-path.
  static func isRiskyControl(_ label: String) -> Bool {
    let clean = normalized(label)
    guard !clean.isEmpty, label.utf16.count <= 90 else { return true }
    if Sharing.sensitive(label) || PrivacyFilter.containsCredentialPattern(label) { return true }
    let risk = NavigationPolicy.risk(label)
    if risk == .highImpact || risk == .blocked { return true }
    let words = clean.replacing(/[^\p{L}\p{N}]+/, with: " ")
    if words.firstMatch(of: instantBlockedControlPattern) != nil { return true }
    return GuardWords.isPause(GuardWords.words(label))
  }

  /// Returns true if an app name refers to a security/credential-sensitive app.
  static func isProtectedAppName(_ name: String) -> Bool {
    let clean = normalized(name)
    guard !clean.isEmpty else { return true }
    if Sharing.protectedApp(clean) || Sharing.sensitive(name) { return true }
    return clean.firstMatch(of: protectedAppNamePattern) != nil
  }

  /// Matches a single-step, unambiguous, non-risky command in < 1 ms without invoking any LLM.
  static func match(
    request: String,
    runningApps: [String] = [],
    installedApps: [String] = [],
    visibleControls: [InstantControl] = []
  ) -> InstantRuleMatch? {
    guard !request.isEmpty, request.utf16.count <= maxRequestUTF16 else { return nil }
    // Immediate hard rejections: questions, multi-clause punctuation, quotes, newlines, secrets.
    if request.contains("?") || request.contains(",") || request.contains(";")
      || request.contains("\n") || request.contains("\r")
      || request.contains("\"") || request.contains("“") || request.contains("”")
    {
      return nil
    }
    if Sharing.sensitive(request) || PrivacyFilter.containsCredentialPattern(request) {
      return nil
    }

    var line = normalized(request)
    guard !line.isEmpty else { return nil }

    // Reject multi-step commands and question/negation phrasing before stripping prefixes.
    if line.firstMatch(of: multiStepPattern) != nil
      || line.firstMatch(of: questionOrNegationPattern) != nil
    {
      return nil
    }

    // Strip simple trailing sentence punctuation (. or !) and polite lead-ins.
    while line.hasSuffix(".") || line.hasSuffix("!") {
      line.removeLast()
    }
    line = line.trimmingCharacters(in: .whitespacesAndNewlines)
    line = line.replacing(politePrefixPattern, with: "")
    line = line.replacing(politeSuffixPattern, with: "")
    line = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !line.isEmpty else { return nil }

    // Re-check after stripping in case a prefix hid a question/negation.
    if line.firstMatch(of: multiStepPattern) != nil
      || line.firstMatch(of: questionOrNegationPattern) != nil
    {
      return nil
    }

    // 1. Exact single-step navigation/edit shortcuts
    if let shortcut = shortcutTable[line] {
      return .shortcut(shortcut)
    }

    // 2. Exact app switch/open: "open <ExactApp>" / "switch to <ExactApp>"
    if let appMatch = matchAppCommand(line, runningApps: runningApps, installedApps: installedApps) {
      return appMatch
    }

    // 3. Exact unique visible non-risky AX button click: "click <ExactLabel>" / "press <ExactLabel>"
    if let clickMatch = matchControlCommand(line, visibleControls: visibleControls) {
      return clickMatch
    }

    return nil
  }

  /// Convenience overload when callers only have visible control labels.
  static func match(
    request: String,
    runningApps: [String] = [],
    installedApps: [String] = [],
    visibleControlLabels: [String]
  ) -> InstantRuleMatch? {
    let controls = visibleControlLabels.enumerated().map { idx, label in
      InstantControl(id: "ctrl-\(idx)", label: label)
    }
    return match(
      request: request,
      runningApps: runningApps,
      installedApps: installedApps,
      visibleControls: controls)
  }

  private static func matchAppCommand(
    _ line: String, runningApps: [String], installedApps: [String]
  ) -> InstantRuleMatch? {
    let rawTarget: String
    if line.hasPrefix("open ") {
      rawTarget = String(line.dropFirst("open ".count)).trimmingCharacters(in: .whitespaces)
    } else if line.hasPrefix("switch to ") {
      rawTarget = String(line.dropFirst("switch to ".count)).trimmingCharacters(in: .whitespaces)
    } else {
      return nil
    }
    guard !rawTarget.isEmpty else { return nil }

    // Strip optional trailing " app" / " application" ONLY if it isn't part of an exact app name.
    let candidates: [String] = {
      var list = [rawTarget]
      for suffix in [" app", " application"] {
        if rawTarget.hasSuffix(suffix) {
          let stripped = String(rawTarget.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
          if !stripped.isEmpty { list.append(stripped) }
        }
      }
      return list
    }()

    for target in candidates {
      guard !isProtectedAppName(target) else { return nil }
      let targetKey = normalized(target)

      let runningMatches = runningApps.filter {
        !isProtectedAppName($0) && normalized($0) == targetKey
      }
      if runningMatches.count > 1 { return nil }
      if runningMatches.count == 1, let exact = runningMatches.first {
        return .openApp(name: exact, isRunning: true)
      }

      let installedMatches = installedApps.filter {
        !isProtectedAppName($0) && normalized($0) == targetKey
      }
      if installedMatches.count > 1 { return nil }
      if installedMatches.count == 1, let exact = installedMatches.first {
        return .openApp(name: exact, isRunning: false)
      }
    }
    return nil
  }

  private static func matchControlCommand(
    _ line: String, visibleControls: [InstantControl]
  ) -> InstantRuleMatch? {
    guard !visibleControls.isEmpty else { return nil }
    let rawTarget: String
    if line.hasPrefix("click ") {
      rawTarget = String(line.dropFirst("click ".count)).trimmingCharacters(in: .whitespaces)
    } else if line.hasPrefix("press ") {
      rawTarget = String(line.dropFirst("press ".count)).trimmingCharacters(in: .whitespaces)
    } else {
      return nil
    }
    guard !rawTarget.isEmpty else { return nil }

    var candidateTargets = [rawTarget]
    var trimmed = rawTarget
    if trimmed.hasPrefix("the ") {
      trimmed = String(trimmed.dropFirst("the ".count)).trimmingCharacters(in: .whitespaces)
    }
    if trimmed.hasSuffix(" button") {
      trimmed = String(trimmed.dropLast(" button".count)).trimmingCharacters(in: .whitespaces)
    }
    if !trimmed.isEmpty && trimmed != rawTarget {
      candidateTargets.append(trimmed)
    }

    for target in candidateTargets {
      guard !isRiskyControl(target) else { return nil }
      let key = normalized(target)
      let matches = visibleControls.filter { normalized($0.label) == key }
      // Ambiguous (0 or >1 matching visible controls) always defers to the planner.
      if matches.count > 1 { return nil }
      if matches.count == 1, let control = matches.first {
        guard !isRiskyControl(control.label) else { return nil }
        return .clickControl(control)
      }
    }
    return nil
  }
}

import AppKit
import ApplicationServices
import Carbon

// Keep selection evidence as a range and length. No selected text is needed.
struct TextSelection: Equatable {
  let location: Int
  let length: Int
  let count: Int
  var end: Int { location + length }

  static func read(_ field: AXUIElement) -> Self? {
    guard let count = axValueOf(field, kAXNumberOfCharactersAttribute) as? Int,
      (0...10_000_000).contains(count),
      let raw = axValueOf(field, kAXSelectedTextRangeAttribute),
      CFGetTypeID(raw) == AXValueGetTypeID()
    else { return nil }
    var range = CFRange()
    guard AXValueGetValue(raw as! AXValue, .cfRange, &range),
      range.location >= 0, range.length >= 0, range.location <= count,
      range.length <= count - range.location
    else { return nil }
    return Self(location: range.location, length: range.length, count: count)
  }
}

struct KeyIntent: Equatable {
  enum Effect: Equatable {
    case selectAll, focus, find
    case panel(String)
    case caret(forward: Bool, extend: Bool)
  }
  let chord: String
  let nonPrintingKey: CGKeyCode?
  let flags: CGEventFlags
  let effect: Effect

  @MainActor var resolvedKey: CGKeyCode? {
    if let nonPrintingKey { return nonPrintingKey }
    guard let letter = chord.split(separator: "+").last else { return nil }
    return KeyboardLayout.resolve(String(letter))
  }

  var offer: ActionOffer {
    let kind: ActionOffer.Effect
    switch effect {
    case .selectAll, .caret: kind = .selection
    case .focus, .find: kind = .focus
    case .panel: kind = .expanded
    }
    return ActionOffer(op: "shortcut", target: chord, effect: kind)
  }

  static func words(_ request: String) -> String {
    var s = request.lowercased()
    for (a, b) in [
      ("⌘", " command "), ("⇧", " shift "), ("⌥", " option "), ("⌃", " control "),
      ("←", " left "), ("→", " right "), ("↑", " up "), ("↓", " down "),
    ] {
      s = s.replacingOccurrences(of: a, with: b)
    }
    let tokens = s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map {
      switch $0 {
      case "cmd": return "command"
      case "ctrl": return "control"
      case "alt": return "option"
      default: return String($0)
      }
    }
    return tokens.enumerated().compactMap { i, token in
      token == "plus" && i > 0 && ["command", "control", "option", "shift"].contains(tokens[i - 1])
        ? nil : token
    }.joined(separator: " ")
  }
  static func explicitlyNames(_ chord: String, _ request: String) -> Bool {
    let words = words(request).split(separator: " ").map(String.init)
    let parts = chord.lowercased().split(separator: "+").map(String.init)
    let modifiers: Set<String> = ["command", "shift", "option", "control"]
    guard let key = parts.last else { return false }
    for i in words.indices where words[i] == key {
      var index = i
      while index > 0 && modifiers.contains(words[index - 1]) { index -= 1 }
      let given = words[index..<i]
      if given.count == parts.count - 1 && Set(given) == Set(parts.dropLast()) { return true }
    }
    return false
  }

  /// Did the person ask for exactly these keys? "Press control C" is a yes. "Why does it say press
  /// control C?", "don't press control C" and "write that control C stops it" are none.
  static func isAsked(_ chord: String, in request: String) -> Bool {
    // Without its accent the Spanish yes is an if.
    let request = request.replacing(/^\s*sí\b[\s,.!]*/.ignoresCase(), with: "")
    let said = words(spelled(normalized(request))).split(separator: " ").map { ["dot", "point"].contains($0) ? "period" : String($0) }
    let keys = words(spelled(chord)).split(separator: " ").map(String.init)
    guard keys.count > 1, said.count >= keys.count, Set(said).isDisjoint(with: refusals) else { return false }
    // "Can you press control C?" asks for it. "Is it safe to press control C?" asks about it.
    let line = said.joined(separator: " ")
    // "Ctrl+], C" is another key, and then a letter.
    guard spelled(request).firstMatch(of: otherKey) == nil else { return false }
    guard !request.contains("?") || line.firstMatch(of: asksYou) != nil else { return false }
    return (0...said.count - keys.count).contains { at in
      guard Array(said[at..<at + keys.count]) == keys else { return false }
      let before = said[..<at].reversed().drop { fillers.contains($0) }
      let after = said[(at + keys.count)...].drop { $0 == "key" }
      let isPolite: (String) -> Bool = { ["hey", "saga", "please", "now", "yes", "ok", "okay", "tack"].contains($0) }
      // Nothing else was said, or it says to press them.
      guard after.allSatisfy(isPolite) && before.allSatisfy(isPolite) || after.first?.hasPrefix("दबा") == true || before.first.map(isPress) == true
      else { return false }
      return Set(before).isDisjoint(with: tellings)
    }
  }
  private static let otherKey =
    /(?i)(?:\b(?:control|ctrl|command|cmd)|[⌃⌘])\s*[+\-]?\s*[^\p{L}\p{N}\s+\-⌃⌘⇧⌥"'“”‘’]/
  private static let asksYou =
    /\b(?:(?:can|could|would|will) you|please|kan du|kunde du|kunne du|vil du|voitko|voisitko|(?:peux|pourrais) tu|(?:pouvez|pourriez) vous|puedes|podrias)\b/
  /// "Command+." and "Control+\" end in a sign that is no word.
  private static func spelled(_ text: String) -> String {
    text.replacing(/\+\s*\./, with: " period").replacing(/\+\s*\\/, with: " backslash")
  }
  private static func isPress(_ word: String) -> Bool {
    ["press", "hit", "tap", "push", "use", "do", "tape"].contains(word)
      || [
        "tryck", "anvand", "paina", "kayta", "tryk", "brug", "appui", "appuy", "utilis", "presion", "puls", "usa",
      ].contains { word.hasPrefix($0) }
  }
  private static let fillers: Set<String> = [
    "a", "the", "on", "pa", "sur", "la", "le", "en", "touche", "touches", "tecla", "teclas", "key", "keys",
  ]
  private static let refusals: Set<String> = [
    "don", "dont", "not", "never", "without", "inte", "aldrig", "ala", "ikke", "pas", "sans", "no", "sin", "mat",
    "bina", "मत", "बिना",
  ]
  /// Whatever comes after one of these is only asked or told about, or is for somebody else.
  private static let tellings: Set<String> = [
    "why", "what", "how", "should", "did", "does", "happens", "is", "safe", "wait", "tell", "explain", "remind", "send", "reply",
    "message", "answer", "ask", "hur", "vad", "varfor", "miten", "mita", "miksi",
    "hvordan", "hvad", "hvorfor", "comment", "pourquoi", "como", "porque", "क्या", "कैसे", "क्यों",
    "if", "when", "whenever", "where", "about", "write", "type", "note", "add", "say", "says", "said", "om", "nar",
    "skriv", "jos", "kun", "kirjoita", "hvis", "si", "quand", "ecris", "cuando", "escribe", "अगर", "जब",
  ]

  static func navigation(_ request: String, role: String) -> [Self] {
    let line = words(request)
    let explicit = line.firstMatch(of: /\b(?:command|control|shift|option)\b/) != nil
    if !explicit && line.firstMatch(of: /\b(?:click|append|type|write|insert|drag)\b/) != nil
      && !line.contains("press ")
    {
      return []
    }
    if role == kAXTextFieldRole {
      let back = explicitlyNames("Shift+Tab", request)
      if back || (!explicit && explicitlyNames("Tab", request))
        || (!explicit && line.firstMatch(of: /\b(?:next|previous) field\b/) != nil)
      {
        let reverse = back || line.contains("previous field")
        return [
          Self(
            chord: reverse ? "Shift+Tab" : "Tab", nonPrintingKey: CGKeyCode(kVK_Tab),
            flags: reverse ? [.maskShift] : [], effect: .focus)
        ]
      }
    }
    guard [kAXTextAreaRole, kAXTextFieldRole].contains(role) else { return [] }
    if explicitlyNames("Command+A", request) || (!explicit && line.contains("select all")) {
      return [
        Self(chord: "Command+A", nonPrintingKey: nil, flags: .maskCommand, effect: .selectAll)
      ]
    }
    var result = [Self]()
    let arrows = [
      ("Left", kVK_LeftArrow, false), ("Right", kVK_RightArrow, true),
      ("Up", kVK_UpArrow, false), ("Down", kVK_DownArrow, true),
    ]
    let modes: [(String, CGEventFlags)] = [
      ("", []), ("Shift+", .maskShift), ("Command+", .maskCommand),
      ("Command+Shift+", [.maskCommand, .maskShift]), ("Option+", .maskAlternate),
      ("Option+Shift+", [.maskAlternate, .maskShift]),
    ]
    for (key, code, forward) in arrows {
      for (prefix, flags) in modes {
        let name = prefix + key
        guard explicitlyNames(name, request),
          !prefix.isEmpty || (!explicit && (line.contains("arrow") || line.contains("press")))
        else { continue }
        result.append(
          Self(
            chord: name, nonPrintingKey: CGKeyCode(code), flags: flags,
            effect: .caret(forward: forward, extend: flags.contains(.maskShift))))
      }
    }
    return result
  }

  static func menu(char: String, modifiers: Int, title: String, request: String) -> Self? {
    // Character and modifiers come from the front app's menu. A key alone
    // does not establish what that app would do with it.
    let letter = char.uppercased()
    guard char.utf8.count == 1, (0...7).contains(modifiers),
      letter.wholeMatch(of: /[A-Z0-9]/) != nil,
      !"QWHXSVOZPNCAM".contains(letter)
    else { return nil }
    var flags: CGEventFlags = .maskCommand
    var chord = "Command+"
    if modifiers & 4 != 0 {
      chord += "Control+"
      flags.insert(.maskControl)
    }
    if modifiers & 2 != 0 {
      chord += "Option+"
      flags.insert(.maskAlternate)
    }
    if modifiers & 1 != 0 {
      chord += "Shift+"
      flags.insert(.maskShift)
    }
    chord += letter
    let label = normalized(title).trimmingCharacters(in: CharacterSet(charactersIn: ".… "))
    let phrase = words(request)
    let implicit =
      phrase.firstMatch(
        of: /\b(?:command|control|shift|option|click|append|insert|write|type|drag|pointer|mouse)\b/
      ) == nil
    let requested = explicitlyNames(chord, request)
    let proof: Effect
    if label.wholeMatch(
      of:
        /^(?:find|search|find in (?:page|document|window)|focus search|open location|focus address bar)$/
    ) != nil {
      guard
        requested
          || (implicit && ["find", "search"].contains(label)
            && phrase.firstMatch(of: /\b(?:find|search)\b/) != nil)
      else { return nil }
      proof = .find
    } else {
      guard
        label.wholeMatch(
          of:
            /^(?:show|hide) (?:[a-z ]{1,32} )?(?:sidebar|toolbar|ruler|inspector|navigator|panel|outline|status bar)$/
        ) != nil,
        NavigationPolicy.safeName(label), requested || (implicit && phrase.contains(label))
      else { return nil }
      let other = label.hasPrefix("show ") ? "hide " : "show "
      proof = .panel(other + label.dropFirst(5))
    }
    return Self(chord: chord, nonPrintingKey: nil, flags: flags, effect: proof)
  }

  func confirms(before: TextSelection, after: TextSelection) -> Bool {
    guard before.count == after.count, before != after else { return false }
    switch effect {
    case .selectAll: return after.location == 0 && after.length == after.count && after.count > 0
    case .caret(let forward, let extend):
      if extend {
        return forward
          ? (after.end > before.end && after.location == before.location)
            || (after.location > before.location && after.end == before.end)
          : (after.location < before.location && after.end == before.end)
            || (after.end < before.end && after.location == before.location)
      }
      return after.length == 0
        && (forward ? after.location > before.location : after.end < before.end)
    default: return false
    }
  }
}

@MainActor struct KeyBinding {
  let intent: KeyIntent
  let keyCode: CGKeyCode
  let field: AXUIElement?
  let selection: TextSelection?
  let menu: AXUIElement?
  let document: FormDocument?

  func same(_ other: KeyBinding) -> Bool {
    intent == other.intent && keyCode == other.keyCode && selection == other.selection
      && document == other.document
      && ForegroundBinding.same(field, other.field) && ForegroundBinding.same(menu, other.menu)
  }

  static func field(in tree: AXDestinationTree) throws -> AXUIElement? {
    let root = AXUIElementCreateApplication(tree.app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.25)
    guard let field = child(root, kAXFocusedUIElementAttribute) else { return nil }
    guard ActionGuard.owns(field, tree.app.processIdentifier) else { throw Stop.changed }
    guard axValueOf(field, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole else {
      throw Stop.sensitive
    }
    return field
  }

  private static func localField(_ field: AXUIElement, in tree: AXDestinationTree) throws -> (
    role: String, document: FormDocument?
  )? {
    let kind = try tree.kind(field)
    let enabled = axValueOf(field, kAXEnabledAttribute) as? Bool
    // A native multiline editor may omit AXEnabled. Only a focused,
    // writable selection provides equivalent evidence for text navigation.
    let editor =
      kind.role == kAXTextAreaRole && enabled == nil
      && ActionGuard.settable(field, kAXSelectedTextRangeAttribute)
      && TextSelection.read(field) != nil
    guard let window = child(field, kAXWindowAttribute), tree.same(window, tree.window),
      let r = rect(field), !r.isEmpty, tree.bounds.intersects(r),
      enabled == true || editor, axValueOf(field, "AXHidden") as? Bool != true,
      axValueOf(field, "AXVisible") as? Bool != false,
      axValueOf(field, kAXFocusedAttribute) as? Bool == true
    else { return nil }
    guard [kAXTextFieldRole, kAXTextAreaRole].contains(kind.role),
      kind.subrole != kAXSecureTextFieldSubrole
    else { return nil }
    var node = field
    var document: FormDocument?
    for _ in 0..<30 {
      guard let parent = child(node, kAXParentAttribute) else { return nil }
      if tree.same(parent, tree.window) { return (kind.role, document) }
      let info = try tree.kind(parent)
      if info.role == "AXWebArea" {
        guard document == nil, let current = FormDocument(parent, in: tree) else { return nil }
        document = current
      }
      if ["AXSheet", "AXMenu", "AXLink"].contains(info.role)
        || axValueOf(parent, "AXHidden") as? Bool == true
        || axValueOf(parent, kAXEnabledAttribute) as? Bool == false
      {
        return nil
      }
      node = parent
    }
    return nil
  }

  static func offers(in tree: AXDestinationTree, request: String) throws -> [Self] {
    let focused = try field(in: tree)
    var results = [Self]()
    if let focused, let binding = try localField(focused, in: tree) {
      for key in KeyIntent.navigation(request, role: binding.role) {
        guard let code = key.resolvedKey else { continue }
        let range = TextSelection.read(focused)
        if key.effect != .focus && range == nil { continue }
        if key.effect == .selectAll, let range, range.count == range.length { continue }
        results.append(
          Self(
            intent: key, keyCode: code, field: focused, selection: range, menu: nil,
            document: binding.document))
      }
    }
    if !results.isEmpty { return results }
    let root = AXUIElementCreateApplication(tree.app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.25)
    guard let bar = child(root, kAXMenuBarAttribute) else { return [] }
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    var remaining = 1000
    var counts = [String: Int]()
    func walk(_ item: AXUIElement, _ depth: Int) throws {
      try Task.checkCancellation()
      guard remaining > 0, depth < 16, ContinuousClock.now < deadline else { throw Stop.noTarget }
      remaining -= 1
      let role = try tree.kind(item).role
      guard ["AXMenuBar", "AXMenuBarItem", "AXMenu", "AXMenuItem"].contains(role) else { return }
      if role == kAXMenuItemRole,
        let char = axValueOf(item, kAXMenuItemCmdCharAttribute) as? String, !char.isEmpty,
        let mods = axValueOf(item, kAXMenuItemCmdModifiersAttribute) as? Int
      {
        let id = "\(mods):" + char.uppercased()
        counts[id, default: 0] += 1
        if let title = axValueOf(item, kAXTitleAttribute) as? String,
          let key = KeyIntent.menu(char: char, modifiers: mods, title: title, request: request),
          let code = key.resolvedKey,
          axValueOf(item, kAXEnabledAttribute) as? Bool == true,
          axValueOf(item, "AXHidden") as? Bool != true
        {
          if let physical = axValueOf(item, kAXMenuItemCmdVirtualKeyAttribute) as? Int,
            physical != Int(code)
          {
            return
          }
          results.append(
            Self(
              intent: key, keyCode: code, field: focused, selection: nil, menu: item, document: nil)
          )
        }
      }
      for child in try tree.children(item, remaining: remaining) { try walk(child, depth + 1) }
    }
    try walk(bar, 0)
    return results.filter { item in
      guard let menu = item.menu,
        let char = axValueOf(menu, kAXMenuItemCmdCharAttribute) as? String,
        let mods = axValueOf(menu, kAXMenuItemCmdModifiersAttribute) as? Int
      else { return false }
      return counts["\(mods):" + char.uppercased()] == 1
    }
  }

  func apply(in tree: AXDestinationTree, op: Operator) async throws -> ActionReceipt {
    try op.tick("keyboardAction")
    let recipient = try ComputerEvent(tree)
    let verified = try await ActionReceipt.perform(
      intent.offer,
      prepare: {
        try OwnKeyboard.clear()
        try tree.validate()
        try ActionGuard.noModal(tree.window)
        guard ForegroundBinding.same(try Self.field(in: tree), field) else { throw Stop.focus }
        if let field, menu == nil {
          guard let bound = try Self.localField(field, in: tree), bound.document == document,
            TextSelection.read(field) == selection
          else { throw Stop.changed }
        }
        if let menu {
          guard ActionGuard.owns(menu, tree.app.processIdentifier),
            axValueOf(menu, kAXEnabledAttribute) as? Bool == true,
            let char = axValueOf(menu, kAXMenuItemCmdCharAttribute) as? String,
            let modifiers = axValueOf(menu, kAXMenuItemCmdModifiersAttribute) as? Int,
            let title = axValueOf(menu, kAXTitleAttribute) as? String,
            KeyIntent.menu(char: char, modifiers: modifiers, title: title, request: intent.chord)
              == intent
          else { throw Stop.changed }
        }
      },
      issue: {
        guard intent.resolvedKey == keyCode else { throw Stop.changed }
        guard ForegroundBinding.same(try Self.field(in: tree), field) else { throw Stop.focus }
        try document?.validate(tree)
        try recipient.checkFocus(field, in: tree, overlay: op.pointer.overlayNumber)
        try ComputerEvent.shortcut(keyCode, flags: intent.flags, pid: tree.app.processIdentifier)
        try op.tick("verifying")
      },
      evidence: {
        try tree.validate()
        try ActionGuard.noModal(tree.window)
        try document?.validate(tree)
        let active = try Self.field(in: tree)
        switch intent.effect {
        case .selectAll, .caret:
          try recipient.checkFocus(active, in: tree, overlay: op.pointer.overlayNumber)
          guard let active, let field, tree.same(active, field), let selection,
            let bound = try Self.localField(active, in: tree), bound.document == document,
            let after = TextSelection.read(field)
          else { return nil }
          return intent.confirms(before: selection, after: after) ? .selection(after) : nil
        case .focus, .find:
          guard let active, !ForegroundBinding.same(field, active),
            let window = child(active, kAXWindowAttribute), tree.same(window, tree.window),
            axValueOf(active, kAXFocusedAttribute) as? Bool == true
          else { return nil }
          try recipient.checkFocus(active, in: tree, overlay: op.pointer.overlayNumber)
          if intent.effect == .focus {
            if let document {
              guard let bound = try Self.localField(active, in: tree), bound.document == document
              else { return nil }
            }
            return .control(active)
          }
          guard axValueOf(active, kAXRoleAttribute) as? String == kAXTextFieldRole else {
            return nil
          }
          if axValueOf(active, kAXSubroleAttribute) as? String == kAXSearchFieldSubrole {
            return .control(active)
          }
          let matches = try tree.names(active).contains {
            normalized($0).firstMatch(of: /\b(?:find|search|location|address)\b/) != nil
          }
          return matches ? .control(active) : nil
        case .panel(let expected):
          guard let menu, let title = axValueOf(menu, kAXTitleAttribute) as? String else {
            return nil
          }
          return normalized(title) == expected ? .control(menu) : nil
        }
      })
    if let destination = try Self.field(in: tree),
      let source = child(destination, kAXWindowAttribute), tree.same(source, tree.window),
      let area = rect(destination)?.intersection(tree.bounds), !area.isEmpty
    {
      try await op.pointer.arrive(in: tree.app, window: tree.window, at: area)
    }
    try verified.validate()
    return verified
  }
}

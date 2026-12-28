import AppKit
import ApplicationServices

// Local offers describe what can be proved on this specific view. They are
// discarded after one choice. Suggestions cannot execute an input.
struct InputIntent {
  let request: String
  let text: String
  let insertion: String?
  init(_ asked: String) throws {
    let request = PublicHomepage.withoutKeys(asked)
    guard !request.isEmpty, request.utf16.count <= 1500, !Sharing.sensitive(request) else {
      throw Stop.blocked
    }
    // Quoted draft contents can never suggest a target or another action.
    var command = request
    let writing = request.lowercased().firstMatch(of: /\b(?:append|insert|type|write|add)\b/) != nil
    if writing {
      let matches = request.matches(of: /["“]([^"“”\r\n]{1,300})["”]/)
      command = request.replacing(/["“][^"“”]*["”]/, with: " ")
      if matches.count == 1, let content = matches.first?.1,
        request.filter({ "\"“”".contains($0) }).count == 2,
        content.wholeMatch(of: /[\p{L}\p{M}\p{N} .,!?‘’'()_–—-]+/) != nil,
        !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        !Sharing.sensitive(String(content))
      {
        insertion = String(content)
      } else {
        insertion = nil
      }
    } else {
      insertion = nil
    }
    let line = command.lowercased()
    guard
      line.firstMatch(
        of:
          /\b(?:not|never|avoid|except|unless|without|don['’]?t|instead of|how (?:to|can i|do i|would i|should i)|tell me how|what (?:is|does)|explain|tutorial|send|submit|publish|delete|trash|erase|purchase|buy|pay|transfer|upload|run (?:a )?script|execute|shell|terminal|grant permission|unsafe)\b/
      ) == nil
    else { throw Stop.blocked }
    self.request = command
    text = line
  }
  var keyboard: Bool {
    if text.firstMatch(
      of: /\b(?:cmd|command|ctrl|control|option|alt|shift|arrow|shortcut|press)\b|[⌘⇧⌥⌃←→↑↓]/)
      != nil
    {
      return true
    }
    guard !pointer, !context, !double, insertion == nil, percentage == nil,
      text.firstMatch(of: /\b(?:click|drag)\b/) == nil
    else { return false }
    return text.firstMatch(
      of:
        /\b(?:tab|select all|find|search|navigate|focus|show|hide|toggle|next field|previous field)\b/
    ) != nil
  }
  var pointer: Bool {
    !context && !double && percentage == nil
      && text.firstMatch(
        of:
          /\b(?:hover|point|move (?:the |my )?(?:cursor|pointer|mouse)|(?:mouse|cursor|pointer) (?:to|over))\b/
      ) != nil
  }
  var context: Bool {
    text.firstMatch(of: /\b(?:right[ -]?click|context(?:ual)? menu|secondary click)\b/) != nil
  }
  var double: Bool {
    text.firstMatch(of: /\b(?:double[ -]?click|select (?:a |the )?word)\b/) != nil
  }
  var click: Bool {
    guard !context && !double else { return false }
    // A key press needs the focused field or menu only. Do not walk a
    // large document or enumerate sidebar items to handle a shortcut.
    if text.firstMatch(
      of: /\b(?:click|focus|open|toggle|expand|collapse|show|hide|choose|check|uncheck)\b/) != nil
    {
      return true
    }
    guard
      text.firstMatch(
        of:
          /\b(?:select all|cmd|command|control|ctrl|option|alt|shift|arrow|shortcut|tab|left|right|up|down)\b|[⌘⇧⌥⌃←→↑↓]/
      ) == nil
    else { return false }
    return text.firstMatch(of: /\b(?:press|select)\b/) != nil
  }
  var percentage: Int? {
    guard text.firstMatch(of: /\b(?:drag|slide|adjust|move|set)\b/) != nil else { return nil }
    let matches = text.matches(of: /(?:^|\s)(100|[1-9]?\d)\s*(?:%|percent\b)/)
    guard matches.count == 1, let raw = matches.first?.1 else { return nil }
    return Int(raw)
  }
  func permitsToggle(from current: Bool) -> Bool {
    let enable = text.firstMatch(of: /\b(?:check|expand|show|open|select|turn on)\b/) != nil
    let disable = text.firstMatch(of: /\b(?:uncheck|collapse|hide|turn off)\b/) != nil
    if enable || disable { return enable != disable && enable != current }
    return text.firstMatch(of: /\b(?:click|press|toggle)\b/) != nil
  }
  func names(_ label: String) -> Bool {
    let lower = label.lowercased()
    guard lower.count >= 2, NavigationPolicy.safeName(lower),
      NavigationPolicy.safeName(normalized(lower)),
      lower.firstMatch(
        of:
          /\b(?:deny|checkout|payment|location|tracking|consent|accessibility|microphone|camera|authentication|passcode|terminal|script|shell)\b/
      ) == nil,
      NavigationPolicy.exactWindow(lower, in: request)
    else { return false }
    return true
  }
}

@MainActor struct InputTargets {
  let tree: AXDestinationTree
  let intent: InputIntent
  let field: AXUIElement?
  let mouse: [MouseBinding]
  let keys: [KeyBinding]
  let destinations: [String: DestinationMatch<AXUIElement>]
  var pointerBoxes: [String: CGRect] {
    Dictionary(uniqueKeysWithValues: mouse.map { ($0.offer.op + "\n" + $0.offer.target, $0.box) })
  }
  var options: [ActionOffer] {
    let choices = destinations.keys.sorted().map {
      ActionOffer(op: "click", target: $0, effect: .selection)
    }
    return mouse.map(\.offer) + keys.map(\.intent.offer) + choices
  }

  init(app: NSRunningApplication, request: String) throws {
    let tree = try AXDestinationTree(app: app, view: Viewport.read(app))
    let intent = try InputIntent(request)
    try tree.validate()
    try ActionGuard.noModal(tree.window)
    let field = try KeyBinding.field(in: tree)
    self.tree = tree
    self.intent = intent
    self.field = field
    self.keys = intent.keyboard ? try KeyBinding.offers(in: tree, request: intent.request) : []
    self.mouse = try MouseBinding.offers(in: tree, intent: intent)
    // An inspect request for a named row uses the same strict selection
    // path as navigation. Never turn its caption into a coordinate click.
    self.destinations =
      intent.click
      ? try tree.destinations(request: intent.request).filter {
        !$0.value.selected && intent.names($0.key)
      }
      : [:]
    guard Set(options.map { $0.op + "\n" + $0.target }).count == options.count
    else {
      throw Stop.noTarget
    }
    try validate()
  }

  func validate() throws {
    try tree.validate()
    try ActionGuard.noModal(tree.window)
    guard ForegroundBinding.same(try KeyBinding.field(in: tree), field) else { throw Stop.focus }
  }

  func payload(turn: Int) -> Payload {
    var payload: Payload = [
      "turn": turn, "controls": [String](), "result": "observed", "inputs": options.map(\.wire),
    ]
    payload["foreground"] = NavigationPolicy.appName(tree.app)
    return payload
  }

  // A checkbox or named field can be an exact mouse target even when it
  // isn't a menu or toolbar button. Keep the two offer lists disjoint.
  func clicks(excluding labels: Set<String>) -> [[String: String]] {
    options.filter {
      $0.op == "click" && !labels.contains(normalized($0.target))
    }.map(\.wire)
  }

  func perform(op: String, target: String, other: String, driver: Operator) async throws
    -> ActionReceipt
  {
    try validate()
    try ActionGuard.inputReady()
    let receipt: ActionReceipt
    if op == "shortcut" {
      guard other.isEmpty, let key = keys.first(where: { $0.intent.chord == target }) else {
        throw Stop.inputUnavailable
      }
      let fresh = try KeyBinding.offers(in: tree, request: intent.request)
        .filter { $0.intent.chord == target }
      guard fresh.count == 1, let match = fresh.first, key.same(match) else { throw Stop.changed }
      receipt = try await key.apply(in: tree, op: driver)
    } else if op == "click", let destination = destinations[target] {
      guard other.isEmpty,
        try !MouseBinding.offers(in: tree, intent: intent).contains(where: {
          $0.offer.op == op && $0.offer.target == target
        })
      else { throw Stop.changed }
      try validate()
      let selected = try await driver.selectDestination(destination, in: tree, request: intent.request)
      let evidence = DestinationReceipt(tree: tree, match: selected)
      receipt = ActionReceipt(
        offer: ActionOffer(op: op, target: target, effect: .selection),
        other: "", validate: { try evidence.validate() })
    } else {
      guard let match = mouse.first(where: { $0.offer.op == op && $0.offer.target == target })
      else {
        throw Stop.inputUnavailable
      }
      receipt = try await match.apply(
        in: tree, intent: intent, other: other, driver: driver, field: field,
        recheck: {
          try validate()
          if op == "click", try tree.destinations(request: intent.request)[target] != nil {
            throw Stop.changed
          }
        })
    }
    try receipt.validate()
    driver.steps += 1
    driver.navigationSteps.append(op)
    return receipt
  }
}

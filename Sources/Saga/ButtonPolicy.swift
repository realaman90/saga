import AppKit

// The model chooses among affordances discovered in the live window.
// These describe verifiable effects, not a workflow or a particular editor.
enum ButtonEffect: String { case reveal, select, act, clear, remove, confirmClear }
enum ButtonRole: String { case menu, tab, tool, button, menuItem, link, checkbox, field }

// Local evidence only. A menu opening can satisfy a request to reveal a
// menu, but not a request to clear an editor that was just discovered.
struct DrawingProgress {
  private(set) var awaitingClear = false

  mutating func inspect(hasDrawing: Bool, request: String) {
    if hasDrawing && ButtonPolicy.wholeDrawing(request) { awaitingClear = true }
  }

  mutating func record(_ receipt: Payload) {
    if (receipt["pressed"] as? Payload)?["effect"] as? String == "cleared" {
      awaitingClear = false
    }
  }

  func verifyCompletion() throws {
    if awaitingClear { throw Stop.drawingControl }
  }
}

struct ButtonOffer: Equatable {
  let label: String
  let role: ButtonRole
  let effect: ButtonEffect
  let review: Bool
  /// What the person reads, when that isn't the label: the app's own spelling, the name that says what
  /// it does, or Saga's word for it.
  var shown: String? = nil
  /// The same button, also when a page turns its name into capitals.
  static func == (one: Self, other: Self) -> Bool {
    one.label == other.label && one.role == other.role && one.effect == other.effect
      && one.review == other.review && one.shown.map(normalized) == other.shown.map(normalized)
  }
  var risks: Set<ActionRisk> { Set([label, shown].compactMap { $0 }.map(NavigationPolicy.risk)) }

  func wire(_ id: String) -> [String: Any] {
    ["id": id, "label": label, "role": role.rawValue, "effect": effect.rawValue, "review": review]
  }
}

enum ButtonPolicy {
  static func windowControl(_ subrole: String) -> Bool {
    [
      "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton",
      "AXToolbarButton", "AXDocumentProxy",
    ].contains(subrole)
  }

  static func label(_ raw: String) -> String {
    // "Läs upp" without its accents would be "Lås upp".
    trimmed(GuardWords.needsAccents(raw) ? spelled(raw).lowercased() : normalized(raw))
  }
  private static func trimmed(_ name: String) -> String {
    name.trimmingCharacters(in: CharacterSet(charactersIn: " .…?"))
  }
  private static func spelled(_ raw: String) -> String {
    raw.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }
  /// "Köp", not "kop". And "Delete account" when the button says "Continue" and only its description
  /// tells what that does.
  private static func shown(_ names: [String], for offer: ButtonOffer) -> String? {
    let names = names.map { trimmed(spelled($0)) }.filter { !$0.isEmpty }
    guard let name = names.first else { return nil }
    if NavigationPolicy.risk(offer.label) != .highImpact,
      let risky = names.first(where: { NavigationPolicy.risk(label($0)) == .highImpact })
    {
      return risky
    }
    return name.lowercased() == offer.label ? nil : name
  }

  // A menu may expose its title and keyboard equivalent as one AX name.
  // Keep the entire name on the offer and in the binding. Recognize only
  // a complete trailing key chord when classifying its effect. This never
  // synthesizes a key or promotes a prefix to an actionable target.
  static func commandTitle(_ raw: String) -> String {
    let title = label(raw)
    guard let suffix = title.firstMatch(
      of: /\s(\()?(?:(?:cmd|command|shift|alt|option|ctrl|control)[ +]+|[⌘⇧⌥⌃] *){1,4}[a-z0-9](\))?$/
    ), (suffix.1 == nil) == (suffix.2 == nil) else { return title }
    return String(title[..<suffix.range.lowerBound])
  }

  // Icon-only popups can expose a menu role without an accessible name.
  // Describe where the menu is, never what it contains. The planner still
  // needs the current ID and a new observation to choose anything inside.
  static func menuDescription(
    role: String, hasMenu: Bool, box: CGRect, area: CGRect
  ) -> String? {
    guard
      role == kAXMenuButtonRole || role == kAXPopUpButtonRole
        || (role == kAXButtonRole && hasMenu),
      !area.isEmpty, !area.isInfinite, !box.isEmpty, area.contains(box)
    else { return nil }
    let x = (box.midX - area.minX) / area.width
    let y = (box.midY - area.minY) / area.height
    let column = x < 1 / 3.0 ? "left" : x > 2 / 3.0 ? "right" : "center"
    let row = y < 1 / 3.0 ? "upper" : y > 2 / 3.0 ? "lower" : "middle"
    return "menu (\(row) \(column))"
  }

  static func clearsDrawing(_ text: String) -> Bool {
    commandTitle(text).wholeMatch(
      of:
        /(?:clear|erase|remove|delete|reset|empty) (?:(?:the |this )?(?:(?:entire|whole) )?(?:canvas|drawing|scene|board|diagram)|all (?:shapes|elements|objects|marks))/
    ) != nil
  }

  // Web menus can contain a small, non-modal picker. Its own controls
  // are off limits. Only other visible menu items may remain available.
  static func inlinePicker(
    kind: DestinationKind, modal: Bool, focused: Bool, named: Bool,
    bounds: CGRect, page: CGRect
  ) -> Bool {
    guard !modal, !focused, !named, !bounds.isEmpty, page.contains(bounds),
      bounds.width < page.width / 2, bounds.height < page.height / 2
    else { return false }
    return [kAXGroupRole, "AXDialog"].contains(kind.role)
      && [kAXDialogSubrole, "AXApplicationDialog", ""].contains(kind.subrole)
      && (kind.role == "AXDialog" || !kind.subrole.isEmpty)
  }

  // A clear request names the whole drawing. Widening a request for
  // one object to every object is a high-impact change.
  static func wholeDrawing(_ text: String) -> Bool {
    let line = normalized(text)
    guard
      line.firstMatch(
        of:
          /\b(?:not|never|avoid|except|unless|without|don['’]?t|instead|only|selected|selection|explain|where|how)\b/
      )
        == nil
    else { return false }
    if line.firstMatch(
      of:
        /\b(?:start (?:over|fresh)|blank (?:the |this )?(?:canvas|drawing)|(?:clear|clean|reset|empty|wipe) (?:it|this)\b)/
    ) != nil {
      return true
    }
    guard let action = line.firstMatch(of: /\b(?:clear|clean|erase|remove|delete|reset|empty|wipe)\b/)
    else { return false }
    let object = line[action.range.upperBound...]
    return object.firstMatch(
      of:
        /^\s+(?:out |up )?(?:(?:the|this|my|our|entire|whole|current|complete|existing|full) )*(?:canvas|drawing|scene|board|diagram|everything|all(?: the)? (?:shapes|elements|objects|marks))\b/
    ) != nil
  }

  static func lossWarning(_ raw: String) -> Bool {
    normalized(raw).firstMatch(
      of:
        /\b(?:permanent(?:ly)?|irreversible|cannot be (?:undone|recovered|reversed|restored)|can['’]?t be (?:undone|recovered|reversed|restored)|no undo|for (?:everyone|all users)|shared (?:workspace|project|board)|other collaborators)\b/
    ) != nil || GuardWords.isFinal(raw)
  }

  static func selectionRequest(_ text: String) -> Bool {
    let line = normalized(text)
    if line.wholeMatch(
      of:
        /(?:please |can you |could you )?(?:delete|remove|erase) (?:it|this|this (?:shape|object|element))(?: please)?[.?!]*/
    ) != nil {
      return true
    }
    return line.firstMatch(of: /\b(?:delete|remove|erase)\b/) != nil
      && line.firstMatch(of: /\b(?:selected|selection)\b/) != nil
      && line.firstMatch(
        of:
          /\b(?:do not|don['’]?t|not|never|avoid|except|unless|how|why|explain|all|everything|entire|whole|other|instead|file|account|project)\b/
      ) == nil
  }

  static func offer(
    names: [String], role: String, disclosure: Bool, selected: Bool?, palette: Bool,
    drawing: Bool, singleSelection: Bool, direct: Bool, dialog: Bool,
    whole: Bool = true, warning: Bool = false
  ) -> ButtonOffer? {
    guard var offer = find(
      names: names, role: role, disclosure: disclosure, selected: selected, palette: palette,
      drawing: drawing, singleSelection: singleSelection, direct: direct, dialog: dialog, whole: whole,
      warning: warning)
    else { return nil }
    offer.shown = shown(names, for: offer)
    return offer
  }

  private static func find(
    names: [String], role: String, disclosure: Bool, selected: Bool?, palette: Bool,
    drawing: Bool, singleSelection: Bool, direct: Bool, dialog: Bool, whole: Bool, warning: Bool
  ) -> ButtonOffer? {
    let names = names.map(label).filter { !$0.isEmpty }
    guard let name = names.first,
      names.allSatisfy({ $0.utf16.count <= 90 && !Sharing.sensitive($0) })
    else { return nil }
    let kind: ButtonRole
    switch role {
    case kAXMenuItemRole: kind = .menuItem
    case "AXLink": kind = .link
    case kAXCheckBoxRole, kAXRadioButtonRole: kind = .checkbox
    case kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole: kind = .field
    default: kind = .button
    }
    if dialog {
      guard kind == .button, role == kAXButtonRole,
        names.allSatisfy({
          clearsDrawing($0)
            || ["clear", "clear all", "delete all", "erase all", "confirm"].contains(commandTitle($0))
        })
      else { return nil }
      return ButtonOffer(label: name, role: .button, effect: .confirmClear, review: warning)
    }
    if names.contains(where: clearsDrawing) {
      guard drawing, names.allSatisfy(clearsDrawing) else { return nil }
      return ButtonOffer(label: name, role: kind, effect: .clear, review: warning || !whole)
    }
    let isSelectionRemove: (String) -> Bool = {
      commandTitle($0).wholeMatch(
        of: /(?:delete|remove|erase) (?:selection|selected(?: (?:item|shape|object|element))?)/)
        != nil
    }
    if names.contains(where: isSelectionRemove) {
      guard singleSelection && drawing && names.allSatisfy(isSelectionRemove) else { return nil }
      return ButtonOffer(label: name, role: kind, effect: .remove, review: warning || !direct)
    }
    guard names.allSatisfy(NavigationPolicy.offerable), selected != true else { return nil }
    let highImpact = names.contains { NavigationPolicy.risk($0) == .highImpact }
    if highImpact {
      guard role == kAXButtonRole || role == kAXMenuItemRole || role == "AXLink" else { return nil }
      return ButtonOffer(label: name, role: kind, effect: .act, review: true)
    }
    if palette || role == "AXTab" {
      guard selected == false else { return nil }
      return ButtonOffer(label: name, role: palette ? .tool : .tab, effect: .select, review: false)
    }
    if kind == .link || kind == .checkbox || kind == .field {
      return ButtonOffer(label: name, role: kind, effect: .act, review: warning)
    }
    // Browser menus sometimes expose just a button with an accessible
    // menu name, without AXExpanded or AXHasPopup.
    if disclosure
      || name.wholeMatch(of: /(?:[\p{L} ]+ )?menu|more(?: options| tools| actions)?/) != nil
    {
      return ButtonOffer(label: name, role: .menu, effect: .reveal, review: false)
    }
    // Ordinary non-disclosure buttons and menu items perform direct local actions
    // (e.g. Calculator keys, OK, Play, Next, Save). Disclosures and menus returned
    // .reveal above; Tier 2 / warnings still require explicit review.
    guard role == kAXButtonRole || role == kAXMenuItemRole else { return nil }
    return ButtonOffer(label: name, role: kind, effect: .act, review: warning)
  }
}

// No image or content is persisted. Keep a grayscale sample of the
// drawing itself to distinguish clearing from a disappearing menu,
// a different document, an animation, or just moving Saga's pointer.
struct DrawingSample {
  static let width = 384, height = 240
  let pixels: [UInt8]

  init(_ pixels: [UInt8]) throws {
    guard pixels.count == Self.width * Self.height else { throw Stop.unreadable }
    self.pixels = pixels
  }

  init(frame: Frame, region: CGRect) throws {
    let image = try frame.crop(in: region).0
    var buffer = [UInt8](repeating: 0, count: Self.width * Self.height)
    try buffer.withUnsafeMutableBytes { base in
      guard
        let context = CGContext(
          data: base.baseAddress, width: Self.width, height: Self.height, bitsPerComponent: 8,
          bytesPerRow: Self.width, space: CGColorSpaceCreateDeviceGray(),
          bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { throw Stop.screen }
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: Self.width, height: Self.height))
    }
    pixels = buffer
  }

  func unchanged(_ other: Self) -> Bool {
    !zip(pixels, other.pixels).contains { abs(Int($0) - Int($1)) > 8 }
  }

  private var background: Int {
    var counts = [Int](repeating: 0, count: 256)
    for p in pixels { counts[Int(p)] += 1 }
    return counts.indices.max { counts[$0] < counts[$1] } ?? 0
  }

  func cleared(to after: Self) -> Bool {
    let bg = background
    guard abs(bg - after.background) <= 6 else { return false }
    var ink = 0
    var remaining = 0
    var blocks = Set<Int>()
    for i in pixels.indices {
      if abs(Int(pixels[i]) - bg) >= 20 {
        ink += 1
        blocks.insert((i / Self.width / 24) * 16 + (i % Self.width / 24))
      }
      if abs(Int(after.pixels[i]) - bg) >= 20 { remaining += 1 }
    }
    return ink >= 48 && blocks.count >= 3 && remaining <= 3
  }
}

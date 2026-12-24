import AppKit
import ApplicationServices

// A drag is a fraction of a verified native control's range. The model
// never supplies a screen coordinate, a window ID, or a button sequence.
struct SliderRange: Equatable {
  let minValue: Double
  let maxValue: Double
  let value: Double

  init?(_ minValue: Double, _ maxValue: Double, _ value: Double) {
    guard minValue.isFinite, maxValue.isFinite, value.isFinite,
      maxValue > minValue, (maxValue - minValue).isFinite,
      (minValue...maxValue).contains(value)
    else { return nil }
    self.minValue = minValue
    self.maxValue = maxValue
    self.value = value
  }
  var fraction: Double { (value - minValue) / (maxValue - minValue) }
  func point(_ box: CGRect, _ percentage: Int? = nil) throws -> CGPoint {
    guard box.width >= 80, box.height >= 8, box.width > box.height * 2,
      percentage.map({ (0...100).contains($0) }) ?? true
    else { throw Stop.unsupported }
    let offset = percentage.map { Double($0) / 100 } ?? fraction
    let inset = min(10, box.height * 0.5)
    return CGPoint(x: box.minX + inset + (box.width - 2 * inset) * offset, y: box.midY)
  }
  func reached(_ next: Self, percent: Int) -> Bool {
    guard minValue == next.minValue, maxValue == next.maxValue, value != next.value else {
      return false
    }
    let target = Double(percent) / 100
    return (target - fraction) * (next.fraction - fraction) > 0
      && abs(next.fraction - target) <= 0.02
  }
  static func read(_ el: AXUIElement) -> Self? {
    guard axValueOf(el, kAXOrientationAttribute) as? String == kAXHorizontalOrientationValue,
      let low = axValueOf(el, kAXMinValueAttribute) as? Double,
      let high = axValueOf(el, kAXMaxValueAttribute) as? Double,
      let value = axValueOf(el, kAXValueAttribute) as? Double
    else { return nil }
    return Self(low, high, value)
  }
}

// A document renderer can advertise AXExpanded = false even on a
// plain checkbox. A switch is identified and verified by its binary
// value. Do not treat an expanding button as a checkbox or vice versa.
enum ToggleState {
  static func supported(_ role: String, expanded: Any?, web: Bool) -> Bool {
    guard expanded != nil else { return true }
    return web && [kAXCheckBoxRole, kAXRadioButtonRole].contains(role)
      && expanded as? Bool == false
  }
  static func read(_ node: AXUIElement, _ key: String) -> Bool? {
    guard let value = axValueOf(node, key) as? Int, (0...1).contains(value) else { return nil }
    return value == 1
  }
}

@MainActor struct MouseBinding {
  enum Expected: Equatable {
    case pointer, focus, menu
    case word(TextSelection)
    case toggle(String, Bool)
    case drag(SliderRange, Int)
    case append(TextSelection, String)
    var effect: ActionOffer.Effect {
      switch self {
      case .pointer: return .pointer
      case .focus: return .focus
      case .word: return .selection
      case .menu: return .menu
      case .drag: return .value
      case .append: return .appended
      case .toggle(let key, let previous):
        if key == kAXSelectedAttribute { return .selection }
        if key == kAXExpandedAttribute { return previous ? .collapsed : .expanded }
        return previous ? .unchecked : .checked
      }
    }
  }

  let offer: ActionOffer
  let path: [AXUIElement]
  let box: CGRect
  let role: String
  let expected: Expected
  let document: FormDocument?
  var node: AXUIElement { path[path.count - 1] }
  var center: CGPoint { CGPoint(x: box.midX, y: box.midY) }

  private func same(_ candidate: Self) -> Bool {
    offer == candidate.offer && role == candidate.role && box == candidate.box
      && document == candidate.document && expected == candidate.expected
      && path.count == candidate.path.count
      && zip(path, candidate.path).allSatisfy { CFEqual($0, $1) }
  }

  private static func labels(_ item: AXUIElement, in tree: AXDestinationTree) throws -> [String] {
    let names = try tree.names(item)
    if !names.isEmpty { return names }
    let kind = try tree.kind(item)
    // A placeholder is usable only on an otherwise unlabelled field.
    // Never use the current value or selected text as an action label.
    if [kAXTextFieldRole, kAXTextAreaRole].contains(kind.role),
      kind.subrole != kAXSecureTextFieldSubrole,
      let placeholder = axValueOf(item, kAXPlaceholderValueAttribute) as? String
    {
      return [placeholder.trimmingCharacters(in: .whitespacesAndNewlines)]
    }
    return []
  }

  static func offers(in tree: AXDestinationTree, intent: InputIntent) throws -> [Self] {
    guard
      intent.click || intent.pointer || intent.context || intent.double || intent.percentage != nil
        || intent.insertion != nil
    else { return [] }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    var remaining = 1800
    var candidates = [String: [(path: [AXUIElement], document: FormDocument?)]]()
    let roles: Set<String> = [
      kAXButtonRole, kAXTextFieldRole, kAXTextAreaRole, kAXCheckBoxRole,
      kAXRadioButtonRole, kAXDisclosureTriangleRole, kAXSliderRole, kAXStaticTextRole,
      kAXPopUpButtonRole, kAXMenuButtonRole, "AXTab",
    ]
    let request = normalized(intent.request)
    func walk(_ item: AXUIElement, _ ancestors: [AXUIElement], document: FormDocument? = nil) throws
    {
      try Task.checkCancellation()
      guard ancestors.count < 38, remaining > 0, ContinuousClock.now < deadline else {
        return
      }
      remaining -= 1
      let info = try tree.kind(item)
      if info.role == kAXSheetRole || ["AXDialog", "AXSystemDialog"].contains(info.subrole) {
        return
      }
      var page = document
      if info.role == "AXWebArea" {
        guard document == nil, !intent.context, !intent.double, intent.insertion == nil,
          let verified = FormDocument(item, in: tree)
        else { return }
        page = verified
      }
      // Never turn links, static page captions or arbitrary web buttons into clicks.
      guard !["AXLink", "AXMenu", "AXImage", "AXScrollBar"].contains(info.role),
        !info.collection,
        // An article within the bound page can contain real form fields.
        info.subrole != "AXDocumentArticle" || (page != nil && info.role == kAXGroupRole),
        ![
          kAXSecureTextFieldSubrole, "AXCloseButton", "AXMinimizeButton",
          "AXZoomButton", "AXFullScreenButton", "AXLog",
        ].contains(info.subrole)
      else { return }
      let path = ancestors + [item]
      if roles.contains(info.role) {
        if page != nil && !FormDocument.control(info.role) { return }
        let names = Set(
          try labels(item, in: tree).map(normalized).filter {
            $0.count >= 2 && $0.utf16.count <= 90 && request.contains($0)
          })
        for key in names { candidates[key, default: []].append((path, page)) }
        return
      }
      for child in try tree.children(item, remaining: remaining) {
        try walk(child, path, document: page)
      }
    }
    try walk(tree.window, [])
    var bindings = [Self]()
    for group in candidates.values {
      guard ContinuousClock.now < deadline else { break }
      guard group.count == 1, let candidate = group.first, let item = candidate.path.last else {
        continue
      }
      let path = candidate.path
      let names = try labels(item, in: tree).map { $0.lowercased() }
      guard let label = names.first, intent.names(label), names.allSatisfy({ $0 == label }),
        let box = rect(item), tree.bounds.contains(box), let parent = path.dropLast().last,
        let hit = try? tree.hitTest(box), containsHit(item, hit: hit)
      else { continue }
      let kind = try tree.kind(item)
      let role = kind.role
      let flags = try tree.state(item, parent: parent)
      // Some multiline AppKit editors expose a writable selection and
      // focus but no AXEnabled attribute. That proves only an insertion
      // into this editor. An explicit disabled value always wins.
      let writableEditor =
        role == kAXTextAreaRole && intent.insertion != nil
        && axValueOf(item, kAXFocusedAttribute) as? Bool == true
        && ActionGuard.settable(item, kAXSelectedTextAttribute)
      guard !flags.hidden, flags.enabled == true || (flags.enabled == nil && writableEditor),
        try tree.url(item) == nil
      else { continue }
      var visible = true
      for (parent, el) in zip(path, path.dropFirst().dropLast()) {
        let state = try tree.state(el, parent: parent)
        if state.hidden || state.enabled == false || (state.box.map { !$0.contains(box) } ?? false)
        {
          visible = false
        }
      }
      guard visible else { continue }
      func add(_ op: String, _ result: Expected) {
        let offer = ActionOffer(op: op, target: label, effect: result.effect)
        bindings.append(
          Self(
            offer: offer, path: path, box: box, role: role, expected: result,
            document: candidate.document))
      }
      let field = [kAXTextFieldRole, kAXTextAreaRole].contains(role)
      if intent.pointer && flags.enabled == true { add("moveMouse", .pointer) }
      if intent.context, flags.enabled == true,
        field || role == kAXButtonRole || role == kAXCheckBoxRole
      {
        add("rightClick", .menu)
      }
      if intent.click && flags.enabled == true {
        if field && axValueOf(item, kAXFocusedAttribute) as? Bool == false { add("click", .focus) }
        let isTab = role == "AXTab" || kind.subrole == "AXTabButton"
        if flags.press, isTab, safeTab(label),
          axValueOf(item, kAXSelectedAttribute) as? Bool == false,
          intent.permitsToggle(from: false)
        {
          add("click", .toggle(kAXSelectedAttribute, false))
        } else if flags.press,
          [kAXButtonRole, kAXDisclosureTriangleRole, kAXMenuButtonRole, kAXPopUpButtonRole]
            .contains(role),
          let expanded = axValueOf(item, kAXExpandedAttribute) as? Bool,
          intent.permitsToggle(from: expanded)
        {
          add("click", .toggle(kAXExpandedAttribute, expanded))
        }
        if flags.press, !isTab || axValueOf(item, kAXSelectedAttribute) == nil,
          [kAXCheckBoxRole, kAXRadioButtonRole, kAXDisclosureTriangleRole].contains(role),
          let value = ToggleState.read(item, kAXValueAttribute),
          role != kAXRadioButtonRole || !value, intent.permitsToggle(from: value),
          ToggleState.supported(
            role, expanded: axValueOf(item, kAXExpandedAttribute), web: candidate.document != nil)
        {
          add("click", .toggle(kAXValueAttribute, value))
        }
      }
      if field, let selection = TextSelection.read(item) {
        if intent.double, flags.enabled == true, selection.count > 0, selection.length == 0 {
          add("doubleClick", .word(selection))
        }
        if let text = intent.insertion, role == kAXTextAreaRole, selection.length == 0,
          selection.end == selection.count,
          axValueOf(item, kAXFocusedAttribute) as? Bool == true,
          ActionGuard.settable(item, kAXSelectedTextAttribute)
        {
          add("append", .append(selection, text))
        }
      }
      if let percent = intent.percentage, role == kAXSliderRole, let range = SliderRange.read(item),
        abs(Double(percent) / 100 - range.fraction) > 0.02
      {
        add("drag", .drag(range, percent))
      }
    }
    return bindings.sorted { ($0.offer.target, $0.offer.op) < ($1.offer.target, $1.offer.op) }
  }

  private func validate(in tree: AXDestinationTree, hit: CGPoint? = nil) throws {
    try tree.validate()
    try document?.validate(tree)
    try ActionGuard.noModal(tree.window)
    let enabled = axValueOf(node, kAXEnabledAttribute) as? Bool
    let editor =
      offer.op == "append" && role == kAXTextAreaRole
      && axValueOf(node, kAXFocusedAttribute) as? Bool == true
      && ActionGuard.settable(node, kAXSelectedTextAttribute)
    let names = try Self.labels(node, in: tree)
    let kind = try tree.kind(node)
    guard kind.role == role, kind.subrole != kAXSecureTextFieldSubrole, rect(node) == box,
      !names.isEmpty, names.allSatisfy({ $0.lowercased() == offer.target }),
      try tree.url(node) == nil,
      enabled == true || (enabled == nil && editor),
      tree.same(tree.window, path[0])
    else { throw Stop.changed }
    for (parent, child) in zip(path, path.dropFirst()) {
      guard ActionGuard.owns(child, tree.app.processIdentifier),
        let owner = axParent(child), tree.same(owner, parent),
        axValueOf(child, "AXHidden") as? Bool != true,
        axValueOf(child, "AXVisible") as? Bool != false,
        axValueOf(child, kAXEnabledAttribute) as? Bool != false
      else { throw Stop.changed }
    }
    if let hit {
      let found = try tree.hitTest(CGRect(x: hit.x - 1, y: hit.y - 1, width: 2, height: 2))
      guard containsHit(node, hit: found) else { throw Stop.coveredTarget }
    }
  }

  private func axParent(_ element: AXUIElement) -> AXUIElement? {
    child(element, kAXParentAttribute)
  }

  private func shownMenu(_ tree: AXDestinationTree) -> AXUIElement? {
    let pid = tree.app.processIdentifier
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.2)
    func nearby(_ menu: AXUIElement) -> Bool {
      guard ActionGuard.owns(menu, pid),
        axValueOf(menu, kAXRoleAttribute) as? String == kAXMenuRole,
        axValueOf(menu, "AXHidden") as? Bool != true,
        let area = rect(menu), !area.isEmpty
      else { return false }
      return area.insetBy(dx: -24, dy: -24).contains(center)
    }
    for source in [node, tree.window, root] {
      if let menu = child(source, kAXShownMenuUIElementAttribute), nearby(menu) { return menu }
    }
    // AppKit doesn't always expose AXShownMenuUIElement. Test only this
    // process for a visible menu beside the click. No labels or menu actions.
    guard expected == .menu else { return nil }
    for (dx, dy) in [(16, 16), (-16, 16), (16, -16), (-16, -16)] {
      var hit: AXUIElement?
      guard
        AXUIElementCopyElementAtPosition(
          root, Float(center.x) + Float(dx),
          Float(center.y) + Float(dy), &hit) == .success
      else { continue }
      for _ in 0..<4 {
        guard let item = hit, ActionGuard.owns(item, pid) else { break }
        if nearby(item) { return item }
        if axValueOf(item, kAXRoleAttribute) as? String == kAXWindowRole { break }
        hit = child(item, kAXParentAttribute)
      }
    }
    return nil
  }

  private func evidence(in tree: AXDestinationTree) throws -> ActionReceipt.Evidence? {
    try validate(in: tree)
    switch expected {
    case .pointer:
      guard let actual = CGEvent(source: nil)?.location,
        hypot(actual.x - center.x, actual.y - center.y) < 2
      else { return nil }
      try validate(in: tree, hit: actual)
      return .control(node)
    case .focus:
      guard let active = try KeyBinding.field(in: tree), tree.same(active, node),
        axValueOf(node, kAXFocusedAttribute) as? Bool == true
      else { return nil }
      return .control(active)
    case .menu: return shownMenu(tree).map(ActionReceipt.Evidence.control)
    case .word(let old):
      guard let active = try KeyBinding.field(in: tree), tree.same(active, node),
        let after = TextSelection.read(node), after.count == old.count, after.length > 0
      else { return nil }
      return .selection(after)
    case .toggle(let key, let previous):
      guard let value = ToggleState.read(node, key) else { return nil }
      return value != previous ? .control(node) : nil
    case .drag(let range, let percent):
      guard let current = SliderRange.read(node) else { return nil }
      return range.reached(current, percent: percent) ? .slider(current) : nil
    case .append(let before, let text):
      guard let active = try KeyBinding.field(in: tree), tree.same(active, node),
        let after = TextSelection.read(node), after.count == before.count + text.utf16.count,
        after.length == 0, after.end == after.count
      else { return nil }
      var range = CFRange(location: before.count, length: text.utf16.count)
      guard let param = AXValueCreate(.cfRange, &range) else { return nil }
      var result: CFTypeRef?
      guard
        AXUIElementCopyParameterizedAttributeValue(
          node,
          kAXStringForRangeParameterizedAttribute as CFString, param, &result) == .success
      else { return nil }
      return result as? String == text ? .selection(after) : nil
    }
  }

  func apply(
    in tree: AXDestinationTree, intent: InputIntent, other: String, driver: Operator,
    field: AXUIElement?, recheck: () throws -> Void
  )
    async throws -> ActionReceipt
  {
    let percent: Int?
    if case .drag(_, let amount) = expected { percent = amount } else { percent = nil }
    guard (percent.map(String.init) ?? "") == other else { throw Stop.blocked }
    let start: CGPoint
    let end: CGPoint?
    if case .drag(let range, let amount) = expected {
      let goal = try range.point(box, amount)
      // Document sliders can release capture as soon as the mouse moves.
      // Set the position with one press on the verified track. Native
      // sliders keep their thumb-to-target drag.
      start = try document == nil ? range.point(box) : goal
      end = document == nil ? goal : nil
    } else {
      start = center
      end = nil
    }
    if offer.op != "append" {
      try driver.tick("mouseAction")
      try await driver.pointer.move(to: CGRect(origin: start, size: .zero))
    } else {
      try driver.tick("appending")
    }
    // A visible pointer is an overlay, never evidence of a click. Remove
    // it for the final hit test so it cannot hide another process's window.
    driver.pointer.hide()
    try await Task.sleep(for: .milliseconds(32))
    try recheck()
    let fresh = try Self.offers(in: tree, intent: intent).filter { $0.offer == offer }
    guard fresh.count == 1, let match = fresh.first, same(match) else { throw Stop.changed }
    let event = try ComputerEvent(tree)
    let receipt = try await ActionReceipt.perform(
      offer, other: other,
      prepare: {
        try ActionGuard.inputReady()
        try validate(in: tree, hit: start)
        if let end { try validate(in: tree, hit: end) }
        guard shownMenu(tree) == nil else { throw Stop.changed }
        guard ForegroundBinding.same(try KeyBinding.field(in: tree), field) else {
          throw Stop.focus
        }
      },
      issue: {
        switch expected {
        case .pointer: try event.point(start, overlay: driver.pointer.overlayNumber)
        case .append(let old, let text):
          guard TextSelection.read(node) == old, let active = try KeyBinding.field(in: tree),
            tree.same(active, node)
          else { throw Stop.changed }
          guard
            AXUIElementSetAttributeValue(
              node, kAXSelectedTextAttribute as CFString, text as CFString) == .success
          else { throw Stop.uncertain }
        case .toggle(let key, let old):
          guard ToggleState.read(node, key) == old else {
            throw Stop.changed
          }
          try tree.press(node)
        case .focus, .word, .menu, .drag:
          try await event.press(
            start, dragTo: end, pointer: driver.pointer,
            secondary: offer.op == "rightClick", double: offer.op == "doubleClick"
          ) { point in
            try validate(in: tree, hit: point)
          }
        }
        try driver.tick("verifying")
      }, evidence: { try evidence(in: tree) })
    if offer.op != "append" {
      driver.pointer.showVerified(at: CGRect(origin: end ?? start, size: .zero))
      if offer.op != "moveMouse" { try await driver.pointer.clicked() }
    }
    return receipt
  }
}

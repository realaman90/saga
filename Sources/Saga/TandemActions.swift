import AppKit
import ApplicationServices
import Carbon

// General composable actions (type, key) and recoverable error classification
// for the Voice + Decision (System 1) + Task (System 2) tandem loop.
@MainActor enum TandemActions {
  static func isRecoverable(_ error: Stop) -> Bool {
    switch error {
    case .changed, .focus, .noTarget, .inputUnavailable, .coveredTarget,
      .unconfirmed, .editUnverified, .scrollUnverified, .scrollLimit,
      .scrollArea, .scrollAmbiguous, .alreadySet, .incompleteControls,
      .pageControls, .drawingControl, .drawingTools, .unverifiedTool, .uncertain, .siteUnverified:
      return true
    default:
      return false
    }
  }

  private static let blockedChords: Set<String> = [
    "command+q",
    "command+shift+q",
    "command+option+escape",
    "control+command+q",
  ]

  private static let keypadDigits: [String: CGKeyCode] = [
    "0": CGKeyCode(kVK_ANSI_Keypad0),
    "1": CGKeyCode(kVK_ANSI_Keypad1),
    "2": CGKeyCode(kVK_ANSI_Keypad2),
    "3": CGKeyCode(kVK_ANSI_Keypad3),
    "4": CGKeyCode(kVK_ANSI_Keypad4),
    "5": CGKeyCode(kVK_ANSI_Keypad5),
    "6": CGKeyCode(kVK_ANSI_Keypad6),
    "7": CGKeyCode(kVK_ANSI_Keypad7),
    "8": CGKeyCode(kVK_ANSI_Keypad8),
    "9": CGKeyCode(kVK_ANSI_Keypad9),
  ]

  private static let topRowDigits: [String: CGKeyCode] = [
    "0": CGKeyCode(kVK_ANSI_0),
    "1": CGKeyCode(kVK_ANSI_1),
    "2": CGKeyCode(kVK_ANSI_2),
    "3": CGKeyCode(kVK_ANSI_3),
    "4": CGKeyCode(kVK_ANSI_4),
    "5": CGKeyCode(kVK_ANSI_5),
    "6": CGKeyCode(kVK_ANSI_6),
    "7": CGKeyCode(kVK_ANSI_7),
    "8": CGKeyCode(kVK_ANSI_8),
    "9": CGKeyCode(kVK_ANSI_9),
  ]

  static func keyCode(for key: String, hasModifiers: Bool = false) -> CGKeyCode? {
    switch key.lowercased() {
    case "return", "enter": return CGKeyCode(kVK_Return)
    case "escape", "esc": return CGKeyCode(kVK_Escape)
    case "space": return CGKeyCode(kVK_Space)
    case "tab": return CGKeyCode(kVK_Tab)
    case "backspace": return CGKeyCode(kVK_Delete)
    case "delete", "forwarddelete": return CGKeyCode(kVK_ForwardDelete)
    case "up": return CGKeyCode(kVK_UpArrow)
    case "down": return CGKeyCode(kVK_DownArrow)
    case "left": return CGKeyCode(kVK_LeftArrow)
    case "right": return CGKeyCode(kVK_RightArrow)
    case "home": return CGKeyCode(kVK_Home)
    case "end": return CGKeyCode(kVK_End)
    case "pageup": return CGKeyCode(kVK_PageUp)
    case "pagedown": return CGKeyCode(kVK_PageDown)
    case "plus", "+":
      return hasModifiers ? CGKeyCode(kVK_ANSI_Equal) : CGKeyCode(kVK_ANSI_KeypadPlus)
    case "minus", "-":
      return hasModifiers ? CGKeyCode(kVK_ANSI_Minus) : CGKeyCode(kVK_ANSI_KeypadMinus)
    case "multiply", "*":
      return CGKeyCode(kVK_ANSI_KeypadMultiply)
    case "divide", "/":
      return CGKeyCode(kVK_ANSI_KeypadDivide)
    case "equals", "=":
      return hasModifiers ? CGKeyCode(kVK_ANSI_Equal) : CGKeyCode(kVK_ANSI_KeypadEquals)
    case "decimal", "point", ".":
      return CGKeyCode(kVK_ANSI_KeypadDecimal)
    default:
      let upper = key.uppercased()
      guard upper.count == 1 else { return nil }
      // Use layout-independent keypad codes for bare digits so AZERTY/French-PC
      // layouts (where top-row digits require Shift) never fail with Stop.unsupported.
      if !hasModifiers, let keypad = keypadDigits[upper] {
        return keypad
      }
      if let resolved = KeyboardLayout.resolve(upper) {
        return resolved
      }
      if let digit = topRowDigits[upper] {
        return digit
      }
      return nil
    }
  }

  static func parseChord(_ raw: String) throws -> (code: CGKeyCode, flags: CGEventFlags) {
    let parts = raw.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
    guard !parts.isEmpty, parts.count <= 4 else { throw Stop.blocked }
    let normalizedParts = parts.map { $0.lowercased() }
    if blockedChords.contains(normalizedParts.joined(separator: "+")) {
      throw Stop.blocked
    }
    let keyName = parts.last!
    var flags: CGEventFlags = []
    for mod in normalizedParts.dropLast() {
      switch mod {
      case "command", "cmd": flags.insert(.maskCommand)
      case "shift": flags.insert(.maskShift)
      case "option", "alt": flags.insert(.maskAlternate)
      case "control", "ctrl": flags.insert(.maskControl)
      default: throw Stop.blocked
      }
    }
    // Disallow quit shortcuts regardless of modifier ordering.
    if flags.contains(.maskCommand) && keyName.lowercased() == "q" {
      throw Stop.blocked
    }
    if flags.contains(.maskCommand) && flags.contains(.maskAlternate)
      && ["escape", "esc"].contains(keyName.lowercased())
    {
      throw Stop.blocked
    }
    guard let code = keyCode(for: keyName, hasModifiers: !flags.isEmpty) else {
      throw Stop.unsupported
    }
    return (code, flags)
  }

  static func ensureSafeFocus(in app: NSRunningApplication, draggingLeft: Bool = false) throws {
    try ActionGuard.inputReady(draggingLeft: draggingLeft)
    guard !Sharing.secureTyping(in: app),
      !Sharing.protectedApp(app.bundleIdentifier ?? ""),
      NSWorkspace.shared.frontmostApplication == app
    else { throw Stop.sensitive }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    if let focused = child(root, kAXFocusedUIElementAttribute),
      (axValueOf(focused, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
    {
      throw Stop.sensitive
    }
  }

  static func typeText(
    _ text: String, fieldLabel: String, submit: Bool, in app: NSRunningApplication,
    view: Viewport, buttons: ButtonSession?, op: Operator
  ) async throws {
    guard !text.isEmpty, text.utf16.count <= 1000, !Sharing.sensitive(text) else {
      throw Stop.blocked
    }
    try OwnKeyboard.clear()
    try ensureSafeFocus(in: app)
    if !fieldLabel.isEmpty, let buttons, let target = buttons.fieldBox(matching: fieldLabel) {
      let event = try ComputerEvent(buttons.tree)
      let center = CGPoint(x: target.midX, y: target.midY)
      try await op.pointer.move(to: target)
      op.pointer.hide()
      try await Task.sleep(for: .milliseconds(24))
      try await event.press(center, pointer: op.pointer) { _ in
        try ensureSafeFocus(in: app)
      }
      try await Task.sleep(for: .milliseconds(80))
      try ensureSafeFocus(in: app)
    }
    try op.tick("appending")
    op.typed = true
    try await ComputerEvent.unicode(text, pid: app.processIdentifier)
    if submit {
      try await Task.sleep(for: .milliseconds(40))
      try ensureSafeFocus(in: app)
      try await askBeforeReturn(in: app, view: view, op: op)
      try ComputerEvent.shortcut(CGKeyCode(kVK_Return), flags: [], pid: app.processIdentifier)
    }
    try await Task.sleep(for: .milliseconds(120))
    op.steps += 1
    op.navigationSteps.append("type")
  }

  /// Shift and Option only start a new line. With Command or Control, Return often sends too.
  nonisolated static func endsTyping(_ key: (code: CGKeyCode, flags: CGEventFlags)) -> Bool {
    [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(key.code))
      && key.flags.isDisjoint(with: [.maskShift, .maskAlternate])
  }

  /// What a key does in a terminal. ⌘C copies there, and Control-C ends what is running.
  enum ShellKey { case ends, runs }
  nonisolated static func shellKey(_ chord: String) -> ShellKey? {
    let parts = chord.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
    guard let key = parts.last else { return nil }
    let command = !Set(parts.dropLast()).isDisjoint(with: ["command", "cmd"])
    let control = !Set(parts.dropLast()).isDisjoint(with: ["control", "ctrl"])
    // Terminal takes ⌘. for Control-C.
    if command { return [".", "point", "decimal"].contains(key) ? .ends : nil }
    guard control else { return nil }
    if ["c", "d", "z", "\\"].contains(key) { return .ends }
    // These are Return there.
    return ["m", "j", "o"].contains(key) ? .runs : nil
  }

  /// Words that Saga typed are only sent, or run in a terminal, after a yes. A Send button asks too.
  private static func askBeforeReturn(
    in app: NSRunningApplication, view: Viewport, op: Operator
  ) async throws {
    let field = ComputerEvent.typingField(pid: app.processIdentifier)
    guard let word = field.returnActs else { return }
    try await ask(
      ButtonOffer(label: word, role: .button, effect: .act, review: true, shown: translated(kept: word)),
      before: field, in: app, view: view, op: op)
  }

  private static func ask(
    _ offer: ButtonOffer, before field: ComputerEvent.TypingField, in app: NSRunningApplication,
    view: Viewport, op: Operator
  ) async throws {
    let tree = try AXDestinationTree(app: app, view: view)
    try await op.reviewAction(offer, tree: tree) {
      try ensureSafeFocus(in: app)
      try tree.validate()
      // The yes was for this field. A page that moved the cursor meanwhile gets nothing.
      let now = ComputerEvent.typingField(pid: app.processIdentifier).element
      switch (now, field.element) {
      case (let now?, let asked?): guard CFEqual(now, asked) else { throw Stop.changed }
      // Some terminals never say where their cursor is.
      case (nil, nil): guard field.terminal else { throw Stop.changed }
      default: throw Stop.changed
      }
    }
    try op.tick("keyboardAction")
  }

  /// `request`: what the person said. Somebody who asks for exactly these keys isn't asked again.
  static func pressKey(
    _ chord: String, in app: NSRunningApplication, request: String = "", op: Operator
  ) async throws {
    try OwnKeyboard.clear()
    try ensureSafeFocus(in: app)
    let parsed = try parseChord(chord)
    let field = shellKey(chord).map { ($0, ComputerEvent.typingField(pid: app.processIdentifier)) }
    // Somebody who only says “press Return” has already said yes.
    if endsTyping(parsed) || field?.0 == .runs && field?.1.terminal == true, op.typed {
      try await askBeforeReturn(in: app, view: Viewport.read(app), op: op)
    } else if case (.ends, let field)? = field, field.terminal, !KeyIntent.isAsked(chord, in: request) {
      try await ask(
        ButtonOffer(label: chord, role: .button, effect: .select, review: true),
        before: field, in: app, view: Viewport.read(app), op: op)
    }
    try op.tick("keyboardAction")
    try ComputerEvent.shortcut(parsed.code, flags: parsed.flags, pid: app.processIdentifier)
    try await Task.sleep(for: .milliseconds(120))
    op.steps += 1
    op.navigationSteps.append("key")
  }

  static func parsePoint(_ raw: String) throws -> [Int] {
    guard raw.utf8.count <= 32,
      let values = try? JSONDecoder().decode([Int].self, from: Data(raw.utf8)),
      values.count == 2, values.allSatisfy({ (0...1000).contains($0) })
    else { throw Stop.blocked }
    return values
  }

  static func windowPoint(_ normalized: [Int], in bounds: CGRect) throws -> CGPoint {
    guard normalized.count == 2, normalized.allSatisfy({ (0...1000).contains($0) }),
      !bounds.isEmpty, !bounds.isInfinite, bounds.width >= 40, bounds.height >= 40
    else { throw Stop.noTarget }
    let x = bounds.minX + CGFloat(normalized[0]) * bounds.width / 1000
    let y = bounds.minY + CGFloat(normalized[1]) * bounds.height / 1000
    // Keep strictly inside the window rect by 1pt for boundary hits.
    return CGPoint(
      x: min(max(x, bounds.minX + 1), bounds.maxX - 1),
      y: min(max(y, bounds.minY + 1), bounds.maxY - 1))
  }

  /// A place counts in the picture the model saw. That can be the whole screen, and then the click
  /// still has to be in the window in front.
  static func point(_ normalized: [Int], in picture: CGRect?, window: CGRect) throws -> CGPoint {
    guard let picture else { return try windowPoint(normalized, in: window) }
    let point = try windowPoint(normalized, in: picture)
    guard window.contains(point) else { throw Stop.noTarget }
    return point
  }

  private static func inspectHitSafety(
    at point: CGPoint, in app: NSRunningApplication
  ) throws -> (blocked: Bool, highImpactLabel: String?) {
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.25)
    var hit: AXUIElement?
    guard AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &hit) == .success,
      let element = hit
    else { return (false, nil) }
    let containerRoles: Set<String> = [
      kAXWindowRole as String, "AXWebArea", kAXScrollAreaRole as String,
      kAXApplicationRole as String, kAXSplitGroupRole as String, kAXToolbarRole as String,
      kAXListRole as String, kAXTableRole as String,
    ]
    let controlRoles: Set<String> = [
      kAXButtonRole as String, kAXCheckBoxRole as String, kAXRadioButtonRole as String,
      kAXMenuItemRole as String, kAXMenuBarItemRole as String, "AXLink", "AXTab",
      kAXPopUpButtonRole as String, kAXComboBoxRole as String, kAXSliderRole as String,
      kAXTextFieldRole as String, kAXTextAreaRole as String,
    ]
    var current: AXUIElement? = element
    for depth in 0..<4 {
      guard let node = current else { break }
      let role = axValueOf(node, kAXRoleAttribute) as? String ?? ""
      if containerRoles.contains(role) { break }
      let subrole = axValueOf(node, kAXSubroleAttribute) as? String ?? ""
      if subrole == kAXSecureTextFieldSubrole { throw Stop.sensitive }
      // Check interactive controls at any depth, and the directly-hit leaf (depth == 0)
      // when its label is concise; never treat a layout AXGroup's concatenated subtree
      // description as the clicked button's own label.
      let inspectLabels = controlRoles.contains(role) || (depth == 0 && role != kAXGroupRole as String)
      if inspectLabels {
        for attr in [kAXTitleAttribute, kAXDescriptionAttribute] {
          if let text = axValueOf(node, attr) as? String, !text.isEmpty, text.utf16.count <= 96 {
            let risk = NavigationPolicy.hitRisk(text)
            if risk == .blocked { return (true, nil) }
            if risk == .highImpact { return (false, text) }
          }
        }
      }
      if controlRoles.contains(role) { break }
      current = child(node, kAXParentAttribute)
    }
    return (false, nil)
  }

  static func clickAt(
    rawPoint: String, label: String, clicks: Int, right: Bool, confirm: Bool,
    in app: NSRunningApplication, view: Viewport, picture: CGRect? = nil, op: Operator
  ) async throws {
    try ensureSafeFocus(in: app)
    try Sharing.check(app, view)
    let coords = try parsePoint(rawPoint)
    let point = try Self.point(coords, in: picture, window: view.box)
    let tree = try AXDestinationTree(app: app, view: view)
    let inspection = try inspectHitSafety(at: point, in: app)
    if inspection.blocked { throw Stop.blocked }
    let reviewLabel = inspection.highImpactLabel ?? (label.isEmpty ? "this control" : label)
    let needsReview = confirm
      || inspection.highImpactLabel != nil
      || (!label.isEmpty && NavigationPolicy.hitRisk(label) == .highImpact)
    if needsReview {
      let offer = ButtonOffer(
        label: reviewLabel, role: .button, effect: .act, review: true,
        shown: reviewLabel == "this control" ? translated("this control") : nil)
      try await op.reviewAction(offer, tree: tree) {
        try ensureSafeFocus(in: app)
        try tree.validate()
      }
    }
    try op.tick("pointing")
    let box = CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)
    op.pointer.willApproach(box)
    try await op.pointer.move(to: box)
    op.pointer.hide()
    try await Task.sleep(for: .milliseconds(24))
    let event = try ComputerEvent(tree)
    try await event.press(
      point, pointer: op.pointer, secondary: right, double: clicks == 2
    ) { _ in
      try ensureSafeFocus(in: app)
    }
    op.pointer.showVerified(at: box)
    try await op.pointer.clicked()
    try await Task.sleep(for: .milliseconds(140))
    op.steps += 1
    op.navigationSteps.append("clickAt")
  }

  static func dragAt(
    rawStart: String, rawEnd: String, label: String,
    in app: NSRunningApplication, view: Viewport, picture: CGRect? = nil, op: Operator
  ) async throws {
    try ensureSafeFocus(in: app)
    try Sharing.check(app, view)
    let start = try point(try parsePoint(rawStart), in: picture, window: view.box)
    let end = try point(try parsePoint(rawEnd), in: picture, window: view.box)
    let tree = try AXDestinationTree(app: app, view: view)
    if try inspectHitSafety(at: start, in: app).blocked { throw Stop.blocked }
    if try inspectHitSafety(at: end, in: app).blocked { throw Stop.blocked }
    try op.tick("mouseAction")
    let startBox = CGRect(x: start.x - 6, y: start.y - 6, width: 12, height: 12)
    let dragArea = CGRect(origin: start, size: .zero)
      .union(CGRect(origin: end, size: .zero))
      .insetBy(dx: -32, dy: -32)
    let priorProtected = op.pointer.protectedArea
    op.pointer.protectedArea = dragArea
    defer { op.pointer.protectedArea = priorProtected }
    op.pointer.willApproach(dragArea)
    try await op.pointer.move(to: startBox)
    op.pointer.hide()
    try await Task.sleep(for: .milliseconds(24))
    let event = try ComputerEvent(tree)
    try await event.press(start, dragTo: end, pointer: op.pointer) { _ in
      try ensureSafeFocus(in: app, draggingLeft: true)
    }
    op.pointer.showVerified(at: CGRect(x: end.x - 6, y: end.y - 6, width: 12, height: 12))
    try await op.pointer.clicked()
    try await Task.sleep(for: .milliseconds(140))
    op.steps += 1
    op.navigationSteps.append("dragAt")
  }
}

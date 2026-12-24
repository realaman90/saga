import AppKit

// One window, one page, fresh offers after each press. The app can
// present a confirmation dialog only after the matching clear action.
@MainActor final class ButtonSession {
  let tree: AXDestinationTree
  private let page: WebPage?
  private let surface: WindowSurface
  private let request: String
  private let originalSelection: AXUIElement?
  private var current: ButtonMap
  private var turn: Int
  private var pendingClear: (drawing: DrawingSurface, sample: DrawingSample)?
  private var initialDrawing: (drawing: DrawingSurface, sample: DrawingSample)?
  private var finished = false
  private var clearApproved = false

  init(app: NSRunningApplication, view: Viewport, request: String, turn: Int) throws {
    let tree = try AXDestinationTree(app: app, view: view)
    try tree.validate()
    guard
      let surface = WindowSurface.visible(
        pid: app.processIdentifier, bounds: view.box, window: view.window)
    else { throw Stop.changed }
    let page = try WebPage.read(app, in: view)
    if page == nil && BrowserTarget.installed.contains(where: { $0.matches(app) }) {
      throw Stop.pageControls
    }
    let map = try ButtonMap(
      tree: tree, page: page, request: request, originalSelection: nil,
      first: true, allowDialog: false)
    self.tree = tree
    self.surface = surface
    self.page = page
    self.request = request
    originalSelection = map.drawing?.selection
    current = map
    self.turn = turn
  }

  func validate() throws {
    try tree.validate()
    guard
      WindowSurface.visible(
        pid: tree.app.processIdentifier, bounds: tree.bounds, window: tree.window) == surface
    else { throw Stop.changed }
    try page?.verify(tree.app, tree.view)
  }

  private func scan(allowDialog: Bool = false) throws -> ButtonMap {
    try validate()
    let tools = (pendingClear?.drawing ?? current.drawing)?.palette ?? []
    return try ButtonMap(
      tree: tree, page: page, request: request, originalSelection: originalSelection,
      first: false, allowDialog: allowDialog,
      paletteLayout: Dictionary(uniqueKeysWithValues: tools.map { ($0.name, $0.box) }))
  }

  private func id(_ index: Int) -> String { "button-\(turn)-\(index+1)" }

  var hasDrawing: Bool { current.drawing != nil }
  var hasModal: Bool { current.modal }

  func fieldBox(matching label: String) -> CGRect? {
    let wanted = normalized(label)
    guard !wanted.isEmpty else { return nil }
    // Only a text field. The caller clicks this box, so "type hello in Send"
    // must never reach a button.
    let fields = current.buttons.filter { $0.offer.role == .field }
    let matches = fields.filter { normalized($0.offer.label) == wanted }
    if matches.count == 1 { return matches[0].box }
    // Something else has exactly this name, so a similar field was not meant.
    guard !current.buttons.contains(where: { normalized($0.offer.label) == wanted }) else { return nil }
    let partial = fields.filter { normalized($0.offer.label).contains(wanted) }
    return partial.count == 1 ? partial[0].box : nil
  }

  // The actual AX objects remain local. The optional helper map uses only
  // the rectangles belonging to the current one-turn IDs.
  var controlBoxes: [String: CGRect] {
    guard !finished else { return [:] }
    return Dictionary(uniqueKeysWithValues: current.buttons.enumerated().map {
      (id($0.offset), $0.element.box)
    })
  }

  func validateOffers() throws {
    let latest = try scan(allowDialog: pendingClear != nil)
    for bound in current.buttons { _ = try resolve(bound, in: latest) }
    try validate()
  }

  var wire: [[String: Any]] {
    if finished { return [] }
    return current.buttons.enumerated().map { $0.element.offer.wire(id($0.offset)) }
  }

  func payload() -> Payload {
    var result: Payload = [
      "turn": turn, "controls": [String](), "buttons": wire, "result": "observed",
    ]
    if current.modal { result["modal"] = true }
    return result
  }

  private func sample(_ drawing: DrawingSurface, _ op: Operator) async throws -> DrawingSample {
    try validate()
    let frame = try await op.eyes.isolated(tree.app, view: tree.view)
    try validate()
    return try DrawingSample(frame: frame, region: drawing.region)
  }

  private func resolve(_ bound: BoundButton, in map: ButtonMap) throws -> BoundButton {
    let found: BoundButton
    if let exact = map.buttons.first(where: bound.matches) {
      found = exact
    } else {
      // Modern web/Electron apps frequently recreate AX nodes during re-render.
      // Fall back to a unique button with the same offer within 24pt of the original box.
      let nearby = map.buttons.filter { candidate in
        candidate.offer == bound.offer
          && hypot(candidate.box.midX - bound.box.midX, candidate.box.midY - bound.box.midY) <= 24
      }
      guard nearby.count == 1, let candidate = nearby.first else { throw Stop.changed }
      found = candidate
    }
    guard map.dialog == current.dialog else { throw Stop.changed }
    if let canvas = current.drawing {
      guard let latest = map.drawing, canvas.sameObjects(latest) else { throw Stop.changed }
    }
    return found
  }

  private func pressOnce(_ bound: BoundButton, op: Operator) async throws {
    try op.tick("pointing")
    let window = try DraftStroke(app: tree.app, box: tree.bounds, window: tree.window)
    let probe = DraftTool(
      element: bound.element, box: bound.box, selected: false, name: bound.offer.label)
    var point = probe.probePoint(0)
    if page != nil {
      try validate()
      // Move Saga's own bar before testing coverage. Doing this only when
      // the pointer animates is too late for the first hit check.
      op.pointer.willApproach(bound.box)
      try await Task.sleep(for: .milliseconds(32))
      try validate()
      guard window.owns(point, overlay: op.pointer.overlayNumber) else { throw Stop.coveredTarget }
      _ = try? tree.hitTest(bound.box)
    }
    try await op.pointer.move(to: bound.box)
    try op.tick("checking")
    if page != nil {
      // A renderer can cache the old hit at one location. Probe only the
      // same bound element's interior. Coordinates are never clicked.
      for (i, delay) in DraftTool.delays.enumerated() {
        if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
        point = probe.probePoint(i)
        let result = try await op.pointer.clearForProbe {
          try validate()
          guard window.owns(point, overlay: op.pointer.overlayNumber) else {
            throw Stop.coveredTarget
          }
          return probe.proof(at: point, in: tree.app)
        }
        if result == .exact { break }
        if result == .covered { throw Stop.coveredTarget }
      }
    }
    var needsMouseFallback = false
    try await op.pointer.clearForProbe {
      let fresh = try resolve(bound, in: scan(allowDialog: pendingClear != nil))
      let hit = try tree.hitTest(fresh.box, at: point)
      guard containsHit(fresh.element, hit: hit),
        probe.proof(at: point, in: tree.app) == .exact
      else { throw Stop.coveredTarget }
      try validate()
      try ActionGuard.inputReady()
      guard window.owns(point, overlay: op.pointer.overlayNumber) else { throw Stop.coveredTarget }
      op.buttonPresses.sent += 1
      if fresh.offer.role == .field {
        needsMouseFallback = true
      } else {
        do {
          try tree.press(fresh.element)
          AXTreeCache.shared.invalidate(pid: tree.app.processIdentifier)
        } catch {
          needsMouseFallback = true
        }
      }
    }
    if needsMouseFallback {
      let event = try ComputerEvent(tree)
      let clickPoint = CGPoint(x: bound.box.midX, y: bound.box.midY)
      op.pointer.hide()
      try await Task.sleep(for: .milliseconds(24))
      try await event.press(clickPoint, pointer: op.pointer) { _ in
        try validate()
      }
    }
    try await op.pointer.clicked()
    try op.tick("verifying")
  }

  private func staticTextSnapshot() -> [String] {
    var out = [String]()
    var visited = 0
    func walk(_ el: AXUIElement, _ depth: Int) {
      guard depth <= 12, visited < 120, out.count < 16 else { return }
      visited += 1
      let role = axValueOf(el, kAXRoleAttribute) as? String ?? ""
      if role == kAXStaticTextRole {
        if let val = axValueOf(el, kAXValueAttribute) as? String, !val.isEmpty {
          out.append(val)
        }
        return
      }
      if let kids = axValueOf(el, kAXChildrenAttribute) as? [AXUIElement] {
        for k in kids { walk(k, depth + 1) }
      }
    }
    walk(tree.window, 0)
    return out
  }

  // Check a disclosure's own expanded state, new choices, modal/focus changes,
  // visible display text updates, or confirmed action completion.
  // "acted" alone means the press was delivered. `seen` says whether anything
  // in the window visibly answered it.
  private func navigation(_ bound: BoundButton) async throws
    -> (effect: String, map: ButtonMap, seen: Bool)
  {
    let root = AXUIElementCreateApplication(tree.app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.2)
    let beforeTitle = axValueOf(tree.window, kAXTitleAttribute) as? String
    let beforeFocus = child(root, kAXFocusedUIElementAttribute)
    let beforeValue = (axValueOf(bound.element, kAXValueAttribute) as? NSNumber)?.intValue
    let isAct = bound.offer.effect == .act
    let beforeTexts = isAct ? staticTextSnapshot() : []
    let selecting = bound.offer.effect == .select
    var last: [String]?
    var latestMap: ButtonMap?
    for attempt in 0..<12 {
      try await Task.sleep(for: .milliseconds(100))
      let latest = try scan()
      latestMap = latest
      let el = bound.element
      let active =
        ActionGuard.owns(el, tree.app.processIdentifier)
        && child(el, kAXWindowAttribute).map { CFEqual($0, tree.window) } == true
        && rect(el) == bound.box
      let expanded = active && axValueOf(el, kAXExpandedAttribute) as? Bool == true
      let selected =
        active
        && (axValueOf(el, kAXSelectedAttribute) as? Bool == true
          || (axValueOf(el, kAXValueAttribute) as? NSNumber)?.boolValue == true)
      let valueChanged = active && beforeValue != nil
        && (axValueOf(el, kAXValueAttribute) as? NSNumber)?.intValue != beforeValue
      let titleChanged = beforeTitle != (axValueOf(tree.window, kAXTitleAttribute) as? String)
      let focusNow = child(root, kAXFocusedUIElementAttribute)
      let focusChanged = (beforeFocus == nil) != (focusNow == nil)
        || (beforeFocus != nil && focusNow != nil && !CFEqual(beforeFocus!, focusNow!))
      let modalChanged = latest.modal != current.modal
      let revealed = latest.buttons.filter { button in
        !current.buttons.contains { $0.offer == button.offer }
      }.map { $0.offer.label }.sorted()
      if isAct {
        let textChanged = staticTextSnapshot() != beforeTexts
        let changed =
          modalChanged || titleChanged || focusChanged || valueChanged || textChanged
          || !revealed.isEmpty
        if changed {
          if last == revealed { return ("acted", latest, true) }
          last = revealed
          continue
        }
        // An ordinary Tier 0/1/2 action (Save, Apply, Close modal, Link, Field click)
        // may complete cleanly without changing the visible button inventory.
        if attempt >= 5 { return ("acted", latest, false) }
        continue
      }
      guard selecting ? selected : expanded || modalChanged || !revealed.isEmpty else {
        last = nil
        continue
      }
      if last == revealed { return (selecting ? "selected" : "revealed", latest, true) }
      last = revealed
    }
    if isAct, let latestMap { return ("acted", latestMap, false) }
    throw Stop.unconfirmed
  }

  private func edit(
    _ bound: BoundButton, drawing: DrawingSurface, before: DrawingSample,
    op: Operator
  ) async throws -> (String, ButtonMap) {
    let removing = bound.offer.effect == .remove
    var last: DrawingSample?
    var dialog: BoundButton?
    for _ in 0..<10 {
      try await Task.sleep(for: .milliseconds(135))
      let next = try scan(allowDialog: bound.offer.effect == .clear)
      if next.dialog, let confirm = next.buttons.first {
        guard bound.offer.effect == .clear else { throw Stop.changed }
        if let dialog, confirm.matches(dialog) {
          pendingClear = (drawing, before)
          return ("dialog", next)
        }
        dialog = confirm
        continue
      }
      guard dialog == nil, let after = next.drawing,
        removing ? drawing.matches(after) : drawing.matchesAfterClear(after)
      else {
        throw Stop.changed
      }
      let frame = try await sample(after, op)
      let proven: Bool
      if removing {
        proven =
          drawing.removedSelection(in: after)
          && NavigationEffect.visiblyChanged(before.pixels, frame.pixels)
      } else {
        proven = (after.items?.isEmpty ?? true) && before.cleared(to: frame)
      }
      guard proven else {
        last = nil
        continue
      }
      if let last, last.unchanged(frame) {
        finished = true
        pendingClear = nil
        initialDrawing = nil
        return (removing ? "removed" : "cleared", next)
      }
      last = frame
    }
    throw Stop.editUnverified
  }

  func press(_ target: String, confirm: Bool, turn nextTurn: Int, op: Operator) async throws
    -> Payload
  {
    op.buttonPresses.requested += 1
    guard !finished, nextTurn == turn + 1,
      let index = current.buttons.indices.first(where: { id($0) == target })
    else { throw Stop.changed }
    let bound = current.buttons[index]
    let offer = bound.offer
    guard (pendingClear != nil) == (offer.effect == .confirmClear) else { throw Stop.changed }
    try validate()
    _ = try resolve(bound, in: scan(allowDialog: pendingClear != nil))
    var approved = pendingClear != nil && clearApproved
    let mutating = [.clear, .remove, .confirmClear].contains(offer.effect)
    // Keep an unoccluded baseline from before a menu opens. A menu
    // disappearing on its own must never count as a cleared drawing.
    var preview: DrawingSample?
    if let drawing = current.drawing, pendingClear == nil {
      if mutating || (offer.effect == .reveal && initialDrawing == nil) {
        let captured = try await sample(drawing, op)
        if initialDrawing == nil { initialDrawing = (drawing, captured) }
        preview = captured
      }
    }
    if !approved && (offer.review || confirm) {
      try await op.reviewAction(offer, tree: tree) { try self.validate() }
      approved = true
    }
    // Ordinary edits need no extra prompt. A dialog with a newly
    // observed risk can escalate a previously ordinary clear.
    if offer.effect == .clear { clearApproved = approved }
    if mutating, pendingClear == nil {
      guard let drawing = current.drawing, let preview, let initialDrawing,
        initialDrawing.drawing.sameObjects(drawing),
        try preview.unchanged(await sample(drawing, op))
      else { throw Stop.changed }
    }
    if offer.effect == .confirmClear {
      guard let pendingClear, current.dialog else { throw Stop.changed }
      if let drawing = current.drawing, !pendingClear.drawing.sameObjects(drawing) {
        throw Stop.changed
      }
    }
    try await pressOnce(bound, op: op)
    let change: (String, ButtonMap)
    var seen = false
    if mutating {
      guard let baseline = pendingClear ?? initialDrawing else { throw Stop.unconfirmed }
      change = try await edit(bound, drawing: baseline.drawing, before: baseline.sample, op: op)
    } else {
      let result = try await navigation(bound)
      change = (result.effect, result.map)
      seen = result.seen
    }
    try validate()
    current = change.1
    turn = nextTurn
    op.steps += 1
    op.buttonPresses.verified += 1
    op.navigationSteps.append("press")
    op.pointer.showVerified(at: bound.box)
    if seen { op.didPress?(offer.label, bound.box) }
    var receipt: Payload = ["id": target, "effect": change.0, "approved": approved]
    if seen { receipt["seen"] = true }
    var result: Payload = [
      "turn": turn, "result": "changed", "controls": [String](), "buttons": wire,
      "pressed": receipt,
    ]
    if current.modal { result["modal"] = true }
    return result
  }
}

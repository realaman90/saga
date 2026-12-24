import AppKit
import ApplicationServices

// The planner's zoom inspection may reveal a control's choices. Never
// send a click at a guessed pixel or forward web content to either model.
@MainActor enum ZoomControl {
  static func menuGroup(
    _ item: ViewMap.Button, disclosure: ViewMap.Disclosure,
    in map: ViewMap
  ) throws -> AXUIElement? {
    guard item.menu else { return nil }
    let tree = map.binding.tree
    var node: AXUIElement? = item.parent
    for _ in 0..<7 {
      guard let view = node, !tree.same(view, map.binding.root), try tree.inWindow(view),
        try tree.url(view) == nil
      else { return nil }
      let role = try tree.kind(view).role
      guard [kAXGroupRole, kAXMenuRole, "AXGenericContainer"].contains(role) else { return nil }
      if let area = rect(view), area.contains(item.box),
        adjacent(area, to: disclosure.meter.box),
        ZoomDirection.disclosure(try tree.names(view)) == disclosure.meter.value
      {
        return view
      }
      node = child(view, kAXParentAttribute)
    }
    return nil
  }

  static func adjacent(_ menu: CGRect, to trigger: CGRect) -> Bool {
    !menu.isEmpty && !trigger.isEmpty && menu.insetBy(dx: -32, dy: -32).intersects(trigger)
  }

  // A canvas can be wrapped in a full-size group. Never resolve a
  // point through a button, second child, dialog, or smaller overlay.
  enum Layer { case wrapper, drawing }
  static func layer(_ kind: DestinationKind, box: CGRect?, region: CGRect, count: Int) -> Layer? {
    guard kind.subrole.isEmpty, box == region, !region.isEmpty else { return nil }
    if kind.role == kAXGroupRole && count == 1 { return .wrapper }
    if [kAXImageRole, "AXCanvas"].contains(kind.role) && count == 0 { return .drawing }
    return nil
  }

  static func backgroundText(_ kind: DestinationKind, bounds: CGRect?, over button: CGRect) -> Bool {
    guard kind.role == kAXStaticTextRole, kind.subrole.isEmpty, let bounds else { return false }
    return bounds.isEmpty || !bounds.intersects(button)
  }

  static func linked(_ map: ViewMap, _ disclosure: ViewMap.Disclosure) throws -> Bool {
    guard map.disclosures.count == 1, let popup = map.disclosures.first,
      popup.same(disclosure), !map.buttons.isEmpty, map.buttons.count <= 2,
      Set(map.buttons.map(\.direction)).count == map.buttons.count
    else { return false }
    var group: AXUIElement?
    for button in map.buttons {
      guard let current = try menuGroup(button, disclosure: popup, in: map),
        group.map({ CFEqual($0, current) }) != false
      else { return false }
      group = current
    }
    return true
  }

  // Some browser renderers answer a point query with their full-size
  // drawing surface even when the visible menu is a separate AX subtree.
  // This exception is only for a named zoom disclosure or a choice we just
  // verified belongs to it. Only the original AX element receives AXPress.
  private static func background(
    _ hit: AXUIElement, in binding: ViewBinding, except button: CGRect
  ) throws -> Bool {
    let tree = binding.tree
    guard binding.document != nil else { return false }
    var current = hit
    var found = false
    for _ in 0..<4 {
      guard try tree.inWindow(current), try tree.url(current) == nil,
        try tree.names(current).isEmpty,
        axValueOf(current, kAXModalAttribute) as? Bool != true,
        axValueOf(current, "AXHidden") as? Bool != true,
        axValueOf(current, "AXVisible") as? Bool != false
      else { return false }
      let children = try tree.children(current, remaining: 1)
      guard let role = try layer(
        tree.kind(current), box: rect(current), region: binding.region, count: children.count)
      else { return false }
      if role == .drawing {
        found = true
        break
      }
      guard let next = children.first, let parent = child(next, kAXParentAttribute),
        tree.same(parent, current) else { return false }
      // Some web surfaces expose only a text alternative. Require the
      // same surface away from the button and no actionable child at it.
      if try backgroundText(tree.kind(next), bounds: rect(next), over: button),
        try tree.url(next) == nil, try tree.inWindow(next),
        try tree.children(next, remaining: 0).isEmpty
      {
        let area = binding.region
        let center = CGPoint(x: area.midX, y: area.midY)
        guard !button.contains(center),
          tree.same(hit, try tree.hitTest(area, at: center))
        else { return false }
        found = true
        break
      }
      current = next
    }
    guard found else { return false }
    var parent = child(hit, kAXParentAttribute)
    for _ in 0..<18 {
      guard let node = parent else { return false }
      if tree.same(node, binding.root) { return true }
      guard
        [kAXGroupRole, "AXGenericContainer", kAXScrollAreaRole].contains(try tree.kind(node).role),
        try tree.url(node) == nil, try tree.inWindow(node)
      else { return false }
      parent = child(node, kAXParentAttribute)
    }
    return false
  }

  static func press(
    _ element: AXUIElement, box: CGRect, in binding: ViewBinding, op: Operator,
    menu: Bool, recheck: (ViewMap) throws -> Bool
  ) async throws {
    let probe = DraftTool(element: element, box: box, selected: false, name: "zoom")
    let cover = try DraftStroke(app: binding.app, box: binding.tree.bounds)
    _ = try? binding.tree.hitTest(box)
    try op.tick("pointing")
    try await op.pointer.move(to: box)
    for (i, delay) in DraftTool.delays.enumerated() {
      if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
      let point = probe.probePoint(i)
      let done = try await op.pointer.clearForProbe {
        try binding.validate()
        guard cover.owns(point, overlay: op.pointer.overlayNumber) else { throw Stop.coveredTarget }
        let proof = probe.proof(at: point, in: binding.app)
        if proof == .covered { throw Stop.coveredTarget }
        let exact = proof == .exact
        let retry = menu && proof == .different && i >= 2
        guard exact || retry else { return false }
        let hit = try binding.tree.hitTest(box, at: point)
        if exact {
          guard containsHit(element, hit: hit) else { return false }
        } else {
          guard try background(hit, in: binding, except: box) else { return false }
        }
        guard !op.newerSpeech, try recheck(ViewMap(binding)) else { throw Stop.changed }
        let fresh = try binding.tree.hitTest(box, at: point)
        guard binding.tree.same(fresh, hit), cover.owns(point, overlay: op.pointer.overlayNumber)
        else { throw Stop.coveredTarget }
        try binding.validate()
        try ActionGuard.inputReady()
        op.buttonPresses.sent += 1
        try binding.tree.press(element)
        return true
      }
      if done {
        try await op.pointer.clicked()
        return
      }
    }
    throw Stop.coveredTarget
  }

  static func reveal(
    _ popup: ViewMap.Disclosure, in binding: ViewBinding, op: Operator
  ) async throws -> ViewMap {
    guard popup.enabled else { throw Stop.zoomControl }
    op.buttonPresses.requested += 1
    try await press(popup.element, box: popup.meter.box, in: binding, op: op, menu: true) { fresh in
      fresh.buttons.isEmpty && fresh.disclosures.count == 1 && fresh.disclosures[0].same(popup)
        && axValueOf(popup.element, kAXExpandedAttribute) as? Bool != true
    }
    try op.tick("verifying")
    var last: [ViewMap.Button]?
    for _ in 0..<9 {
      try await Task.sleep(for: .milliseconds(110))
      let latest = try ViewMap(binding)
      if try linked(latest, popup) {
        if let last, last.count == latest.buttons.count,
          zip(last, latest.buttons).allSatisfy({ $0.same($1) })
        {
          op.buttonPresses.verified += 1
          return latest
        }
        last = latest.buttons
      } else {
        last = nil
      }
    }
    throw Stop.zoomControl
  }
}

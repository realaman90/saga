import AppKit
import ApplicationServices

// Resolve a few visible points upward instead of enumerating every item in
// a potentially huge document. No descendant text, labels or URLs are sent.
@MainActor struct ScrollPane {
  let node: AXUIElement
  let ancestors: [AXUIElement]
  let role: String
  let box: CGRect
  let point: CGPoint
  let document: URL?
  let kind: String
  var hits = 1

  static func permits(_ role: String, _ subrole: String) -> Bool {
    ![
      kAXSheetRole, kAXMenuRole, kAXMenuItemRole, kAXSliderRole, kAXScrollBarRole,
      kAXIncrementorRole, kAXComboBoxRole, kAXPopUpButtonRole, kAXTextFieldRole,
      kAXToolbarRole, "AXColorWell", "AXValueIndicator", "AXMenuBar",
    ].contains(role)
      && ![kAXSecureTextFieldSubrole, kAXDialogSubrole, "AXSystemDialog"].contains(subrole)
  }

  static func locate(_ point: CGPoint, in tree: AXDestinationTree) throws -> Self? {
    let spot = CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2)
    var current = try tree.hitTest(spot)
    var chain = [AXUIElement]()
    var roles = [String]()
    var candidate: Int?
    var fallback: Int?
    var kind = "pane"
    for _ in 0..<32 {
      try Task.checkCancellation()
      if tree.same(current, tree.window) { break }
      let info = try tree.kind(current)
      let role = info.role
      guard permits(role, info.subrole),
        axValueOf(current, "AXHidden") as? Bool != true,
        axValueOf(current, "AXVisible") as? Bool != false,
        axValueOf(current, kAXEnabledAttribute) as? Bool != false,
        !chain.contains(where: { tree.same($0, current) }),
        let parent = child(current, kAXParentAttribute)
      else { return nil }
      if candidate == nil {
        if role == "AXTable" { kind = "table" }
        if role == "AXList" || role == "AXOutline" { kind = "list" }
        if ["AXWebArea", "AXDocument"].contains(role), kind == "pane" { kind = "document" }
        if role == kAXScrollAreaRole || role == "AXWebArea" {
          candidate = chain.count
        } else if ["AXList", "AXOutline", "AXTable", "AXDocument", kAXTextAreaRole].contains(role) {
          fallback = chain.count
        } else if fallback == nil, role == kAXGroupRole, let box = rect(current),
          box.width >= tree.bounds.width * 0.6, box.height >= tree.bounds.height * 0.5
        {
          fallback = chain.count
        }
      }
      chain.append(current)
      roles.append(role)
      current = parent
    }
    guard tree.same(current, tree.window), let index = candidate ?? fallback else { return nil }
    let item = chain[index]
    guard let window = child(item, kAXWindowAttribute), tree.same(window, tree.window),
      let frame = rect(item)
    else { return nil }
    let box = frame.intersection(tree.bounds)
    guard box.width >= 90, box.height >= 72, box.insetBy(dx: 4, dy: 4).contains(point)
    else { return nil }
    let document = chain[index...].first {
      axValueOf($0, kAXRoleAttribute) as? String == "AXWebArea"
    }
    .flatMap { axValueOf($0, kAXURLAttribute) as? URL }
    return Self(
      node: item, ancestors: Array(chain[index...]), role: roles[index], box: box,
      point: point, document: document, kind: kind)
  }

  func same(_ other: Self) -> Bool {
    role == other.role && box == other.box && document == other.document
      && ancestors.count == other.ancestors.count
      && zip(ancestors, other.ancestors).allSatisfy { CFEqual($0, $1) }
  }

  // Scrollbar presence, writability and range are independent. Overlay
  // scrollers and embedded web views can expose none of these.
  func bar(in tree: AXDestinationTree) throws -> (AXUIElement, SliderRange)? {
    guard let bar = child(node, kAXVerticalScrollBarAttribute) else { return nil }
    guard ActionGuard.owns(bar, tree.app.processIdentifier),
      let source = child(bar, kAXWindowAttribute), tree.same(source, tree.window),
      axValueOf(bar, kAXRoleAttribute) as? String == kAXScrollBarRole,
      axValueOf(bar, kAXOrientationAttribute) as? String != kAXHorizontalOrientationValue
    else { throw Stop.changed }
    guard let low = axValueOf(bar, kAXMinValueAttribute) as? Double,
      let high = axValueOf(bar, kAXMaxValueAttribute) as? Double,
      let value = axValueOf(bar, kAXValueAttribute) as? Double,
      let range = SliderRange(low, high, value)
    else { return nil }
    return (bar, range)
  }

  // Some native scroll views have no bar, yet expose their full content
  // as a taller child. Track that document locally by identity and frame.
  func content(in tree: AXDestinationTree) throws -> AXUIElement? {
    guard role == kAXScrollAreaRole,
      let children = try? tree.children(node, remaining: 24)
    else { return nil }
    let documents = children.filter { item in
      guard ActionGuard.owns(item, tree.app.processIdentifier),
        let parent = child(item, kAXParentAttribute), tree.same(parent, node),
        let source = child(item, kAXWindowAttribute), tree.same(source, tree.window),
        let role = axValueOf(item, kAXRoleAttribute) as? String,
        [
          kAXGroupRole, kAXTextAreaRole, "AXDocument", "AXWebArea", "AXTable", "AXOutline",
          "AXList", "AXImage",
        ].contains(role),
        axValueOf(item, kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
        axValueOf(item, "AXHidden") as? Bool != true,
        let frame = rect(item)
      else { return false }
      return ScrollMotion.isDocument(frame, in: box)
    }
    return documents.count == 1 ? documents.first : nil
  }
}

@MainActor struct ScrollMap {
  let tree: AXDestinationTree
  let event: ComputerEvent
  let layout: ScrollLayout
  let panes: [ScrollPane]

  var wire: [[String: String]] {
    panes.enumerated().map { index, pane in
      ["id": layout.id(index), "kind": pane.kind, "position": layout.position(pane.box)]
    }
  }

  init(app: NSRunningApplication, view: Viewport) throws {
    let tree = try AXDestinationTree(app: app, view: view)
    try tree.validate()
    try ActionGuard.noModal(view.window)
    let event = try ComputerEvent(tree)
    let box = view.box
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    var found = [ScrollPane]()
    for x: CGFloat in [0.50, 0.74, 0.26, 0.88, 0.12] {
      for y: CGFloat in [0.55, 0.36, 0.76] {
        try Task.checkCancellation()
        guard .now < deadline else { throw Stop.scrollArea }
        let p = CGPoint(x: box.minX + x * box.width, y: box.minY + y * box.height)
        do {
          guard let pane = try ScrollPane.locate(p, in: tree) else { continue }
          if let i = found.firstIndex(where: { tree.same($0.node, pane.node) }) {
            guard found[i].same(pane) else { throw Stop.changed }
            found[i].hits += 1
          } else {
            found.append(pane)
          }
        } catch Stop.coveredTarget { continue }
      }
    }
    // A custom-drawn pane without a scroll role must occupy a substantial
    // part of this window. Never treat a single incidental hit as a target.
    let specific = found.filter { $0.role != kAXGroupRole }
    let panes = specific.isEmpty ? found.filter { $0.hits >= 4 } : specific
    guard panes.count <= 8 else { throw Stop.scrollAmbiguous }
    self.tree = tree
    self.event = event
    self.panes = panes
    layout = ScrollLayout(window: box, boxes: panes.map(\.box))
    try validate()
  }

  func validate(_ pane: ScrollPane? = nil) throws {
    try tree.validate()
    try ActionGuard.noModal(tree.window)
    guard
      WindowSurface.visible(
        pid: event.pid, bounds: event.bounds, window: tree.window)?.number == event.number
    else { throw Stop.changed }
    guard let pane else { return }
    guard ActionGuard.owns(pane.node, event.pid),
      let source = child(pane.node, kAXWindowAttribute), tree.same(source, tree.window),
      rect(pane.node)?.intersection(tree.bounds) == pane.box,
      axValueOf(pane.node, "AXHidden") as? Bool != true,
      axValueOf(pane.node, "AXVisible") as? Bool != false,
      axValueOf(pane.node, kAXEnabledAttribute) as? Bool != false
    else { throw Stop.changed }
    for (element, expected) in zip(pane.ancestors, pane.ancestors.dropFirst() + [tree.window]) {
      guard ActionGuard.owns(element, event.pid), let parent = child(element, kAXParentAttribute),
        tree.same(parent, expected)
      else { throw Stop.changed }
      if axValueOf(element, kAXRoleAttribute) as? String == "AXWebArea",
        axValueOf(element, kAXURLAttribute) as? URL != pane.document
      {
        throw Stop.changed
      }
    }
  }
}

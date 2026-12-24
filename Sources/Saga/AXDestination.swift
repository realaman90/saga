import AppKit
import ApplicationServices

// The live adapter is bound to the exact foreground process and window.
// AX references, ancestry, URLs and geometry never enter a model request.
@MainActor struct AXDestinationTree: DestinationTree {
  let app: NSRunningApplication
  let view: Viewport
  let appURL: URL
  var window: AXUIElement { view.window }
  var bounds: CGRect { view.box }

  init(app: NSRunningApplication, view: Viewport) throws {
    guard let bundle = app.bundleURL else { throw Stop.focus }
    self.app = app
    self.view = view
    self.appURL = bundle
  }

  func validate() throws {
    try Task.checkCancellation()
    guard !app.isTerminated, !app.isHidden, app.bundleURL == appURL else { throw Stop.focus }
    let current = try Viewport.read(app)
    guard same(current.window, window), current.box == bounds else { throw Stop.changed }
    try Sharing.check(app, current)
  }

  func same(_ a: AXUIElement, _ b: AXUIElement) -> Bool { CFEqual(a, b) }

  private func owner(_ node: AXUIElement) throws {
    var pid: pid_t = 0
    guard AXUIElementGetPid(node, &pid) == .success, pid == app.processIdentifier else {
      throw Stop.changed
    }
  }

  // An unsupported attribute may be absent. A timed-out or stale element
  // cannot establish uniqueness, visibility, or a successful selection.
  private func value(_ node: AXUIElement, _ key: String) throws -> CFTypeRef? {
    var raw: CFTypeRef?
    switch AXUIElementCopyAttributeValue(node, key as CFString, &raw) {
    case .success: return raw
    case .attributeUnsupported, .noValue: return nil
    default: throw Stop.changed
    }
  }

  func kind(_ node: AXUIElement) throws -> DestinationKind {
    try owner(node)
    guard let role = try value(node, kAXRoleAttribute) as? String else { throw Stop.changed }
    return DestinationKind(role, try value(node, kAXSubroleAttribute) as? String ?? "")
  }

  func children(_ node: AXUIElement, remaining: Int) throws -> [AXUIElement] {
    var count = 0
    switch AXUIElementGetAttributeValueCount(node, kAXChildrenAttribute as CFString, &count) {
    case .attributeUnsupported, .noValue: return []
    case .success: break
    default: throw Stop.changed
    }
    guard count <= remaining else { throw Stop.noTarget }
    guard count > 0 else { return [] }
    var array: CFArray?
    guard
      AXUIElementCopyAttributeValues(node, kAXChildrenAttribute as CFString, 0, count, &array)
        == .success,
      let children = array as? [AXUIElement], children.count == count
    else { throw Stop.changed }
    return children
  }

  func names(_ node: AXUIElement) throws -> [String] {
    var keys = [kAXTitleAttribute, kAXDescriptionAttribute]
    if try value(node, kAXRoleAttribute) as? String == kAXStaticTextRole {
      keys.append(kAXValueAttribute)
    }
    return try keys.compactMap { key in
      guard let string = try value(node, key) as? String else { return nil }
      let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
  }

  func url(_ node: AXUIElement) throws -> URL? {
    guard let raw = try value(node, kAXURLAttribute) else { return nil }
    guard let url = raw as? URL else { throw Stop.changed }
    return url
  }

  // A window can list system decorations whose AXWindow is absent or
  // belongs to a different surface. They aren't controls of this window.
  // An AX failure still aborts the scan, as does a stale parent on a target.
  func inWindow(_ node: AXUIElement) throws -> Bool {
    try owner(node)
    return try Self.belongs(value(node, kAXWindowAttribute), to: window)
  }

  static func belongs(_ source: CFTypeRef?, to window: AXUIElement) throws -> Bool {
    guard let source else { return false }
    guard CFGetTypeID(source) == AXUIElementGetTypeID() else { throw Stop.changed }
    return CFEqual(source, window)
  }

  func state(_ node: AXUIElement, parent: AXUIElement) throws -> DestinationState {
    try owner(node)
    guard let direct = child(node, kAXParentAttribute), same(direct, parent),
      let source = child(node, kAXWindowAttribute), same(source, window)
    else { throw Stop.changed }
    let enabled = try value(node, kAXEnabledAttribute) as? Bool
    let hidden =
      try value(node, "AXHidden") as? Bool == true || value(node, "AXVisible") as? Bool == false
    var names: CFArray?
    let canPress =
      AXUIElementCopyActionNames(node, &names) == .success
      && (names as? [String])?.contains(kAXPressAction) == true
    // AXFocused and AXVisited are not selection. Some navigation items use
    // the accessibility "current" state or the parent's selection instead.
    var selected = try value(node, kAXSelectedAttribute) as? Bool
    if selected == nil, let current = try value(node, "AXARIACurrent") {
      if let flag = current as? Bool { selected = flag }
      if let code = current as? String {
        switch code.lowercased() {
        case "page", "true", "location": selected = true
        case "false": selected = false
        default: break
        }
      }
    }
    if selected == nil, canPress, try kind(parent).collection {
      for key in [kAXSelectedRowsAttribute, kAXSelectedChildrenAttribute] {
        if let items = try value(parent, key) as? [AXUIElement] {
          guard items.count <= 1 else { throw Stop.noTarget }
          selected = items.first.map { same(node, $0) } ?? false
          break
        }
      }
    }
    return DestinationState(
      box: rect(node), enabled: enabled, hidden: hidden, press: canPress, selected: selected)
  }

  func hitTest(_ box: CGRect) throws -> AXUIElement {
    try hitTest(box, at: CGPoint(x: box.midX, y: box.midY))
  }

  func hitTest(_ box: CGRect, at point: CGPoint) throws -> AXUIElement {
    var hit: AXUIElement?
    guard box.contains(point), NSScreen.screens.contains(where: { flip($0.frame).contains(box) }),
      AXUIElementCopyElementAtPosition(
        AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
      let hit, let source = child(hit, kAXWindowAttribute), same(source, window)
    else { throw Stop.coveredTarget }
    try owner(hit)
    return hit
  }

  func press(_ node: AXUIElement) throws {
    try owner(node)
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
      let source = child(node, kAXWindowAttribute), same(source, window),
      try value(node, kAXEnabledAttribute) as? Bool == true
    else { throw Stop.changed }
    try Task.checkCancellation()
    guard AXUIElementPerformAction(node, kAXPressAction as CFString) == .success else {
      throw Stop.uncertain
    }
  }
}

extension DestinationMatch where Item == AXUIElement {
  var control: NavigationControl {
    NavigationControl(
      element: element, box: box, role: .destination, selected: selected, expanded: nil,
      name: label, destination: self)
  }
}

@MainActor struct DestinationReceipt {
  let tree: AXDestinationTree
  let match: DestinationMatch<AXUIElement>

  func validate() throws {
    guard try tree.selection(of: match).selected else { throw Stop.changed }
  }
}

extension Operator {
  func selectDestination(
    _ match: DestinationMatch<AXUIElement>, in tree: AXDestinationTree, request: String
  ) async throws -> DestinationMatch<AXUIElement> {
    try tick("pointing")
    try await pointer.move(to: match.labelBox)
    pointer.hide()
    try await Task.sleep(for: .milliseconds(32))
    try tick("checking")
    let verified = try await tree.activate(match, request: request)
    pointer.showVerified(at: verified.labelBox)
    return verified
  }
}

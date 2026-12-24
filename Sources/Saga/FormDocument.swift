import AppKit
import ApplicationServices

// A control on the current page can receive a mouse or navigation event.
// The address stays local. A link, nested frame or unrelated document can
// never become a mouse target just by rendering an identical caption.
struct FormDocument: Equatable {
  let root: AXUIElement
  let address: URL

  static func == (left: Self, right: Self) -> Bool {
    CFEqual(left.root, right.root) && left.address == right.address
  }

  static func canUse(_ url: URL, document: String?) -> Bool {
    ["https", "http"].contains(url.scheme) && url.host?.isEmpty == false
      && url.user == nil && url.password == nil && url.absoluteString == document
      && !Sharing.sensitive(url.absoluteString)
  }

  static func control(_ role: String) -> Bool {
    [kAXCheckBoxRole, kAXRadioButtonRole, kAXSliderRole, kAXTextFieldRole, kAXTextAreaRole]
      .contains(role)
  }

  @MainActor init?(_ root: AXUIElement, in tree: AXDestinationTree) {
    guard ActionGuard.owns(root, tree.app.processIdentifier),
      let window = child(root, kAXWindowAttribute), tree.same(window, tree.window),
      axValueOf(root, kAXRoleAttribute) as? String == "AXWebArea",
      let address = axValueOf(root, kAXURLAttribute) as? URL,
      let doc = axValueOf(window, kAXDocumentAttribute),
      Self.canUse(address, document: (doc as? URL)?.absoluteString ?? doc as? String),
      let box = rect(root)?.intersection(tree.bounds),
      box.width > tree.bounds.width * 0.55, box.height > tree.bounds.height * 0.45,
      axValueOf(root, "AXHidden") as? Bool != true,
      axValueOf(root, "AXVisible") as? Bool != false
    else { return nil }
    self.root = root
    self.address = address
  }

  @MainActor func validate(_ tree: AXDestinationTree) throws {
    guard Self(root, in: tree) == self else { throw Stop.changed }
  }
}

// Some renderers publish only the outer window until an accessibility
// client requests the document tree. Ask only during an authorized inspection.
// The request is scoped to the process and is undone at the end of the task.
@MainActor final class DocumentAccess {
  private let attribute = "AXEnhancedUserInterface"
  private var changed: (NSRunningApplication, AXUIElement)?

  func restore() {
    guard let (app, root) = changed else { return }
    changed = nil
    guard !app.isTerminated, ActionGuard.owns(root, app.processIdentifier),
      axValueOf(root, attribute) as? Bool == true
    else { return }
    _ = AXUIElementSetAttributeValue(root, attribute as CFString, kCFBooleanFalse)
  }

  private func hasPage(_ tree: AXDestinationTree) -> Bool {
    var remaining = 450
    func visit(_ node: AXUIElement, depth: Int) -> Bool {
      guard depth < 22, remaining > 0, ActionGuard.owns(node, tree.app.processIdentifier)
      else { return false }
      remaining -= 1
      let role = axValueOf(node, kAXRoleAttribute) as? String ?? ""
      if role == "AXWebArea" { return FormDocument(node, in: tree) != nil }
      guard ![kAXToolbarRole, kAXButtonRole, kAXTextFieldRole, kAXStaticTextRole].contains(role),
        let children = axValueOf(node, kAXChildrenAttribute) as? [AXUIElement]
      else { return false }
      return children.contains { visit($0, depth: depth + 1) }
    }
    return visit(tree.window, depth: 0)
  }

  // The model explicitly asked for the current page's controls. The
  // user's goal need not name a mouse, shortcut or particular control.
  func controls(
    _ app: NSRunningApplication, request: String, startingDocument: ViewDocument?
  ) async throws -> Viewport {
    let before = try Viewport.read(app)
    let document = ViewDocument(window: before.window)
    if let startingDocument, document != startingDocument { throw Stop.changed }
    try await prepare(app, request: request, inspectView: true)
    try Task.checkCancellation()
    guard NSWorkspace.shared.frontmostApplication == app else { throw Stop.focus }
    let after = try Viewport.read(app)
    guard CFEqual(before.window, after.window), before.box == after.box,
      ViewDocument(window: after.window) == document
    else { throw Stop.changed }
    return after
  }

  func prepare(_ app: NSRunningApplication, request: String, inspectView: Bool = false) async throws {
    guard changed == nil else { return }
    if !inspectView {
      guard let intent = try? InputIntent(request),
        intent.click || intent.percentage != nil || intent.pointer || intent.keyboard
      else { return }
    }
    let tree = try AXDestinationTree(app: app, view: Viewport.read(app))
    func document() -> String? {
      let value = axValueOf(tree.window, kAXDocumentAttribute)
      return value as? String ?? (value as? URL)?.absoluteString
    }
    guard let raw = document(), let url = URL(string: raw),
      FormDocument.canUse(url, document: raw)
    else { return }
    try tree.validate()
    try ActionGuard.noModal(tree.window)
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    let hadPage = hasPage(tree)
    guard axValueOf(root, attribute) as? Bool == false,
      ActionGuard.settable(root, attribute), (!hadPage || inspectView)
    else { return }
    try tree.validate()
    guard document() == raw else { throw Stop.changed }
    changed = (app, root)
    // A renderer may change the state despite reporting an AX error.
    // Check actual availability and never rely on the setter's status.
    // When Chrome retained a partial AXWebArea after a prior restore, enabling
    // AXEnhancedUserInterface hydrates missing AXValue state on checkboxes/radios.
    _ = AXUIElementSetAttributeValue(root, attribute as CFString, kCFBooleanTrue)
    if hadPage {
      try await Task.sleep(for: .milliseconds(180))
      try tree.validate()
      try ActionGuard.noModal(tree.window)
      guard document() == raw else { throw Stop.changed }
      return
    }
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    repeat {
      try await Task.sleep(for: .milliseconds(130))
      try tree.validate()
      try ActionGuard.noModal(tree.window)
      guard document() == raw else { throw Stop.changed }
      if axValueOf(root, attribute) as? Bool != true || hasPage(tree) { break }
    } while ContinuousClock.now < deadline
  }
}

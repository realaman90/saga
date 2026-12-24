import AppKit
import ApplicationServices

// A menu offer is bound to the application, menu bar, parent menu and item.
// The caller supplies the categories of controls relevant to the task. This
// path never walks a document, tab list, recent items or a submenu.
@MainActor struct ApplicationMenu {
  struct Command {
    let section: AXUIElement
    let menu: AXUIElement
    let element: AXUIElement
    let label: String

    func matches(_ other: Self) -> Bool {
      label == other.label && CFEqual(section, other.section)
        && CFEqual(menu, other.menu) && CFEqual(element, other.element)
    }
  }

  let source: ForegroundBinding
  let bar: AXUIElement
  let commands: [Command]

  init(_ app: NSRunningApplication, sections: Set<String>, allowing: (String) -> Bool) throws {
    try ActionGuard.inputReady()
    let pid = app.processIdentifier
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.3)
    guard let source = ForegroundBinding(app), app.isActive,
      let bar = child(root, kAXMenuBarAttribute), ActionGuard.owns(bar, pid),
      axValueOf(bar, kAXRoleAttribute) as? String == kAXMenuBarRole
    else { throw Stop.focus }
    self.source = source
    self.bar = bar
    try source.validate()
    if let window = source.window { try ActionGuard.noModal(window) }
    var remaining = 480
    func children(_ item: AXUIElement) throws -> [AXUIElement] {
      guard let children = axValueOf(item, kAXChildrenAttribute) as? [AXUIElement],
        children.count <= remaining
      else { throw Stop.noTarget }
      remaining -= children.count
      return children
    }
    var found = [Command]()
    for section in try children(bar) {
      guard ActionGuard.owns(section, pid),
        axValueOf(section, kAXRoleAttribute) as? String == kAXMenuBarItemRole,
        let title = axValueOf(section, kAXTitleAttribute) as? String,
        sections.contains(normalized(title))
      else { continue }
      for menu in try children(section) {
        guard ActionGuard.owns(menu, pid),
          axValueOf(menu, kAXRoleAttribute) as? String == kAXMenuRole
        else { continue }
        for item in try children(menu) {
          var actions: CFArray?
          guard ActionGuard.owns(item, pid),
            axValueOf(item, kAXRoleAttribute) as? String == kAXMenuItemRole,
            let title = axValueOf(item, kAXTitleAttribute) as? String,
            title.utf16.count <= 64, allowing(title), !Sharing.sensitive(title),
            axValueOf(item, kAXEnabledAttribute) as? Bool == true,
            axValueOf(item, "AXHidden") as? Bool != true,
            let parent = child(item, kAXParentAttribute), CFEqual(parent, menu),
            axValueOf(item, kAXURLAttribute) == nil,
            (axValueOf(item, kAXChildrenAttribute) as? [AXUIElement] ?? []).isEmpty,
            AXUIElementCopyActionNames(item, &actions) == .success,
            (actions as? [String])?.contains(kAXPressAction) == true
          else { continue }
          found.append(Command(section: section, menu: menu, element: item, label: title))
        }
      }
    }
    try source.validate()
    let counts = Dictionary(grouping: found, by: { normalized($0.label) })
    commands = found.filter { counts[normalized($0.label)]?.count == 1 }
  }

  var wire: [[String: String]] {
    commands.enumerated().map { ["id": "command-\($0.offset+1)", "label": $0.element.label] }
  }

  func resolve(_ id: String, rechecking fresh: Self) throws -> Command {
    try source.validate()
    guard fresh.source.app == source.app, CFEqual(bar, fresh.bar),
      let index = wire.firstIndex(where: { $0["id"] == id }),
      let match = fresh.commands.first(where: { commands[index].matches($0) })
    else { throw Stop.changed }
    return match
  }
}

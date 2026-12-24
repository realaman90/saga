import AppKit
import ApplicationServices

// A web radio can be painted by a separate non-interactive icon or label.
// Prove the relationship from a small, exclusive AX subtree. A common toolbar,
// matching text, or overlapping rectangles alone are never sufficient.
enum ToolDecoration {
  struct Node {
    enum Kind { case wrapper, caption, icon, radio }
    let kind: Kind
    let box: CGRect
    let hit: Bool
    let text: [String]
    let children: [Node]
  }

  static func owns(_ root: Node, target: CGRect, point: CGPoint, name: String) -> Bool {
    guard root.kind == .wrapper, !root.hit, target.contains(point),
      root.box.insetBy(dx: -1, dy: -1).contains(target),
      root.box.width <= target.width + 26, root.box.height <= target.height + 26
    else { return false }
    var radios = 0
    var hits = 0
    var count = 0
    func valid(_ item: Node, depth: Int) -> Bool {
      count += 1
      guard depth <= 3, count <= 12, !item.box.isEmpty,
        root.box.insetBy(dx: -1, dy: -1).contains(item.box)
      else { return false }
      if item.kind == .radio {
        radios += 1
        return depth == 1 && item.box == target && !item.hit && item.children.isEmpty
      }
      for value in item.text {
        let label = normalized(value)
        // The visible description may be the tool's name or a key hint.
        guard
          label.isEmpty || label == name
            || (item.kind == .caption && label.wholeMatch(of: /[a-z0-9]/) != nil)
        else { return false }
      }
      if item.hit {
        hits += 1
        guard depth > 0, item.box.contains(point) else { return false }
      }
      return item.children.allSatisfy { valid($0, depth: depth + 1) }
    }
    return valid(root, depth: 0) && radios == 1 && hits == 1
  }

  private static let toggleToolRoles: Set<String> = [
    kAXRadioButtonRole, kAXCheckBoxRole, "AXToggleButton",
  ]

  static func connects(_ actual: AXUIElement, to tool: DraftTool, at point: CGPoint, pid: pid_t)
    -> Bool
  {
    guard let toolRole = axValueOf(tool.element, kAXRoleAttribute) as? String,
      toggleToolRoles.contains(toolRole),
      let parent = child(tool.element, kAXParentAttribute), !CFEqual(parent, actual),
      let bounds = rect(parent), bounds.width <= tool.box.width + 26,
      bounds.height <= tool.box.height + 26, bounds.contains(point)
    else { return false }

    var visited = 0
    func inspect(_ element: AXUIElement, depth: Int) -> Node? {
      visited += 1
      var process: pid_t = 0
      guard depth <= 3, visited <= 12,
        AXUIElementGetPid(element, &process) == .success, process == pid,
        let box = rect(element), let role = axValueOf(element, kAXRoleAttribute) as? String
      else { return nil }
      if CFEqual(element, tool.element) && toggleToolRoles.contains(role) {
        return Node(kind: .radio, box: box, hit: false, text: [], children: [])
      }
      let kind: Node.Kind
      switch role {
      case kAXGroupRole, "AXGenericContainer": kind = .wrapper
      case kAXStaticTextRole: kind = .caption
      case kAXImageRole: kind = .icon
      default: return nil
      }
      // Never accept another actionable node, link, menu, hidden field,
      // dialog or a label which belongs to some other element.
      var actions: CFArray?
      guard AXUIElementCopyActionNames(element, &actions) == .success,
        let commands = actions as? [String],
        commands.allSatisfy({ ["AXShowMenu", "AXScrollToVisible"].contains($0) }),
        (axValueOf(element, kAXFocusedAttribute) as? Bool) != true,
        (axValueOf(element, kAXModalAttribute) as? Bool) != true,
        (axValueOf(element, kAXSubroleAttribute) as? String).map({ $0.isEmpty || $0 == "AXUnknown" }
        ) != false,
        (axValueOf(element, kAXServesAsTitleForUIElementsAttribute) as? [AXUIElement] ?? [])
          .allSatisfy({ CFEqual($0, tool.element) })
      else { return nil }
      let values = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap {
        axValueOf(element, $0) as? String
      }
      var nodes = [Node]()
      var children: CFTypeRef?
      let status = AXUIElementCopyAttributeValue(
        element, kAXChildrenAttribute as CFString, &children)
      if status == .success {
        guard let list = children as? [AXUIElement], list.count <= 10 else { return nil }
        for item in list {
          guard let owner = child(item, kAXParentAttribute), CFEqual(owner, element),
            let node = inspect(item, depth: depth + 1)
          else { return nil }
          nodes.append(node)
        }
      } else if kind == .wrapper || (status != .noValue && status != .attributeUnsupported) {
        return nil
      }
      return Node(
        kind: kind, box: box, hit: CFEqual(element, actual), text: values, children: nodes)
    }
    guard let root = inspect(parent, depth: 0) else { return false }
    return owns(root, target: tool.box, point: point, name: tool.name)
  }
}

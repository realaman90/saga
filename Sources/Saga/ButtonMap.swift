import AppKit
import ApplicationServices

@MainActor struct DrawingSurface {
  let root: AXUIElement
  let bounds: CGRect
  let items: [AXUIElement]?
  let selection: AXUIElement?
  let palette: [DraftTool]

  init(root: AXUIElement, bounds: CGRect, tree: AXDestinationTree, palette: [DraftTool] = []) throws
  {
    self.root = root
    self.bounds = bounds
    self.palette = palette
    // A real AX canvas can describe its children. For a painted web
    // canvas, a stable palette is evidence of an editor, not a selection.
    guard palette.isEmpty else {
      items = nil
      selection = nil
      return
    }
    let contents = try tree.children(root, remaining: 512)
    items = contents
    if let selected = axValueOf(root, kAXSelectedChildrenAttribute) as? [AXUIElement],
      selected.count == 1, let item = selected.first,
      contents.filter({ tree.same(item, $0) }).count == 1,
      let parent = child(item, kAXParentAttribute), tree.same(parent, root),
      let win = child(item, kAXWindowAttribute), tree.same(win, tree.window),
      let box = rect(item), bounds.contains(box), try tree.url(item) == nil,
      ["AXGroup", "AXImage", "AXShape", "AXLayoutItem"].contains(try tree.kind(item).role),
      axValueOf(item, kAXSelectedAttribute) as? Bool == true,
      contents.filter({ axValueOf($0, kAXSelectedAttribute) as? Bool == true }).count == 1
    {
      selection = item
    } else {
      selection = nil
    }
  }

  var region: CGRect {
    palette.isEmpty ? bounds : bounds.insetBy(dx: bounds.width * 0.08, dy: bounds.height * 0.16)
  }
  func matches(_ other: Self) -> Bool {
    guard CFEqual(root, other.root), bounds == other.bounds, palette.count == other.palette.count
    else { return false }
    return palette.allSatisfy { tool in other.palette.contains(where: tool.matches) }
  }
  func sameObjects(_ other: Self) -> Bool {
    guard matches(other), (items == nil) == (other.items == nil) else { return false }
    return Self.identical(items ?? [], other.items ?? [])
      && Self.identical(selection.map { [$0] } ?? [], other.selection.map { [$0] } ?? [])
  }
  // Closing a web dialog can recreate the toolbar's AX elements. This
  // equivalence is only for observing the result after the final press.
  func matchesAfterClear(_ other: Self) -> Bool {
    if matches(other) { return true }
    guard !palette.isEmpty, CFEqual(root, other.root), bounds == other.bounds,
      palette.count == other.palette.count
    else { return false }
    return palette.allSatisfy { tool in other.palette.contains(where: tool.sameLayout) }
  }
  func removedSelection(in other: Self) -> Bool {
    guard matches(other), let selection, let items, let after = other.items, other.selection == nil,
      after.count + 1 == items.count
    else { return false }
    return Self.identical(items.filter { !CFEqual($0, selection) }, after)
  }
  private static func identical(_ a: [AXUIElement], _ b: [AXUIElement]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { CFEqual($0, $1) }
  }
}

@MainActor struct BoundButton {
  let element: AXUIElement
  let container: AXUIElement
  let box: CGRect
  let offer: ButtonOffer

  func matches(_ other: Self) -> Bool {
    CFEqual(element, other.element) && CFEqual(container, other.container)
      && box == other.box && offer == other.offer
  }
}

// Only short action labels, roles and one-turn IDs leave this map.
// AX identity, the page address and drawing objects all stay local.
@MainActor struct ButtonMap {
  private struct Candidate {
    let element: AXUIElement
    let parent: AXUIElement
    let box: CGRect
    let names: [String]
    let role: String
    let disclosure: Bool
    let selected: Bool?
    let modal: Bool
  }
  let drawing: DrawingSurface?
  let buttons: [BoundButton]
  let dialog: Bool
  let modal: Bool

  init(
    tree: AXDestinationTree, page: WebPage?, request: String,
    originalSelection: AXUIElement?, first: Bool, allowDialog: Bool,
    paletteLayout: [String: CGRect] = [:]
  ) throws {
    try tree.validate()
    try page?.verify(tree.app, tree.view)
    let area = page?.box ?? tree.bounds
    var candidates = [Candidate]()
    var canvases = [DrawingSurface]()
    var dialogs = [AXUIElement]()
    var pickers = [(item: AXUIElement, parent: AXUIElement, box: CGRect)]()
    var hasCancel = false
    var heading = false
    var warning = false
    var remaining = 2400
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    func walk(_ item: AXUIElement, parent: AXUIElement?, depth: Int, modal: Bool)
      throws
    {
      try Task.checkCancellation()
      // Gracefully cap traversal instead of aborting on complex web apps.
      guard depth <= 32, remaining > 0, .now < deadline else { return }
      remaining -= 1
      let info = try tree.kind(item)
      let role = info.role
      if parent != nil && role == kAXScrollBarRole {
        return
      }
      if axValueOf(item, "AXHidden") as? Bool == true
        || axValueOf(item, "AXVisible") as? Bool == false
      {
        return
      }
      let isDialog =
        [kAXSheetRole, "AXDialog", "AXAlertDialog"].contains(role)
        || [
          kAXDialogSubrole, "AXSystemDialog", "AXAlertDialog", "AXApplicationDialog",
          "AXApplicationAlertDialog",
        ].contains(info.subrole)
        || (parent != nil && axValueOf(item, kAXModalAttribute) as? Bool == true)
      if isDialog {
        if !allowDialog, !modal, let page, let parent, !tree.same(parent, page.root),
          let box = rect(item),
          ButtonPolicy.inlinePicker(
            kind: info, modal: axValueOf(item, kAXModalAttribute) as? Bool != false,
            focused: axValueOf(item, kAXFocusedAttribute) as? Bool != false,
            named: !(try tree.names(item)).isEmpty, bounds: box, page: page.box)
        {
          pickers.append((item, parent, box))
          return
        }
        if !modal {
          dialogs.append(item)
          let labels = try tree.names(item)
          heading = heading || labels.contains(where: ButtonPolicy.clearsDrawing)
          warning = warning || labels.contains(where: ButtonPolicy.lossWarning)
        }
      }
      let inModal = modal || isDialog
      if role == kAXStaticTextRole || role == "AXHeading" {
        if inModal {
          let words = try tree.names(item)
          heading = heading || words.contains(where: ButtonPolicy.clearsDrawing)
          warning = warning || words.contains(where: ButtonPolicy.lossWarning)
        }
        if role == kAXStaticTextRole { return }
      }
      if role == "AXCanvas" || info.subrole == "AXCanvas"
        || ((role == kAXGroupRole || role == kAXImageRole)
          && normalized(axValueOf(item, kAXRoleDescriptionAttribute) as? String ?? "") == "canvas")
      {
        if let frame = rect(item), area.contains(frame), frame.width >= 180, frame.height >= 110,
          !inModal, let window = child(item, kAXWindowAttribute), CFEqual(window, tree.window)
        {
          canvases.append(try DrawingSurface(root: item, bounds: frame, tree: tree))
        }
        return
      }
      if role == kAXImageRole { return }
      if let parent,
        [
          kAXButtonRole, kAXMenuButtonRole, kAXPopUpButtonRole, kAXMenuItemRole,
          kAXDisclosureTriangleRole, "AXTab", kAXRadioButtonRole, "AXToggleButton",
          "AXLink", kAXCheckBoxRole, kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole,
        ].contains(role)
      {
        // Exclude window decorations and password fields.
        guard !ButtonPolicy.windowControl(info.subrole),
          info.subrole != kAXSecureTextFieldSubrole,
          try tree.inWindow(item)
        else { return }
        let state = try tree.state(item, parent: parent)
        let interactiveField = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role)
        guard !state.hidden, state.enabled != false,
          state.press || interactiveField || role == "AXLink",
          let box = state.box, area.intersects(box)
        else { return }
        var names = try tree.names(item)
        if names.isEmpty && interactiveField,
          let placeholder = axValueOf(item, kAXPlaceholderValueAttribute) as? String,
          !placeholder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
          names = [placeholder.trimmingCharacters(in: .whitespacesAndNewlines)]
        }
        if let help = axValueOf(item, kAXHelpAttribute) as? String, !help.isEmpty {
          names.append(help)
        }
        let popup = axValueOf(item, "AXHasPopup")
        if names.isEmpty {
          // A button can expose its accessible name on a single text child.
          let children = try tree.children(item, remaining: remaining)
          if children.count == 1, let label = children.first,
            try tree.kind(label).role == kAXStaticTextRole,
            let source = child(label, kAXParentAttribute), CFEqual(source, item)
          {
            names = try tree.names(label)
          }
          if names.isEmpty, children.isEmpty, !inModal,
            let menu = ButtonPolicy.menuDescription(
              role: role, hasMenu: popup as? String == "menu", box: box, area: area)
          {
            names = [menu]
          }
        }
        guard !names.isEmpty else { return }
        if inModal && names.map(ButtonPolicy.label).allSatisfy({ $0 == "cancel" }) {
          hasCancel = true
        }
        let expanded = axValueOf(item, kAXExpandedAttribute) as? Bool
        let disclosure =
          (role != kAXMenuItemRole && expanded == false) || popup as? Bool == true
          || ["menu", "listbox", "true"].contains(popup as? String ?? "")
          || [kAXMenuButtonRole, kAXPopUpButtonRole, kAXDisclosureTriangleRole].contains(role)
        let selected =
          state.selected ?? (axValueOf(item, kAXValueAttribute) as? NSNumber)?.boolValue
        candidates.append(
          Candidate(
            element: item, parent: parent, box: box, names: names,
            role: info.subrole == "AXTabButton" ? "AXTab" : role, disclosure: disclosure,
            selected: selected, modal: inModal))
        if !disclosure { return }
      }
      for c in (try? tree.children(item, remaining: remaining)) ?? [] {
        try walk(c, parent: item, depth: depth + 1, modal: inModal)
      }
    }
    try walk(page?.root ?? tree.window, parent: nil, depth: 0, modal: false)
    let hasModal = !dialogs.isEmpty
    let clearDialog = allowDialog && hasModal && hasCancel && heading
    self.dialog = clearDialog
    self.modal = hasModal
    var palette = [DraftTool]()
    if !hasModal, let page, canvases.isEmpty {
      palette = Array(
        (try? DraftTool.available(
          in: page, app: tree.app, matching: paletteLayout, excluding: pickers.map(\.item),
          forButtons: true))?.values
          .map { $0 } ?? [])
      if !palette.isEmpty {
        canvases.append(
          try DrawingSurface(root: page.root, bounds: area, tree: tree, palette: palette))
      }
    }
    let drawing = canvases.count == 1 ? canvases.first : nil
    self.drawing = drawing
    let activeMenuPicker = pickers.first { picker in
      drawing != nil && !hasModal
        && candidates.contains(where: {
          $0.role == kAXMenuItemRole && tree.same($0.parent, picker.parent)
            && !$0.box.intersects(picker.box)
        })
    }
    // Unnamed non-modal inline popovers inside a drawing editor (e.g. Excalidraw's
    // floating style/color panel) stay excluded without aborting inspection; outside
    // a drawing editor they still fail closed.
    if !pickers.isEmpty && drawing == nil && !hasModal {
      throw Stop.focus
    }
    let sameSelection =
      drawing?.selection.map { selected in
        originalSelection.map { CFEqual($0, selected) } ?? false
      } ?? false
    let direct = ButtonPolicy.selectionRequest(request) && (first || sameSelection)
    let whole = ButtonPolicy.wholeDrawing(request)
    var all = [BoundButton]()
    for candidate in candidates {
      if candidate.modal != hasModal { continue }
      if let picker = activeMenuPicker {
        guard candidate.role == kAXMenuItemRole, tree.same(candidate.parent, picker.parent),
          !candidate.box.intersects(picker.box)
        else { continue }
      }
      let tool = palette.first { CFEqual($0.element, candidate.element) }
      guard
        let offer = ButtonPolicy.offer(
          names: candidate.names, role: candidate.role, disclosure: candidate.disclosure,
          selected: tool?.selected ?? candidate.selected, palette: tool != nil,
          drawing: drawing != nil, singleSelection: drawing?.selection != nil, direct: direct,
          dialog: clearDialog,
          whole: whole,
          warning: warning || candidate.names.contains(where: ButtonPolicy.lossWarning))
      else { continue }
      if clearDialog && offer.effect != .confirmClear { continue }
      all.append(
        BoundButton(
          element: candidate.element, container: dialogs.first ?? candidate.parent,
          box: candidate.box, offer: offer))
    }
    let byName = Dictionary(grouping: all, by: { $0.offer.label })
    let unique = all.filter { byName[$0.offer.label]?.count == 1 }
    if clearDialog {
      guard all.count == 1 && unique.count == 1 else { throw Stop.focus }
    }
    buttons = Array(unique.prefix(64))
    try tree.validate()
  }
}

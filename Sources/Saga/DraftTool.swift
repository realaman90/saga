import AppKit
import ApplicationServices
import os

private let draftLog = Logger(subsystem: "com.realaman90.saga", category: "draft")

// Discover a palette from its accessibility structure, not the site's
// identity, CSS selectors, tool names, shortcuts or fixed screen positions.
struct DraftTool {
  let element: AXUIElement
  let box: CGRect
  let selected: Bool
  let name: String
  let role: String

  init(
    element: AXUIElement, box: CGRect, selected: Bool, name: String,
    role: String = kAXRadioButtonRole
  ) {
    self.element = element
    self.box = box
    self.selected = selected
    self.name = name
    self.role = role
  }

  func matches(_ other: DraftTool) -> Bool {
    CFEqual(element, other.element) && sameLayout(other)
  }
  func sameLayout(_ other: DraftTool) -> Bool {
    box == other.box && name == other.name && selected == other.selected
  }
  static func available(
    in page: WebPage, app: NSRunningApplication, matching layout: [String: CGRect] = [:],
    excluding pickers: [AXUIElement] = [], forButtons: Bool = false
  ) throws -> [String: DraftTool] {
    var candidates = [DraftTool]()
    var count = 0
    var seenControls = 0
    var skipDisabled = 0
    var skipBounds = 0
    var skipUnchecked = 0
    var skipName = 0
    var skipHint = 0
    func walk(_ item: AXUIElement, _ depth: Int) throws {
      guard count < 2400, depth < 32 else { throw Stop.noTarget }
      count += 1
      if pickers.contains(where: { CFEqual($0, item) }) { return }
      var pid: pid_t = 0
      guard AXUIElementGetPid(item, &pid) == .success, pid == app.processIdentifier else { return }
      let role = axValueOf(item, kAXRoleAttribute) as? String ?? ""
      let subrole = axValueOf(item, kAXSubroleAttribute) as? String
      guard role != "AXDialog", subrole != kAXDialogSubrole, subrole != "AXSystemDialog",
        role != kAXSheetRole
      else { throw Stop.focus }
      if [kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, "AXToggleButton"].contains(role) {
        seenControls += 1
        guard axValueOf(item, kAXEnabledAttribute) as? Bool != false else {
          skipDisabled += 1
          return
        }
        guard let box = rect(item), page.box.insetBy(dx: -4, dy: -4).contains(box),
          (12...132).contains(box.width), (12...95).contains(box.height)
        else {
          skipBounds += 1
          return
        }
        guard let selected = checked(item, role: role) else {
          skipUnchecked += 1
          return
        }
        let title = (axValueOf(item, kAXTitleAttribute) as? String).map(normalized) ?? ""
        let desc = (axValueOf(item, kAXDescriptionAttribute) as? String).map(normalized) ?? ""
        guard let name = resolveToolName(title: title, description: desc) else {
          skipName += 1
          return
        }
        if let hint = axValueOf(item, kAXHelpAttribute) as? String, !hint.isEmpty {
          let cleanHint = normalized(hint)
          guard !Sharing.sensitive(hint),
            cleanHint.hasPrefix(name) || cleanHint.contains(name)
          else {
            skipHint += 1
            return
          }
        }
        candidates.append(
          DraftTool(element: item, box: box, selected: selected, name: name, role: role))
        return
      }
      if [
        kAXStaticTextRole, kAXTextFieldRole, kAXTextAreaRole, kAXImageRole, "AXWebArea",
        "AXLink", "AXForm", "AXCanvas", kAXMenuRole, kAXPopUpButtonRole,
      ].contains(role) {
        return
      }
      for c in axValueOf(item, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        try walk(c, depth + 1)
      }
    }
    for c in axValueOf(page.root, kAXChildrenAttribute) as? [AXUIElement] ?? [] { try walk(c, 0) }
    let result = palette(candidates, matching: layout, editor: forButtons ? page.box : nil)
    if result.isEmpty {
      let selectedCount = candidates.filter(\.selected).count
      draftLog.notice(
        "palette empty: walked=\(count, privacy: .public) controls=\(seenControls, privacy: .public) candidates=\(candidates.count, privacy: .public) selected=\(selectedCount, privacy: .public) skip(dis=\(skipDisabled, privacy: .public),box=\(skipBounds, privacy: .public),val=\(skipUnchecked, privacy: .public),name=\(skipName, privacy: .public),hint=\(skipHint, privacy: .public)) layout=\(layout.count, privacy: .public)"
      )
    }
    return result
  }

  // Accept clean tool names even when a browser also exposes a 1-2 character
  // shortcut badge in AXTitle alongside the full AXDescription (aria-label).
  static func resolveToolName(title: String, description: String) -> String? {
    let names = [title, description].filter { !$0.isEmpty }
    guard !names.isEmpty else { return nil }
    if Set(names).count == 1 {
      let only = names[0]
      return DraftPolicy.tool(only) ? only : nil
    }
    // Two distinct strings: accept when description is the full tool name and
    // title is either a 1-2 char keybinding badge (e.g. "r", "o", "2") or
    // "<description> <badge>" (or vice versa).
    if DraftPolicy.tool(description),
      title.count <= 2 || title.hasPrefix(description + " ")
        || title.hasPrefix(description + " —") || title.hasPrefix(description + " -")
    {
      return description
    }
    if DraftPolicy.tool(title),
      description.count <= 2 || description.hasPrefix(title + " ")
        || description.hasPrefix(title + " —") || description.hasPrefix(title + " -")
    {
      return title
    }
    return nil
  }

  private static func checked(_ element: AXUIElement, role: String) -> Bool? {
    if let value = axValueOf(element, kAXValueAttribute) {
      if let number = value as? NSNumber, number == 1 || number == 0 { return number.boolValue }
      if let text = value as? String,
        let parsed = ["0": false, "1": true, "true": true, "false": false][text]
      {
        return parsed
      }
    }
    if role == kAXRadioButtonRole || role == kAXCheckBoxRole || role == "AXToggleButton",
      let selected = axValueOf(element, kAXSelectedAttribute) as? Bool
    {
      return selected
    }
    return nil
  }

  static func palette(
    _ candidates: [DraftTool], matching layout: [String: CGRect] = [:], editor: CGRect? = nil
  )
    -> [String: DraftTool]
  {
    // Style panels may appear after a tool is selected. Keep the original
    // palette anchored by name and location, excluding those new controls.
    let items = layout.isEmpty ? candidates : candidates.filter { layout[$0.name] == $0.box }
    guard layout.isEmpty || items.count == layout.count else { return [:] }
    // Use one unambiguous row or column of compact, mutually exclusive
    // tool toggles. A separate account switch or pop-up is not a tool.
    var matches = [[DraftTool]]()
    var seenSignatures = Set<String>()
    for active in items where active.selected {
      for vertical in [false, true] {
        func extractRow(from pool: [DraftTool]) -> [DraftTool]? {
          let group = pool.filter { candidate in
            let d =
              vertical ? candidate.box.midX - active.box.midX : candidate.box.midY - active.box.midY
            return abs(d) <= 4 && abs(candidate.box.width - active.box.width) <= 12
              && abs(candidate.box.height - active.box.height) <= 12
          }.sorted { vertical ? $0.box.minY < $1.box.minY : $0.box.minX < $1.box.minX }
          guard let i = group.firstIndex(where: { $0.matches(active) }) else { return nil }
          func near(_ a: DraftTool, _ b: DraftTool) -> Bool {
            let gap = vertical ? b.box.minY - a.box.maxY : b.box.minX - a.box.maxX
            return (-2...42).contains(gap)
          }
          var a = i
          var b = i
          while a > 0 && near(group[a - 1], group[a]) { a -= 1 }
          while b + 1 < group.count && near(group[b], group[b + 1]) { b += 1 }
          let row = Array(group[a...b])
          guard row.count >= 3, row.filter(\.selected).count == 1,
            Set(row.map(\.name)).count == row.count
          else { return nil }
          return row
        }
        // Try the full pool first; if an adjacent toggled checkbox (like a
        // toolbar lock switch) caused >1 selected item, fall back to items
        // sharing the active control's AX role (e.g. the exclusive radio group).
        let row =
          extractRow(from: items)
          ?? extractRow(from: items.filter { $0.role == active.role })
        guard let row else { continue }
        // Exclude accidental vertical slices through a 2D inspector panel of
        // stacked horizontal toggle rows (e.g. Stroke width / style / sloppiness).
        if vertical {
          let rowsWithHorizNeighbors = row.filter { item in
            let peers = items.filter { other in
              abs(other.box.midY - item.box.midY) <= 4
                && abs(other.box.width - item.box.width) <= 12
                && abs(other.box.height - item.box.height) <= 12
                && abs(other.box.midX - item.box.midX) <= item.box.width + 42
            }
            return peers.count >= 2
          }.count
          if rowsWithHorizNeighbors >= 2 { continue }
        }
        let signature = row.map { "\($0.name)@\(Int($0.box.minX)),\(Int($0.box.minY))" }.joined(
          separator: "|")
        if seenSignatures.insert(signature).inserted {
          matches.append(row)
        }
      }
    }
    // When a filtered-out tool (such as Eraser, Insert image, or an active text
    // cursor) is currently selected, none of the drawing-tool candidates reports
    // selected == true. Recover a single unambiguous outer toolbar row of >= 4
    // aligned tools without relaxing ambiguity checks.
    if matches.isEmpty, items.allSatisfy({ !$0.selected }), items.count >= 4 {
      for anchor in items {
        for vertical in [false, true] {
          let group = items.filter { candidate in
            let d =
              vertical ? candidate.box.midX - anchor.box.midX : candidate.box.midY - anchor.box.midY
            return abs(d) <= 4 && abs(candidate.box.width - anchor.box.width) <= 12
              && abs(candidate.box.height - anchor.box.height) <= 12
          }.sorted { vertical ? $0.box.minY < $1.box.minY : $0.box.minX < $1.box.minX }
          guard let i = group.firstIndex(where: { $0.matches(anchor) }) else { continue }
          func near(_ a: DraftTool, _ b: DraftTool) -> Bool {
            let gap = vertical ? b.box.minY - a.box.maxY : b.box.minX - a.box.maxX
            return (-2...42).contains(gap)
          }
          var a = i
          var b = i
          while a > 0 && near(group[a - 1], group[a]) { a -= 1 }
          while b + 1 < group.count && near(group[b], group[b + 1]) { b += 1 }
          let row = Array(group[a...b])
          guard row.count >= 4, Set(row.map(\.name)).count == row.count else { continue }
          if vertical {
            let rowsWithHorizNeighbors = row.filter { item in
              items.filter { other in
                abs(other.box.midY - item.box.midY) <= 4
                  && abs(other.box.width - item.box.width) <= 12
                  && abs(other.box.height - item.box.height) <= 12
                  && abs(other.box.midX - item.box.midX) <= item.box.width + 42
              }.count >= 2
            }.count
            if rowsWithHorizNeighbors >= 2 { continue }
          }
          let signature = row.map { "\($0.name)@\(Int($0.box.minX)),\(Int($0.box.minY))" }.joined(
            separator: "|")
          if seenSignatures.insert(signature).inserted {
            matches.append(row)
          }
        }
      }
      // Without an editor bounds check, require all items to belong to that single row;
      // with editor bounds, require the row to sit in the outer toolbar band spanning center.
      if let editor, !editor.isEmpty {
        let interior = DraftPolicy.editorBox(editor)
        matches = matches.filter { row in
          let band = row.reduce(CGRect.null) { $0.union($1.box) }
          guard editor.insetBy(dx: -4, dy: -4).contains(band), !band.intersects(interior) else {
            return false
          }
          if band.width > band.height {
            return band.minX < editor.midX && editor.midX < band.maxX
          }
          return band.minY < editor.midY && editor.midY < band.maxY
        }
      } else {
        matches = matches.filter { $0.count == items.count }
      }
    }
    let rawCount = matches.count
    // A selected shape may expose extra rows of style switches. For an
    // existing editor only, distinguish one toolbar spanning the workspace
    // from short rows confined to an inspector. Two plausible toolbars
    // are still ambiguous.
    if matches.count > 1, layout.isEmpty, let editor, !editor.isEmpty {
      let interior = DraftPolicy.editorBox(editor)
      matches = matches.filter { row in
        let band = row.reduce(CGRect.null) { $0.union($1.box) }
        guard editor.contains(band), !band.intersects(interior) else { return false }
        if band.width > band.height {
          return band.minX < editor.midX && editor.midX < band.maxX
        }
        return band.minY < editor.midY && editor.midY < band.maxY
      }
    }
    guard matches.count == 1, let group = matches.first,
      layout.isEmpty || group.count == layout.count
    else {
      if rawCount > 0 {
        draftLog.notice(
          "palette ambiguous: rawMatches=\(rawCount, privacy: .public) filtered=\(matches.count, privacy: .public) sizes=\(matches.map(\.count).description, privacy: .public)"
        )
      }
      return [:]
    }
    return Dictionary(uniqueKeysWithValues: group.map { ($0.name, $0) })
  }
  static func hit(_ p: CGPoint, _ app: NSRunningApplication) throws -> AXUIElement {
    var element: AXUIElement?
    var pid: pid_t = 0
    guard
      AXUIElementCopyElementAtPosition(
        AXUIElementCreateSystemWide(), Float(p.x), Float(p.y),
        &element) == .success, let element, AXUIElementGetPid(element, &pid) == .success,
      pid == app.processIdentifier
    else { throw Stop.changed }
    return element
  }

  // A transient ancestor, a blocked point and a different control require
  // different responses. Coordinates are used exclusively for inspection.
  enum Proof {
    case exact, decoration, backgroundCanvas, unresolved, different, overlay, covered

    // Only retry an unresolved browser hit or our own pointer panel. Never
    // hunt around another control, a popup, or a foreign window.
    var canRetry: Bool { self == .unresolved || self == .overlay }
    var stage: String {
      switch self {
      case .exact: return "toolVerified"
      case .decoration: return "toolDecoration"
      case .backgroundCanvas: return "toolBackgroundCanvas"
      case .unresolved: return "toolResolving"
      case .different: return "differentTool"
      case .overlay: return "toolOverlay"
      case .covered: return "toolCovered"
      }
    }
  }

  // Chromium's AX hit-test can return the full-viewport background <canvas>
  // (AXImage / AXCanvas) that sits visually behind a floating CSS toolbar.
  // Accept ONLY a non-interactive full-page background canvas in the same
  // web area, never a covering dialog, menu, link, or sibling control.
  static func isBackgroundCanvasHit(
    role: String, subrole: String?, actions: [String], hitBox: CGRect,
    pageBox: CGRect, point: CGPoint, sameWebArea: Bool
  ) -> Bool {
    // A full-viewport Chromium page wrapper (e.g. Excalidraw's 1920x963 AXGroup)
    // often exposes generic container actions like AXPress/AXShowMenu even though
    // it is the canvas background behind the floating CSS toolbar. Allow it when it
    // spans >=85%x80% of pageBox, while keeping !AXPress for smaller sub-containers.
    let fullViewport =
      hitBox.width >= pageBox.width * 0.85 && hitBox.height >= pageBox.height * 0.80
    guard sameWebArea,
      [kAXImageRole, "AXCanvas", kAXGroupRole, "AXWebArea"].contains(role),
      ![kAXDialogSubrole, "AXSystemDialog", "AXAlertDialog", "AXApplicationDialog"].contains(
        subrole ?? ""),
      fullViewport || !actions.contains(kAXPressAction),
      hitBox.width >= pageBox.width * 0.55,
      hitBox.height >= pageBox.height * 0.45,
      hitBox.contains(point)
    else { return false }
    return true
  }

  static let delays = [0, 60, 90, 130, 180, 240]
  func probePoint(_ attempt: Int) -> CGPoint {
    // A renderer can cache a hit on the outer web area at one point.
    // Probe inside the *same* element, then return to its centre.
    let inset: CGFloat = attempt == 2 ? -0.2 : (attempt == 3 ? 0.2 : 0)
    return CGPoint(x: box.midX + inset * box.width, y: box.midY)
  }

  func proof(
    at point: CGPoint, in app: NSRunningApplication,
    canvasRoot: AXUIElement? = nil, pageBox: CGRect? = nil
  ) -> Proof {
    guard box.contains(point) else { return .different }
    var actual: AXUIElement?
    guard
      AXUIElementCopyElementAtPosition(
        AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &actual
      ) == .success, let actual
    else { return .unresolved }
    var pid: pid_t = 0
    guard AXUIElementGetPid(actual, &pid) == .success else { return .unresolved }
    if pid == ProcessInfo.processInfo.processIdentifier { return .overlay }
    guard pid == app.processIdentifier else { return .covered }
    let title = child(element, kAXTitleUIElementAttribute)
    var node: AXUIElement? = actual
    for _ in 0..<8 {
      guard let hit = node else { break }
      if CFEqual(hit, element) { return .exact }
      let role = axValueOf(hit, kAXRoleAttribute) as? String ?? ""
      // Web radio buttons can expose an associated label as a sibling.
      // Accept only its explicit, exclusive, reciprocal AX relationship.
      if role == kAXStaticTextRole, let title, CFEqual(hit, title),
        let targets = axValueOf(hit, kAXServesAsTitleForUIElementsAttribute) as? [AXUIElement],
        targets.count == 1, CFEqual(targets[0], element),
        let labelBox = rect(hit), box.contains(labelBox), labelBox.contains(point)
      {
        return .exact
      }
      guard
        [kAXStaticTextRole, kAXImageRole, kAXGroupRole, "AXWebArea", "AXGenericContainer"].contains(
          role),
        axValueOf(hit, kAXSubroleAttribute) as? String != kAXDialogSubrole
      else { break }
      node = child(hit, kAXParentAttribute)
    }
    if ToolDecoration.connects(actual, to: self, at: point, pid: pid) { return .decoration }
    // Check full-viewport non-interactive background canvas BEFORE the generic
    // ancestor check, because Chromium can hit either the sibling <canvas> (AXImage)
    // or the enclosing full-page AXGroup/AXWebArea behind a floating CSS toolbar.
    if let canvasRoot, let pageBox, let hitBox = rect(actual),
      let actualRole = axValueOf(actual, kAXRoleAttribute) as? String
    {
      let actualSubrole = axValueOf(actual, kAXSubroleAttribute) as? String
      var rawActions: CFArray?
      let actions =
        AXUIElementCopyActionNames(actual, &rawActions) == .success
        ? (rawActions as? [String] ?? []) : []
      var inSameWebArea = false
      var cursor: AXUIElement? = actual
      for _ in 0..<18 {
        guard let cur = cursor else { break }
        if CFEqual(cur, canvasRoot) {
          inSameWebArea = true
          break
        }
        let r = axValueOf(cur, kAXRoleAttribute) as? String ?? ""
        let sr = axValueOf(cur, kAXSubroleAttribute) as? String ?? ""
        if ["AXDialog", kAXSheetRole, kAXButtonRole, "AXLink", kAXMenuRole, "AXForm"].contains(r)
          || sr == kAXDialogSubrole || sr == "AXSystemDialog"
        {
          break
        }
        cursor = child(cur, kAXParentAttribute)
      }
      if Self.isBackgroundCanvasHit(
        role: actualRole, subrole: actualSubrole, actions: actions,
        hitBox: hitBox, pageBox: pageBox, point: point, sameWebArea: inSameWebArea)
      {
        return .backgroundCanvas
      }
      // A matching non-full-page ancestor (e.g. toolbar wrapper) is still unresolved.
      node = child(element, kAXParentAttribute)
      for _ in 0..<24 {
        guard let parent = node else { break }
        if CFEqual(parent, actual) { return .unresolved }
        node = child(parent, kAXParentAttribute)
      }
      draftLog.notice(
        "proof different: toolRole=\(self.role, privacy: .public) actualRole=\(actualRole, privacy: .public) subrole=\(actualSubrole ?? "nil", privacy: .public) hit=(\(Int(hitBox.minX), privacy: .public),\(Int(hitBox.minY), privacy: .public),\(Int(hitBox.width), privacy: .public)x\(Int(hitBox.height), privacy: .public)) toolBox=(\(Int(self.box.minX), privacy: .public),\(Int(self.box.minY), privacy: .public),\(Int(self.box.width), privacy: .public)x\(Int(self.box.height), privacy: .public)) page=(\(Int(pageBox.width), privacy: .public)x\(Int(pageBox.height), privacy: .public)) sameWeb=\(inSameWebArea, privacy: .public) acts=\(actions.count, privacy: .public)"
      )
      return .different
    }
    // A matching ancestor is never itself sufficient for input.
    node = child(element, kAXParentAttribute)
    for _ in 0..<24 {
      guard let parent = node else { break }
      if CFEqual(parent, actual) { return .unresolved }
      node = child(parent, kAXParentAttribute)
    }
    return .different
  }
}

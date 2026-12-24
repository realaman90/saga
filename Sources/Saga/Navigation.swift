import AppKit
import ApplicationServices

// A visible title is useful for pointing. A press additionally needs a
// unique enabled navigation control, the same AX hit and a visible change.
func navigationLabel(_ label: String) -> Bool {
  normalized(label).wholeMatch(
    of:
      /^(?:(?:show|hide|toggle) (?:the )?(?:sidebar|toolbar|ruler|inspector|navigation|history|tabs)|back|forward|go back|go forward|zoom in|zoom out|actual size|home|calendar|today|week|month|year|inbox|library|search|favorites|favourites|bookmarks|recents|pages|initiatives|knowledge|content|scheduled|overview|dashboard|projects|list view|grid view|previous page|next page)$/
  ) != nil
}

private func nativeTab(_ item: AXUIElement) -> Bool {
  (axValueOf(item, kAXRoleAttribute) as? String) == "AXTab"
    || (axValueOf(item, kAXSubroleAttribute) as? String) == "AXTabButton"
}
func safeTab(_ name: String) -> Bool {
  name.wholeMatch(of: /^[\p{L}][\p{L} ]{0,35}$/) != nil
    && name.firstMatch(
      of:
        /\b(?:allow|agree|accept|delete|buy|pay|send|run|confirm|save|share|submit|publish|private|password|security|privacy|permission|account|credential|secret|sign|log|close|remove|install|token|key|authorize)\b/
    ) == nil
}
extension Viewport {
  @MainActor func controls(in app: NSRunningApplication, request: String = "", forPress: Bool = false)
    throws -> [String: [NavigationControl]]
  {
    let pid = app.processIdentifier
    let bundleID = app.bundleIdentifier ?? ""
    let windowTitle = (axValueOf(window, kAXTitleAttribute) as? String) ?? ""
    let cacheKeyTitle = windowTitle + "\u{1F}" + normalized(request)
    let cacheHash = AXTreeCache.windowHash(window: window, bounds: box, title: cacheKeyTitle)
    let excluded = Preferences.shared.excludedBundleIDs
    let cacheAllowed =
      !forPress && !bundleID.isEmpty
      && PrivacyFilter.shouldCaptureForeground(
        app: app, window: window, windowTitle: windowTitle, excludedBundleIDs: excluded, forTask: true)
    if !forPress {
      if cacheAllowed {
        AXTreeCache.shared.observe(app: app, excludedBundleIDs: excluded)
        if let cached = AXTreeCache.shared.cachedNavigationControls(
          pid: pid, windowHash: cacheHash, bundleID: bundleID,
          windowTitle: windowTitle, isPrivate: false, excludedBundleIDs: excluded)
        {
          return cached
        }
      } else {
        AXTreeCache.shared.invalidate(pid: pid)
      }
    }
    var nodes = 0
    var candidates = [String: [NavigationControl]]()
    var incomplete = false
    func text(_ item: AXUIElement, _ key: String) -> String? {
      guard let title = axValueOf(item, key) as? String, title.utf16.count <= 100 else {
        return nil
      }
      return normalized(title)
    }
    func children(_ item: AXUIElement) -> [AXUIElement] {
      axValueOf(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }
    func walk(
      _ item: AXUIElement, _ depth: Int, bundled: Bool = false,
      inMenu: Bool = false, inList: Bool = false
    ) throws {
      nodes += 1
      guard depth < 26, nodes <= 1200 else {
        incomplete = true
        return
      }
      var pid: pid_t = 0
      guard AXUIElementGetPid(item, &pid) == .success, pid == app.processIdentifier else { return }
      let role = axValueOf(item, kAXRoleAttribute) as? String ?? ""
      if [kAXTextAreaRole, kAXTextFieldRole, kAXStaticTextRole, "AXLink", kAXImageRole].contains(
        role)
      {
        return
      }
      if role == "AXWebArea" {
        guard !bundled, !request.isEmpty,
          let bundle = app.bundleURL, let url = axValueOf(item, kAXURLAttribute) as? URL,
          NavigationPolicy.bundledDocument(url, in: bundle), let area = rect(item),
          area.intersection(box).width > box.width * 0.5,
          area.intersection(box).height > box.height * 0.45
        else { return }
        for c in children(item) { try walk(c, depth + 1, bundled: true) }
        return
      }
      let subrole = axValueOf(item, kAXSubroleAttribute) as? String
      if role == kAXSheetRole || subrole == kAXDialogSubrole || subrole == "AXSystemDialog" {
        throw Stop.focus
      }
      let menu = inMenu || role == kAXMenuRole
      let list = inList || DestinationKind(role, subrole ?? "").collection
      if [
        kAXButtonRole, kAXRadioButtonRole, "AXTab", kAXPopUpButtonRole, kAXMenuButtonRole,
        kAXDisclosureTriangleRole, kAXMenuItemRole, "AXMenuItemRadio", "AXListItem",
      ].contains(role) {
        let title = text(item, kAXTitleAttribute)
        let description = text(item, kAXDescriptionAttribute)
        let names = Set(
          [title, description, text(item, kAXHelpAttribute)].compactMap { $0 }.filter {
            !$0.isEmpty
          })
        guard !names.isEmpty, axValueOf(item, kAXEnabledAttribute) as? Bool == true,
          let r = rect(item), box.contains(r), let parent = child(item, kAXWindowAttribute),
          CFEqual(parent, window)
        else { return }
        // Never allow a benign tooltip to override a destructive button title.
        let primary = [title, description].compactMap { $0 }.first { !$0.isEmpty }
        let tab = nativeTab(item)
        let value =
          menu || tab || role == kAXRadioButtonRole ? axValueOf(item, kAXValueAttribute) : nil
        let checked =
          (value as? NSNumber)?.boolValue
          ?? (value as? String).flatMap {
            ["0": false, "1": true, "true": true, "false": false][$0]
          }
        // AXSelected is also used for keyboard highlighting of ordinary
        // menu commands. Only an actual value can identify a radio choice.
        let selected = checked ?? (axValueOf(item, kAXSelectedAttribute) as? Bool)
        let expanded = axValueOf(item, kAXExpandedAttribute) as? Bool
        for label in names {
          if let primary, label != primary, !navigationLabel(primary) { continue }
          var name: String?
          if menu {
            // Accessibility often appends a location or an "Open" hint to
            // the item name. Use its own labelled group, never nearby text.
            let parts = children(item).prefix(5).flatMap { element in
              [
                text(element, kAXTitleAttribute), text(element, kAXDescriptionAttribute),
                text(element, kAXHelpAttribute),
              ].compactMap { $0 }
            }
            name = parts.filter {
              !$0.isEmpty && (label.hasPrefix($0 + " ") || label.hasPrefix($0 + ","))
            }
            .max(by: { $0.count < $1.count })
          }
          let intent = NavigationPolicy.role(
            role, tab: tab, label: label, menu: menu, list: list,
            choice: checked != nil || role == "AXMenuItemRadio", request: request, primary: name)
          guard let intent else { continue }
          candidates[label, default: []].append(
            NavigationControl(
              element: item, box: r, role: intent,
              selected: selected, expanded: expanded,
              name: intent == .choice ? (name ?? label) : nil))
        }
        // Native pop-ups can nest the menu inside the disclosure instead
        // of exposing it as a sibling. Only descend into actual menus.
        if [kAXPopUpButtonRole, kAXMenuButtonRole].contains(role), expanded != false {
          for c in children(item) where axValueOf(c, kAXRoleAttribute) as? String == kAXMenuRole {
            try walk(c, depth + 1, bundled: bundled, inMenu: true)
          }
        }
        return
      }
      for c in children(item) {
        if nodes >= 1200 {
          incomplete = true
          break
        }
        try walk(c, depth + 1, bundled: bundled, inMenu: menu, inList: list)
      }
    }
    try walk(window, 0)
    if incomplete && forPress { throw Stop.noTarget }
    if cacheAllowed && !incomplete,
      PrivacyFilter.shouldCaptureForeground(
        app: app, window: window, windowTitle: windowTitle,
        excludedBundleIDs: Preferences.shared.excludedBundleIDs, forTask: true)
    {
      AXTreeCache.shared.store(
        navigationControls: candidates, pid: pid, windowHash: cacheHash,
        bundleID: bundleID, windowTitle: windowTitle, isPrivate: false,
        excludedBundleIDs: Preferences.shared.excludedBundleIDs)
    }
    return candidates
  }
  @MainActor func namedControl(_ phrase: String, in app: NSRunningApplication, request: String) throws
    -> NavigationControl
  {
    let candidates = try controls(in: app, request: request, forPress: true)
    guard let match = NavigationPolicy.unique(candidates, request: request)[phrase]
    else { throw Stop.noTarget }
    return match
  }
}

func containsHit(_ target: AXUIElement, hit: AXUIElement) -> Bool {
  var item: AXUIElement? = hit
  for _ in 0..<6 {
    guard let current = item else { return false }
    if CFEqual(current, target) { return true }
    item = child(current, kAXParentAttribute)
  }
  return false
}

// Prefer the actual state of the chosen control over movement anywhere
// else on the screen. A blinking caret, cursor overlay or changing clock
// cannot establish selection or expansion.
enum NavigationEffect: Equatable {
  case selected
  case expanded(Bool)
  case visual

  static func expected(_ role: NavigationRole, selected: Bool?, expanded: Bool?) throws -> Self {
    if role == .destination { throw Stop.blocked }
    if let expanded, role != .tab && role != .choice { return .expanded(!expanded) }
    if role == .tab || role == .choice || (role == .button && selected != nil) {
      guard selected != true else { throw Stop.alreadySet }
      if selected != nil { return .selected }
    }
    return .visual
  }

  func confirmed(selected: Bool?, expanded: Bool?) -> Bool {
    switch self {
    case .selected: return selected == true
    case .expanded(let wanted): return expanded == wanted
    case .visual: return false
    }
  }

  static func visiblyChanged(_ before: [UInt8], _ after: [UInt8]) -> Bool {
    guard before.count == after.count, !before.isEmpty else { return false }
    return zip(before, after).lazy.filter { abs(Int($0.0) - Int($0.1)) > 25 }
      .prefix(32).count == 32
  }
}

extension Operator {
  // Some renderers return the containing view on the first hit test while
  // they resolve the child. Never press that ancestor or a coordinate.
  private func checkedHit(
    _ target: NavigationControl, in app: NSRunningApplication, view: Viewport,
    phrase: String, request: String
  ) async throws -> NavigationControl {
    let system = AXUIElementCreateSystemWide()
    for attempt in 0..<4 {
      if attempt > 0 { try await Task.sleep(nanoseconds: 55_000_000) }
      try tick("buttonCheck")
      let current = try Viewport.read(app)
      guard CFEqual(current.window, view.window), current.box == view.box else {
        throw Stop.changed
      }
      let fresh = try current.namedControl(phrase, in: app, request: request)
      try Sharing.check(app, current)
      guard fresh.matches(target) else { throw Stop.changed }
      try tick("hitTest")
      var hit: AXUIElement?
      guard
        AXUIElementCopyElementAtPosition(
          system, Float(fresh.box.midX), Float(fresh.box.midY), &hit) == .success, let hit
      else { throw Stop.changed }
      var pid: pid_t = 0
      guard AXUIElementGetPid(hit, &pid) == .success else { throw Stop.changed }
      if pid == ProcessInfo.processInfo.processIdentifier {
        try tick("overlayHit")
        throw Stop.changed
      }
      guard pid == app.processIdentifier else {
        try tick("covered")
        throw Stop.changed
      }
      if containsHit(fresh.element, hit: hit) { return fresh }
      try tick("differentControl")
    }
    throw Stop.changed
  }

  func navigate(
    _ app: NSRunningApplication, label: String, ink: Annotation, observed: NavigationControl? = nil,
    request: String = ""
  ) async throws {
    let phrase = normalized(label)
    try tick("locating")
    let view = try Viewport.read(app)
    let target = try view.namedControl(phrase, in: app, request: request)
    if let observed {
      guard observed.matches(target) else {
        throw Stop.changed
      }
    }
    let expected = try NavigationEffect.expected(
      target.role, selected: target.selected, expanded: target.expanded)
    try tick("buttonFound")
    pointer.hide()
    let before = try await eyes.take(containing: view.box)
    let region = try before.samples(in: target.box)
    guard Int(region.max() ?? 0) - Int(region.min() ?? 0) > 24 else { throw Stop.noTarget }
    try await pointer.move(to: target.box)
    pointer.hide()
    try await Task.sleep(for: .milliseconds(32))
    let fresh = try await checkedHit(
      target, in: app, view: view, phrase: phrase, request: request)
    try tick("checking")
    guard
      navigationLabel(phrase) || observed != nil
    else {
      ink.show(
        Ink(
          box: fresh.box, bounds: before.bounds, mark: .arrow, label: translated("Your click")),
        frame: before)
      throw Stop.manual
    }
    try ActionGuard.inputReady()
    guard AXUIElementPerformAction(fresh.element, kAXPressAction as CFString) == .success else {
      throw Stop.uncertain
    }
    AXTreeCache.shared.invalidate(pid: app.processIdentifier)
    try tick("verifying")
    let tree = try AXDestinationTree(app: app, view: view)
    if expected == .visual {
      // The control itself must visibly change. The rest of the window
      // may be animated or receiving unrelated notifications.
      try await Task.sleep(for: .milliseconds(350))
      try tree.validate()
      let after = try await eyes.take(containing: view.box)
      try tree.validate()
      guard try NavigationEffect.visiblyChanged(region, after.samples(in: target.box)) else {
        throw Stop.unconfirmed
      }
    } else {
      var stable = false
      for _ in 0..<18 {
        try await Task.sleep(for: .milliseconds(90))
        try tree.validate()
        guard ActionGuard.owns(fresh.element, app.processIdentifier),
          let window = child(fresh.element, kAXWindowAttribute), tree.same(window, view.window)
        else { throw Stop.changed }
        let role = axValueOf(fresh.element, kAXRoleAttribute) as? String
        let usesValue = fresh.role == .choice || fresh.role == .tab || role == kAXRadioButtonRole
        let checked = usesValue ? axValueOf(fresh.element, kAXValueAttribute) : nil
        let selected =
          (checked as? NSNumber)?.boolValue ?? (checked as? String).flatMap {
            ["0": false, "1": true, "true": true, "false": false][$0]
          } ?? axValueOf(fresh.element, kAXSelectedAttribute) as? Bool
        let result = expected.confirmed(
          selected: selected,
          expanded: axValueOf(fresh.element, kAXExpandedAttribute) as? Bool)
        if stable && result {
          pointer.showVerified(at: fresh.box)
          steps += 1
          try tick("pressed")
          return
        }
        stable = result
      }
      throw Stop.unconfirmed
    }
    pointer.showVerified(at: fresh.box)
    steps += 1
    try tick("pressed")
  }
}

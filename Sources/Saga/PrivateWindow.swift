import AppKit
import ApplicationServices
import Carbon

// Keep the requested mode independent from the model's website spelling.
// Removing it for a name comparison does not authorize an ordinary visit.
enum BrowsingMode {
  private static let qualifier =
    /\b(?:in private(?=[.,!?]*$)|(?:(?:in|on|using|with) )?(?:(?:a|an|the|new) ){0,2}(?:in[ -]?cognito|inprivate|privately|private(?= (?:browsing|browser|window|tab|mode)\b))(?: (?:browsing|browser))?(?: (?:window|tab|mode))?)\b/

  /// The request before this one was about a private window.
  static func wasPrivate(_ recent: [[String: String]]) -> Bool {
    recent.last { $0["source"] != "talk" }?["request"].map { isPrivate($0, recent: []) } ?? false
  }

  static func isPrivate(_ request: String, recent: [[String: String]]) -> Bool {
    let line = normalized(request)
    if line.firstMatch(of: qualifier) != nil { return true }
    // Talk with the Live voice in between doesn't make the next window an ordinary one.
    guard let last = recent.last(where: { $0["source"] != "talk" })?["request"],
      normalized(last).firstMatch(of: qualifier) != nil
    else { return false }
    let focus = line.replacing(/^(?:(?:no|sorry|actually|yes|okay|ok|please)[, ]+)+/, with: "")
    return focus.firstMatch(
      of:
        /^(?:i mean|i meant|the (?:site|website)|(?:open|visit|launch) (?:it|that)|try again)\b/
    ) != nil
      || (focus.wholeMatch(
        of: /[\p{L}\d.-]+(?:,? (?:the |a )?(?:[\p{L}\d-]+ ){0,3}(?:site|website|web app))?[.!?]*/)
        != nil
        && focus.firstMatch(of: /^(?:open|launch|visit|show|start|explain)\b/) == nil)
  }

  static func subject(_ request: String) -> String {
    normalized(normalized(request).replacing(qualifier, with: " ", maxReplacements: 1))
  }

  static func home(_ target: String, request: String, recent: [[String: String]], confirm: Bool)
    throws -> PublicHomepage?
  {
    let explicit = isPrivate(request, recent: recent)
    guard explicit || !target.isEmpty, Conversation.allowed(request),
      normalized(request).firstMatch(of: /\bwithout (?:a |an )?(?:private|incognito|inprivate)\b/)
        == nil
    else { throw Stop.siteName }
    let plain = subject(request)
    if plain.wholeMatch(
      of:
        /(?:(?:saga|please|can you|could you|would you)[, ]+)*(?:open|launch|bring up|start|create|make|give me)(?: (?:please|for me|now))*[ .!?]*/
    ) != nil {
      guard explicit, target.isEmpty, !confirm else { throw Stop.siteName }
      return nil
    }
    let prior = recent.map { record in
      var copy = record
      if let old = record["request"] { copy["request"] = subject(old) }
      return copy
    }
    return try PublicHomepage(host: target, request: plain, recent: prior, confirm: confirm)
  }

  static func command(_ label: String) -> Bool {
    label.lowercased().wholeMatch(
      of: /(?:open )?new (?:(?:(?:incognito|private(?: browsing)?|inprivate) )?window|tab)/) != nil
  }

  static func privateCommand(_ label: String) -> Bool {
    command(label) && normalized(label).firstMatch(of: /\b(?:incognito|private|inprivate)\b/) != nil
  }

  static func indicator(_ name: String) -> Bool {
    normalized(name).wholeMatch(
      of:
        /(?:incognito|private|private browsing|inprivate)(?: (?:mode|window|browsing window))?(?: \([0-9]{1,3}\))?/
    ) != nil
  }
}

// Only controls belonging to the browser's own toolbar count. A tab name,
// window title, document label or page pretending to be private cannot pass.
@MainActor struct BrowserToolbar {
  let marker: AXUIElement?
  let address: AXUIElement

  init(_ tree: AXDestinationTree, requirePrivate: Bool) throws {
    try tree.validate()
    try ActionGuard.noModal(tree.window)
    var markers = [AXUIElement]()
    var fields = [AXUIElement]()
    var remaining = 400
    func walk(_ item: AXUIElement, depth: Int, toolbar: Bool) throws {
      guard depth < 22, remaining > 0 else { throw Stop.privateWindow }
      remaining -= 1
      let info = try tree.kind(item)
      let role = info.role
      if role == "AXWebArea" || role == "AXTabGroup" || role == "AXLink"
        || axValueOf(item, "AXHidden") as? Bool == true
        || axValueOf(item, "AXVisible") as? Bool == false
      {
        return
      }
      if toolbar
        && [
          kAXButtonRole, kAXStaticTextRole, kAXMenuButtonRole, kAXPopUpButtonRole, kAXTextFieldRole,
          kAXComboBoxRole,
        ].contains(role)
      {
        guard let box = rect(item), tree.bounds.contains(box), try tree.inWindow(item),
          info.subrole != kAXSecureTextFieldSubrole
        else { return }
        let labels = [
          kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute,
          kAXPlaceholderValueAttribute,
        ]
        .compactMap { axValueOf(item, $0) as? String }
        if role == kAXTextFieldRole || role == kAXComboBoxRole {
          if labels.contains(where: {
            normalized($0).firstMatch(of: /\b(?:address|location|url|smart search|website name)\b/)
              != nil
          }) {
            fields.append(item)
          }
        } else if labels.contains(where: BrowsingMode.indicator) {
          markers.append(item)
        }
        return
      }
      guard
        [
          kAXWindowRole, kAXGroupRole, kAXToolbarRole, kAXSplitGroupRole, "AXLayoutArea",
          "AXLayoutItem",
        ].contains(role)
      else { return }
      for item in try tree.children(item, remaining: remaining) {
        try walk(item, depth: depth + 1, toolbar: toolbar || role == kAXToolbarRole)
      }
    }
    try walk(tree.window, depth: 0, toolbar: false)
    guard fields.count == 1, markers.count <= 1, !requirePrivate || markers.count == 1 else {
      throw Stop.privateWindow
    }
    marker = markers.first
    address = fields[0]
    try tree.validate()
  }

  // Some browsers expose the committed document on the window without
  // a web area. Never use typed address text alone as proof of arrival.
  func arrived(_ home: PublicHomepage, app: NSRunningApplication, window: AXUIElement) -> Bool {
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    if let focus = child(root, kAXFocusedUIElementAttribute), CFEqual(focus, address) {
      return false
    }
    guard let front = child(root, kAXFocusedWindowAttribute), CFEqual(front, window),
      axValueOf(address, kAXFocusedAttribute) as? Bool != true,
      let source = child(address, kAXWindowAttribute), CFEqual(source, window),
      axValueOf(window, "AXBusy") as? Bool != true,
      let raw = axValueOf(window, kAXDocumentAttribute),
      let document = (raw as? URL)?.absoluteString ?? raw as? String,
      let value = axValueOf(address, kAXValueAttribute) as? String
    else { return false }
    return Self.corresponds(home, document: document, address: value)
  }

  static func corresponds(_ home: PublicHomepage, document: String, address: String) -> Bool {
    guard let url = URL(string: document), home.matches(url), let host = url.host,
      !address.isEmpty, !address.contains(where: \.isWhitespace),
      !address.contains("://") || address.hasPrefix("https://"),
      let shown = URL(string: address.contains("://") ? address : "https://" + address)?.host
    else { return false }
    // Browsers shorten what they show: no https, no www, sometimes only the name of the site.
    return PublicHomepage.bare(shown) == PublicHomepage.bare(host)
  }

  func matches(_ other: Self) -> Bool {
    ForegroundBinding.same(marker, other.marker) && CFEqual(address, other.address)
  }
}

// An address completion panel can cover its own text field. A new
// passive overlay is harmless. A suggestion list must be dismissed
// and the address and keyboard recipient verified again before Return.
struct AddressPanel {
  let number: Int64
  let owner: pid_t
  let bounds: CGRect
  let layer: Int

  enum Disposition { case ready, dismiss }

  struct Content {
    private var remaining = 96
    private var rich = false
    private var list = false

    mutating func inspect(
      role: String, depth: Int, focused: Bool, selected: Bool, modal: Bool, count: Int
    ) throws {
      guard (0...18).contains(depth), (0..<remaining).contains(count),
        !selected, !modal, !focused || role == "AXWebArea",
        depth == 0 ? role == kAXWindowRole : role != kAXWindowRole
      else { throw Stop.coveredTarget }
      remaining -= 1
      switch role {
      case kAXWindowRole, kAXGroupRole: break
      case kAXListRole:
        rich = true
        list = true
      case kAXScrollAreaRole, "AXWebArea", kAXStaticTextRole, kAXButtonRole, kAXImageRole:
        rich = true
      default: throw Stop.coveredTarget
      }
    }

    func disposition() throws -> Disposition {
      guard !rich || list else { throw Stop.coveredTarget }
      return rich ? .dismiss : .ready
    }
  }

  func matches(
    _ window: WindowSurface, pid: pid_t, field: CGRect, below: Int64,
    previous: Set<Int64>
  ) -> Bool {
    owner == pid && layer == 0 && !previous.contains(number) && number != window.number
      && below == window.number && !field.isEmpty && bounds.contains(field)
      && window.bounds.contains(bounds) && bounds.height < window.bounds.height
  }

  static func visible(_ pid: pid_t) -> [Self] {
    let list =
      CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements],
        kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { row in
      guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
        let id = (row[kCGWindowNumber as String] as? NSNumber)?.int64Value,
        let layer = row[kCGWindowLayer as String] as? Int,
        let raw = row[kCGWindowBounds as String] as? [String: Any],
        let box = CGRect(dictionaryRepresentation: raw as CFDictionary)
      else { return nil }
      return Self(number: id, owner: pid, bounds: box, layer: layer)
    }
  }

  @MainActor static func verify(
    _ tree: AXDestinationTree, surface: WindowSurface,
    field: AXUIElement, overlay: Int, previous: Set<Int64>
  ) throws -> Disposition {
    let pid = tree.app.processIdentifier
    guard let box = rect(field), let primary = NSScreen.screens.first,
      previous.contains(surface.number)
    else { throw Stop.coveredTarget }
    let point = CGPoint(x: box.midX, y: primary.frame.maxY - box.midY)
    func next(_ number: Int) -> Int {
      let top = NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: number)
      return top == overlay
        ? NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: top) : top
    }
    let hit = next(0)
    guard let panel = visible(pid).first(where: { $0.number == Int64(hit) }),
      panel.matches(surface, pid: pid, field: box, below: Int64(next(hit)), previous: previous)
    else { throw Stop.coveredTarget }
    var item: AXUIElement?
    guard
      AXUIElementCopyElementAtPosition(
        AXUIElementCreateSystemWide(), Float(box.midX),
        Float(box.midY), &item) == .success, let item, ActionGuard.owns(item, pid),
      let popup = child(item, kAXWindowAttribute), !tree.same(popup, tree.window),
      rect(popup) == panel.bounds, axValueOf(popup, kAXModalAttribute) as? Bool != true
    else { throw Stop.coveredTarget }
    var content = Content()
    func inspect(_ node: AXUIElement, _ depth: Int) throws {
      try Task.checkCancellation()
      guard ActionGuard.owns(node, pid),
        let role = axValueOf(node, kAXRoleAttribute) as? String,
        let children = axValueOf(node, kAXChildrenAttribute) as? [AXUIElement]
      else { throw Stop.coveredTarget }
      try content.inspect(
        role: role, depth: depth,
        focused: axValueOf(node, kAXFocusedAttribute) as? Bool == true,
        selected: axValueOf(node, kAXSelectedAttribute) as? Bool == true,
        modal: axValueOf(node, kAXModalAttribute) as? Bool == true, count: children.count)
      for node in children { try inspect(node, depth + 1) }
    }
    try inspect(popup, 0)
    guard next(0) == hit, Int64(next(hit)) == surface.number else {
      throw Stop.coveredTarget
    }
    return try content.disposition()
  }
}

@MainActor struct PrivateWindow {
  let tree: AXDestinationTree
  let chrome: BrowserToolbar
  let surface: WindowSurface

  init(_ app: NSRunningApplication, view: Viewport, previous: [AXUIElement]) throws {
    guard !previous.contains(where: { CFEqual(view.window, $0) }),
      let surface = WindowSurface.visible(
        pid: app.processIdentifier, bounds: view.box, window: view.window)
    else { throw Stop.privateWindow }
    self.surface = surface
    tree = try AXDestinationTree(app: app, view: view)
    chrome = try BrowserToolbar(tree, requirePrivate: true)
  }

  func validate() throws {
    try tree.validate()
    guard
      WindowSurface.visible(
        pid: tree.app.processIdentifier, bounds: tree.bounds, window: tree.window) == surface,
      chrome.matches(try BrowserToolbar(tree, requirePrivate: true))
    else { throw Stop.privateWindow }
  }

  @discardableResult func checkAddress(
    _ expected: String, overlay: Int, previous: Set<Int64> = []
  ) throws -> AddressPanel.Disposition {
    try validate()
    let field = chrome.address
    let root = AXUIElementCreateApplication(tree.app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    guard let focus = child(root, kAXFocusedUIElementAttribute), tree.same(focus, field),
      axValueOf(field, kAXEnabledAttribute) as? Bool == true,
      axValueOf(field, kAXValueAttribute) as? String == expected,
      ActionGuard.settable(field, kAXValueAttribute)
    else { throw Stop.privateAddress }
    let event = try ComputerEvent(tree)
    do {
      try event.checkFocus(field, in: tree, overlay: overlay)
      return .ready
    } catch Stop.coveredTarget {
      guard !expected.isEmpty, !previous.isEmpty else { throw Stop.coveredTarget }
      let disposition = try AddressPanel.verify(
        tree, surface: surface, field: field, overlay: overlay, previous: previous)
      try validate()
      guard let stillFocused = child(root, kAXFocusedUIElementAttribute),
        tree.same(stillFocused, field),
        axValueOf(field, kAXValueAttribute) as? String == expected
      else { throw Stop.privateAddress }
      return disposition
    }
  }

  func navigate(_ home: PublicHomepage, op: Operator) async throws -> HomepageReceipt {
    let app = tree.app
    let address = home.url.absoluteString
    try op.tick("addressing")
    try OwnKeyboard.clear()
    try checkAddress("", overlay: op.pointer.overlayNumber)
    if let box = rect(chrome.address) { try await op.pointer.move(to: box) }
    let previous = Set(AddressPanel.visible(app.processIdentifier).map(\.number))
    try checkAddress("", overlay: op.pointer.overlayNumber)
    guard
      AXUIElementSetAttributeValue(
        chrome.address, kAXValueAttribute as CFString, address as CFString) == .success
    else { throw Stop.privateAddress }
    try await Task.sleep(for: .milliseconds(130))
    op.pointer.hide()
    if try checkAddress(address, overlay: op.pointer.overlayNumber, previous: previous) == .dismiss
    {
      try ComputerEvent.shortcut(CGKeyCode(kVK_Escape), flags: [], pid: app.processIdentifier)
      try await Task.sleep(for: .milliseconds(150))
      // Do not continue through a panel, a replacement suggestion or a
      // reverted field. No second address write or repeated keystroke.
      try checkAddress(address, overlay: op.pointer.overlayNumber)
    }
    try ComputerEvent.shortcut(CGKeyCode(kVK_Return), flags: [], pid: app.processIdentifier)
    try op.tick("verifying")
    for _ in 0..<55 {
      try await Task.sleep(for: .milliseconds(150))
      try tree.validate()
      guard let view = try? Viewport.read(app), tree.same(view.window, tree.window) else {
        continue
      }
      guard
        let receipt = try HomepageReceipt.observe(
          home, app: app, view: view, surface: surface, bound: chrome)
      else { continue }
      try validate()
      try await Task.sleep(for: .milliseconds(190))
      try receipt.validate()
      try validate()
      try await op.pointer.arrive(in: app, window: tree.window)
      try receipt.validate()
      try validate()
      return receipt
    }
    throw Stop.privateUnverified
  }
}

extension BrowserTarget {
  @MainActor static func forWindow(
    _ requested: String?, request: String, front: NSRunningApplication?
  ) throws -> BrowserTarget {
    if requested == nil, let front, let active = installed.first(where: { $0.matches(front) }) {
      return active
    }
    return try resolve(requested, request: request)
  }

  // Activate the browser without opening the proposed destination. A
  // signed-in tab must never receive the URL as a fallback.
  @MainActor func activateForMenu() async throws -> NSRunningApplication {
    try ActionGuard.inputReady()
    let workspace = NSWorkspace.shared
    let original = workspace.frontmostApplication
    if let original, matches(original) { return original }
    let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter(
      matches)
    let app: NSRunningApplication
    if let existing = candidates.first {
      guard candidates.count == 1, existing.activate(options: []) else { throw Stop.focus }
      app = existing
    } else {
      let configuration = NSWorkspace.OpenConfiguration()
      configuration.activates = true
      app = try await workspace.openApplication(at: url, configuration: configuration)
    }
    guard matches(app) else { throw Stop.browser }
    for _ in 0..<38 {
      try await Task.sleep(for: .milliseconds(125))
      let front = workspace.frontmostApplication
      guard front == app || front == original else { throw Stop.focus }
      if front == app, app.isActive { return app }
    }
    throw Stop.windowNotReady
  }
}

extension Operator {
  private func windowMenu(in app: NSRunningApplication) throws -> ApplicationMenu {
    let menu: ApplicationMenu
    do {
      menu = try ApplicationMenu(
        app, sections: ["file", "window", "tab"], allowing: BrowsingMode.command)
    } catch Stop.noTarget { throw Stop.privateWindow }
    guard (1...25).contains(menu.commands.count),
      menu.commands.contains(where: { BrowsingMode.privateCommand($0.label) })
    else { throw Stop.privateWindow }
    return menu
  }

  private func openWindow(_ id: String, from menu: ApplicationMenu) async throws -> PrivateWindow {
    buttonPresses.requested += 1
    try tick("pointing")
    let app = menu.source.app
    let command = try menu.resolve(id, rechecking: windowMenu(in: app))
    guard BrowsingMode.privateCommand(command.label) else { throw Stop.privateWindow }
    if let box = rect(command.section) { try await pointer.move(to: box) }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    let fresh = try menu.resolve(id, rechecking: windowMenu(in: app))
    guard let previous = axValueOf(root, kAXWindowsAttribute) as? [AXUIElement],
      previous.allSatisfy({ ActionGuard.owns($0, app.processIdentifier) }),
      menu.source.window.map({ source in previous.contains(where: { CFEqual($0, source) }) })
        ?? true
    else { throw Stop.focus }
    try menu.source.validate()
    try ActionGuard.inputReady()
    buttonPresses.sent += 1
    guard AXUIElementPerformAction(fresh.element, kAXPressAction as CFString) == .success
    else { throw Stop.privateWindow }
    try tick("verifying")
    var created: AXUIElement?
    for _ in 0..<32 {
      try await Task.sleep(for: .milliseconds(120))
      guard NSWorkspace.shared.frontmostApplication == app, !app.isTerminated else {
        throw Stop.focus
      }
      guard let view = try? Viewport.read(app) else { continue }
      if let created, !CFEqual(created, view.window) { throw Stop.focus }
      if previous.contains(where: { CFEqual($0, view.window) }) { continue }
      created = view.window
      guard let window = try? PrivateWindow(app, view: view, previous: previous) else { continue }
      try await Task.sleep(for: .milliseconds(170))
      try window.validate()
      buttonPresses.verified += 1
      steps += 1
      navigationSteps.append("press")
      return window
    }
    throw Stop.privateWindow
  }

  func visitPrivately(
    _ home: PublicHomepage?, in area: CGRect, using browser: BrowserTarget,
    brain: Brain, validate: () throws -> Void
  ) async throws -> LiveOutcome {
    try validate()
    if let home { try await reviewHomepage(home, in: area, privately: true, validate: validate) }
    try validate()
    try tick("opening")
    let app = try await browser.activateForMenu()
    try tick("inspecting")
    let menu = try windowMenu(in: app)
    try tick("reasoning")
    let choice = try await brain.ask([
      "turn": 1, "result": "observed", "controls": [String](), "commands": menu.wire,
    ])
    try menu.source.validate()
    if choice["type"] == "result" { throw Stop.policy(choice["status"]) }
    guard choice["type"] == "step", choice["turn"] == "2", choice["op"] == "press",
      choice["other"] == "", choice["fast"] == "false", choice["deferScreen"] == "true",
      let id = choice["target"]
    else { throw Stop.privateWindow }
    rounds += 1
    let window = try await openWindow(id, from: menu)
    let receipt: HomepageReceipt?
    if let home {
      receipt = try await window.navigate(home, op: self)
      steps += 1
    } else {
      receipt = nil
      try await pointer.arrive(in: app, window: window.tree.window)
    }
    try window.validate()
    try receipt?.validate()
    let completed = try await brain.ask([
      "turn": 2, "controls": [String](), "result": "opened",
      "visited": [
        "host": home?.host ?? "", "approved": home?.review ?? false, "privateWindow": true,
        "command": id,
      ] as Payload,
    ])
    guard completed["type"] == "complete" else { throw Stop.privateUnverified }
    try window.validate()
    try receipt?.validate()
    try tick("completed")
    verifiedHomepage = home?.host
    verifiedPrivateWindow = true
    verifiedSpeechName = home?.host.split(separator: ".").first.map(String.init)
    return .complete
  }
}

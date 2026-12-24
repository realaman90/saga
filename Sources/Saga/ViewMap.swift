import AppKit
import ApplicationServices

enum ZoomDirection: String, CaseIterable {
  case zoomIn, zoomOut

  var label: String { self == .zoomOut ? "Zoom out" : "Zoom in" }

  // A press on an icon must be corroborated by the zoom group, not
  // mistaken for a close button, delete button or arithmetic operation.
  static func label(_ value: String) -> Self? {
    let name = normalized(value)
    guard name.utf16.count <= 82 else { return nil }
    let stripped = name.replacing(
      /(?:\s*(?:[—–-]|,)?\s*[\[(]?\s*(?:command|cmd|ctrl|control|⌘|⌃)(?:\s*(?:shift|⇧))?\s*[+-]?\s*[-−+=]\s*[\])]?)?[.…) ]*$/,
      with: "")
    switch stripped {
    case "zoom out", "decrease zoom", "reduce zoom", "zoom out of canvas", "zoom out of page":
      return .zoomOut
    case "zoom in", "increase zoom", "zoom into canvas", "zoom into page": return .zoomIn
    default: return nil
    }
  }

  static func symbol(_ name: String) -> Self? {
    switch normalized(name) {
    case "-", "−", "–", "﹣": return .zoomOut
    case "+", "＋": return .zoomIn
    default: return nil
    }
  }

  static func reading(_ value: String) -> Double? {
    let text = normalized(value)
    guard
      let match = text.wholeMatch(
        of: /(?:(?:zoom|scale|zoom level)[: ]+)?(\d{1,5}(?:[.,]\d{1,2})?)\s*%/),
      let n = Double(match.1.replacingOccurrences(of: ",", with: ".")), (0.01...10000).contains(n)
    else { return nil }
    return n
  }

  // A percentage alone might be opacity, battery or volume. Opening a
  // menu needs an explicit zoom label and one consistent current value.
  static func disclosure(_ labels: [String]) -> Double? {
    let names = labels.map(normalized).filter { !$0.isEmpty }
    let readings = names.compactMap(reading)
    guard let value = readings.first, readings.allSatisfy({ $0 == value }),
      names.contains(where: { $0 == "zoom" || $0.hasPrefix("zoom ") || $0.hasPrefix("zoom:") }),
      names.allSatisfy({ $0 == "zoom" || $0 == "zoom level" || reading($0) == value })
    else { return nil }
    return value
  }

  func confirms(_ before: Double, _ after: Double) -> Bool {
    guard before.isFinite, after.isFinite, before > 0, after > 0 else { return false }
    return self == .zoomOut ? after < before : after > before
  }
}

// Short-lived and local only. AXDocument can be either a URL or a string.
// Compare the entire value, including any query and fragment.
struct ViewDocument: Equatable {
  private let address: String?

  init(_ value: Any?) {
    address = (value as? URL)?.absoluteString ?? value as? String
  }

  init(window: AXUIElement?) {
    self.init(window.flatMap { axValueOf($0, kAXDocumentAttribute) })
  }
}

// The document, window and compositor identity are held locally for the
// entire operation, including both sides of any wait for a model.
@MainActor struct ViewBinding {
  let tree: AXDestinationTree
  let surface: WindowSurface
  let document: FormDocument?
  let region: CGRect
  var root: AXUIElement { document?.root ?? tree.window }
  var app: NSRunningApplication { tree.app }

  init(_ app: NSRunningApplication) throws {
    let tree = try AXDestinationTree(app: app, view: Viewport.read(app))
    try tree.validate()
    try ActionGuard.noModal(tree.window)
    guard
      let surface = WindowSurface.visible(
        pid: app.processIdentifier, bounds: tree.bounds, window: tree.window)
    else { throw Stop.changed }
    self.tree = tree
    self.surface = surface
    var candidates = [FormDocument]()
    var remaining = 640
    func visit(_ node: AXUIElement, _ depth: Int) throws {
      guard depth <= 28, remaining > 0 else { throw Stop.unreadable }
      remaining -= 1
      let role = try tree.kind(node).role
      if role == "AXWebArea" {
        if let page = FormDocument(node, in: tree) { candidates.append(page) }
        return
      }
      if [
        kAXToolbarRole, kAXButtonRole, kAXStaticTextRole, kAXTextFieldRole,
        kAXTextAreaRole, kAXImageRole, "AXCanvas", "AXList", "AXTable", "AXOutline",
      ].contains(role) {
        return
      }
      for child in try tree.children(node, remaining: remaining) {
        try visit(child, depth + 1)
      }
    }
    if BrowserTarget.installed.contains(where: { $0.matches(app) }) {
      try visit(tree.window, 0)
      guard candidates.count == 1 else { throw Stop.unreadable }
    }
    document = candidates.first
    region = document.flatMap { rect($0.root)?.intersection(tree.bounds) } ?? tree.bounds
    try validate()
  }

  func validate() throws {
    try tree.validate()
    try ActionGuard.noModal(tree.window)
    guard
      WindowSurface.visible(
        pid: app.processIdentifier, bounds: tree.bounds, window: tree.window) == surface
    else { throw Stop.changed }
    if let document {
      try document.validate(tree)
      guard rect(document.root)?.intersection(tree.bounds) == region else { throw Stop.changed }
    }
  }

  func capture(_ eyes: Eyes) async throws -> Frame {
    try validate()
    let frame = try await eyes.isolated(app, view: tree.view)
    try validate()
    guard frame.bounds == tree.bounds, !frame.protectedBackground else { throw Stop.changed }
    return frame
  }
}

struct ZoomMeter: Equatable {
  let box: CGRect
  let value: Double
  func nearby(_ button: CGRect) -> Bool {
    let gap = max(0, max(box.minX - button.maxX, button.minX - box.maxX))
    return abs(box.midY - button.midY) <= max(13, button.height / 2) && gap < 105
  }
  func matches(_ other: Self) -> Bool {
    abs(box.midY - other.box.midY) < 8 && abs(box.midX - other.box.midX) < 32
  }
}

@MainActor struct ViewMap {
  struct Disclosure {
    let element: AXUIElement
    let parent: AXUIElement
    let meter: ZoomMeter
    let enabled: Bool
    func same(_ other: Self) -> Bool {
      CFEqual(element, other.element) && CFEqual(parent, other.parent)
        && meter == other.meter && enabled == other.enabled
    }
  }

  struct Button {
    let direction: ZoomDirection
    let element: AXUIElement
    let parent: AXUIElement
    let box: CGRect
    let enabled: Bool
    let symbolOnly: Bool
    let menu: Bool
    func same(_ other: Self) -> Bool {
      CFEqual(element, other.element) && CFEqual(parent, other.parent) && box == other.box
        && direction == other.direction && enabled == other.enabled
        && symbolOnly == other.symbolOnly && menu == other.menu
    }
  }
  let binding: ViewBinding
  private(set) var buttons = [Button]()
  private(set) var disclosures = [Disclosure]()
  private var readings = [ZoomMeter]()
  private(set) var ignored = [CGRect]()
  private(set) var canvases = [CGRect]()
  private(set) var figures = [CGRect]()
  private var sensitiveLabels = [CGRect]()
  private(set) var textFrames = [String: CGRect]()
  private var repeats = Set<String>()

  init(_ binding: ViewBinding) throws {
    self.binding = binding
    try binding.validate()
    var budget = 1900
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    try visit(binding.root, nil, depth: 0, budget: &budget, deadline: deadline)
    let all = buttons
    // A standalone minus or plus could have any meaning. Only offer the
    // paired controls when they surround a verified percentage indicator.
    buttons = all.filter { button in
      !button.symbolOnly
        || readings.contains { meter in
          meter.nearby(button.box)
            && all.contains {
              $0.direction != button.direction && meter.nearby($0.box)
                && min(button.box.midX, $0.box.midX) < meter.box.midX
                && max(button.box.midX, $0.box.midX) > meter.box.midX
            }
        }
    }
    try binding.validate()
  }

  private mutating func visit(
    _ el: AXUIElement, _ parent: AXUIElement?, depth: Int,
    budget: inout Int, deadline: ContinuousClock.Instant
  ) throws {
    try Task.checkCancellation()
    guard depth < 32, budget > 0, .now < deadline else { throw Stop.unreadable }
    budget -= 1
    let tree = binding.tree
    let kind = try tree.kind(el)
    let role = kind.role
    if axValueOf(el, "AXHidden") as? Bool == true || axValueOf(el, "AXVisible") as? Bool == false {
      return
    }
    if parent != nil
      && (role == "AXWebArea" || role == kAXSheetRole || role == "AXAlertDialog"
        || role == "AXDialog" || kind.subrole == kAXDialogSubrole
        || axValueOf(el, kAXModalAttribute) as? Bool == true)
    {
      if role == "AXWebArea" {
        if let b = rect(el) { ignored.append(b) }
        return
      }
      throw Stop.focus
    }
    let region = binding.region
    let raw = rect(el)
    if let b = raw, !b.intersects(region) { return }
    if role == kAXToolbarRole, let b = raw, b.height < region.height * 0.3 {
      ignored.append(b)
    }
    if [
      kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, kAXScrollBarRole, "AXLink",
      kAXCheckBoxRole, kAXRadioButtonRole, "AXToggleButton",
    ].contains(role) {
      if let b = raw { ignored.append(b) }
      return
    }
    if role == "AXCanvas" || kind.subrole == "AXCanvas"
      || ((role == kAXGroupRole || role == kAXImageRole)
        && normalized(axValueOf(el, kAXRoleDescriptionAttribute) as? String ?? "") == "canvas")
    {
      if let b = raw?.intersection(region), b.width >= 90, b.height >= 56, try tree.inWindow(el) {
        canvases.append(b)
      }
      return
    }
    if role == kAXImageRole || role == "AXFigure" {
      if let b = raw?.intersection(region), b.width >= 90, b.height >= 56,
        try tree.inWindow(el),
        try tree.names(el).contains(where: {
          normalized($0).firstMatch(
            of: /\b(?:diagram|flow[ -]?chart|graph|chart|drawing|mind[ -]?map|sketch)\b/) != nil
        })
      {
        figures.append(b)
      }
      return
    }
    let popup = role == kAXPopUpButtonRole || role == kAXMenuButtonRole
    if popup || [kAXStaticTextRole, kAXButtonRole, kAXMenuItemRole, kAXSliderRole].contains(role) {
      guard let b = raw, region.contains(b), let parent else { return }
      var names = try tree.names(el)
      if role == kAXStaticTextRole && names.contains(where: Sharing.sensitive) {
        sensitiveLabels.append(b)
      }
      if role != kAXStaticTextRole {
        ignored.append(b)
        for key in [kAXHelpAttribute, kAXValueAttribute, kAXValueDescriptionAttribute] {
          if let value = axValueOf(el, key) as? String, !value.isEmpty { names.append(value) }
        }
      }
      if role == kAXButtonRole && !names.contains(where: { ZoomDirection.reading($0) != nil }) {
        let children = try tree.children(el, remaining: budget)
        if children.count == 1, let inner = children.first,
          try tree.kind(inner).role == kAXStaticTextRole
        {
          let innerNames = try tree.names(inner)
          if names.isEmpty || innerNames.contains(where: { ZoomDirection.reading($0) != nil }) {
            names.append(contentsOf: innerNames)
          }
        }
      }
      if popup, let value = ZoomDirection.disclosure(names),
        try tree.url(el) == nil, try tree.inWindow(el)
      {
        let state = try tree.state(el, parent: parent)
        guard !state.hidden, state.box == b else { return }
        disclosures.append(
          Disclosure(
            element: el, parent: parent, meter: ZoomMeter(box: b, value: value),
            enabled: state.press && state.enabled == true))
      }
      if let value = names.compactMap(ZoomDirection.reading).first {
        readings.append(ZoomMeter(box: b, value: value))
      } else if role == kAXStaticTextRole, let name = names.first, name.utf16.count <= 120,
        name.count > 2, b.width > 20, b.height > 8, !Sharing.sensitive(name)
      {
        if textFrames[name] != nil { repeats.insert(name) }
        if !repeats.contains(name) { textFrames[name] = b } else { textFrames[name] = nil }
      }
      guard role == kAXButtonRole || role == kAXMenuItemRole,
        !ButtonPolicy.windowControl(kind.subrole), !names.isEmpty,
        names.allSatisfy({ !Sharing.sensitive($0) }), try tree.url(el) == nil,
        try tree.inWindow(el)
      else { return }
      let directions = names.compactMap { ZoomDirection.label($0) ?? ZoomDirection.symbol($0) }
      guard let dir = directions.first, directions.count == names.count,
        directions.allSatisfy({ $0 == dir })
      else { return }
      let symbol = !names.contains { ZoomDirection.label($0) != nil }
      guard role != kAXMenuItemRole || !symbol else { return }
      let state = try tree.state(el, parent: parent)
      guard !state.hidden, state.box == b else { return }
      buttons.append(
        Button(
          direction: dir, element: el, parent: parent, box: b,
          enabled: state.press && state.enabled == true,
          symbolOnly: symbol, menu: role == kAXMenuItemRole))
      return
    }
    for child in try tree.children(el, remaining: budget) {
      try visit(child, el, depth: depth + 1, budget: &budget, deadline: deadline)
    }
  }

  func meter(near box: CGRect) -> ZoomMeter? {
    let nearby = readings.filter { $0.nearby(box) }
    guard let first = nearby.first,
      nearby.allSatisfy({ $0.matches(first) && $0.value == first.value })
    else { return nil }
    return first
  }

  func checkLabels(in area: CGRect) throws {
    guard !sensitiveLabels.contains(where: { $0.intersects(area) }) else { throw Stop.sensitive }
  }

  var diagramRegion: CGRect? {
    let surfaces = canvases.isEmpty ? figures : canvases
    guard let first = surfaces.first else { return binding.region }
    if surfaces.allSatisfy({ $0.equalTo(first) }) { return first }
    return nil
  }
}

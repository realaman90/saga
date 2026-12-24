import AppKit
import ApplicationServices
import Carbon
import os

private let draftSessionLog = Logger(subsystem: "com.realaman90.saga", category: "draft")

// Each edit stays bound to one browser window and document. Open-canvas
// sessions support both shapes and safe inline text labels (e.g. architecture diagrams).
@MainActor final class DraftSession {
  let app: NSRunningApplication
  let view: Viewport
  let page: WebPage
  let labels: [String]
  let canvas: Bool
  let allowOpenText: Bool
  var toolBoxes: [String: CGRect] { tools.mapValues(\.box) }
  var region: CGRect { DraftPolicy.editorBox(page.box) }
  private var tools = [String: DraftTool]()
  private var layout = [String: CGRect]()
  private func palette() throws -> [String: DraftTool] {
    try DraftTool.available(in: page, app: app, matching: layout, forButtons: canvas)
  }
  private var lastFrame: Frame?
  private var pendingCheck: (clip: CGRect, beforeClip: [UInt8], region: CGRect, beforeRegion: [UInt8])?
  private var written = Set<String>()
  private var initialOccupancyChecked = false
  private var initialOccupancy: DraftPolicy.CanvasOccupancy?

  func resetPending() {
    pendingCheck = nil
  }

  // A new tab can report its final URL before the editor mounts. Wait
  // only for the initial palette, never retry a gesture or reopen the tab.
  func waitForPalette() async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    repeat {
      try validate()
      if try !palette().isEmpty { return }
      try await Task.sleep(for: .milliseconds(120))
    } while ContinuousClock.now < deadline
    throw Stop.drawingTools
  }

  init(
    app: NSRunningApplication, original: NSRunningApplication, browser: BrowserTarget,
    lookup: SiteLookup, domain: String, labels: [String]
  ) throws {
    guard browser.separateProfile, browser.matches(app), browser.matches(original),
      original.processIdentifier != app.processIdentifier
    else { throw Stop.focus }
    let v = try Viewport.read(app)
    guard let p = try WebPage.read(app, in: v), lookup.homepage(p.url) == domain
    else { throw Stop.changed }
    self.app = app
    self.view = v
    self.page = p
    self.labels = labels
    self.canvas = false
    self.allowOpenText = false
  }

  init(app: NSRunningApplication, view: Viewport, page: WebPage, allowOpenText: Bool = true) throws {
    self.app = app
    self.view = view
    self.page = page
    labels = []
    canvas = true
    self.allowOpenText = allowOpenText
    try validate()
  }

  func validate() throws {
    try Task.checkCancellation()
    guard !app.isTerminated, NSWorkspace.shared.frontmostApplication == app,
      CGPreflightScreenCaptureAccess(), AXIsProcessTrusted()
    else { throw Stop.focus }
    let now = try Viewport.read(app)
    guard CFEqual(now.window, view.window), now.box == view.box else { throw Stop.changed }
    try Sharing.check(app, now)
    try page.verify(app, now)
  }

  // A new board can open with a welcome picture over it, as Excalidraw does. It looks like
  // somebody's drawing that fills the board, but it goes as soon as a tool is picked. So pick
  // one and look again before the board counts as full. A real drawing is still there then.
  func lookPastWelcome(_ frame: Frame, op: Operator) async throws -> Frame {
    guard canvas, !initialOccupancyChecked, pendingCheck == nil,
      DraftPolicy.canvasOccupancy(frame: frame, region: region)?.freeBand == "full"
    else { return frame }
    let found = try palette()
    guard let label = DraftPolicy.shapeTool(in: Array(found.keys)), let tool = found[label],
      !tool.selected
    else { return frame }
    let before = found.first { $0.value.selected }?.key
    do {
      let stroke = try DraftStroke(app: app, box: view.box, window: view.window)
      try op.tick("selectingTool")
      try await op.pointer.move(to: tool.box)
      try await verify(tool, label: label, stroke: stroke, op: op)
      guard AXUIElementPerformAction(tool.element, kAXPressAction as CFString) == .success
      else { return frame }
      try await op.pointer.clicked()
      for wait in [140, 160, 240] {
        try await Task.sleep(for: .milliseconds(wait))
        try validate()
        let now = try await op.eyes.isolated(app, view: view)
        if DraftPolicy.canvasOccupancy(frame: now, region: region)?.freeBand != "full" {
          return now
        }
      }
      // It is somebody's work after all. Put the tool back the way it was.
      if let before, let old = try palette()[before] {
        _ = AXUIElementPerformAction(old.element, kAXPressAction as CFString)
        try await Task.sleep(for: .milliseconds(90))
      }
      return try await op.eyes.isolated(app, view: view)
    } catch let stop as Stop {
      // Not being able to look is no reason to stop. The board then counts as full, as before.
      draftSessionLog.notice("could not look past a welcome: \(String(describing: stop), privacy: .public)")
      try validate()
      return try await op.eyes.isolated(app, view: view)
    }
  }

  // Bind the available tools and image to a single observation. A gesture
  // consumes that observation. Another gesture needs a fresh checked image.
  func inspect(_ frame: Frame) throws -> [String: Any]? {
    try validate()
    guard frame.bounds == view.box, !frame.protectedBackground else { throw Stop.sensitive }
    if let check = pendingCheck {
      let afterClip = try frame.samples(in: check.clip)
      let afterRegion = try frame.samples(in: check.region)
      guard DraftPolicy.changed(check.beforeClip, afterClip)
        || DraftPolicy.changed(check.beforeRegion, afterRegion)
      else { throw Stop.editUnverified }
      pendingCheck = nil
    }
    tools = try palette()
    if layout.isEmpty { layout = toolBoxes }
    lastFrame = frame
    guard !tools.isEmpty else { return nil }
    if canvas && (!initialOccupancyChecked || initialOccupancy?.freeBand == "full") {
      initialOccupancyChecked = true
      initialOccupancy = DraftPolicy.canvasOccupancy(frame: frame, region: region)
    }
    var result: [String: Any] = [
      "tools": Array(tools.keys.sorted()), "width": Int(region.width),
      "height": Int(region.height), "captions": labels,
    ]
    if let occ = initialOccupancy {
      result["occupied"] = occ.occupied
      result["freeBand"] = occ.freeBand
    }
    return result
  }

  func apply(tool label: String, payload: String, op: Operator) async throws {
    try validate()
    guard let observed = tools[label], let frame = lastFrame, pendingCheck == nil
    else { throw Stop.noTarget }
    let gesture = try DraftGesture.decode(payload, labels: labels, allowOpenText: allowOpenText)
    if canvas && gesture.end == nil && !(allowOpenText && gesture.text != nil) {
      throw Stop.unsupported
    }
    let (a, b) = try gesture.points(in: region)
    if let text = gesture.text, !allowOpenText, written.contains(text) { throw Stop.unsupported }
    lastFrame = nil
    tools.removeAll()
    // If a prior text box in Excalidraw is still focused, blur it cleanly with Escape
    // before selecting the next tool instead of aborting with Stop.focus.
    if let priorInput = focusedElement(), isInput(priorInput) {
      try? ComputerEvent.shortcut(CGKeyCode(kVK_Escape), flags: [], pid: app.processIdentifier)
      try await Task.sleep(for: .milliseconds(80))
    }
    try op.tick("selectingTool")
    try await op.pointer.move(to: observed.box)
    try op.tick("toolRecheck")
    try validate()
    let fresh = try palette()
    guard let tool = fresh[label], tool.matches(observed) || tool.sameLayout(observed) else {
      try op.tick(fresh[label] == nil ? "paletteChanged" : "toolChanged")
      throw Stop.changed
    }
    let stroke = try DraftStroke(app: app, box: view.box, window: view.window)
    try await verify(tool, label: label, stroke: stroke, op: op)
    if !tool.selected {
      try Task.checkCancellation()
      guard AXUIElementPerformAction(tool.element, kAXPressAction as CFString) == .success
      else { throw Stop.noTarget }
      try await op.pointer.clicked()
    }
    try op.tick("checkingTool")
    for attempt in 0..<4 {
      try await Task.sleep(for: .milliseconds(90))
      try validate()
      let current = try palette()
      if current[label]?.selected == true { break }
      if attempt == 3 {
        try op.tick(current.isEmpty ? "paletteLost" : "selectionUnchanged")
        throw Stop.noTarget
      }
    }
    try op.tick("checkingSurface")
    let gestureBox = CGRect(origin: a, size: .zero)
      .union(CGRect(origin: b ?? a, size: .zero))
      .insetBy(dx: -36, dy: -36)
    let previousProtected = op.pointer.protectedArea
    op.pointer.protectedArea = region.union(gestureBox)
    defer { op.pointer.protectedArea = previousProtected }
    op.pointer.willApproach(region.union(gestureBox))
    try await Task.sleep(for: .milliseconds(24))
    try await op.pointer.move(to: CGRect(origin: a, size: .zero))
    let clip = affectedArea(a, b)
    let regionBox = region.intersection(page.box)
    let previous = try frame.samples(in: clip)
    var latest = try await op.eyes.isolated(app, view: view)
    try validate()
    var before = try latest.samples(in: clip)
    var beforeRegion = try latest.samples(in: regionBox)
    // Selecting a tool can hide the empty document's hints. Allow up to two
    // brief settling reads so Excalidraw's fade-out doesn't cause spurious stops.
    if DraftPolicy.changed(previous, before) {
      try op.tick("surfaceSettling")
      for settleAttempt in 0..<2 {
        try await Task.sleep(for: .milliseconds(110))
        let settled = try await op.eyes.isolated(app, view: view)
        try validate()
        let nextSamples = try settled.samples(in: clip)
        if !DraftPolicy.changed(before, nextSamples) { break }
        before = nextSamples
        beforeRegion = try settled.samples(in: regionBox)
        latest = settled
        if settleAttempt == 1 {
          try await Task.sleep(for: .milliseconds(120))
          let finalSettled = try await op.eyes.isolated(app, view: view)
          before = try finalSettled.samples(in: clip)
          beforeRegion = try finalSettled.samples(in: regionBox)
        }
      }
    }
    guard try palette()[label]?.selected == true
    else { throw Stop.changed }
    try op.tick("surfaceHit")
    let target = try await settledSurface(from: a, to: b)
    var prior = focusedElement()
    if let existing = prior, isInput(existing) {
      for _ in 0..<2 {
        try? ComputerEvent.shortcut(CGKeyCode(kVK_Escape), flags: [], pid: app.processIdentifier)
        try await Task.sleep(for: .milliseconds(55))
        prior = focusedElement()
        if prior.map({ !isInput($0) }) ?? true { break }
      }
      if let still = prior, isInput(still) { throw Stop.focus }
    }
    try validate()
    op.pointer.willApproach(region.union(gestureBox))
    try op.tick(b == nil ? "placing" : "dragging")
    try await stroke.apply(a, b, pointer: op.pointer) {
      try self.validate()
      try op.tick("surfaceRecheck")
      guard CFEqual(target, try self.surface(at: a)) else { throw Stop.changed }
      try op.tick("windowHit")
    }
    try await Task.sleep(for: .milliseconds(60))
    if let text = gesture.text {
      try op.tick("inlineText")
      try await insert(text, at: a, prior: prior, op: op)
      written.insert(text)
    } else if allowOpenText {
      // Deselect newly drawn shapes so Excalidraw's inspector panel closes and
      // selection handles do not interfere with subsequent shapes or labels.
      try? ComputerEvent.shortcut(CGKeyCode(kVK_Escape), flags: [], pid: app.processIdentifier)
      try await Task.sleep(for: .milliseconds(35))
    }
    try validate()
    pendingCheck = (clip: clip, beforeClip: before, region: regionBox, beforeRegion: beforeRegion)
    try op.tick("checkingPixels")
    try await Task.sleep(for: .milliseconds(90))
  }

  // Bind the semantic press to the observed control in this exact window.
  // Never send a coordinate click to compensate for an ambiguous AX hit.
  private func verify(_ tool: DraftTool, label: String, stroke: DraftStroke, op: Operator)
    async throws
  {
    for (attempt, delay) in DraftTool.delays.enumerated() {
      if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
      try op.tick("toolHit")
      let point = tool.probePoint(attempt)
      func probe() throws -> DraftTool.Proof {
        try validate()
        guard let current = try palette()[label],
          current.matches(tool) || current.sameLayout(tool)
        else { throw Stop.changed }
        guard stroke.owns(point, overlay: op.pointer.overlayNumber) else { return .covered }
        return current.proof(at: point, in: app, canvasRoot: page.root, pageBox: page.box)
      }
      func probeCleared() async throws -> DraftTool.Proof {
        var result = try probe()
        if result == .overlay {
          try op.tick(result.stage)
          result = try await op.pointer.clearForProbe(probe)
        }
        return result
      }
      let proof = try await probeCleared()
      try op.tick(proof.stage)
      if proof == .exact || proof == .decoration || proof == .backgroundCanvas {
        // A separate, non-interactive icon or full-page background canvas behind
        // a floating toolbar must still resolve to the same tool after settling.
        // Press only the verified AX tool element, never a raw coordinate.
        if proof == .decoration || proof == .backgroundCanvas {
          try await Task.sleep(for: .milliseconds(25))
          let again = try await probeCleared()
          guard again == .decoration || again == .exact || again == .backgroundCanvas else {
            throw Stop.unverifiedTool
          }
        }
        try validate()
        guard let current = try palette()[label],
          current.matches(tool) || current.sameLayout(tool),
          stroke.owns(point, overlay: op.pointer.overlayNumber)
        else { throw Stop.changed }
        return
      }
      if proof == .covered { throw Stop.coveredTarget }
      guard proof.canRetry else { throw Stop.unverifiedTool }
    }
    throw Stop.unverifiedTool
  }

  private func affectedArea(_ a: CGPoint, _ b: CGPoint?) -> CGRect {
    let patch: CGRect
    if let b {
      patch = CGRect(origin: a, size: .zero).union(.init(origin: b, size: .zero)).insetBy(
        dx: -16, dy: -16)
    } else {
      // Center symmetrically around the click so container-bound text (which
      // editors like Excalidraw center inside a rectangle) stays in bounds.
      patch = CGRect(x: a.x - 160, y: a.y - 60, width: 320, height: 120)
    }
    return patch.intersection(page.box)
  }

  // A browser can initially expose only the enclosing web area while it
  // resolves the hit. Require two consecutive matching observations.
  private func settledSurface(from a: CGPoint, to b: CGPoint?) async throws -> AXUIElement {
    // Check the whole path on each sample, sharing one settling interval.
    var last: AXUIElement?
    for _ in 0..<4 {
      try validate()
      let current = try surface(at: a)
      var consistent = true
      if let b {
        for f in [0.25, 0.5, 0.75, 1.0] {
          let p = CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
          if !CFEqual(current, try surface(at: p)) {
            consistent = false
            break
          }
        }
      }
      if consistent, let last, CFEqual(last, current) { return current }
      last = consistent ? current : nil
      try await Task.sleep(for: .milliseconds(25))
    }
    throw Stop.changed
  }

  // Reject a toolbar, modal, link, field, overlying window or webpage frame
  // even when a model places its coordinate in the approved central area.
  private func surface(at p: CGPoint) throws -> AXUIElement {
    let hit = try DraftTool.hit(p, app)
    guard let role = axValueOf(hit, kAXRoleAttribute) as? String,
      [kAXGroupRole, kAXImageRole, "AXWebArea", "AXCanvas"].contains(role),
      let bounds = rect(hit), bounds.width >= page.box.width * 0.55,
      bounds.height >= page.box.height * 0.45, bounds.contains(p),
      belongs(hit), axValueOf(hit, kAXSubroleAttribute) as? String != kAXDialogSubrole
    else { throw Stop.noTarget }
    return hit
  }
  private func belongs(_ element: AXUIElement) -> Bool {
    var current: AXUIElement? = element
    for _ in 0..<18 {
      guard let node = current else { return false }
      if CFEqual(node, page.root) { return true }
      let role = axValueOf(node, kAXRoleAttribute) as? String
      guard
        !["AXWebArea", "AXLink", kAXButtonRole, kAXSheetRole, "AXDialog", "AXForm"].contains(
          role ?? ""),
        axValueOf(node, kAXSubroleAttribute) as? String != kAXDialogSubrole
      else { return false }
      current = child(node, kAXParentAttribute)
    }
    return false
  }
  private func focusedElement() -> AXUIElement? {
    child(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute)
  }
  private func isInput(_ item: AXUIElement) -> Bool {
    let role = axValueOf(item, kAXRoleAttribute) as? String
    return role == kAXTextAreaRole || role == kAXTextFieldRole
  }
  private func insert(_ text: String, at point: CGPoint, prior: AXUIElement?, op: Operator)
    async throws
  {
    for _ in 0..<8 {
      try await Task.sleep(for: .milliseconds(50))
      try validate()
      guard let field = focusedElement() else {
        try op.tick("missingFocus")
        continue
      }
      guard isInput(field) else {
        try op.tick(prior.map { CFEqual(field, $0) } == true ? "sameFocus" : "nonTextFocus")
        continue
      }
      guard let box = elementBox(field, allowCaret: true) else {
        try op.tick("missingCaret")
        continue
      }
      try op.tick("inlineField")
      let isNewField = allowOpenText || (prior.map({ !CFEqual($0, field) }) ?? true)
      let inCanvas = belongs(field)
      let isSecure = (axValueOf(field, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
      let isEmpty = ((axValueOf(field, kAXValueAttribute) as? String) ?? "").isEmpty
      let isFocused = (axValueOf(field, kAXFocusedAttribute) as? Bool) == true
      let policyOk = DraftPolicy.field(
        box, within: page.box, at: point,
        secure: isSecure, empty: isEmpty, focused: isFocused,
        openCanvas: allowOpenText)
      guard isNewField, inCanvas, policyOk else {
        draftSessionLog.notice(
          "inlineField rejected: new=\(isNewField, privacy: .public) inCanvas=\(inCanvas, privacy: .public) sec=\(isSecure, privacy: .public) empty=\(isEmpty, privacy: .public) foc=\(isFocused, privacy: .public) box=(\(Int(box.minX), privacy: .public),\(Int(box.minY), privacy: .public),\(Int(box.width), privacy: .public)x\(Int(box.height), privacy: .public)) pt=(\(Int(point.x), privacy: .public),\(Int(point.y), privacy: .public))"
        )
        throw Stop.focus
      }
      try op.tick("inlineWrite")
      var wrote = false
      var settable = DarwinBoolean(false)
      if !allowOpenText,
        AXUIElementIsAttributeSettable(field, kAXValueAttribute as CFString, &settable) == .success,
        settable.boolValue,
        AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString)
          == .success
      {
        try await Task.sleep(for: .milliseconds(90))
        try validate()
        if let focused = focusedElement(), CFEqual(focused, field),
          (axValueOf(field, kAXValueAttribute) as? String) == text
        {
          wrote = true
        }
      }
      if !wrote {
        // Web canvas editors (like Excalidraw's React textarea) respond reliably
        // to real Unicode key events rather than AXValue mutation alone.
        try await ComputerEvent.unicode(text, pid: app.processIdentifier)
        try await Task.sleep(for: .milliseconds(90))
        try validate()
      }
      try op.tick("inlineBlur")
      _ = AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanFalse)
      try await Task.sleep(for: .milliseconds(80))
      try validate()
      if let focused = focusedElement(), CFEqual(focused, field) {
        if allowOpenText {
          try? ComputerEvent.shortcut(CGKeyCode(kVK_Escape), flags: [], pid: app.processIdentifier)
          try await Task.sleep(for: .milliseconds(90))
          try validate()
        } else {
          // Some web editors only relinquish focus to another element.
          // Transfer focus to the known palette without invoking anything.
          guard let button = try palette().values.first(where: { $0.selected }),
            AXUIElementSetAttributeValue(
              button.element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
          else { throw Stop.uncertain }
          try await Task.sleep(for: .milliseconds(90))
          try validate()
          guard let now = focusedElement(), !isInput(now) else { throw Stop.uncertain }
        }
      }
      if allowOpenText {
        // Send one Escape after committing inline text to clear active selection
        // handles so the left inspector closes and subsequent gestures land cleanly.
        try? ComputerEvent.shortcut(CGKeyCode(kVK_Escape), flags: [], pid: app.processIdentifier)
        try await Task.sleep(for: .milliseconds(70))
        try validate()
      }
      return
    }
    throw Stop.noTarget
  }
}

extension Operator {
  // Reuse a matching open document. A named public editor can also be
  // opened directly, without searching or switching browser profiles.
  func drawingCanvas(
    host: String, request: String, recent: [[String: String]] = [], currentHost: String? = nil,
    in area: CGRect, access: DocumentAccess, startingDocument: ViewDocument?,
    validate: () throws -> Void
  ) async throws -> DraftSession {
    let home =
      host.isEmpty
      ? nil
      : try PublicHomepage(
        host: host, request: request, recent: recent, confirm: false, namedEditor: true,
        currentHost: currentHost)
    try validate()
    let active = NSWorkspace.shared.frontmostApplication
    let browser = try BrowserTarget.forWindow(nil, request: request, front: active)
    if let active, browser.matches(active) {
      let view = try await access.controls(
        active, request: request, startingDocument: startingDocument)
      try validate()
      if let page = try WebPage.read(active, in: view), home?.containsEditor(page.url) != false {
        return try DraftSession(app: active, view: view, page: page)
      }
    }
    guard let home else { throw Stop.pageControls }
    access.restore()
    let arrival = try await visitHomepage(home, in: area, using: browser, validate: validate)
    taskTrace?.record(.openPage)
    navigationSteps.append("homepage")
    let view = try await access.controls(arrival.app, request: request, startingDocument: nil)
    try arrival.validate()
    guard let page = try WebPage.read(arrival.app, in: view), home.containsEditor(page.url) else {
      throw Stop.pageControls
    }
    let canvas = try DraftSession(app: arrival.app, view: view, page: page)
    try await canvas.waitForPalette()
    return canvas
  }

  func drawingObservation(
    _ draft: DraftSession, turn: Int, result: String, sharing: Sharing, brain: Brain
  ) async throws -> Payload {
    try draft.validate()
    try tick("isolating")
    let frame = try await draft.lookPastWelcome(
      eyes.isolated(draft.app, view: draft.view), op: self)
    let available = try draft.inspect(frame)
    if draft.canvas && available == nil { throw Stop.drawingTools }
    navigationCounts = ["tools": draft.toolBoxes.count]
    var payload: Payload = ["turn": turn, "result": result, "controls": [String]()]
    payload["draft"] = available
    payload["foreground"] = NavigationPolicy.appName(draft.app)
    if sharing == .display {
      let checked = try await ScreenCheck.observation(
        until: .now.advanced(by: .seconds(7)), closeUp: true, observing: draft.canvas,
        visualQuestion: false, hasControls: available != nil,
        preparing: ReaderPreparation.shared.preparing,
        display: { throw Stop.sensitive }, isolate: { { try await frame.checkedJPEG() } },
        validateControls: draft.validate)
      if let checked {
        payload["isolated"] = true
        payload["image"] = checked.image
        if brain.liveTurn?.video == true {
          brain.liveTurn?.shareFrame(checked.image)
        }
      } else {
        brain.usedControlsOnly()
      }
    }
    try draft.validate()
    return payload
  }
}

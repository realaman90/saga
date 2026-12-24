import AppKit
import ApplicationServices

enum WindowAction: String, CaseIterable {
  case minimize, restore, fullScreen, exitFullScreen
  var effect: ActionOffer.Effect {
    switch self {
    case .minimize: return .minimized
    case .restore: return .restored
    case .fullScreen: return .fullScreen
    case .exitFullScreen: return .windowed
    }
  }
  var changesSpace: Bool { self == .fullScreen || self == .exitFullScreen }
  var attribute: String { changesSpace ? "AXFullScreen" : kAXMinimizedAttribute }
  var desired: Bool { self == .minimize || self == .fullScreen }
  var buttonAttribute: String? {
    switch self {
    case .minimize: return kAXMinimizeButtonAttribute
    case .fullScreen, .exitFullScreen: return "AXFullScreenButton"
    case .restore: return nil
    }
  }
  func matchesButton(role: String?, subrole: String?, enabled: Bool?) -> Bool {
    guard let buttonAttribute else { return false }
    return role == kAXButtonRole && subrole == buttonAttribute && enabled == true
  }

  func usesLastWindow(_ request: String) -> Bool {
    self == .restore
      && request.lowercased().firstMatch(
        of: /\b(?:current|this|active|foreground|focused|frontmost)\b/) == nil
  }

  // An explicit mode overrides the state of this particular window.
  // Without a verified history, a plain restore only leaves the Dock.
  static func restoreFullScreen(_ request: String, wasFullScreen: Bool) -> Bool {
    let text = request.lowercased()
    if text.firstMatch(of: /\b(?:windowed|out of full[ -]?screen)\b/) != nil { return false }
    if text.firstMatch(of: /\b(?:in|into|to) full[ -]?screen\b/) != nil { return true }
    return wasFullScreen
  }

  // Verify a transition of the requested property. A vanished window or
  // an unrelated focus change can never stand in for the property itself.
  struct State: Equatable {
    let minimized: Bool
    let fullScreen: Bool
  }
  // A single model-selected minimize may require an OS transition first.
  // Restoring that same window can reverse this transition after focus
  // has been independently confirmed.
  func prerequisite(_ state: State) -> WindowAction? {
    self == .minimize && state.fullScreen && !state.minimized ? .exitFullScreen : nil
  }

  // Accessibility can expose an empty window list for a different
  // Space. A named app may be brought forward to resolve that absence.
  // Never pick among multiple candidates, revive a minimized window,
  // or turn a dialog into a target.
  func canReveal(
    named: Bool, front: Bool, count: Int, minimized: Bool?,
    fullScreen: Bool?, modal: Bool?
  ) -> Bool {
    guard named, !front, self == .minimize || self == .exitFullScreen else { return false }
    if count == 0 { return true }
    return count == 1 && modal == false && minimized != true && fullScreen == true
  }

  func checkStart(_ state: State) throws {
    if !changesSpace && state.fullScreen { throw Stop.fullScreenWindow }
    if changesSpace && state.minimized { throw Stop.noTarget }
    guard !matches(state) else { throw Stop.alreadySet }
  }
  func matches(_ state: State) -> Bool {
    changesSpace
      ? (!state.minimized && state.fullScreen == desired)
      : (!state.fullScreen && state.minimized == desired)
  }
  // AppKit can expose a miniaturized standard window as AXDialog. Only
  // accept that subrole while minimized and explicitly non-modal. A normal
  // dialog, sheet, or merely missing focus is never a window receipt.
  static func eligible(role: String?, subrole: String?, minimized: Bool?, modal: Bool?) -> Bool {
    guard role == kAXWindowRole, modal != true else { return false }
    return subrole == kAXStandardWindowSubrole
      || (minimized == true && subrole == kAXDialogSubrole && modal == false)
  }
  func permits(request: String, target: String) -> Bool {
    let line = request.lowercased()
    guard !Sharing.sensitive(line),
      line.firstMatch(
        of:
          /\b(?:not|never|avoid|except|unless|without|don['’]?t|every|all|both|trash|backup|deleted|defaults|session|version|file|tab|undo|how (?:to|can i|do i|would i|should i)|tell me how|what (?:is|does)|explain|tutorial)\b/
      ) == nil,
      target.isEmpty || NavigationPolicy.exactWindow(target, in: request)
        || AppRequest(request).map({ AppRequest.key($0.heard) == AppRequest.key(target) }) == true
    else { return false }
    let full = line.firstMatch(of: /\bfull[ -]?screen\b/) != nil
    let exit = line.firstMatch(of: /\b(?:exit|leave|quit|disable|end|off|out of|windowed)\b/) != nil
    switch self {
    case .minimize:
      return line.firstMatch(
        of:
          /\b(?:minimi[sz]e|miniaturi[sz]e|collapse (?:the |this )?window)\b|(?:\b(?:cmd|command)\b|⌘)(?: +plus +|[ +\-]*)m\b/
      ) != nil
    case .restore:
      return AppRequest.windowWording(line).firstMatch(
        of: /\b(?:restore|unminimi[sz]e|deminiaturi[sz]e)\b/) != nil
    case .fullScreen: return full && !exit
    case .exitFullScreen: return full && exit
    }
  }
}

// Some windows expose a dedicated traffic-light button and a read-only
// state. Resolve the standard attribute on this window alone, never a
// similarly named control, generic zoom button or guessed screen position.
@MainActor struct WindowButton {
  let action: WindowAction
  let window: AXUIElement
  let button: AXUIElement
  let pid: pid_t

  init(_ action: WindowAction, window: AXUIElement, pid: pid_t) throws {
    guard let key = action.buttonAttribute, let button = child(window, key),
      ActionGuard.owns(window, pid), ActionGuard.owns(button, pid),
      action.matchesButton(
        role: axValueOf(button, kAXRoleAttribute) as? String,
        subrole: axValueOf(button, kAXSubroleAttribute) as? String,
        enabled: axValueOf(button, kAXEnabledAttribute) as? Bool),
      let owner = child(button, kAXWindowAttribute) ?? child(button, kAXParentAttribute),
      CFEqual(owner, window), axValueOf(button, "AXHidden") as? Bool != true,
      axValueOf(button, "AXVisible") as? Bool != false,
      let frame = rect(window), let box = rect(button), !box.isEmpty, frame.contains(box)
    else { throw Stop.unsupported }
    var actions: CFArray?
    guard AXUIElementCopyActionNames(button, &actions) == .success,
      (actions as? [String])?.contains(kAXPressAction) == true
    else { throw Stop.unsupported }
    self.action = action
    self.window = window
    self.button = button
    self.pid = pid
  }
  func press() throws {
    let current = try Self(action, window: window, pid: pid)
    guard CFEqual(current.button, button) else { throw Stop.changed }
    try ActionGuard.inputReady()
    guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
      throw Stop.uncertain
    }
  }
}

extension NavigationPolicy {
  static func exactWindow(_ name: String, in request: String) -> Bool {
    let text = request.lowercased()
    let label = name.lowercased()
    guard !label.isEmpty, label.utf16.count <= 80,
      label == label.precomposedStringWithCompatibilityMapping,
      label.wholeMatch(of: /[\p{L}\p{M}\p{N} .+&’'()_-]+/) != nil,
      !Sharing.sensitive(label), let r = text.range(of: label)
    else { return false }
    if let c = text[..<r.lowerBound].last, !c.isWhitespace && !"\"'‘“(".contains(c) { return false }
    if let c = text[r.upperBound...].first, !c.isWhitespace && !"\"'’”).,!?".contains(c) {
      return false
    }
    return true
  }
}

// A minimized window can cease to be focused and disappear from the list
// of on-screen rectangles. Hold the original AX identity, never an index.
// No title, document contents or coordinates are retained for restoration.
@MainActor final class WindowBookmark {
  struct Entry {
    let app: NSRunningApplication
    let element: AXUIElement
    let wasFullScreen: Bool
    let until: ContinuousClock.Instant
  }
  private var last: Entry?
  func record(_ app: NSRunningApplication, _ element: AXUIElement, wasFullScreen: Bool) {
    last = Entry(
      app: app, element: element, wasFullScreen: wasFullScreen,
      until: .now.advanced(by: .seconds(120)))
  }
  func recent() -> Entry? {
    guard let last, .now < last.until, !last.app.isTerminated else {
      last = nil
      return nil
    }
    return last
  }
  func clear(_ app: NSRunningApplication, _ element: AXUIElement) {
    if let saved = last, saved.app == app, CFEqual(saved.element, element) { last = nil }
  }
}

@MainActor private struct WindowBinding {
  let app: NSRunningApplication
  let element: AXUIElement
  let root: AXUIElement
  let origin: pid_t?
  let requiresFocus: Bool
  let frame: CGRect?
  let wasFullScreen: Bool

  static func resolve(
    _ action: WindowAction, target: String, request: String, bookmark: WindowBookmark?
  ) async throws -> WindowBinding {
    try ActionGuard.inputReady()
    let space = NSWorkspace.shared
    let front = space.frontmostApplication
    let remembered = action.usesLastWindow(request) ? bookmark?.recent() : nil
    if action == .restore, target.isEmpty, remembered == nil,
      request.lowercased().firstMatch(of: /\b(?:it|that|last|previous)\b/) != nil
    {
      throw Stop.noRecentWindow
    }
    let selected: NSRunningApplication
    if !target.isEmpty {
      let matches = space.runningApplications.filter { app in
        app.activationPolicy == .regular && app != .current && !app.isTerminated
          && [app.localizedName, app.bundleURL?.deletingPathExtension().lastPathComponent]
            .compactMap { $0 }.contains { AppRequest.key($0) == AppRequest.key(target) }
      }
      guard matches.count <= 1 else { throw Stop.appAmbiguous }
      guard let match = matches.first else { throw Stop.appTarget }
      selected = match
    } else if let remembered {
      selected = remembered.app
    } else {
      guard let front else { throw Stop.focus }
      selected = front
    }
    guard selected != .current, selected.activationPolicy == .regular,
      !selected.isHidden, !selected.isTerminated,
      NavigationPolicy.appName(selected) != nil
    else { throw Stop.sensitive }
    let pid = selected.processIdentifier
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.35)
    let windows = try standardWindows(root, pid: pid)
    let focused = child(root, kAXFocusedWindowAttribute)
    let chosen: AXUIElement
    let requireFocus = action != .restore && selected == front
    let prior = remembered.flatMap { $0.app == selected ? $0 : nil }
    if let prior {
      guard windows.contains(where: { CFEqual($0, prior.element) }) else { throw Stop.changed }
      chosen = prior.element
    } else if requireFocus {
      guard let focused, windows.contains(where: { CFEqual($0, focused) }) else { throw Stop.focus }
      chosen = focused
    } else {
      let matches = windows.filter {
        axValueOf($0, kAXMinimizedAttribute) as? Bool == (action == .restore)
      }
      if matches.isEmpty, let origin = front?.processIdentifier,
        action == .minimize || action == .exitFullScreen
      {
        let all = try ownedWindows(root, pid: pid)
        let candidate = all.first
        guard
          action.canReveal(
            named: !target.isEmpty, front: selected == front, count: all.count,
            minimized: candidate.flatMap { axValueOf($0, kAXMinimizedAttribute) as? Bool },
            fullScreen: candidate.flatMap { axValueOf($0, "AXFullScreen") as? Bool },
            modal: candidate.flatMap { axValueOf($0, kAXModalAttribute) as? Bool })
        else {
          if all.count == 1, let candidate, action == .minimize,
            axValueOf(candidate, kAXMinimizedAttribute) as? Bool == true
          {
            throw Stop.alreadySet
          }
          throw Stop.noTarget
        }
        let expected = candidate ?? focused ?? child(root, kAXMainWindowAttribute)
        if let expected {
          guard ActionGuard.owns(expected, pid),
            axValueOf(expected, kAXRoleAttribute) as? String == kAXWindowRole,
            axValueOf(expected, kAXMinimizedAttribute) as? Bool != true,
            axValueOf(expected, kAXModalAttribute) as? Bool != true
          else { throw Stop.noTarget }
          try Sharing.check(selected, Viewport(window: expected, box: rect(expected) ?? .zero))
        }
        let revealed = try await activateForSpace(
          selected, root: root, origin: origin, expected: expected)
        // No prior window identity was available. Only a sole, stable
        // full-screen window explains this cross-Space discovery.
        guard try revealed.state(.exitFullScreen, before: true).fullScreen else {
          throw Stop.changed
        }
        return revealed
      }
      if action == .restore && matches.count != 1 {
        throw matches.isEmpty ? Stop.noMinimizedWindow : Stop.multipleMinimized
      }
      guard matches.count == 1, let match = matches.first else { throw Stop.noTarget }
      chosen = match
    }
    // A named background app can be minimized directly. A Space
    // transition additionally requires a verified foreground handoff.
    return WindowBinding(
      app: selected, element: chosen, root: root,
      origin: front?.processIdentifier, requiresFocus: requireFocus, frame: rect(chosen),
      wasFullScreen: prior?.wasFullScreen ?? false)
  }

  private static func ownedWindows(_ root: AXUIElement, pid: pid_t) throws -> [AXUIElement] {
    guard let all = axValueOf(root, kAXWindowsAttribute) as? [AXUIElement],
      all.count <= 128, all.allSatisfy({ ActionGuard.owns($0, pid) })
    else { throw Stop.noTarget }
    return all
  }

  private static func standardWindows(_ root: AXUIElement, pid: pid_t) throws -> [AXUIElement] {
    try ownedWindows(root, pid: pid).filter {
      WindowAction.eligible(
        role: axValueOf($0, kAXRoleAttribute) as? String,
        subrole: axValueOf($0, kAXSubroleAttribute) as? String,
        minimized: axValueOf($0, kAXMinimizedAttribute) as? Bool,
        modal: axValueOf($0, kAXModalAttribute) as? Bool)
    }
  }

  // Keep the original application and AX object across Space changes.
  // Refresh only the geometry, never look up a replacement window by title.
  func focusedBinding() throws -> WindowBinding {
    guard !app.isTerminated, app.isActive, NSWorkspace.shared.frontmostApplication == app,
      let current = child(root, kAXFocusedWindowAttribute), CFEqual(current, element),
      let newFrame = rect(element), !newFrame.isEmpty
    else { throw Stop.focus }
    return WindowBinding(
      app: app, element: element, root: root, origin: app.processIdentifier,
      requiresFocus: true, frame: newFrame, wasFullScreen: wasFullScreen)
  }

  func prepareSpaceChange() async throws -> WindowBinding {
    if requiresFocus { return self }
    try ActionGuard.inputReady()
    // Check origin, ownership and modal state without requiring focus yet.
    let before = try state(.minimize, before: true)
    guard !before.minimized, let origin else { throw Stop.focus }
    let candidates = try Self.standardWindows(root, pid: app.processIdentifier).filter {
      axValueOf($0, kAXMinimizedAttribute) as? Bool != true
    }
    guard candidates.count == 1, let only = candidates.first, CFEqual(only, element),
      NSWorkspace.shared.frontmostApplication?.processIdentifier == origin
    else { throw Stop.focus }
    let ready = try await Self.activateForSpace(app, root: root, origin: origin, expected: element)
    guard try ready.state(.minimize, before: true) == before else { throw Stop.changed }
    return ready
  }

  // Only request activation while the original process still owns focus.
  // Never send a reopen event, or search for the target again by name.
  private static func activate(
    _ app: NSRunningApplication, origin: pid_t, expected: AXUIElement?, onScreen: Bool
  ) async throws -> FocusReceipt {
    try ActionGuard.inputReady()
    guard !app.isTerminated, !app.isHidden,
      NSWorkspace.shared.frontmostApplication?.processIdentifier == origin,
      app.activate(options: [])
    else { throw Stop.focus }
    var handoff = FocusTransition(origin: origin, expected: app.processIdentifier)
    for _ in 0..<38 {
      try await Task.sleep(for: .milliseconds(80))
      if try handoff.check(NSWorkspace.shared.frontmostApplication?.processIdentifier) {
        return try await FocusReceipt.wait(for: app, matching: expected, onScreen: onScreen)
      }
    }
    throw Stop.focus
  }

  private static func activateForSpace(
    _ app: NSRunningApplication, root: AXUIElement, origin: pid_t, expected: AXUIElement?
  ) async throws -> WindowBinding {
    let proof = try await activate(app, origin: origin, expected: expected, onScreen: false)
    let pid = app.processIdentifier
    var previous: CGRect?
    for _ in 0..<32 {
      try await Task.sleep(for: .milliseconds(90))
      try proof.validate()
      let visible = try standardWindows(root, pid: pid).filter {
        axValueOf($0, kAXMinimizedAttribute) as? Bool != true
      }
      guard visible.count <= 1 else { throw Stop.noTarget }
      guard let only = visible.first, CFEqual(only, proof.window), let frame = rect(only),
        !frame.isEmpty
      else {
        previous = nil
        continue
      }
      if previous == frame {
        return WindowBinding(
          app: app, element: only, root: root, origin: pid,
          requiresFocus: true, frame: frame, wasFullScreen: false)
      }
      previous = frame
    }
    throw Stop.windowNotReady
  }

  func restoreFocus(after proof: ActionReceipt) async throws -> FocusReceipt {
    try ActionGuard.inputReady()
    try ActionGuard.noModal(element)
    try proof.validate()
    if NSWorkspace.shared.frontmostApplication == app {
      return try await FocusReceipt.wait(for: app, matching: element, onScreen: true)
    }
    guard let origin else { throw Stop.focus }
    return try await Self.activate(app, origin: origin, expected: element, onScreen: true)
  }

  func state(_ action: WindowAction, before: Bool) throws -> WindowAction.State {
    try Task.checkCancellation()
    let id = app.processIdentifier
    guard !app.isTerminated, !app.isHidden, AXIsProcessTrusted(),
      ActionGuard.owns(element, id),
      try Self.standardWindows(root, pid: id).contains(where: { CFEqual(element, $0) }),
      let minimized = axValueOf(element, kAXMinimizedAttribute) as? Bool
    else { throw Stop.changed }
    let current = NSWorkspace.shared.frontmostApplication?.processIdentifier
    if before && current != origin { throw Stop.focus }
    if action.changesSpace || (before && requiresFocus) {
      guard app.isActive, current == id,
        let window = child(root, kAXFocusedWindowAttribute), CFEqual(window, element)
      else { throw Stop.focus }
    }
    if !minimized {
      guard let currentFrame = rect(element), !currentFrame.isEmpty,
        !before || frame == currentFrame,
        NSScreen.screens.contains(where: { flip($0.frame).intersects(currentFrame) })
      else { throw Stop.changed }
    }
    let full = axValueOf(element, "AXFullScreen") as? Bool
    guard !action.changesSpace || full != nil else { throw Stop.unsupported }
    try Sharing.check(app, Viewport(window: element, box: frame ?? .zero))
    if before {
      do { try ActionGuard.noModal(element) } catch Stop.focus { throw Stop.windowDialog }
    }
    return .init(minimized: minimized, fullScreen: full == true)
  }
}

extension Operator {
  func changeWindow(
    _ action: WindowAction, target: String, request: String, bookmark: WindowBookmark? = nil
  ) async throws -> ActionReceipt {
    guard action.permits(request: request, target: target) else { throw Stop.windowRequest }
    try tick("windowAction")
    var bound = try await WindowBinding.resolve(
      action, target: target, request: request, bookmark: bookmark)
    if action.changesSpace { bound = try await bound.prepareSpaceChange() }
    let start = try bound.state(action, before: true)
    let prerequisite = action.prerequisite(start)
    if let prerequisite {
      bound = try await bound.prepareSpaceChange()
      guard try bound.state(prerequisite, before: true) == start else { throw Stop.changed }
      try tick("leavingFullScreen")
      let exit = try await transition(prerequisite, target: target, bound: bound)
      try exit.validate()
      taskTrace?.record(.leaveFullScreen)
      steps += 1
      do {
        bound = try bound.focusedBinding()
        try ActionGuard.inputReady()
        try exit.validate()
        guard
          try bound.state(action, before: true)
            == WindowAction.State(
              minimized: false, fullScreen: false)
        else { throw Stop.changed }
      } catch is CancellationError { throw CancellationError() } catch { throw Stop.leftFullScreen }
    }
    let result: ActionReceipt
    do {
      try tick("windowAction")
      result = try await transition(action, target: target, bound: bound)
    } catch is CancellationError { throw CancellationError() } catch {
      if prerequisite != nil { throw Stop.leftFullScreen }
      throw error
    }
    steps += 1
    if action == .minimize {
      try result.validate()
      bookmark?.record(bound.app, bound.element, wasFullScreen: start.fullScreen)
    }
    if action == .restore {
      let restored = try await finishRestore(result, bound: bound, request: request)
      try restored.validate()
      try await pointer.arrive(in: bound.app, window: bound.element)
      try restored.validate()
      bookmark?.clear(bound.app, bound.element)
      return restored
    }
    return result
  }

  // A cleared AXMinimized flag can leave the window behind another app.
  // Keep the user's single restore operation on the wire and bind its
  // receipt to both the final state and the actual foreground window.
  private func finishRestore(
    _ restored: ActionReceipt, bound: WindowBinding, request: String
  ) async throws -> ActionReceipt {
    var reachedFront = false
    do {
      try tick("restoringFocus")
      var focus = try await bound.restoreFocus(after: restored)
      try restored.validate()
      try focus.validate()
      taskTrace?.record(.restore)
      var state = restored
      if WindowAction.restoreFullScreen(request, wasFullScreen: bound.wasFullScreen) {
        reachedFront = true
        try tick("restoringFullScreen")
        let current = try bound.focusedBinding()
        try focus.validate()
        try restored.validate()
        state = try await transition(.fullScreen, target: restored.offer.target, bound: current)
        steps += 1
        focus = try await FocusReceipt.wait(
          for: bound.app, matching: bound.element, onScreen: true)
      }
      let receipt = ActionReceipt(offer: restored.offer, other: "") { [state, focus] in
        try state.validate()
        try focus.validate()
      }
      try receipt.validate()
      if reachedFront { taskTrace?.record(.enterFullScreen) }
      return receipt
    } catch is CancellationError { throw CancellationError() } catch Stop.cancelled {
      throw Stop.cancelled
    } catch {
      throw reachedFront ? Stop.restoreFullScreen : Stop.restoreFocus
    }
  }

  private func transition(_ action: WindowAction, target: String, bound: WindowBinding)
    async throws -> ActionReceipt
  {
    guard !action.changesSpace || bound.requiresFocus else { throw Stop.focus }
    let initial = try bound.state(action, before: true)
    try action.checkStart(initial)
    let button =
      ActionGuard.settable(bound.element, action.attribute)
      ? nil : try WindowButton(action, window: bound.element, pid: bound.app.processIdentifier)
    if action != .restore {
      let control = try? WindowButton(action, window: bound.element, pid: bound.app.processIdentifier)
      try await pointer.arrive(in: bound.app, window: bound.element, at: control.flatMap { rect($0.button) })
    }
    var handoff = FocusTransition(origin: bound.origin, expected: bound.app.processIdentifier)
    return try await ActionReceipt.perform(
      ActionOffer(op: action.rawValue, target: target, effect: action.effect),
      attempts: action.changesSpace ? 58 : 30,
      prepare: {
        try ActionGuard.inputReady()
        guard try bound.state(action, before: true) == initial else { throw Stop.changed }
        guard button != nil || ActionGuard.settable(bound.element, action.attribute) else {
          throw Stop.unsupported
        }
      },
      issue: {
        // Never retry with the other mechanism after an uncertain dispatch.
        if let button {
          try button.press()
        } else {
          try ActionGuard.inputReady()
          guard
            AXUIElementSetAttributeValue(
              bound.element, action.attribute as CFString,
              action.desired ? kCFBooleanTrue : kCFBooleanFalse) == .success
          else { throw Stop.uncertain }
        }
        try self.tick("verifying")
        try await Task.sleep(for: .milliseconds(action.changesSpace ? 520 : 300))
      },
      evidence: {
        do {
          if action == .restore {
            _ = try handoff.check(NSWorkspace.shared.frontmostApplication?.processIdentifier)
          }
          guard action.matches(try bound.state(action, before: false)) else { return nil }
          if action.changesSpace {
            guard let box = rect(bound.element), !box.isEmpty else { return nil }
            return .windowFrame(box)
          }
          return .state
        } catch Stop.noTarget { return nil } catch Stop.changed { return nil }
      })
  }
}

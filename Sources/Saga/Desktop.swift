import AppKit
import ApplicationServices

// Each goal names a target. It can never include a coordinate, keystroke,
// executable path, URL, AX reference, script or a second source of instructions.
struct Goal: Decodable {
  enum Verb: String, Decodable {
    case focus, tile, left, right, maximize, scrollDown, scrollUp, find, click
    case arrow, circle, star, underline, check, earlier, later, highlight
  }
  let op: Verb
  let target: String
  var other: String = ""
  static func decode(_ raw: String) throws -> [Goal] {
    guard raw.utf8.count <= 8192,
      let list = try? JSONDecoder().decode([Goal].self, from: Data(raw.utf8)),
      (1...6).contains(list.count)
    else { throw Stop.unsupported }
    for (index, goal) in list.enumerated() {
      for word in [goal.target, goal.other] {
        guard word.count <= 100, word.rangeOfCharacter(from: .controlCharacters) == nil,
          !word.contains("/"), !word.contains("://")
        else { throw Stop.unsupported }
      }
      if (goal.op == .tile) != !goal.other.isEmpty { throw Stop.unsupported }
      switch goal.op {
      case .left, .right, .maximize, .scrollUp, .scrollDown: break
      case .earlier, .later: guard index == list.count - 1 else { throw Stop.unsupported }
      default: guard !normalized(goal.target).isEmpty else { throw Stop.unsupported }
      }
    }
    return list
  }
}

func titleMatches(_ candidate: String, _ requested: String) -> Bool {
  let title = normalized(candidate).replacing(/\s+(?:[–—-]\s*)?[0-9]+\s+pages?$/, with: "")
  let target = normalized(requested)
  if target.isEmpty { return false }
  if title == target { return true }
  return (title as NSString).deletingPathExtension == target
}

func windowMatches(_ window: AXUIElement, _ name: String) -> Bool {
  if titleMatches(axValueOf(window, kAXTitleAttribute) as? String ?? "", name) { return true }
  guard let raw = axValueOf(window, kAXDocumentAttribute) as? String, let path = URL(string: raw),
    path.isFileURL
  else { return false }
  return titleMatches(path.lastPathComponent, name)
}

// Resolve the full application name before consulting window titles.
// A document cannot impersonate an installed app. Only an explicit
// window or document request can fall back to a title lookup.
extension Operator {
  private func select(_ name: String, allowTitle: Bool = false, reopens: Bool = false)
    async throws -> (
      app: NSRunningApplication, window: AXUIElement?
    )
  {
    try tick("resolving")
    let workspace = NSWorkspace.shared
    let origin = workspace.frontmostApplication?.processIdentifier
    let apps = workspace.runningApplications.filter {
      $0.activationPolicy == .regular && !$0.isTerminated && $0.bundleIdentifier != nil
        && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }
    if name.isEmpty {
      guard let app = workspace.frontmostApplication, apps.contains(app) else { throw Stop.focus }
      return (app, nil)
    }
    let key = AppRequest.key(name)
    let matching = apps.filter { app in
      [app.localizedName, app.bundleURL?.deletingPathExtension().lastPathComponent].compactMap {
        $0
      }.contains(where: { AppRequest.key($0) == key })
    }
    guard matching.count <= 1 else { throw Stop.appAmbiguous }
    var selected = matching.first
    if onlyOpen, selected.map(FocusReceipt.needsReopen) ?? true { throw Stop.noTarget }
    if selected == nil {
      if let item = try InstalledApplication.matching(name, in: InstalledApplication.files()) {
        try Task.checkCancellation()
        guard workspace.frontmostApplication?.processIdentifier == origin else { throw Stop.focus }
        return (try await open(item.url, id: item.id), nil)
      }
      guard allowTitle else { throw Stop.appUnavailable }
    }
    var exact: AXUIElement?
    if selected == nil, AXIsProcessTrusted() {
      let list =
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
      let ids = list.compactMap { item -> pid_t? in
        guard item[kCGWindowLayer as String] as? Int == 0,
          let title = item[kCGWindowName as String] as? String, titleMatches(title, name)
        else { return nil }
        return item[kCGWindowOwnerPID as String] as? pid_t
      }
      guard ids.count <= 1 else { throw Stop.noTarget }
      if let id = ids.first, let app = apps.first(where: { $0.processIdentifier == id }) {
        let root = AXUIElementCreateApplication(id)
        AXUIElementSetMessagingTimeout(root, 0.4)
        let candidates = (axValueOf(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter {
          windowMatches($0, name)
            && axValueOf($0, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
        }
        guard candidates.count == 1 else { throw Stop.noTarget }
        selected = app
        exact = candidates.first
      }
    }
    if let app = selected {
      guard NavigationPolicy.appName(app) != nil else { throw Stop.sensitive }
      // Activating a windowless process can leave another app on screen.
      // To bring an app forward, send one standard reopen to this exact app
      // instead. Never do this for a title, layout or a window action.
      if reopens, !onlyOpen, exact == nil, let url = app.bundleURL, let id = app.bundleIdentifier,
        FocusReceipt.needsReopen(app)
      {
        try Task.checkCancellation()
        guard workspace.frontmostApplication?.processIdentifier == origin else { throw Stop.focus }
        return (try await open(url, id: id, existing: app), nil)
      }
      try tick("focusing")
      guard workspace.frontmostApplication?.processIdentifier == origin else { throw Stop.focus }
      var transition = FocusTransition(origin: origin, expected: app.processIdentifier)
      if !app.isActive {
        // After the first switch Saga itself is in the background. Address
        // the already running process and wait before raising its window.
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        if !AXIsProcessTrusted()
          || AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            != .success
        {
          _ = app.activate(options: [])
        }
        for attempt in 0..<18 {
          if try transition.check(workspace.frontmostApplication?.processIdentifier), app.isActive {
            break
          }
          // macOS says yes and then does nothing when the app has no window to show. Open it the
          // way a click in the Dock does.
          if attempt == 5, reopens, !onlyOpen, exact == nil, let url = app.bundleURL,
            let id = app.bundleIdentifier, VisionAnchors.frontmostWindowSnapshot(for: app) == nil
          {
            return (try await open(url, id: id, existing: app), nil)
          }
          try await Task.sleep(nanoseconds: 90_000_000)
        }
        guard app.isActive,
          workspace.frontmostApplication?.processIdentifier == app.processIdentifier
        else { throw Stop.focus }
      }
      if let exact {
        try tick("raising")
        guard AXUIElementPerformAction(exact, kAXRaiseAction as CFString) == .success else {
          throw Stop.focus
        }
      }
      try tick("confirmingFocus")
      for _ in 0..<18 {
        try await Task.sleep(nanoseconds: 80_000_000)
        if try transition.check(workspace.frontmostApplication?.processIdentifier), app.isActive {
          if let exact {
            guard let view = try? Viewport.read(app), CFEqual(view.window, exact),
              windowMatches(exact, name)
            else { continue }
          }
          steps += 1
          return (app, exact)
        }
      }
      throw Stop.focus
    }
    throw Stop.noTarget
  }

  func focusTarget(_ name: String, request: String = "") async throws -> FocusReceipt {
    let allowTitle = request.lowercased().firstMatch(of: /\b(?:window|document|file)\b/) != nil
    let target = try await select(name, allowTitle: allowTitle, reopens: !allowTitle)
    try tick("confirmingFocus")
    let proof = try await FocusReceipt.wait(for: target.app, matching: target.window)
    if let exact = target.window, !windowMatches(exact, name) { throw Stop.focus }
    try await pointer.arrive(in: proof.app, window: proof.window)
    try proof.validate()
    return proof
  }

  private func resolveWindow(_ name: String) async throws -> WindowTarget {
    let app = try await select(name, allowTitle: true).app
    for _ in 0..<12 {
      try await Task.sleep(nanoseconds: 80_000_000)
      if let bound = try? WindowTarget(app: app) { return bound }
    }
    try tick("noWindow")
    throw Stop.focus
  }

  private static func screen(of box: CGRect) -> CGRect? {
    let screens = VisionAnchors.screens
    return BarPosition.display(for: box, in: screens.map(\.frame)).map { screens[$0].usable }
  }

  func follow(
    _ goals: [Goal], in area: CGRect, ink: Annotation, color: InkColor? = nil, request: String = ""
  )
    async throws
  {
    guard (1...6).contains(goals.count) else { throw Stop.unsupported }
    if goals.contains(where: { $0.op != .focus }) && !AXIsProcessTrusted() { throw Stop.control }
    var pair: (WindowTarget, WindowTarget, Split)?
    var expected = NSWorkspace.shared.frontmostApplication
    for goal in goals {
      try tick("resolving")
      guard
        NSWorkspace.shared.frontmostApplication?.processIdentifier == expected?.processIdentifier
      else { throw Stop.focus }
      switch goal.op {
      case .focus:
        expected = try await focusTarget(goal.target, request: request).app
        guard
          expected?.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { throw Stop.focus }
      case .tile:
        let a = try await resolveWindow(goal.target)
        let b = try await resolveWindow(goal.other)
        let measured = try await layout(a, b, in: Self.screen(of: a.original) ?? area)
        pair = (a, b, measured)
        expected = b.app
      case .left, .right, .maximize:
        let window = try await resolveWindow(goal.target)
        // On the screen it is on, wherever Saga is.
        let area = Self.screen(of: window.original) ?? area
        let split = try Split(in: area)
        let box =
          goal.op == .maximize
          ? area.insetBy(dx: 12, dy: 12) : (goal.op == .left ? split.left : split.right)
        try tick("arranging")
        try await window.move(box)
        expected = window.app
        steps += 1
      case .earlier, .later:
        let earlier = goal.op == .earlier
        let winner: Meeting
        let frame: Frame
        if let (a, b, split) = pair {
          (winner, frame) = try await compare(a, b, split: split, area: area, earlier: earlier)
        } else {
          frame = try await eyes.take(containing: area)
          let words = try await frame.read(in: area)
          let times = words.compactMap { try? Meeting.read([$0]) }
          guard times.count == 2, times[0].minutes != times[1].minutes else { throw Stop.noTarget }
          let ordered = times.sorted { $0.minutes < $1.minutes }
          winner = ordered[earlier ? 0 : 1]
          try await pointer.move(to: winner.box)
        }
        try tick("annotating")
        ink.show(
          Ink(
            box: winner.box, bounds: frame.bounds, mark: .arrow,
            label: translated(earlier ? "Earlier" : "Later")), frame: frame)
        steps += 1
        let side = winner.box.midX < frame.bounds.midX ? "Left" : "Right"
        try tick((earlier ? "earlier" : "later") + side)
        return
      case .scrollUp, .scrollDown:
        guard goal.target.isEmpty, let app = expected else { throw Stop.scrollArea }
        let viewport = try Viewport.read(app)
        try tick("scrolling")
        try await scrollPage(app, view: viewport, up: goal.op == .scrollUp)
        try await Task.sleep(nanoseconds: 320_000_000)
        let current = try Viewport.read(app)
        guard CFEqual(current.window, viewport.window), current.box == viewport.box else {
          throw Stop.changed
        }
        expected = app
        steps += 1
      case .click:
        guard let app = expected else { throw Stop.focus }
        try await navigate(app, label: goal.target, ink: ink)
      case .find, .arrow, .circle, .check, .star, .underline, .highlight:
        let label = normalized(goal.target)
        guard let app = expected else { throw Stop.focus }
        let view = try Viewport.read(app)
        let maxPages = goal.op == .find ? 4 : 0
        for turn in 0...maxPages {
          try tick("looking")
          let frame = try await eyes.take(containing: view.box)
          let words = try await frame.read(in: view.box, focus: label)
          let current = try Viewport.read(app)
          guard CFEqual(view.window, current.window), view.box == current.box else {
            throw Stop.changed
          }
          if words.contains(where: { normalized($0.text).contains(label) }) {
            let box = try locate(label, in: words)
            try await pointer.move(to: box)
            let latest = try Viewport.read(app)
            guard CFEqual(view.window, latest.window), view.box == latest.box else {
              throw Stop.changed
            }
            try tick("annotating")
            let mark = Mark(rawValue: goal.op.rawValue) ?? (box.width > 145 ? .underline : .circle)
            ink.show(Ink(box: box, bounds: frame.bounds, mark: mark, color: color), frame: frame)
            steps += 1
            try tick("marked")
            return
          }
          guard turn < maxPages else { throw Stop.noTarget }
          try tick("scrolling")
          try await scrollPage(app, view: view, up: false)
          steps += 1
          try await Task.sleep(nanoseconds: 350_000_000)
        }
      }
    }
    try tick("completed")
  }
}

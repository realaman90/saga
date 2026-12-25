import AppKit
import ApplicationServices

/// A part of the screen for a window.
enum Spot: String, CaseIterable, Decodable {
  case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
  case leftThird, middleThird, rightThird, leftTwoThirds, rightTwoThirds, full, center

  static let gap: CGFloat = 8

  /// Left, top, right and bottom edge, as parts of the screen.
  private var edges: (CGFloat, CGFloat, CGFloat, CGFloat) {
    let third: CGFloat = 1 / 3
    return switch self {
    case .left: (0, 0, 0.5, 1)
    case .right: (0.5, 0, 1, 1)
    case .top: (0, 0, 1, 0.5)
    case .bottom: (0, 0.5, 1, 1)
    case .topLeft: (0, 0, 0.5, 0.5)
    case .topRight: (0.5, 0, 1, 0.5)
    case .bottomLeft: (0, 0.5, 0.5, 1)
    case .bottomRight: (0.5, 0.5, 1, 1)
    case .leftThird: (0, 0, third, 1)
    case .middleThird: (third, 0, 2 * third, 1)
    case .rightThird: (2 * third, 0, 1, 1)
    case .leftTwoThirds: (0, 0, 2 * third, 1)
    case .rightTwoThirds: (third, 0, 1, 1)
    case .full, .center: (0, 0, 1, 1)
    }
  }

  /// `size`: what the window has now. Only the middle of the screen keeps it.
  func frame(in area: CGRect, size: CGSize) -> CGRect {
    if self == .center {
      let width = min(size.width, area.width - 2 * Self.gap)
      let height = min(size.height, area.height - 2 * Self.gap)
      return CGRect(
        x: (area.midX - width / 2).rounded(), y: (area.midY - height / 2).rounded(), width: width,
        height: height)
    }
    let (left, top, right, bottom) = edges
    return Self.cell(left, top, right, bottom, in: area)
  }

  static func cell(
    _ left: CGFloat, _ top: CGFloat, _ right: CGFloat, _ bottom: CGFloat, in area: CGRect
  ) -> CGRect {
    let inner = area.insetBy(dx: gap / 2, dy: gap / 2)
    let x = (inner.minX + left * inner.width).rounded(), y = (inner.minY + top * inner.height).rounded()
    let maxX = (inner.minX + right * inner.width).rounded()
    let maxY = (inner.minY + bottom * inner.height).rounded()
    return CGRect(x: x, y: y, width: maxX - x, height: maxY - y).insetBy(dx: gap / 2, dy: gap / 2)
  }

  /// Everything beside each other, in rows that fill the screen.
  static func grid(_ count: Int, in area: CGRect) -> [CGRect] {
    guard count > 0 else { return [] }
    var columns = Int(Double(count).squareRoot().rounded(.up))
    var rows = (count + columns - 1) / columns
    if area.height > area.width { swap(&columns, &rows) }
    return (0..<rows).flatMap { row -> [CGRect] in
      let left = count - row * columns
      let here = row == rows - 1 ? left : min(columns, left)
      return (0..<max(0, here)).map { column in
        cell(
          CGFloat(column) / CGFloat(here), CGFloat(row) / CGFloat(rows),
          CGFloat(column + 1) / CGFloat(here), CGFloat(row + 1) / CGFloat(rows), in: area)
      }
    }
  }

  /// The whole screen and its middle are meant to lie over or under others.
  static func overlap(_ a: (Spot?, CGRect), _ b: (Spot?, CGRect)) -> Bool {
    guard ![a.0, b.0].contains(where: { $0 == .full || $0 == .center }) else { return false }
    let shared = a.1.intersection(b.1)
    return !shared.isNull && shared.width > gap && shared.height > gap
  }

  /// A window that can't get as small as its place still stays on the screen, at the side it was for.
  static func keep(_ size: CGSize, at goal: CGRect, in area: CGRect) -> CGPoint {
    let right = abs(goal.maxX - area.maxX) <= gap + 1 && abs(goal.minX - area.minX) > gap + 1
    let low = abs(goal.maxY - area.maxY) <= gap + 1 && abs(goal.minY - area.minY) > gap + 1
    let x = right ? goal.maxX - size.width : goal.minX
    let y = low ? goal.maxY - size.height : goal.minY
    return CGPoint(
      x: max(area.minX, min(x, area.maxX - size.width)),
      y: max(area.minY, min(y, area.maxY - size.height)))
  }
}

struct WindowSpot: Decodable, Equatable {
  let app: String
  let spot: Spot
  let screen: Int?
}

/// The questions to an app are asked in the background, so one that hangs never holds up Saga or Stop.
struct MovableWindow: @unchecked Sendable {
  let app: NSRunningApplication
  let element: AXUIElement
  let box: CGRect
  let title: String

  struct Found: @unchecked Sendable {
    /// Front to back, the one they work in first.
    var open = [MovableWindow]()
    var folded = [AXUIElement]()
    /// It said everything in time.
    var complete = true
  }

  static func find(of app: NSRunningApplication) async throws -> Found {
    try Task.checkCancellation()
    let found = await Task.detached(priority: .userInitiated) { look(app) }.value
    try Task.checkCancellation()
    return found
  }

  private static func look(_ app: NSRunningApplication) -> Found {
    let end = ContinuousClock.now + .milliseconds(2500)
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    var found = Found()
    var others = [MovableWindow]()
    /// An answer that didn't come isn't a no.
    func ask(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
      var answer: CFTypeRef?
      if AXUIElementCopyAttributeValue(element, name as CFString, &answer) == .cannotComplete {
        found.complete = false
      }
      return answer
    }
    for window in ask(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
      guard .now < end else {
        found.complete = false
        break
      }
      AXUIElementSetMessagingTimeout(window, 0.3)
      let kind = ask(window, kAXSubroleAttribute) as? String
      if ask(window, kAXMinimizedAttribute) as? Bool == true {
        if kind == kAXStandardWindowSubrole { found.folded.append(window) }
        continue
      }
      var settable: DarwinBoolean = false
      let place = Self.box(ask(window, kAXPositionAttribute), ask(window, kAXSizeAttribute))
      let movable = AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &settable)
      if movable == .cannotComplete { found.complete = false }
      guard let box = place, box.width >= 120, box.height >= 80,
        ask(window, "AXFullScreen") as? Bool != true, ask(window, kAXModalAttribute) as? Bool != true,
        movable == .success, settable.boolValue
      else { continue }
      let one = MovableWindow(
        app: app, element: window, box: box,
        title: ask(window, kAXTitleAttribute) as? String ?? "")
      // A question or a palette isn't the window they mean, unless the app has nothing else.
      if kind == kAXStandardWindowSubrole { found.open.append(one) } else { others.append(one) }
    }
    if found.open.isEmpty, found.folded.isEmpty { found.open = others }
    if let focused = child(root, kAXFocusedWindowAttribute) { found.first(focused) }
    return found
  }

  /// From answers that were already given, so nothing is asked twice.
  private static func box(_ place: CFTypeRef?, _ extent: CFTypeRef?) -> CGRect? {
    var point = CGPoint.zero
    var size = CGSize.zero
    guard let place, let extent, CFGetTypeID(place) == AXValueGetTypeID(),
      CFGetTypeID(extent) == AXValueGetTypeID(),
      AXValueGetValue(place as! AXValue, .cgPoint, &point),
      AXValueGetValue(extent as! AXValue, .cgSize, &size),
      point.x.isFinite, point.y.isFinite, size.width < 16000, size.height < 16000
    else { return nil }
    return CGRect(origin: point, size: size)
  }

  /// Brings back the one window that was put away. With several, there is no telling which they mean.
  static func unfold(_ folded: [AXUIElement], of app: NSRunningApplication) async throws -> MovableWindow? {
    guard folded.count == 1,
      AXUIElementSetAttributeValue(folded[0], kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        == .success
    else { return nil }
    for _ in 0..<12 {
      try await Task.sleep(for: .milliseconds(100))
      if let window = try await find(of: app).open.first(where: { CFEqual($0.element, folded[0]) }) {
        return window
      }
    }
    return nil
  }

  private func set(_ attribute: String, _ value: AXValue?) {
    guard let value else { return }
    _ = AXUIElementSetAttributeValue(element, attribute as CFString, value)
  }

  /// Moves it and says how it went. Apps take a moment, and some give a window a smallest size.
  func move(to goal: CGRect, in area: CGRect) async throws -> ArrangedState {
    let work = Task.detached(priority: .userInitiated) { try await moved(to: goal, in: area) }
    return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
  }

  private func moved(to goal: CGRect, in area: CGRect) async throws -> ArrangedState {
    guard let before = rect(element) else { return .stayed }
    if Self.fits(before, goal) { return .placed }
    var origin = goal.origin, size = goal.size
    let place = AXValueCreate(.cgPoint, &origin), extent = AXValueCreate(.cgSize, &size)
    var now = before
    for _ in 0..<4 {
      try Task.checkCancellation()
      // It gets no larger than the screen it is on, so it goes there first.
      set(kAXPositionAttribute, place)
      try Task.checkCancellation()
      set(kAXSizeAttribute, extent)
      try await Task.sleep(for: .milliseconds(140))
      guard let measured = rect(element) else { return .stayed }
      let settled = measured == now
      now = measured
      if Self.fits(now, goal) { return .placed }
      if settled { break }
    }
    guard now != before else { return .stayed }
    try Task.checkCancellation()
    var corner = Spot.keep(now.size, at: goal, in: area)
    set(kAXPositionAttribute, AXValueCreate(.cgPoint, &corner))
    try await Task.sleep(for: .milliseconds(120))
    guard let last = rect(element) else { return .stayed }
    if Self.fits(last, goal) { return .placed }
    return abs(last.minX - corner.x) <= 12 && abs(last.minY - corner.y) <= 30 ? .larger : .stayed
  }

  /// Terminal and others only grow by whole rows, so a little less counts.
  static func fits(_ box: CGRect, _ goal: CGRect) -> Bool {
    abs(box.minX - goal.minX) <= 6 && abs(box.minY - goal.minY) <= 12
      && box.width <= goal.width + 6 && box.height <= goal.height + 6
      && box.width >= goal.width - 24 && box.height >= goal.height - 36
  }

  static func same(_ a: CGRect, _ b: CGRect) -> Bool {
    abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2
      && abs(a.height - b.height) <= 2
  }
}

extension MovableWindow.Found {
  /// This window comes before the others of its app.
  mutating func first(_ window: AXUIElement) {
    guard let index = open.firstIndex(where: { CFEqual($0.element, window) }) else { return }
    open.insert(open.remove(at: index), at: 0)
  }
}

enum ArrangedState: String { case placed, larger, stayed }

struct Arranged {
  let app: String
  let spot: Spot?
  let screen: Int
  let state: ArrangedState
  func wire(places: Bool, names: Bool) -> [String: Any] {
    var item: [String: Any] = ["state": state.rawValue]
    item["spot"] = spot?.rawValue
    if places { item["screen"] = screen }
    if names { item["app"] = app }
    return item
  }
}

extension Operator {
  /// The most windows that still make sense beside each other on one screen.
  static let mostBeside = 12

  /// Puts windows where they were asked to go, all of them in one go. `json` is nil for everything
  /// that is open, each on its own screen. `meant` is the window they had in front when they asked.
  func arrange(
    _ json: String?, meaning meant: (app: NSRunningApplication, window: AXUIElement)? = nil
  ) async throws -> [Arranged] {
    guard AXIsProcessTrusted() else { throw Stop.control }
    try tick("arranging")
    let desk = Desk.now(front: meant?.app)
    guard !desk.screens.isEmpty else { throw Stop.noTarget }
    struct Move {
      let window: MovableWindow
      let name: String
      let spot: Spot?
      let goal: CGRect
      let area: CGRect
      let screen: Int
    }
    var plan = [Move](), left = [Arranged]()
    func screen(of box: CGRect) -> Desk.Screen {
      BarPosition.display(for: box, in: desk.screens.map(\.frame)).map { desk.screens[$0] }
        ?? desk.screens[0]
    }
    func windows(of app: NSRunningApplication) async throws -> MovableWindow.Found {
      var found = try await MovableWindow.find(of: app)
      if let meant, meant.app == app { found.first(meant.window) }
      return found
    }
    if let json {
      guard let items = try? JSONDecoder().decode([WindowSpot].self, from: Data(json.utf8)),
        (1...8).contains(items.count)
      else { throw Stop.unsupported }
      var found = [pid_t: MovableWindow.Found]()
      var chosen = [(app: NSRunningApplication, name: String, window: MovableWindow?)]()
      // First see that everything can be done. Only then something moves.
      for item in items {
        let (app, name) = try await running(item.app, meant: meant?.app)
        let pid = app.processIdentifier
        if found[pid] == nil {
          let list = try await windows(of: app)
          // Half a list could mean another window than they do.
          guard list.complete else { throw Stop.uncertain }
          // They meant the one in front, and that one is gone or can't be moved.
          if item.app.isEmpty, let meant, meant.app == app,
            list.open.first.map({ CFEqual($0.element, meant.window) }) != true
          {
            throw Stop.noTarget
          }
          found[pid] = list
        }
        if let screen = item.screen, !desk.screens.contains(where: { $0.id == screen }) {
          throw Stop.noTarget
        }
        if found[pid]?.open.isEmpty == false {
          chosen.append((app, name, found[pid]?.open.removeFirst()))
        } else if found[pid]?.folded.count == 1, !chosen.contains(where: { $0.app == app }) {
          chosen.append((app, name, nil))
        } else {
          throw Stop.noTarget
        }
      }
      func place(_ item: WindowSpot, _ box: CGRect) -> (goal: CGRect, to: Desk.Screen) {
        let to = desk.screens.first { $0.id == item.screen } ?? screen(of: box)
        return (item.spot.frame(in: to.usable, size: box.size), to)
      }
      var goals = [CGRect]()
      for (item, choice) in zip(items, chosen) {
        let folded = found[choice.app.processIdentifier]?.folded.first
        guard let box = choice.window?.box ?? folded.flatMap({ rect($0) }) else { throw Stop.noTarget }
        let goal = place(item, box).goal
        guard item.spot == .full || item.spot == .center || !goals.contains(goal)
        else { throw Stop.unsupported }
        goals.append(goal)
      }
      for (item, choice) in zip(items, chosen) {
        var window = choice.window
        if window == nil {
          window = try await MovableWindow.unfold(
            found[choice.app.processIdentifier]?.folded ?? [], of: choice.app)
        }
        guard let window else { throw Stop.noTarget }
        let (goal, to) = place(item, window.box)
        plan.append(
          Move(
            window: window, name: choice.name, spot: item.spot, goal: goal, area: to.usable,
            screen: to.id))
      }
    } else {
      let browsers = BrowserTarget.everyID
      // For all browsers together, so slow ones don't hold up Saga.
      let end = ContinuousClock.now + .milliseconds(700)
      var beside = [Int: [(MovableWindow, String)]]()
      var seen = Set<pid_t>()
      for pid in desk.windows.map(\.pid) where seen.insert(pid).inserted {
        guard let app = NSRunningApplication(processIdentifier: pid),
          let name = NavigationPolicy.appName(app)
        else { continue }
        // Only what is on this desktop, and nothing that says it is private.
        let shown = desk.windows.filter { $0.pid == pid }.map(\.box)
        for window in try await windows(of: app).open
        where shown.contains(where: { MovableWindow.same($0, window.box) })
          && !Desk.isPrivate(window.title, of: app)
          // Some browsers show it only in their toolbar. One that doesn't answer stays where it is.
          && !(browsers.contains(app.bundleIdentifier?.lowercased() ?? "")
            && [.hidden, .unsure].contains(
              PrivacyFilter.side(of: window.element, in: app, title: window.title, until: end)))
        {
          beside[screen(of: window.box).id, default: []].append((window, name))
        }
      }
      for screen in desk.screens {
        let all = beside[screen.id] ?? []
        let here = all.prefix(Self.mostBeside)
        for ((window, name), goal) in zip(here, Spot.grid(here.count, in: screen.usable)) {
          plan.append(
            Move(
              window: window, name: name, spot: nil, goal: goal, area: screen.usable, screen: screen.id))
        }
        left += all.dropFirst(Self.mostBeside).map {
          Arranged(app: $0.1, spot: nil, screen: screen.id, state: .stayed)
        }
      }
    }
    guard !plan.isEmpty else { throw Stop.noTarget }
    var done = [Arranged]()
    for (index, item) in plan.enumerated() {
      try Task.checkCancellation()
      var state = try await item.window.move(to: item.goal, in: item.area)
      if state != .stayed { steps += 1 }
      // Also when both are where they were asked to go, one can lie over the other.
      if state == .placed,
        plan.enumerated().contains(where: { Spot.overlap(($1.spot, $1.goal), (item.spot, item.goal)) && $0 != index })
      {
        state = .larger
      }
      done.append(Arranged(app: item.name, spot: item.spot, screen: item.screen, state: state))
    }
    // Nothing else may lie on top of them. The first one is where they go on.
    let raising = Task.detached(priority: .userInitiated) { [windows = plan.map(\.window)] in
      for window in windows.reversed() where !Task.isCancelled {
        AXUIElementSetMessagingTimeout(window.element, 0.3)
        _ = AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
      }
    }
    await withTaskCancellationHandler { await raising.value } onCancel: { raising.cancel() }
    try Task.checkCancellation()
    let front = NSWorkspace.shared.frontmostApplication
    if !plan.contains(where: { $0.window.app == front }) {
      let app = plan[0].window.app
      let root = AXUIElementCreateApplication(app.processIdentifier)
      AXUIElementSetMessagingTimeout(root, 0.3)
      if AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        != .success
      {
        _ = app.activate(options: [])
      }
      for _ in 0..<15 where NSWorkspace.shared.frontmostApplication != app {
        try await Task.sleep(for: .milliseconds(60))
      }
    }
    return Array((left + done).prefix(40))
  }

  private static func named(_ name: String) -> [NSRunningApplication] {
    let key = AppRequest.key(name)
    return NSWorkspace.shared.runningApplications.filter { app in
      app.activationPolicy == .regular && !app.isTerminated && app != .current
        && [app.localizedName, app.bundleURL?.deletingPathExtension().lastPathComponent]
          .compactMap { $0 }.contains { AppRequest.key($0) == key }
    }
  }

  /// An empty name is the app in front, behind Saga when they just clicked on it.
  private func running(_ name: String, meant: NSRunningApplication?) async throws
    -> (NSRunningApplication, String)
  {
    var matching = Self.named(name)
    if name.isEmpty {
      let front = NSWorkspace.shared.frontmostApplication
      var app = meant ?? front
      if meant == nil, front == .current { app = try await NavigationWindow.inViewSettled()?.app }
      matching = app.map { [$0] } ?? []
    }
    guard matching.count <= 1 else { throw Stop.appAmbiguous }
    guard let app = matching.first, !app.isTerminated else { throw Stop.noTarget }
    guard let known = NavigationPolicy.appName(app),
      !PrivacyFilter.isExcludedBundle(
        app.bundleIdentifier ?? "", customExcluded: Preferences.shared.excludedBundleIDs)
    else { throw Stop.sensitive }
    return (app, known)
  }
}

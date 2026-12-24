import AppKit
import ApplicationServices

@MainActor struct ScrollReceipt {
  let wire: [String: String]
  let validate: @MainActor () throws -> Void
}

extension Operator {
  // Dispatch once. Repeated samples only observe the result. A reported
  // page action can fail even after it has moved the underlying document.
  @discardableResult
  func scrollPage(
    _ app: NSRunningApplication, view: Viewport, up: Bool, areas: ScrollMap? = nil,
    target: String = ""
  ) async throws -> ScrollReceipt {
    scrolls.requested += 1
    try ActionGuard.inputReady()
    let map: ScrollMap
    if let areas {
      guard areas.tree.app == app, CFEqual(areas.tree.window, view.window),
        areas.tree.bounds == view.box
      else { throw Stop.changed }
      map = areas
    } else {
      guard target.isEmpty else { throw Stop.scrollArea }
      map = try await pointer.clearForProbe { try ScrollMap(app: app, view: view) }
    }
    let index = try map.layout.choose(target)
    let pane = map.panes[index]
    try map.validate(pane)
    let wire = ["op": up ? "scrollUp" : "scrollDown", "area": map.layout.id(index)]
    let old = try pane.bar(in: map.tree)
    if let (_, position) = old, position.atScrollLimit(up: up) { throw Stop.scrollLimit }
    let content = old == nil ? try pane.content(in: map.tree) : nil
    let origin = content.flatMap(rect)
    let step = Int32(min(640, (pane.box.height * 0.48).rounded()))
    let spot = CGRect(x: pane.point.x - 6, y: pane.point.y - 6, width: 12, height: 12)
    try await pointer.move(to: spot)

    func samples() async throws -> [UInt8] {
      try map.validate(pane)
      let frame = try await eyes.isolated(app, view: view)
      try map.validate(pane)
      return try frame.samples(in: pane.box, scrolling: true)
    }
    let before = old == nil && origin == nil ? try await samples() : nil
    try await pointer.clearForProbe {
      try map.validate(pane)
      guard let fresh = try ScrollPane.locate(pane.point, in: map.tree), pane.same(fresh) else {
        throw Stop.changed
      }
      let now = try pane.bar(in: map.tree)
      guard ForegroundBinding.same(old?.0, now?.0), old?.1 == now?.1 else { throw Stop.changed }
      if let content {
        guard let same = try pane.content(in: map.tree), CFEqual(content, same),
          let origin, rect(content) == origin
        else { throw Stop.changed }
      }
      try map.event.wheel(at: pane.point, pixels: up ? step : -step, overlay: pointer.overlayNumber)
      scrolls.sent += 1
    }
    try tick("verifying")
    if let (bar, start) = old {
      func reading() throws -> SliderRange {
        try map.validate(pane)
        guard let (same, value) = try pane.bar(in: map.tree), CFEqual(bar, same)
        else { throw Stop.changed }
        return value
      }
      var last: SliderRange?
      for _ in 0..<15 {
        try await Task.sleep(for: .milliseconds(90))
        let value = try reading()
        if value == last, start.scrolled(to: value, up: up) {
          scrolls.verified += 1
          return ScrollReceipt(wire: wire) {
            guard try reading() == value else { throw Stop.changed }
          }
        }
        last = value
      }
    } else if let origin, let content {
      func position() throws -> CGRect {
        try map.validate(pane)
        guard let same = try pane.content(in: map.tree), CFEqual(content, same),
          let current = rect(content)
        else { throw Stop.changed }
        return current
      }
      var last: CGRect?
      for _ in 0..<15 {
        try await Task.sleep(for: .milliseconds(90))
        let current = try position()
        if current == last, ScrollMotion.moved(origin, current, in: pane.box, up: up) {
          scrolls.verified += 1
          return ScrollReceipt(wire: wire) {
            guard try position() == current else { throw Stop.changed }
          }
        }
        last = current
      }
    } else if let before {
      var last: Int?
      for _ in 0..<6 {
        try await Task.sleep(for: .milliseconds(140))
        let after = try await samples()
        let delta = ScrollMotion.offset(before, after, up: up)
        try map.validate(pane)
        if let delta, delta == last {
          scrolls.verified += 1
          return ScrollReceipt(wire: wire) { try map.validate(pane) }
        }
        last = delta
      }
    }
    throw Stop.scrollUnverified
  }
}

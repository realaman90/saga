import AppKit

/// What Saga knows about other screens and windows, and where it puts them.
extension NativeChecks {
  @MainActor static func deskChecks() throws {
    try deskList()
    try deskPicture()
    try spots()
    try sameplace()
    print("Desk: other screens, open apps, one picture of all screens and places for windows passed.")
  }

  /// Moves the windows of one app for real: `--desk-live "App name"`. Only for an app made for this.
  @MainActor static func deskLive(_ app: String) async throws {
    guard AXIsProcessTrusted() else { return print("Desk live: no Accessibility here, not run.") }
    let op = Operator()
    let screens = Desk.now().screens
    func go(_ json: String) async throws {
      let start = ContinuousClock.now
      let done = try await op.arrange(json)
      print(
        "Desk live:", done.map { "\($0.spot?.rawValue ?? "grid") on \($0.screen) \($0.state.rawValue)" },
        "in", ContinuousClock.now - start)
    }
    try await go(#"[{"app":"\#(app)","spot":"left"},{"app":"\#(app)","spot":"right"}]"#)
    try await go(#"[{"app":"\#(app)","spot":"topRight"},{"app":"\#(app)","spot":"leftThird"}]"#)
    if screens.count > 1 {
      try await go(
        #"[{"app":"\#(app)","spot":"left","screen":2},{"app":"\#(app)","spot":"right","screen":1}]"#)
      try await go(#"[{"app":"\#(app)","spot":"full","screen":2},{"app":"\#(app)","spot":"center","screen":2}]"#)
    }
    let mine = Desk.now().windows.filter { $0.app == app }
    print("Desk live: listed as", mine.map { "\($0.state.rawValue) on \($0.screen)" })
    guard CGPreflightScreenCaptureAccess() else { return print("Desk live: no picture, not allowed here.") }
    let start = ContinuousClock.now
    let picture = try await Eyes().desk()()
    print("Desk live: a picture of \(screens.count) screens,", picture.count, "letters in", ContinuousClock.now - start)
  }

  /// Two browser windows in the same place, and the browser tells about only one of them.
  @MainActor private static func sameplace() throws {
    let box = CGRect(x: 0, y: 33, width: 1512, height: 900)
    func window(_ id: Int, _ title: String, _ box: CGRect) -> UnseenWindows.Row {
      UnseenWindows.Row([
        kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: 10),
        kCGWindowName as String: title,
        kCGWindowBounds as String: box.dictionaryRepresentation as NSDictionary as? [String: Any] ?? [:],
      ])!
    }
    let news = window(1, "News", box), bank = window(2, "My bank", box), same = window(3, "News", box)
    let aside = window(4, "", box.insetBy(dx: 300, dy: 200))
    let told = [(title: "News", box: box)]
    try require(UnseenWindows.isKnown(news, among: [news], open: told))
    try require(UnseenWindows.isKnown(news, among: [news, bank], open: told))
    try require(!UnseenWindows.isKnown(bank, among: [news, bank], open: told))
    try require(!UnseenWindows.isKnown(news, among: [news, same], open: told))
    try require(!UnseenWindows.isKnown(aside, among: [news, aside], open: told))
    try require(UnseenWindows.isKnown(bank, among: [news, bank], open: told + [(title: "Other", box: box)]))
  }

  private static func row(
    _ pid: Int32, _ box: CGRect, layer: Int = 0, alpha: Double = 1
  ) -> [String: Any] {
    [
      kCGWindowOwnerPID as String: NSNumber(value: pid),
      kCGWindowLayer as String: NSNumber(value: layer),
      kCGWindowAlpha as String: NSNumber(value: alpha),
      kCGWindowBounds as String: box.dictionaryRepresentation as NSDictionary as? [String: Any] ?? [:],
    ]
  }

  private static func deskList() throws {
    let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let upper = CGRect(x: 333, y: -1080, width: 1920, height: 1080)
    let screens = [
      Desk.Screen(id: 1, frame: main, usable: main.insetBy(dx: 0, dy: 33), builtIn: true),
      Desk.Screen(id: 2, frame: upper, usable: upper, builtIn: false),
    ]
    let names: [pid_t: String] = [10: "Preview", 20: "FaceTime", 30: "Notes"]
    let desk = Desk(
      screens: screens,
      rows: [
        row(99, CGRect(x: 600, y: 0, width: 400, height: 90)),
        row(10, CGRect(x: 100, y: 100, width: 1200, height: 800)),
        row(10, CGRect(x: 120, y: 120, width: 1100, height: 700)),
        row(20, CGRect(x: 400, y: -1000, width: 900, height: 600)),
        row(30, CGRect(x: 450, y: -950, width: 500, height: 400)),
        row(20, CGRect(x: 0, y: 0, width: 1512, height: 33), layer: 25),
        row(30, CGRect(x: 1400, y: -500, width: 60, height: 20)),
        row(30, CGRect(x: 1400, y: -500, width: 400, height: 300), alpha: 0),
      ], front: 10, name: { pid, _ in names[pid] })
    try require(desk.windows.map(\.app) == ["Preview", "Preview", "FaceTime", "Notes"])
    try require(desk.windows.map(\.screen) == [1, 1, 2, 2])
    try require(desk.windows.map(\.state) == [.front, .covered, .visible, .covered])
    let wire = desk.wire
    let shown = wire?["screens"] as? [[String: Any]]
    try require(shown?.map { $0["place"] as? String } == ["main", "above"])
    try require(shown?.map { $0["kind"] as? String } == ["built-in", "external"])
    try require(shown?.first?["current"] as? Bool == true && shown?.last?["current"] == nil)
    // Nothing but the name, the screen and whether it shows.
    let windows = wire?["windows"] as? [[String: Any]]
    try require(windows?.count == 4 && windows?.allSatisfy { Set($0.keys) == ["app", "screen", "state"] } == true)
    try require(JSONSerialization.isValidJSONObject(wire ?? [:]))
    // One window on one screen is what Saga looks at anyway.
    let alone = Desk(
      screens: [screens[0]], rows: [row(10, CGRect(x: 100, y: 100, width: 900, height: 600))],
      front: 10, name: { pid, _ in names[pid] })
    try require(alone.windows.count == 1 && alone.wire == nil)
    // An app that has no name for Saga still hides what is behind it.
    let hidden = Desk(
      screens: screens,
      rows: [row(99, main), row(10, CGRect(x: 100, y: 100, width: 900, height: 600))],
      front: 99, name: { pid, _ in names[pid] })
    try require(hidden.windows.map(\.state) == [.covered])
    for (box, place) in [
      (CGRect(x: 0, y: 982, width: 800, height: 600), "below"),
      (CGRect(x: -1920, y: 0, width: 1920, height: 1080), "left"),
      (CGRect(x: 1512, y: -300, width: 1920, height: 1080), "right"),
      (CGRect(x: 1512, y: -1080, width: 1920, height: 1080), "right"),
    ] { try require(Desk.place(of: box, beside: main) == place) }
  }

  private static func plain(_ gray: CGFloat, _ width: Int, _ height: Int) -> CGImage {
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(red: gray, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
  }

  private static func deskPicture() throws {
    let lower = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let upper = CGRect(x: 333, y: -1080, width: 1920, height: 1080)
    let picture = try SharedPicture.desk([(lower, plain(1, 300, 200)), (upper, nil)])
    try require(max(picture.width, picture.height) <= 2400)
    let bitmap = NSBitmapImageRep(cgImage: picture)
    let scale = CGFloat(picture.width) / 2253
    func color(_ x: CGFloat, _ y: CGFloat) -> NSColor {
      bitmap.colorAt(x: Int(x * scale), y: Int((y + 1080) * scale))!.usingColorSpace(.deviceRGB)!
    }
    // The screen below is where it is, the one that may not be shared is grey, and beside them is nothing.
    let seen = color(700, 500), grey = color(1200, -500), empty = color(100, -500)
    try require(seen.redComponent > 0.9 && seen.greenComponent < 0.1)
    try require(abs(grey.redComponent - grey.greenComponent) < 0.05 && grey.redComponent > 0.3)
    try require(empty.redComponent < 0.05)
    try require(try SharedPicture.jpeg(picture).hasPrefix("/9j/"))
    // Nothing that may be shared is no picture.
    do {
      _ = try SharedPicture.desk([(lower, nil), (upper, nil)])
      throw Stop.unsupported
    } catch Stop.sensitive {}
  }

  @MainActor private static func spots() throws {
    let areas = [
      CGRect(x: 0, y: 33, width: 1512, height: 870), CGRect(x: 333, y: -1055, width: 1920, height: 1055),
      CGRect(x: -1080, y: 0, width: 1080, height: 1895),
    ]
    let size = CGSize(width: 700, height: 500)
    for area in areas {
      for spot in Spot.allCases {
        let box = spot.frame(in: area, size: size)
        try require(area.contains(box) && box.width >= 200 && box.height >= 200)
      }
      // What belongs beside each other leaves one gap and never overlaps.
      for (a, b) in [(Spot.left, Spot.right), (.leftThird, .rightTwoThirds), (.leftTwoThirds, .rightThird)] {
        let one = a.frame(in: area, size: size), two = b.frame(in: area, size: size)
        try require(one.maxX < two.minX && abs(two.minX - one.maxX - Spot.gap) <= 1)
      }
      let upper = Spot.top.frame(in: area, size: size), lower = Spot.bottom.frame(in: area, size: size)
      try require(upper.maxY < lower.minY && abs(lower.minY - upper.maxY - Spot.gap) <= 1)
      let middle = Spot.center.frame(in: area, size: size)
      try require(middle.size == size && abs(middle.midX - area.midX) <= 1)
      for count in 1...9 {
        let grid = Spot.grid(count, in: area)
        try require(grid.count == count && grid.allSatisfy { area.contains($0) })
        for (index, box) in grid.enumerated() {
          try require(!grid[(index + 1)...].contains { $0.intersects(box) })
        }
      }
      // One that is too large for its half stays on the screen, at its side.
      let right = Spot.right.frame(in: area, size: size)
      let large = CGSize(width: right.width + 200, height: right.height)
      let corner = Spot.keep(large, at: right, in: area)
      try require(area.contains(CGRect(origin: corner, size: large)))
      try require(abs(corner.x + large.width - right.maxX) <= 1)
    }
    let spots = try JSONDecoder().decode(
      [WindowSpot].self, from: Data(#"[{"app":"Notes","spot":"topLeft","screen":2},{"app":"","spot":"full"}]"#.utf8))
    try require(
      spots == [
        WindowSpot(app: "Notes", spot: .topLeft, screen: 2), WindowSpot(app: "", spot: .full, screen: nil),
      ])
    let area = areas[0]
    func at(_ spot: Spot) -> (Spot?, CGRect) { (spot, spot.frame(in: area, size: size)) }
    try require(!Spot.overlap(at(.left), at(.right)) && !Spot.overlap(at(.topLeft), at(.right)))
    try require(Spot.overlap(at(.left), at(.leftThird)) && Spot.overlap(at(.top), at(.topRight)))
    try require(!Spot.overlap(at(.full), at(.center)))
    // A place in a picture of the whole screen is that place, and only in the window in front.
    let half = CGRect(x: 960, y: -1080, width: 960, height: 1080)
    let whole = CGRect(x: 0, y: -1080, width: 1920, height: 1080)
    try require(try TandemActions.point([750, 500], in: whole, window: half) == CGPoint(x: 1440, y: -540))
    try require(try TandemActions.point([500, 500], in: nil, window: half) == CGPoint(x: 1440, y: -540))
    do {
      _ = try TandemActions.point([250, 500], in: whole, window: half)
      throw Stop.unsupported
    } catch Stop.noTarget {}
    // With the screen off, nothing comes back that they didn't say themselves.
    let result = Arranged(app: "FaceTime", spot: nil, screen: 2, state: .placed)
    try require(Set(result.wire(places: false, names: false).keys) == ["state"])
    try require(Set(result.wire(places: true, names: true).keys) == ["app", "screen", "state"])
    let goal = CGRect(x: 8, y: 41, width: 748, height: 854)
    try require(MovableWindow.fits(goal.insetBy(dx: 0, dy: 10).offsetBy(dx: 0, dy: -10), goal))
    try require(!MovableWindow.fits(CGRect(x: 8, y: 41, width: 900, height: 854), goal))
    try require(!MovableWindow.fits(CGRect(x: 8, y: 141, width: 748, height: 754), goal))
    try require(AskStep(op: "arrange", target: "")?.kind == .window)
  }
}

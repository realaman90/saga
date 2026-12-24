import AppKit

// `saga-tests --doodles` checks the ready-made drawings and puts them on made-up screens in
// .build/doodles.png, placed and drawn by the app's own code.
extension NativeChecks {
  /// The drawings and Saga's face as they are in the app, on an ordinary day, with a pet of its own.
  @MainActor static func withDoodles(_ body: (DoodleBook) throws -> Void) throws {
    func file(_ name: String) throws -> Data {
      try Data(contentsOf: URL(fileURLWithPath: "Resources/\(name).json"))
    }
    guard let book = DoodleBook(try file("saga_doodles"), face: try file("saga_face")) else {
      throw Stop.noTarget
    }
    let before = (DoodleBook.shared, DoodleBook.today, DoodlePet.store)
    DoodleBook.shared = book
    DoodleBook.today = { doodleDay(6, 1) }
    DoodlePet.store = .forTest()
    defer { (DoodleBook.shared, DoodleBook.today, DoodlePet.store) = before }
    try body(book)
  }

  static func doodleDay(_ month: Int, _ day: Int) -> Date {
    Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
  }

  @MainActor static func doodlePictures() throws {
    try withDoodles { book in
      struct Tile {
        let name: DoodleName
        var pet: DoodlePet?
        var day = (6, 1)
        var paws = false
      }
      let bella = DoodlePet(kind: .dog, coat: .golden, marks: .ginger, called: "Bella")
      var tiles = DoodleName.allCases.map { Tile(name: $0, pet: $0 == .pet ? bella : nil) }
      tiles += [
        Tile(name: .cat, day: (12, 24)), Tile(name: .dog, day: (12, 24)), Tile(name: .cat, day: (1, 1)),
        Tile(name: .dog, day: (12, 31)), Tile(name: .cat, paws: true),
        Tile(name: .pet, pet: DoodlePet(kind: .cat, coat: .ginger, marks: .white, pattern: .stripes)),
        Tile(name: .pet, pet: DoodlePet(kind: .cat, coat: .black)),
        Tile(name: .pet, pet: DoodlePet(kind: .cat, coat: .white, marks: .black, pattern: .patches)),
        Tile(name: .pet, pet: DoodlePet(kind: .cat, coat: .golden, marks: .black, pattern: .stripes)),
        Tile(name: .pet, pet: DoodlePet(kind: .dog, coat: .black, marks: .golden, ears: .up)),
        Tile(name: .pet, pet: DoodlePet(kind: .dog, coat: .white, marks: .black, pattern: .patches)),
        Tile(name: .pet, pet: DoodlePet(kind: .dog, coat: .ginger, marks: .white, pattern: .patches, ears: .up)),
        Tile(name: .pet, pet: DoodlePet(kind: .cat, coat: .white, marks: .ginger, pattern: .patches, ears: .down)),
        Tile(name: .pet, pet: bella, day: (12, 24)),
      ]
      let tile = CGSize(width: 290, height: 220)
      let columns = 6
      let rows = (tiles.count + columns - 1) / columns
      let page = CGSize(width: tile.width * CGFloat(columns), height: tile.height * CGFloat(rows) * 2)
      let sheet = FlippedPage(frame: CGRect(origin: .zero, size: page))
      var kept: [OverlayController] = []
      defer { kept.forEach { $0.clear(wipe: false) } }
      for (i, one) in tiles.enumerated() {
        for dark in [false, true] {
          let place = CGRect(
            x: CGFloat(i % columns) * tile.width,
            y: CGFloat(i / columns + (dark ? rows : 0)) * tile.height, width: tile.width,
            height: tile.height)
          let beside = book.drawing(one.name, pet: one.pet)?.seat == .side
          var thing = CGRect(x: place.midX - 45, y: place.midY + 40, width: 90, height: 34)
          if beside { thing = CGRect(x: place.maxX - 100, y: place.midY - 10, width: 84, height: 34) }
          if one.name == .eyes { thing = CGRect(x: place.midX - 52, y: place.midY - 14, width: 104, height: 38) }
          if one.paws { thing = CGRect(x: place.maxX - 96, y: place.minY + 24, width: 78, height: 32) }
          sheet.tiles.append((place, thing, dark))
          DoodleBook.today = { doodleDay(one.day.0, one.day.1) }
          func anchor(_ r: CGRect) throws -> OverlayAnchor {
            .screen(
              rect: try OverlayRect(x: r.minX, y: r.minY, width: r.width, height: r.height, units: .absolute))
          }
          let drawn: OverlayPrimitive =
            one.paws
            ? .arrow(
              ArrowOverlay(
                id: "d",
                from: try anchor(CGRect(x: place.minX + 30, y: place.maxY - 34, width: 4, height: 4)),
                to: try anchor(thing), style: .paws))
            : .sketch(
              SketchOverlay(
                id: "d", anchor: try anchor(thing), width: 120, height: 120, name: one.name,
                pet: one.pet))
          let controller = OverlayController(presentOnScreen: false)
          controller.render(
            OverlayScene(primitives: [drawn]),
            context: AnchorResolutionContext(screenFrame: place, targetWindowBounds: place))
          guard let panel = controller.panel(for: "d"), let view = panel.contentView else {
            throw Stop.noTarget
          }
          kept.append(controller)
          let frame = flip(panel.frame)
          panel.contentView = nil
          view.frame = frame
          sheet.addSubview(view)
        }
      }
      guard
        let rep = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: Int(page.width * 2), pixelsHigh: Int(page.height * 2),
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
      else { throw Stop.screen }
      rep.size = page
      sheet.cacheDisplay(in: sheet.bounds, to: rep)
      let out = root.appendingPathComponent("doodles.png")
      try rep.representation(using: .png, properties: [:])!.write(to: out)
      print("Every ready-made drawing passed. Picture: \(out.path)")
    }
  }

  private final class FlippedPage: NSView {
    var tiles: [(CGRect, CGRect, dark: Bool)] = []
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
      for (place, thing, dark) in tiles {
        (dark ? NSColor(white: 0.11, alpha: 1) : NSColor(white: 0.96, alpha: 1)).setFill()
        place.fill()
        NSColor(srgbRed: 0.04, green: 0.29, blue: 0.91, alpha: 1).setFill()
        NSBezierPath(roundedRect: thing, xRadius: 9, yRadius: 9).fill()
      }
    }
  }
}

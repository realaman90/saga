import AppKit

// Normalized points always refer to the current drawing region, never the
// global display. No planner field can identify a process or keyboard shortcut.
struct DraftGesture: Decodable, Equatable {
  let start: [Int]
  let end: [Int]?
  let equalSides: Bool?
  let text: String?

  static func decode(_ raw: String, labels: [String], allowOpenText: Bool = false) throws
    -> DraftGesture
  {
    guard raw.utf8.count <= 512,
      let dictionary = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
      Set(dictionary.keys).isSubset(of: ["start", "end", "equalSides", "text"]),
      let action = try? JSONDecoder().decode(Self.self, from: Data(raw.utf8)),
      valid(action.start), action.end.map(valid) != false
    else { throw Stop.unsupported }
    if action.equalSides == true {
      guard let end = action.end, end[0] != action.start[0], end[1] != action.start[1]
      else { throw Stop.unsupported }
    }
    if let end = action.end {
      guard action.text == nil,
        hypot(Double(end[0] - action.start[0]), Double(end[1] - action.start[1])) >= 15
      else { throw Stop.unsupported }
    }
    if let text = action.text {
      guard DraftPolicy.safeCaption(text), allowOpenText || labels.contains(text)
      else { throw Stop.unsupported }
    }
    return action
  }
  private static func valid(_ point: [Int]) -> Bool {
    point.count == 2 && point.allSatisfy { (0...1000).contains($0) }
  }
  func points(in region: CGRect) throws -> (CGPoint, CGPoint?) {
    guard region.width >= 240, region.height >= 140, !region.isInfinite else { throw Stop.noTarget }
    func project(_ point: [Int]) throws -> CGPoint {
      guard Self.valid(point) else { throw Stop.unsupported }
      return CGPoint(
        x: region.minX + CGFloat(point[0]) * region.width / 1000,
        y: region.minY + CGFloat(point[1]) * region.height / 1000)
    }
    let a = try project(start)
    guard let end else { return (a, nil) }
    let b = try project(end)
    guard equalSides == true else { return (a, b) }
    // Equal normalized deltas on a wide window produce an oval. Inscribe
    // a square in the chosen box in Mac points, preserving its center.
    let side = min(abs(b.x - a.x), abs(b.y - a.y))
    guard side >= 4 else { throw Stop.unsupported }
    let dx = (b.x > a.x ? side : -side) / 2
    let dy = (b.y > a.y ? side : -side) / 2
    let x = (a.x + b.x) / 2
    let y = (a.y + b.y) / 2
    return (CGPoint(x: x - dx, y: y - dy), CGPoint(x: x + dx, y: y + dy))
  }
}

enum DraftPolicy {
  // The same characters as in Engine/gestures.ts.
  static func safeCaption(_ s: String) -> Bool {
    s.utf16.count <= 44 && !Sharing.sensitive(s)
      && s.wholeMatch(of: /[\p{L}\p{M}\p{N}"'“”‘’«»¿¡($€£₹][\p{L}\p{M}\p{N} +()&,\/:–—\-._\[\]<>|?!%'"“”‘’«»¿¡$€£₹#*=;…→←]*/) != nil
  }
  static func labels(_ raw: String) throws -> [String] {
    guard raw.utf8.count <= 2400,
      let values = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)),
      values.count <= 16, Set(values).count == values.count, values.allSatisfy(safeCaption)
    else { throw Stop.unsupported }
    return values
  }
  static func tool(_ name: String) -> Bool {
    let n = normalized(name)
    return !n.isEmpty && n.utf16.count <= 60 && NavigationPolicy.safeName(n)
      && n.firstMatch(
        of:
          /\b(?:delete|clear|cut|erase|eraser|remove|undo|redo|duplicate|paste|file|export|import|settings|restore|publish|image|media|link|embed|library|record|save|lock|keep (?:selected )?tool active|help|menu|ai|generate|plugin|install|discard|reset|overwrite|sync|invite|collaborate|login|sign|grant|access|profile|account|checkout|submit|apply|post|run|join|subscribe|start|hide|allow|permission|share|trial|billing|payment|purchase|accept|chat|prompt|ignore|send)\b/
      ) == nil
  }
  static func editorBox(_ page: CGRect) -> CGRect {
    page.insetBy(dx: page.width * 0.2, dy: page.height * 0.2)
  }
  static func field(
    _ box: CGRect, within page: CGRect, at point: CGPoint,
    secure: Bool, empty: Bool, focused: Bool, openCanvas: Bool = false
  ) -> Bool {
    let maxHeight: CGFloat = openCanvas ? 240 : 124
    let padX: CGFloat = openCanvas ? -260 : -24
    let padY: CGFloat = openCanvas ? -180 : -24
    let bounds = openCanvas ? page.insetBy(dx: -8, dy: -8) : page
    return !secure && empty && focused && bounds.contains(box) && box.width < page.width * 0.5
      && box.height <= maxHeight && box.insetBy(dx: padX, dy: padY).contains(point)
  }
  static func changed(_ before: [UInt8], _ after: [UInt8]) -> Bool {
    before.count == after.count && before.count >= 128
      && zip(before, after).lazy.filter { abs(Int($0) - Int($1)) > 12 }.prefix(10).count >= 10
  }

  /// The plainest tool that only does something once it is dragged.
  static func shapeTool(in names: [String]) -> String? {
    let plain = ["rectangle", "square", "ellipse", "circle", "oval"]
    return plain.lazy.compactMap { kind in
      names.sorted().first { normalized($0).split(separator: " ").contains(Substring(kind)) }
    }.first
  }

  struct CanvasOccupancy: Equatable {
    let occupied: [Int]
    let freeBand: String
  }

  // Light/dark-mode-agnostic local ink occupancy check (~2ms on a 320x200 downscale).
  // Finds pre-existing drawings (including thin 2px strokes on Retina canvases) on any
  // canvas/whiteboard app even when display sharing is off, and computes the largest
  // clean empty band so new drawings never land on top of existing work.
  static func canvasOccupancy(frame: Frame, region: CGRect) -> CanvasOccupancy? {
    guard !frame.protectedBackground, frame.bounds.contains(region),
      region.width >= 120, region.height >= 90,
      let cropped = try? frame.crop(in: region).0
    else { return nil }
    let w = 320
    let h = 200
    var rgba = [UInt8](repeating: 0, count: w * h * 4)
    let drew: Bool = rgba.withUnsafeMutableBytes { base in
      guard
        let ctx = CGContext(
          data: base.baseAddress, width: w, height: h,
          bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue)
      else { return false }
      ctx.interpolationQuality = .high
      ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard drew else { return nil }
    var hist = [Int](repeating: 0, count: 4096)
    for i in 0..<(w * h) where rgba[i * 4 + 3] >= 240 {
      let key =
        Int(rgba[4 * i] >> 4) * 256 + Int(rgba[4 * i + 1] >> 4) * 16 + Int(rgba[4 * i + 2] >> 4)
      hist[key] += 1
    }
    guard let peak = hist.indices.max(by: { hist[$0] < hist[$1] }), hist[peak] * 3 > w * h else {
      return nil
    }
    var sumR = 0
    var sumG = 0
    var sumB = 0
    var peakCount = 0
    for i in 0..<(w * h) where rgba[i * 4 + 3] >= 240 {
      let key =
        Int(rgba[4 * i] >> 4) * 256 + Int(rgba[4 * i + 1] >> 4) * 16 + Int(rgba[4 * i + 2] >> 4)
      if key == peak {
        sumR += Int(rgba[4 * i])
        sumG += Int(rgba[4 * i + 1])
        sumB += Int(rgba[4 * i + 2])
        peakCount += 1
      }
    }
    guard peakCount > 0 else { return nil }
    let bgR = sumR / peakCount
    let bgG = sumG / peakCount
    let bgB = sumB / peakCount
    var rowCounts = [Int](repeating: 0, count: h)
    var colCounts = [Int](repeating: 0, count: w)
    var inkPixels = 0
    for y in 0..<h {
      for x in 0..<w {
        let i = y * w + x
        let diff = max(
          abs(Int(rgba[4 * i]) - bgR), abs(Int(rgba[4 * i + 1]) - bgG),
          abs(Int(rgba[4 * i + 2]) - bgB))
        if diff >= 24 && rgba[4 * i + 3] > 180 {
          rowCounts[y] += 1
          colCounts[x] += 1
          inkPixels += 1
        }
      }
    }
    // Ignore empty canvases or stray cursor/noise artifacts.
    guard inkPixels >= 32 else { return nil }
    guard let minY = rowCounts.firstIndex(where: { $0 >= 2 }),
      let maxY = rowCounts.lastIndex(where: { $0 >= 2 }),
      let minX = colCounts.firstIndex(where: { $0 >= 2 }),
      let maxX = colCounts.lastIndex(where: { $0 >= 2 })
    else { return nil }
    let x1 = max(0, min(1000, Int(Double(minX) * 1000.0 / Double(w))))
    let y1 = max(0, min(1000, Int(Double(minY) * 1000.0 / Double(h))))
    let x2 = max(x1, min(1000, Int(ceil(Double(maxX + 1) * 1000.0 / Double(w)))))
    let y2 = max(y1, min(1000, Int(ceil(Double(maxY + 1) * 1000.0 / Double(h)))))
    return occupancySummary(x1: x1, y1: y1, x2: x2, y2: y2)
  }

  static func occupancySummary(x1: Int, y1: Int, x2: Int, y2: Int) -> CanvasOccupancy {
    let pad = 45
    let aboveH = max(0, (y1 - pad) - 20)
    let belowY = min(1000, y2 + pad)
    let belowH = max(0, 980 - belowY)
    let leftW = max(0, (x1 - pad) - 20)
    let rightX = min(1000, x2 + pad)
    let rightW = max(0, 980 - rightX)

    var options = [(score: Int, label: String)]()
    if belowH >= 220 {
      options.append((belowH * 10, "below (x: 40..960, y: \(belowY)..970)"))
    }
    if aboveH >= 220 {
      options.append((aboveH * 10, "above (x: 40..960, y: 30..\(y1 - pad))"))
    }
    if rightW >= 280 {
      options.append((rightW * 8, "right (x: \(rightX)..970, y: 40..960)"))
    }
    if leftW >= 280 {
      options.append((leftW * 8, "left (x: 30..\(x1 - pad), y: 40..960)"))
    }
    let best = options.max(by: { $0.score < $1.score })?.label ?? "full"
    return CanvasOccupancy(occupied: [x1, y1, x2, y2], freeBand: best)
  }
}

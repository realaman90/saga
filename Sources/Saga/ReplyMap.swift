import CoreGraphics

// One local, short-lived map of the current display. Even a single line of
// small type in an otherwise empty editor should rule out unboxed text.
struct ReplyTone: Sendable {
  private var low: UInt8 = 255
  private var high: UInt8 = 0
  private var sum = 0
  private var pixels = 0
  private var edges = 0
  private var detailed = 0

  init() {}

  // Annotation labels use the same contrast rule on Frame.samples' 128 × 64 crop.
  init?(samples: [UInt8]) {
    guard !samples.isEmpty else { return nil }
    let width = samples.count.isMultiple(of: 128) ? 128 : samples.count
    self = samples.withUnsafeBufferPointer {
      ReplyTone($0, start: 0, stride: width, width: width, height: samples.count / width)
    }
  }

  init(_ gray: UnsafeBufferPointer<UInt8>, start: Int, stride: Int, width: Int, height: Int) {
    pixels = width * height
    for y in 0..<height {
      let row = start + y * stride
      for x in 0..<width {
        let i = row + x
        let p = gray[i]
        low = min(low, p)
        high = max(high, p)
        sum += Int(p)
        // Compare across tile boundaries too, including a divider aligned
        // exactly with the start of this tile.
        if (x > 0 || start % stride != 0) && abs(Int(p) - Int(gray[i - 1])) >= 16
          || i >= stride && abs(Int(p) - Int(gray[i - stride])) >= 16
        {
          edges += 1
        }
      }
    }
    if edges >= 3 || Int(high) - Int(low) >= 40 { detailed = pixels }
  }

  mutating func add(_ tile: Self) {
    low = min(low, tile.low)
    high = max(high, tile.high)
    sum += tile.sum
    pixels += tile.pixels
    edges += tile.edges
    detailed += tile.detailed
  }

  var dark: Bool { pixels > 0 && sum < pixels * 120 }

  // Brightness alone misses low-contrast comments and syntax highlighting.
  // Reserve clear text for a smooth patch with contrast across its full width.
  var ink: Backing? {
    guard pixels > 0, detailed == 0, edges < 3 else { return nil }
    if high <= 102 { return .lightInk }
    if low >= 166 { return .darkInk }
    return nil
  }

  var clutter: CGFloat {
    guard pixels > 0 else { return 1 }
    return CGFloat(detailed + 3 * edges) / CGFloat(pixels)
  }
}

struct ReplyMap: Sendable {
  private let bounds: CGRect
  private let columns: Int
  private let rows: Int
  private let tiles: [ReplyTone]

  // Reduce Retina pixels once, to roughly one sample per display point.
  // Keep the summaries only. No OCR, saved image or network request.
  init?(_ frame: Frame) {
    guard !frame.protectedBackground, !frame.bounds.isEmpty else { return nil }
    bounds = frame.bounds
    let side = 12
    let scale = min(1, 2560 / max(bounds.width, bounds.height))
    columns = max(1, Int(ceil(bounds.width * scale / CGFloat(side))))
    rows = max(1, Int(ceil(bounds.height * scale / CGFloat(side))))
    let width = columns * side
    let height = rows * side
    guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
      let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue),
      let data = ctx.data
    else { return nil }
    ctx.interpolationQuality = .high
    ctx.draw(frame.pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
    var result = [ReplyTone]()
    result.reserveCapacity(rows * columns)
    let gray = UnsafeBufferPointer(
      start: data.assumingMemoryBound(to: UInt8.self), count: width * height)
    defer { withExtendedLifetime(ctx) {} }
    for y in 0..<rows {
      if Task.isCancelled { return nil }
      for x in 0..<columns {
        result.append(
          ReplyTone(gray, start: (y * width + x) * side, stride: width, width: side, height: side))
      }
    }
    tiles = result
  }

  func tone(in rect: CGRect) -> ReplyTone? {
    guard !rect.isEmpty, bounds.contains(rect) else { return nil }
    let sx = CGFloat(columns) / bounds.width
    let sy = CGFloat(rows) / bounds.height
    let x0 = Int((rect.minX - bounds.minX) * sx)
    let y0 = Int((rect.minY - bounds.minY) * sy)
    let x1 = min(columns, Int(ceil((rect.maxX - bounds.minX) * sx)))
    let y1 = min(rows, Int(ceil((rect.maxY - bounds.minY) * sy)))
    var tone = ReplyTone()
    for y in y0..<y1 {
      for x in x0..<x1 {
        tone.add(tiles[y * columns + x])
      }
    }
    return tone
  }
}

import CoreGraphics
import Foundation
import ImageIO

// Work on a small, short-lived analysis image. All returned coordinates are
// Quartz points. Save from the original, isolated window at capture resolution.
struct DiagramCrop {
  let ink: CGRect
  let region: CGRect

  private struct Mark {
    let box: CGRect
    let pixels: Int
  }

  init(frame: Frame, area: CGRect, avoiding controls: [CGRect]) throws {
    guard !frame.protectedBackground, frame.bounds.contains(area), area.width >= 70,
      area.height >= 48
    else { throw Stop.diagramTarget }
    let source = try frame.crop(in: area).0
    let ratio = min(1.0, 1300.0 / Double(max(source.width, source.height)))
    let w = Int(Double(source.width) * ratio)
    let h = Int(Double(source.height) * ratio)
    guard w >= 48, h >= 38 else { throw Stop.diagramTarget }
    let sx = CGFloat(w) / area.width
    let sy = CGFloat(h) / area.height
    var rgba = [UInt8](repeating: 0, count: w * h * 4)
    try rgba.withUnsafeMutableBytes { base in
      guard
        let ctx = CGContext(
          data: base.baseAddress, width: w, height: h,
          bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue)
      else { throw Stop.diagramTarget }
      ctx.interpolationQuality = .high
      ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    var mask = [UInt8](repeating: 0, count: w * h)
    let excludes = controls.map { $0.insetBy(dx: -6, dy: -6).intersection(area) }.filter {
      !$0.isNull
    }
    for box in excludes {
      let x0 = max(0, Int((box.minX - area.minX) * sx))
      let x1 = min(w, Int(ceil((box.maxX - area.minX) * sx)))
      let y0 = max(0, Int((box.minY - area.minY) * sy))
      let y1 = min(h, Int(ceil((box.maxY - area.minY) * sy)))
      if x1 <= x0 || y1 <= y0 { continue }
      for y in y0..<y1 {
        for x in x0..<x1 { mask[y * w + x] = 2 }
      }
    }
    // Estimate the dominant paper color independently of light/dark mode.
    var histogram = [Int](repeating: 0, count: 4096)
    var total = 0
    for i in stride(from: 0, to: w * h, by: 3) where mask[i] == 0 && rgba[i * 4 + 3] >= 248 {
      let key =
        Int(rgba[4 * i] >> 4) * 256 + Int(rgba[4 * i + 1] >> 4) * 16 + Int(rgba[4 * i + 2] >> 4)
      histogram[key] += 1
      total += 1
    }
    guard total > w * h / 9,
      let peak = histogram.indices.max(by: { histogram[$0] < histogram[$1] }),
      histogram[peak] * 3 > total
    else { throw Stop.diagramTarget }
    let r = (peak >> 8) * 16 + 8
    let g = ((peak >> 4) & 15) * 16 + 8
    let b = (peak & 15) * 16 + 8
    for i in 0..<w * h where mask[i] == 0 {
      if i & 0x7fff == 0 { try Task.checkCancellation() }
      let diff = max(
        abs(Int(rgba[4 * i]) - r), abs(Int(rgba[4 * i + 1]) - g), abs(Int(rgba[4 * i + 2]) - b))
      if diff >= 32 && rgba[4 * i + 3] > 170 { mask[i] = 1 }
    }
    var marks = [Mark]()
    var queue = [Int]()
    // Group touching strokes. Keep small fragments for captions and
    // arrows, but never let isolated glyphs establish a diagram.
    for i in 0..<w * h where mask[i] == 1 {
      try Task.checkCancellation()
      queue.removeAll(keepingCapacity: true)
      queue.append(i)
      mask[i] = 2
      var cursor = 0
      var x0 = i % w
      var x1 = x0
      var y0 = i / w
      var y1 = y0
      while cursor < queue.count {
        if cursor & 0x1fff == 0 { try Task.checkCancellation() }
        let p = queue[cursor]
        let x = p % w
        let y = p / w
        cursor += 1
        x0 = min(x0, x)
        x1 = max(x1, x)
        y0 = min(y0, y)
        y1 = max(y1, y)
        for ny in max(0, y - 1)...min(h - 1, y + 1) {
          for nx in max(0, x - 1)...min(w - 1, x + 1) {
            let neighbor = ny * w + nx
            if mask[neighbor] == 1 {
              mask[neighbor] = 2
              queue.append(neighbor)
            }
          }
        }
      }
      if cursor < 3 { continue }
      let box = CGRect(
        x: area.minX + CGFloat(x0) / sx, y: area.minY + CGFloat(y0) / sy,
        width: CGFloat(x1 - x0 + 1) / sx, height: CGFloat(y1 - y0 + 1) / sy)
      marks.append(Mark(box: box, pixels: cursor))
      guard marks.count <= 6000 else { throw Stop.diagramTarget }
    }
    let anchors = marks.filter {
      $0.box.width >= 32 && $0.box.height >= 20 && $0.pixels >= 65
        && ($0.box.width >= 62 || $0.box.height >= 34)
        && !($0.box.width > area.width * 0.98 && $0.box.height > area.height * 0.98)
    }
    guard !anchors.isEmpty && anchors.count <= 180 else { throw Stop.diagramTarget }
    // Form a single connected layout. A distant second drawing, sidebar
    // or multiple plausible panels is not a license to save the whole page.
    let gap = max(38, min(96, min(area.width, area.height) * 0.13))
    var groups = [CGRect]()
    let strokes = marks.filter { $0.box.width > 24 || $0.box.height > 24 }
    guard strokes.count <= 480 else { throw Stop.diagramTarget }
    for mark in strokes {
      var merged = mark.box
      var changed = true
      while changed {
        changed = false
        for i in groups.indices.reversed()
        where groups[i].insetBy(dx: -gap, dy: -gap).intersects(merged) {
          merged = merged.union(groups.remove(at: i))
          changed = true
        }
      }
      groups.append(merged)
    }
    let viable = groups.filter { box in
      let inside = anchors.filter { box.contains($0.box) }
      return !inside.isEmpty && box.width >= 75 && box.height >= 42
        && (inside.count >= 2 || box.width >= 105 && box.height >= 60 || inside[0].pixels > 1100)
    }
    guard viable.count == 1, var content = viable.first else { throw Stop.diagramTarget }
    let near = content.insetBy(dx: -26, dy: -32)
    for mark in marks where near.intersects(mark.box) { content = content.union(mark.box) }
    guard !excludes.contains(where: { $0.intersects(content) }) else { throw Stop.diagramTarget }
    // Keep a small margin without crossing a toolbar, including floating ones.
    var padded = content.insetBy(dx: -12, dy: -12).intersection(area)
    if excludes.contains(where: { $0.intersects(padded) }) { padded = content }
    ink = content
    region = padded
  }

  func sameLayout(as other: Self) -> Bool {
    abs(ink.minX - other.ink.minX) <= 2 && abs(ink.minY - other.ink.minY) <= 2
      && abs(ink.maxX - other.ink.maxX) <= 2 && abs(ink.maxY - other.ink.maxY) <= 2
  }
}

// The destination and file name are local choices. Never use a supplied
// path or replace an existing file. Reopen the completed PNG and check it.
struct DiagramFile {
  let folder: URL

  struct Checked {
    let bytes: Data
    let width: Int
    let height: Int
  }

  // Only for the local Desktop file. The separate screen-sharing scan
  // still uses accurate recognition. Accurate recognition can spend tens
  // of seconds compiling a Vision model on the first frame of a session.
  static func checkedCrop(_ frame: Frame, region: CGRect) async throws -> Checked {
    guard !frame.protectedBackground, frame.bounds.contains(region) else {
      throw Stop.sensitive
    }
    return try await ScreenCheck.bounded(until: .now.advanced(by: .seconds(9))) {
      let words = try await frame.read(in: region, fast: true)
      guard !words.contains(where: { Sharing.sensitive($0.text) }) else {
        throw Stop.sensitive
      }
      try Task.checkCancellation()
      let image = try frame.crop(in: region).0
      return try Checked(bytes: png(image), width: image.width, height: image.height)
    }
  }

  static func desktop() throws -> Self {
    guard let url = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    else { throw Stop.diagramSave }
    return DiagramFile(folder: url)
  }

  static func png(_ image: CGImage) throws -> Data {
    let bytes = NSMutableData()
    guard image.width >= 24, image.height >= 24,
      let out = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil)
    else { throw Stop.diagramSave }
    CGImageDestinationAddImage(out, image, nil)
    guard CGImageDestinationFinalize(out), bytes.length > 32 else { throw Stop.diagramSave }
    return bytes as Data
  }

  static func valid(_ bytes: Data, width: Int, height: Int) -> Bool {
    guard let src = CGImageSourceCreateWithData(bytes as CFData, nil),
      CGImageSourceGetType(src) as String? == "public.png", CGImageSourceGetCount(src) == 1,
      let image = CGImageSourceCreateImageAtIndex(
        src, 0,
        [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      image.width == width, image.height == height
    else { return false }
    return CGImageSourceGetStatusAtIndex(src, 0) == .statusComplete
  }

  func save(_ bytes: Data, width: Int, height: Int, id: UUID = UUID()) throws -> URL {
    try Task.checkCancellation()
    guard Self.valid(bytes, width: width, height: height) else { throw Stop.diagramSave }
    let dir = open(folder.path, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard dir >= 0 else { throw Stop.diagramSave }
    defer { close(dir) }
    let name = "Saga Diagram " + id.uuidString.prefix(8) + ".png"
    let output = folder.appendingPathComponent(String(name))
    let fd = openat(dir, String(name), O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw Stop.diagramSave }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
    defer { try? handle.close() }
    var created = stat()
    guard fstat(fd, &created) == 0 else { throw Stop.diagramSave }
    func matches(_ ref: Int32) -> Bool {
      var entry = stat()
      return fstat(ref, &entry) == 0 && entry.st_ino == created.st_ino
        && entry.st_dev == created.st_dev
    }
    do {
      try Task.checkCancellation()
      try handle.write(contentsOf: bytes)
      try handle.synchronize()
      let readFD = openat(dir, String(name), O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
      guard readFD >= 0 else { throw Stop.diagramSave }
      let reader = FileHandle(fileDescriptor: readFD, closeOnDealloc: false)
      defer { try? reader.close() }
      guard matches(readFD), let written = try reader.readToEnd(), written == bytes,
        Self.valid(written, width: width, height: height)
      else { throw Stop.diagramSave }
      return output
    } catch {
      var entry = stat()
      if fstatat(dir, String(name), &entry, AT_SYMLINK_NOFOLLOW) == 0,
        entry.st_ino == created.st_ino, entry.st_dev == created.st_dev
      {
        _ = unlinkat(dir, String(name), 0)
      }
      if error is CancellationError { throw error }
      throw Stop.diagramSave
    }
  }
}

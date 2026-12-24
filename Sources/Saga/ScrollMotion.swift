import Foundation

// Only these coarse positions and short-lived IDs leave the Mac. A large
// sidebar must never win merely because it was encountered first.
struct ScrollLayout {
  let window: CGRect
  let boxes: [CGRect]

  func id(_ index: Int) -> String { "area-\(index + 1)" }

  func position(_ box: CGRect) -> String {
    if box.width < window.width * 0.72 {
      if box.midX < window.midX - window.width * 0.12 { return "left" }
      if box.midX > window.midX + window.width * 0.12 { return "right" }
    }
    if box.height < window.height * 0.60 {
      if box.midY < window.midY - window.height * 0.12 { return "top" }
      if box.midY > window.midY + window.height * 0.12 { return "bottom" }
    }
    return "main"
  }

  func choose(_ target: String) throws -> Int {
    guard !boxes.isEmpty, boxes.count <= 8 else { throw Stop.scrollArea }
    if !target.isEmpty {
      guard let index = boxes.indices.first(where: { id($0) == target }) else {
        throw Stop.scrollArea
      }
      return index
    }
    let area = boxes.map { $0.width * $0.height }
    let order = boxes.indices.sorted { area[$0] > area[$1] }
    let biggest = order[0]
    guard boxes[biggest].contains(CGPoint(x: window.midX, y: window.midY)),
      area[biggest] >= window.width * window.height * 0.22,
      order.count == 1 || area[biggest] > area[order[1]] * 1.3
    else { throw boxes.count == 1 ? Stop.scrollArea : Stop.scrollAmbiguous }
    return biggest
  }
}

// Compare vertical edges in two in-memory 64 × 256 samples of the *same*
// pane. Scrolling down moves old rows upward. An animated graph, a new
// notification, a bounce or a change elsewhere is insufficient evidence.
enum ScrollMotion {
  static func isDocument(_ document: CGRect, in pane: CGRect) -> Bool {
    let visible = document.intersection(pane)
    return document.height > pane.height + 2 && visible.width >= pane.width * 0.80
      && visible.height >= pane.height * 0.90
  }

  static func moved(_ start: CGRect, _ next: CGRect, in pane: CGRect, up: Bool) -> Bool {
    guard isDocument(start, in: pane), isDocument(next, in: pane),
      start.size == next.size, start.minX == next.minX
    else { return false }
    let shift = up ? next.minY - start.minY : start.minY - next.minY
    return shift >= 1 && shift <= pane.height * 1.15
  }

  static let width = 64, height = 256
  static func offset(_ before: [UInt8], _ after: [UInt8], up: Bool) -> Int? {
    guard before.count == width * height, after.count == before.count,
      before != after
    else { return nil }
    func edges(_ pixels: [UInt8]) -> [Int] {
      (0..<(pixels.count - width)).map {
        let d = Int(pixels[$0 + width]) - Int(pixels[$0])
        return abs(d) > 3 ? d : 0
      }
    }
    let a = edges(before)
    let b = edges(after)
    func score(_ shift: Int) -> Double {
      var dot = 0
      var power = 0
      var matches = 0
      var first = height
      var last = 0
      for y in (8 + max(shift, 0))..<(height - 8 + min(shift, 0)) {
        let i = y * width
        let j = (y - shift) * width
        for x in 5..<(width - 5) {
          let p = a[i + x]
          let q = b[j + x]
          dot += p * q
          power += p * p + q * q
          if p * q >= 100 {
            matches += 1
            first = min(first, y)
            last = y
          }
        }
      }
      guard matches >= 24, last - first >= 20, power > 0 else { return 0 }
      return 2 * Double(dot) / Double(power)
    }
    var best = 0.0
    var rival = score(0)
    var distance = 0
    for d in 1...198 {
      let delta = up ? -d : d
      let aligned = score(delta)
      if aligned > best {
        best = aligned
        distance = d
      }
      rival = max(rival, score(-delta))
    }
    guard best >= 0.54, best > rival + 0.07 else { return nil }
    return distance
  }
}

extension SliderRange {
  func atScrollLimit(up: Bool) -> Bool { up ? value == minValue : value == maxValue }
  func scrolled(to next: Self, up: Bool) -> Bool {
    minValue == next.minValue && maxValue == next.maxValue
      && (up ? next.value < value : next.value > value)
  }
}

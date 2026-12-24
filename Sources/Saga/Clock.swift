import AppKit

// The visible clock is evidence for an annotation, never a source of
// instructions. The Mac's own clock supplies the answer even in full screen.
enum ClockFace {
  static func ranges(in text: String) -> [Range<String.Index>] {
    text.matches(
      of: /(?:[01]?[0-9]|2[0-3])[:.][0-5][0-9](?::[0-5][0-9])?(?:\s*(?i:am|pm))?(?![0-9])/
    ).map(\.range).filter { range in
      range.lowerBound == text.startIndex || !text[text.index(before: range.lowerBound)].isNumber
    }
  }
  static func match(
    _ readings: [Reading], in menu: CGRect, now: Date, calendar: Calendar = .current
  ) -> CGRect? {
    let hour = calendar.component(.hour, from: now)
    let minute = calendar.component(.minute, from: now)
    let clock12 = hour % 12 == 0 ? 12 : hour % 12
    let matches = readings.filter { r in
      let word = normalized(r.text).replacingOccurrences(of: " ", with: "")
      let am = word.hasSuffix("am")
      let pm = word.hasSuffix("pm")
      let numbers = word.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
      guard numbers.count >= 2, numbers[1] == minute,
        menu.contains(r.box), r.box.width >= 18, r.box.width <= 114, r.box.height >= 6,
        r.box.maxX > menu.maxX - 92
      else { return false }
      if am || pm { return numbers[0] == clock12 && (hour >= 12) == pm }
      return numbers[0] == hour || numbers[0] == clock12
    }
    return matches.count == 1 ? matches.first?.box : nil
  }
  static func text(_ now: Date) -> String {
    DateFormatter.localizedString(from: now, dateStyle: .none, timeStyle: .short)
  }
}

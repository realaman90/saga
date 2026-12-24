import AppKit
import CoreText
import Vision

/// A disk that is full until somebody frees some space.
private final class Disk: @unchecked Sendable {
  private let lock = NSLock()
  private var free = false
  var room: Bool {
    get { lock.withLock { free } }
    set { lock.withLock { free = newValue } }
  }
}

private actor ReaderCalls {
  private var probes = 0
  private var calibrations = [Int]()
  func fail(_ times: Int) -> Bool { probes += 1; return probes <= times }
  func record(_ revision: Int) { calibrations.append(revision) }
  func matches(_ expected: [Int], probes expectedProbes: Int) -> Bool {
    probes == expectedProbes && calibrations == expected
  }
}

extension NativeChecks {
  @MainActor static func readerChecks() async throws {
    let defaults = UserDefaults.forTest()
    let key = ReaderPreparation.cacheKey
    let now = Date(timeIntervalSinceReferenceDate: 750_000_000)
    precondition(ReaderProbe.supports(["en_US", "FR-fr"], with: ["fr-FR", "en-US"]))
    precondition(!ReaderProbe.supports(["en_US", "ja-JP"], with: ["en-US"]))
    precondition(!ReaderProbe.supports([], with: ["en-US"]))
    precondition(!ReaderProbe.supports(["en-US"], with: ["en-GB"]))

    func check(
      _ seconds: Double, standard: Int = 3, prior: Int? = 2, fail: Bool = false,
      firstFails: Bool = false, calibrationFails: Bool = false, expect: Int, probes: Int? = nil
    ) async throws {
      let probes = probes ?? (fail || firstFails ? 2 : 1)
      let reader = ReaderPreparation()
      let calls = ReaderCalls()
      reader.start(
        defaults: defaults, now: now.addingTimeInterval(seconds),
        versions: { ReaderProbe.Versions(standard: standard, fallback: prior) },
        failed: { await calls.fail(fail ? 2 : firstFails ? 1 : 0) },
        calibrate: { revision in
          await calls.record(revision)
          if calibrationFails { throw Stop.unreadable }
        }, room: { true })
      // An in-flight launch cannot be restarted by a second request.
      reader.start(defaults: defaults, versions: { preconditionFailure("Reentered the probe") })
      precondition(reader.preparing)
      do { _ = try reader.revisionForFrame(); preconditionFailure("Read before calibration") }
      catch Stop.screenTimeout {}
      do { try await reader.wait(until: .now); preconditionFailure("Ignored startup deadline") }
      catch Stop.screenTimeout {}
      try await reader.wait(until: .now.advanced(by: .seconds(2)))
      let matched = await calls.matches([expect], probes: probes)
      precondition(matched && !reader.preparing)
      if calibrationFails {
        do { _ = try reader.revisionForFrame(); preconditionFailure("Used failed calibration") }
        catch Stop.unreadable {}
        precondition(!reader.ready && defaults.object(forKey: key) == nil)
      } else {
        let version = try reader.revisionForFrame()
        precondition(reader.ready && version == expect)
      }
    }

    try await check(0, expect: 3)
    precondition(defaults.object(forKey: key) == nil)
    // A fresh download fails once while macOS prepares it. It keeps the newest reader.
    try await check(0, firstFails: true, expect: 3)
    precondition(defaults.object(forKey: key) == nil)
    try await check(0, fail: true, expect: 2)
    let cached = defaults.dictionary(forKey: key)!
    precondition(Set(cached.keys) == Set(["os", "preferred", "backup", "tested"]))
    try await check(1800, expect: 2, probes: 0)
    precondition(defaults.dictionary(forKey: key)?["tested"] as? Date == now)
    try await check(86400, expect: 3)
    try await check(0, fail: true, expect: 2)
    try await check(-1, expect: 3)
    try await check(0, fail: true, expect: 2)
    try await check(1, standard: 4, prior: 3, expect: 4)
    try await check(2, prior: nil, fail: true, expect: 3, probes: 0)
    try await check(3, fail: true, expect: 2)
    try await check(4, calibrationFails: true, expect: 2, probes: 0)
    try await check(5, calibrationFails: true, expect: 3)
    try await check(6, fail: true, expect: 2)
    defaults.set(cached.merging(["os": "other"]) { _, incoming in incoming }, forKey: key)
    try await check(7, expect: 3)

    // A full disk. Saga doesn't try in its own process, says why, and starts over once there is room.
    let disk = Disk()
    let calls = ReaderCalls()
    let reader = ReaderPreparation()
    reader.start(
      defaults: UserDefaults.forTest(), versions: { ReaderProbe.Versions(standard: 3, fallback: 2) },
      failed: { await calls.fail(disk.room ? 0 : .max) }, calibrate: { await calls.record($0) },
      room: { disk.room })
    try await reader.wait(until: .now.advanced(by: .seconds(2)))
    let untouched = await calls.matches([], probes: 1)
    precondition(untouched && reader.needsRoom && !reader.ready)
    for _ in 0..<2 {
      do { _ = try reader.revisionForFrame(); preconditionFailure("Read without a reader") }
      catch Stop.unreadable {}
      precondition(!reader.preparing)
    }
    disk.room = true
    do { _ = try reader.revisionForFrame(); preconditionFailure("Read before it was ready again") }
    catch Stop.screenTimeout {}
    try await reader.wait(until: .now.advanced(by: .seconds(2)))
    let recovered = await calls.matches([3], probes: 2)
    let version = try reader.revisionForFrame()
    precondition(recovered && reader.ready && !reader.needsRoom && version == 3)
    precondition(!ReaderPreparation.full, "Another reader's full disk was reported")

    let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let mistaken = await ReaderProbe.failed(in: missing)
    precondition(!mistaken)
    print("Reader startup, a second try, a full disk, compatible languages, cache expiry, failure, rechecks and unavailable helper passed.")
  }

  /// Explicitly opt into the actual system frameworks. All images are
  /// locally drawn, even the input to the isolated readiness process.
  @MainActor static func actualReaderChecks() async throws {
    let defaults = UserDefaults.forTest()
    let reader = ReaderPreparation.shared
    reader.start(defaults: defaults)
    try await reader.wait(until: .now.advanced(by: .seconds(75)))
    guard reader.ready else { throw Stop.unreadable }
    for dark in [true, false] {
      for size: CGFloat in [14, 20, 28] {
        let clear = try readerSample("Tools and shapes", dark, size)
        let encoded = try await clear.checkedJPEG()
        precondition(encoded.hasPrefix("/9j/"))
        // Words about passwords and cards are ordinary parts of a page.
        for word in ["password", "credit card", "verification code", "two factor"] {
          let sent = try await readerSample(word, dark, size).checkedJPEG()
          let seen = try words(in: sent)
          precondition(seen.contains(word), "\(word) was hidden: \(seen)")
        }
        // The value never leaves this Mac. The page around it does.
        for (line, value) in [
          ("password: hunter2x", "hunter2"), ("4111 1111 1111 1111", "1111"),
          ("PIN 48213", "48213"),
        ] {
          let seen = try words(in: try await readerSample(line, dark, size).checkedJPEG())
          precondition(!seen.contains(value), "\(line) was sent")
          precondition(seen.contains("drawing controls") && seen.contains("back to sketch"))
        }
        let next = try await clear.checkedJPEG()
        precondition(next.hasPrefix("/9j/"))
      }
    }
    let blank = try blankCanvasSample()
    let blankEncoded = try await blank.checkedJPEG()
    precondition(blankEncoded.hasPrefix("/9j/"))
    print("Apple reader verified on a blank graphical canvas plus six clean cards. 24 cards about passwords stayed readable, and 18 real values were covered. No uploads.")
  }

  /// What somebody who gets the picture could read in it.
  private static func words(in jpeg: String) throws -> String {
    guard let data = Data(base64Encoded: jpeg) else { throw Stop.unreadable }
    let look = VNRecognizeTextRequest()
    look.recognitionLevel = .accurate
    look.usesLanguageCorrection = false
    try VNImageRequestHandler(data: data).perform([look])
    return (look.results ?? []).compactMap { $0.topCandidates(1).first?.string.lowercased() }
      .joined(separator: " | ")
  }

  private static func blankCanvasSample() throws -> Frame {
    guard let c = CGContext(
      data: nil, width: 960, height: 540, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Stop.unreadable }
    let bounds = CGRect(x: 0, y: 0, width: 960, height: 540)
    c.setFillColor(gray: 0.98, alpha: 1)
    c.fill(bounds)
    c.setStrokeColor(red: 0.15, green: 0.45, blue: 0.9, alpha: 1)
    c.setLineWidth(4)
    c.strokeEllipse(in: CGRect(x: 340, y: 150, width: 280, height: 240))
    guard let pixels = c.makeImage() else { throw Stop.unreadable }
    return Frame(pixels: pixels, bounds: bounds, display: 0, protectedBackground: false)
  }

  private static func readerSample(_ text: String, _ dark: Bool, _ size: CGFloat) throws -> Frame {
    guard let c = CGContext(
      data: nil, width: 960, height: 540, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Stop.unreadable }
    let bounds = CGRect(x: 0, y: 0, width: 960, height: 540)
    c.setFillColor(gray: dark ? 0.09 : 1, alpha: 1)
    c.fill(bounds)
    func draw(_ line: String, _ y: CGFloat, _ points: CGFloat) {
      let string = NSAttributedString(
        string: line, attributes: [
          .font: CTFontCreateWithName("Helvetica" as CFString, points, nil),
          .foregroundColor: CGColor(gray: dark ? 0.96 : 0.06, alpha: 1),
        ])
      c.textPosition = CGPoint(x: 50, y: y)
      CTLineDraw(CTLineCreateWithAttributedString(string), c)
    }
    draw("Drawing controls", 465, 26)
    draw(text, 245, size)
    draw("Back to sketch", 115, 19)
    guard let pixels = c.makeImage() else { throw Stop.unreadable }
    return Frame(pixels: pixels, bounds: bounds, display: 0, protectedBackground: false)
  }
}

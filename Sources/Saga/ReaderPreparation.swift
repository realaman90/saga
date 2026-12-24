import AppKit
import CoreText
import Vision
import os

private let readerLog = Logger(subsystem: "com.realaman90.saga", category: "reader")

/// A failed first Vision request can make every later request in that
/// process fail immediately. Test the default reader on generated cards
/// outside the app process. The only result crossing back is an exit code.
enum ReaderProbe {
  static let flag = "--prepare-local-reader"
  static let unreadable: Int32 = 66

  static func handleStartup() {
    guard CommandLine.arguments.dropFirst().elementsEqual([flag]) else { return }
    // This path runs before NSApplication, preferences or app services.
    // It takes no input and can only draw the fixed samples below.
    let parent = getppid()
    let deadline = ContinuousClock.now.advanced(by: .seconds(48))
    let watchdog = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    watchdog.schedule(deadline: .now() + 1, repeating: 1)
    watchdog.setEventHandler {
      if parent <= 1 || getppid() != parent || ContinuousClock.now >= deadline { exit(75) }
    }
    watchdog.resume()
    Task.detached {
      do {
        try await ReaderPreparation.prime(revision: VNRecognizeTextRequest().revision)
        exit(0)
      } catch {
        exit(unreadable)
      }
    }
    withExtendedLifetime(watchdog) { dispatchMain() }
  }

  /// A launch failure, timeout or unrelated exit is not evidence that the
  /// default recognizer failed. In those cases keep the system default.
  static func failed() async -> Bool {
    guard let executable = Bundle.main.executableURL else { return false }
    return await failed(in: executable)
  }

  static func failed(in executable: URL) async -> Bool {
    await withCheckedContinuation { result in
      let process = Process()
      process.executableURL = executable
      process.arguments = [flag]
      process.standardInput = FileHandle.nullDevice
      process.standardOutput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      process.terminationHandler = { finished in
        result.resume(returning: finished.terminationReason == .exit
          && finished.terminationStatus == unreadable)
      }
      do { try process.run() }
      catch { process.terminationHandler = nil; result.resume(returning: false) }
    }
  }

  static func supports(_ requested: [String], with available: [String]) -> Bool {
    func tag(_ s: String) -> String { s.replacingOccurrences(of: "_", with: "-").lowercased() }
    return !requested.isEmpty && !requested.contains("")
      && Set(requested.map(tag)).isSubset(of: Set(available.map(tag)))
  }

  static func alternate(for preferred: VNRecognizeTextRequest) -> Int? {
    guard !preferred.automaticallyDetectsLanguage else { return nil }
    // Use only the most recent prior implementation still advertised
    // by this Mac, with the same requested languages and accuracy level.
    guard let prior = VNRecognizeTextRequest.supportedRevisions.last(where: { $0 < preferred.revision })
    else { return nil }
    let alternate = VNRecognizeTextRequest()
    alternate.revision = prior
    alternate.recognitionLevel = .accurate
    guard let available = try? alternate.supportedRecognitionLanguages(),
      supports(preferred.recognitionLanguages, with: available)
    else { return nil }
    return prior
  }

  struct Versions: Sendable {
    let standard: Int
    let fallback: Int?
  }

  static func available() async -> Versions {
    let preferred = VNRecognizeTextRequest()
    return Versions(standard: preferred.revision, fallback: alternate(for: preferred))
  }
}

@MainActor final class ReaderPreparation {
  static let shared = ReaderPreparation()
  static let cacheKey = "vision.calibratedFallback.v1"
  private var pending: Task<Void, Never>?
  private(set) var revision: Int?
  private var started = false
  var ready: Bool { revision != nil }
  var preparing: Bool { pending != nil }

  /// macOS keeps the reader it prepares among the things it may throw away. On an almost full disk
  /// it throws it away at once, and the reader never starts, however often it is asked.
  private(set) var needsRoom = false {
    didSet {
      guard self === Self.shared else { return }
      let full = needsRoom
      Self.cramped.withLock { $0 = full }
    }
  }
  private nonisolated static let cramped = OSAllocatedUnfairLock(initialState: false)
  nonisolated static var full: Bool { cramped.withLock { $0 } }
  nonisolated static let fullMessage =
    translated(
      "Your Mac is almost full, so macOS can’t get its text reader ready for me. Free up a few GB, then ask me again.")
  private var again: (() -> Void)?
  private var room: @Sendable () -> Bool = { ReaderPreparation.hasRoom() }

  nonisolated static func hasRoom() -> Bool {
    let home = FileManager.default.homeDirectoryForCurrentUser
    let key = URLResourceKey.volumeAvailableCapacityForOpportunisticUsageKey
    let free = try? home.resourceValues(forKeys: [key]).volumeAvailableCapacityForOpportunisticUsage
    return (free ?? .max) > 50_000_000
  }

  /// Starts over once there is room, so nobody has to open Saga again.
  func tryAgainWithRoom() {
    guard needsRoom, !preparing, room(), let again else { return }
    needsRoom = false
    started = false
    again()
  }

  func start(
    defaults: UserDefaults = .standard, now: Date = Date(),
    versions: @escaping @Sendable () async -> ReaderProbe.Versions = { await ReaderProbe.available() },
    failed: @escaping @Sendable () async -> Bool = { await ReaderProbe.failed() },
    calibrate: @escaping @Sendable (Int) async throws -> Void = { try await prime(revision: $0) },
    room: @escaping @Sendable () -> Bool = { ReaderPreparation.hasRoom() }
  ) {
    guard !started else { return }
    started = true
    self.room = room
    again = { [weak self] in
      self?.start(
        defaults: defaults, versions: versions, failed: failed, calibrate: calibrate, room: room)
    }
    pending = Task { [weak self] in
      defer { self?.pending = nil }
      let options = await versions()
      var version = options.standard
      // Remember only a working fallback for this OS and reader pair,
      // never pictures or recognized text. Test the chosen reader every
      // launch. Recheck the default after a day, an update or a failure.
      var cached = false
      var cramped = false
      let key = Self.cacheKey
      let os = ProcessInfo.processInfo.operatingSystemVersionString
      if let other = options.fallback {
        let record = defaults.dictionary(forKey: key)
        if let date = record?["tested"] as? Date, record?["os"] as? String == os,
          record?["preferred"] as? Int == options.standard, record?["backup"] as? Int == other,
          (0..<86400).contains(now.timeIntervalSince(date))
        {
          cached = true
          version = other
        } else if await failed() {
          // Without room every try fails. A failure in this process would
          // stay until Saga is opened again, so it doesn't try here at all.
          // With room the reader gets a second try, in a process of its own.
          if !room() { cramped = true } else if await failed() { version = other }
        }
      }
      do {
        guard !cramped else { throw Stop.unreadable }
        try Task.checkCancellation()
        try await calibrate(version)
        try Task.checkCancellation()
        self?.revision = version
        readerLog.notice("reader calibrated and ready: revision=\(version, privacy: .public)")
        if version == options.standard {
          defaults.removeObject(forKey: key)
        } else if !cached {
          defaults.set([
            "tested": now, "os": os, "preferred": options.standard, "backup": version
          ], forKey: key)
        }
      } catch {
        defaults.removeObject(forKey: key)
        self?.needsRoom = cramped || !room()
        readerLog.notice(
          "reader calibration failed: revision=\(version, privacy: .public) full=\(cramped, privacy: .public) error=\(String(describing: type(of: error)), privacy: .public)"
        )
        // Never use a reader that failed its own calibration. Eligible
        // actions may continue using checked controls without an image.
      }
    }
  }

  func revisionForFrame() throws -> Int? {
    tryAgainWithRoom()
    guard !preparing else { throw Stop.screenTimeout }
    guard !started || ready else { throw Stop.unreadable }
    return revision
  }

  func wait(until deadline: ContinuousClock.Instant) async throws {
    while preparing {
      try Task.checkCancellation()
      guard .now < deadline else { throw Stop.screenTimeout }
      try await Task.sleep(for: .milliseconds(50))
    }
    try Task.checkCancellation()
  }

  // A first read alone can succeed on a broken reader. Verify a second
  // image of opposite contrast and check the same warning labels that
  // must be detected on shared frames. No real pixels are used here.
  nonisolated static func prime(revision: Int) async throws {
    for dark in [false, true] {
      let card = try calibrationCard(dark: dark)
      let words = try await card.read(revision: revision)
      let lines = words.map { normalized($0.text) }
      let expected: [Regex<Substring>] = [
        /password/, /priva[tl]e key/, /cred[il]t card/, /ver[ir]fication code/,
      ]
      guard expected.allSatisfy({ pattern in
        lines.contains { $0.firstMatch(of: pattern) != nil && Sharing.personal($0) }
      }) else { throw Stop.unreadable }
    }
  }

  nonisolated static func calibrationCard(dark: Bool) throws -> Frame {
    let width = 512, height = 220
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Stop.unreadable }
    let area = CGRect(x: 0, y: 0, width: width, height: height)
    context.setFillColor(CGColor(gray: dark ? 0.09 : 1, alpha: 1))
    context.fill(area)
    let labels = ["Password", "Private key", "Credit card", "Verification code"]
    for (index, value) in labels.enumerated() {
      let label = NSAttributedString(
        string: value,
        attributes: [
          .font: CTFontCreateWithName("Helvetica" as CFString, 22, nil),
          .foregroundColor: CGColor(gray: dark ? 0.96 : 0.06, alpha: 1),
        ])
      context.textPosition = CGPoint(x: 30, y: 170 - 44 * index)
      CTLineDraw(CTLineCreateWithAttributedString(label), context)
    }
    guard let pixels = context.makeImage() else { throw Stop.unreadable }
    return Frame(pixels: pixels, bounds: area, display: 0, protectedBackground: false)
  }
}

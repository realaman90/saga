import Carbon
import CoreGraphics
import CryptoKit
import Foundation

// Thread-safe LRU cache for verified non-sensitive Vision/OCR capture outputs keyed by
// (windowID, fast SHA-256 downscaled pixel hash, quantized window bounds).
// Strictly refuses to store or serve entries for sensitive, protected, private, or
// secure-input screens — never bypasses privacy checks.
final class VisionCache: @unchecked Sendable {
  struct Key: Hashable, Sendable {
    let windowID: CGWindowID
    let pixelHash: String
    private let qMinX: Int
    private let qMinY: Int
    private let qWidth: Int
    private let qHeight: Int

    var boundsQuantized: CGRect {
      CGRect(x: qMinX, y: qMinY, width: qWidth, height: qHeight)
    }

    init(windowID: CGWindowID, pixelHash: String, bounds: CGRect, quantum: CGFloat = 4) {
      let step = max(1, Int(quantum.rounded()))
      func quantize(_ value: CGFloat) -> Int {
        guard value.isFinite else { return 0 }
        return Int((value / CGFloat(step)).rounded()) * step
      }
      self.windowID = windowID
      self.pixelHash = pixelHash
      self.qMinX = quantize(bounds.minX)
      self.qMinY = quantize(bounds.minY)
      self.qWidth = max(0, quantize(bounds.width))
      self.qHeight = max(0, quantize(bounds.height))
    }

    init(windowID: CGWindowID, pixelHash: String, boundsQuantized: CGRect) {
      self.init(windowID: windowID, pixelHash: pixelHash, bounds: boundsQuantized, quantum: 4)
    }
  }

  struct Entry: Equatable, Sendable {
    let jpeg: String
    let capturedAt: Date
    let groundedRects: [String: CGRect]

    init(jpeg: String, capturedAt: Date = Date(), groundedRects: [String: CGRect] = [:]) {
      self.jpeg = jpeg
      self.capturedAt = capturedAt
      self.groundedRects = groundedRects
    }
  }

  static let shared = VisionCache()

  let maxEntries: Int
  let ttl: TimeInterval

  private let lock = NSLock()
  private var storage: [Key: Entry] = [:]
  // Oldest at index 0, most-recently-used at the end.
  private var lruOrder: [Key] = []

  init(maxEntries: Int = 64, ttl: TimeInterval = 20.0) {
    self.maxEntries = max(1, maxEntries)
    self.ttl = max(0.1, ttl)
  }

  var count: Int {
    lock.lock()
    defer { lock.unlock() }
    return storage.count
  }

  /// Downscales `cgImage` to 160x100 RGBA and returns a deterministic 64-char hex SHA-256 hash.
  /// Runs in < 1 ms on Apple Silicon without touching Vision/ANE.
  static func pixelHash(cgImage: CGImage) -> String {
    let targetW = 160
    let targetH = 100
    let byteCount = targetW * targetH * 4
    var buffer = [UInt8](repeating: 0, count: byteCount + 8)

    // Encode original pixel dimensions into the first 8 bytes so scale/aspect changes never collide.
    var origW = UInt32(truncatingIfNeeded: cgImage.width).littleEndian
    var origH = UInt32(truncatingIfNeeded: cgImage.height).littleEndian
    withUnsafeBytes(of: &origW) { src in
      for i in 0..<4 { buffer[i] = src[i] }
    }
    withUnsafeBytes(of: &origH) { src in
      for i in 0..<4 { buffer[4 + i] = src[i] }
    }

    buffer.withUnsafeMutableBytes { raw in
      guard let base = raw.baseAddress?.advanced(by: 8) else { return }
      guard
        let ctx = CGContext(
          data: base,
          width: targetW,
          height: targetH,
          bitsPerComponent: 8,
          bytesPerRow: targetW * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue
        )
      else { return }
      ctx.interpolationQuality = .low
      ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
    }

    let digest = SHA256.hash(data: buffer)
    return digest.map { String(format: "%02x", $0) }.joined()
  }

  /// Looks up a valid, non-expired cached capture result. Fails closed (returns nil and evicts)
  /// if privacy guards indicate secure input, protected/excluded bundle, or private/sensitive title.
  func lookup(
    key: Key,
    now: Date = Date(),
    isProtectedOrPrivate: Bool = false,
    bundleID: String? = nil,
    windowTitle: String? = nil,
    secureInput: Bool = IsSecureEventInputEnabled(),
    excludedBundleIDs: [String] = []
  ) -> Entry? {
    guard key.windowID != kCGNullWindowID, !key.pixelHash.isEmpty else { return nil }
    if isBlockedByPrivacy(
      isSensitive: false,
      isProtectedOrPrivate: isProtectedOrPrivate,
      bundleID: bundleID,
      windowTitle: windowTitle,
      secureInput: secureInput,
      excludedBundleIDs: excludedBundleIDs)
    {
      invalidate(windowID: key.windowID)
      return nil
    }

    lock.lock()
    defer { lock.unlock() }
    guard let entry = storage[key] else { return nil }
    let age = now.timeIntervalSince(entry.capturedAt)
    guard age >= 0, age <= ttl else {
      removeLocked(key)
      return nil
    }
    touchLocked(key)
    return entry
  }

  /// Stores a verified non-sensitive capture result. Returns false (and evicts any prior entry for
  /// `key.windowID`) if privacy checks fail or inputs are invalid.
  @discardableResult
  func store(
    key: Key,
    jpeg: String,
    groundedRects: [String: CGRect] = [:],
    capturedAt: Date = Date(),
    isSensitive: Bool = false,
    isProtectedOrPrivate: Bool = false,
    bundleID: String? = nil,
    windowTitle: String? = nil,
    secureInput: Bool = IsSecureEventInputEnabled(),
    excludedBundleIDs: [String] = []
  ) -> Bool {
    guard key.windowID != kCGNullWindowID, !key.pixelHash.isEmpty, !jpeg.isEmpty else {
      return false
    }
    if isBlockedByPrivacy(
      isSensitive: isSensitive,
      isProtectedOrPrivate: isProtectedOrPrivate,
      bundleID: bundleID,
      windowTitle: windowTitle,
      secureInput: secureInput,
      excludedBundleIDs: excludedBundleIDs)
    {
      invalidate(windowID: key.windowID)
      return false
    }

    let entry = Entry(jpeg: jpeg, capturedAt: capturedAt, groundedRects: groundedRects)
    lock.lock()
    defer { lock.unlock() }
    storage[key] = entry
    touchLocked(key)
    while lruOrder.count > maxEntries {
      let oldest = lruOrder.removeFirst()
      storage.removeValue(forKey: oldest)
    }
    return true
  }

  /// Removes all cached entries belonging to `windowID`.
  func invalidate(windowID: CGWindowID) {
    lock.lock()
    defer { lock.unlock() }
    let matching = lruOrder.filter { $0.windowID == windowID }
    for key in matching {
      storage.removeValue(forKey: key)
    }
    lruOrder.removeAll { $0.windowID == windowID }
  }

  /// Removes all expired entries as of `now`.
  func pruneExpired(now: Date = Date()) {
    lock.lock()
    defer { lock.unlock() }
    let expired = storage.compactMap { key, entry -> Key? in
      let age = now.timeIntervalSince(entry.capturedAt)
      return (age < 0 || age > ttl) ? key : nil
    }
    for key in expired {
      removeLocked(key)
    }
  }

  /// Clears all cached entries.
  func clear() {
    lock.lock()
    defer { lock.unlock() }
    storage.removeAll()
    lruOrder.removeAll()
  }

  private func isBlockedByPrivacy(
    isSensitive: Bool,
    isProtectedOrPrivate: Bool,
    bundleID: String?,
    windowTitle: String?,
    secureInput: Bool,
    excludedBundleIDs: [String] = []
  ) -> Bool {
    if isSensitive || isProtectedOrPrivate || secureInput { return true }
    if let bundleID {
      if PrivacyFilter.isExcludedBundle(bundleID, customExcluded: excludedBundleIDs)
        || Sharing.protectedApp(bundleID)
      {
        return true
      }
    }
    if let windowTitle, !windowTitle.isEmpty {
      if PrivacyFilter.isPrivateWindowTitle(windowTitle)
        || Sharing.sensitive(windowTitle)
        || PrivacyFilter.containsCredentialPattern(windowTitle)
      {
        return true
      }
    }
    return false
  }

  private func touchLocked(_ key: Key) {
    if let idx = lruOrder.firstIndex(of: key) {
      lruOrder.remove(at: idx)
    }
    lruOrder.append(key)
  }

  private func removeLocked(_ key: Key) {
    storage.removeValue(forKey: key)
    if let idx = lruOrder.firstIndex(of: key) {
      lruOrder.remove(at: idx)
    }
  }
}

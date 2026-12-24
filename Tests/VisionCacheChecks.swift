import CoreGraphics
import Foundation

extension NativeChecks {
  static func visionCacheChecks() throws {
    func makeImage(width: Int, height: Int, fillGray: CGFloat, accentRect: CGRect? = nil) throws
      -> CGImage
    {
      guard
        let ctx = CGContext(
          data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue)
      else { throw Stop.screen }
      ctx.setFillColor(gray: fillGray, alpha: 1.0)
      ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
      if let accentRect {
        ctx.setFillColor(red: 0.15, green: 0.65, blue: 0.95, alpha: 1.0)
        ctx.fill(accentRect)
      }
      guard let image = ctx.makeImage() else { throw Stop.screen }
      return image
    }

    // 1. Deterministic fast SHA-256 pixelHash (< 10 ms even on 1440x900)
    let imgA1 = try makeImage(
      width: 1440, height: 900, fillGray: 0.92,
      accentRect: CGRect(x: 200, y: 180, width: 220, height: 140))
    let imgA2 = try makeImage(
      width: 1440, height: 900, fillGray: 0.92,
      accentRect: CGRect(x: 200, y: 180, width: 220, height: 140))
    let imgB = try makeImage(
      width: 1440, height: 900, fillGray: 0.92,
      accentRect: CGRect(x: 700, y: 400, width: 220, height: 140))
    let imgResized = try makeImage(
      width: 720, height: 450, fillGray: 0.92,
      accentRect: CGRect(x: 100, y: 90, width: 110, height: 70))

    let t0 = ContinuousClock.now
    let hashA1 = VisionCache.pixelHash(cgImage: imgA1)
    let hashElapsed = t0.duration(to: .now)
    let hashA2 = VisionCache.pixelHash(cgImage: imgA2)
    let hashB = VisionCache.pixelHash(cgImage: imgB)
    let hashResized = VisionCache.pixelHash(cgImage: imgResized)

    try require(hashA1.count == 64)
    try require(hashA1 == hashA2)
    try require(hashA1 != hashB)
    try require(hashA1 != hashResized)
    try require(hashElapsed < .milliseconds(25))

    // 2. Store, lookup, quantized bounds matching, and grounded rects
    let cache = VisionCache(maxEntries: 3, ttl: 20.0)
    let now = Date(timeIntervalSince1970: 1_750_000_000)
    let baseBounds = CGRect(x: 100, y: 120, width: 800, height: 600)
    let jitterBounds = CGRect(x: 101, y: 121, width: 800, height: 600)
    let movedBounds = CGRect(x: 140, y: 120, width: 800, height: 600)

    let keyA = VisionCache.Key(windowID: 101, pixelHash: hashA1, bounds: baseBounds)
    let keyAJitter = VisionCache.Key(windowID: 101, pixelHash: hashA2, bounds: jitterBounds)
    let keyAMoved = VisionCache.Key(windowID: 101, pixelHash: hashA1, bounds: movedBounds)
    try require(keyA == keyAJitter)
    try require(keyA != keyAMoved)

    let grounded: [String: CGRect] = ["Export": CGRect(x: 680, y: 150, width: 90, height: 28)]
    let stored = cache.store(
      key: keyA, jpeg: "base64-jpeg-a", groundedRects: grounded, capturedAt: now,
      bundleID: "com.example.editor", windowTitle: "Roadmap.md", secureInput: false)
    try require(stored && cache.count == 1)

    let hit = cache.lookup(
      key: keyAJitter, now: now.addingTimeInterval(10),
      bundleID: "com.example.editor", windowTitle: "Roadmap.md", secureInput: false)
    try require(hit?.jpeg == "base64-jpeg-a")
    try require(hit?.groundedRects == grounded)
    try require(
      cache.lookup(key: keyAMoved, now: now.addingTimeInterval(1), secureInput: false) == nil)

    // 3. TTL expiry (20s)
    try require(
      cache.lookup(key: keyA, now: now.addingTimeInterval(19.9), secureInput: false) != nil)
    try require(
      cache.lookup(key: keyA, now: now.addingTimeInterval(20.1), secureInput: false) == nil)
    try require(cache.count == 0)

    // 4. LRU eviction with maxEntries = 3
    let k1 = VisionCache.Key(windowID: 1, pixelHash: "h1", boundsQuantized: baseBounds)
    let k2 = VisionCache.Key(windowID: 2, pixelHash: "h2", boundsQuantized: baseBounds)
    let k3 = VisionCache.Key(windowID: 3, pixelHash: "h3", boundsQuantized: baseBounds)
    let k4 = VisionCache.Key(windowID: 4, pixelHash: "h4", boundsQuantized: baseBounds)

    try require(cache.store(key: k1, jpeg: "j1", capturedAt: now, secureInput: false))
    try require(cache.store(key: k2, jpeg: "j2", capturedAt: now, secureInput: false))
    try require(cache.store(key: k3, jpeg: "j3", capturedAt: now, secureInput: false))
    // Touch k1 so k2 becomes least-recently-used
    try require(cache.lookup(key: k1, now: now, secureInput: false)?.jpeg == "j1")
    try require(cache.store(key: k4, jpeg: "j4", capturedAt: now, secureInput: false))
    try require(cache.count == 3)
    try require(cache.lookup(key: k2, now: now, secureInput: false) == nil)
    try require(cache.lookup(key: k1, now: now, secureInput: false)?.jpeg == "j1")
    try require(cache.lookup(key: k3, now: now, secureInput: false)?.jpeg == "j3")
    try require(cache.lookup(key: k4, now: now, secureInput: false)?.jpeg == "j4")

    // 5. Window invalidation and clear
    cache.invalidate(windowID: 3)
    try require(cache.count == 2)
    try require(cache.lookup(key: k3, now: now, secureInput: false) == nil)
    try require(cache.lookup(key: k1, now: now, secureInput: false) != nil)
    cache.clear()
    try require(cache.count == 0)

    // 6. Privacy hard-guards: NEVER cache or return sensitive, protected, private, or secure-input frames
    let safeKey = VisionCache.Key(windowID: 77, pixelHash: hashA1, bounds: baseBounds)
    try require(
      !cache.store(
        key: safeKey, jpeg: "secret-frame", capturedAt: now, isSensitive: true, secureInput: false))
    try require(
      !cache.store(
        key: safeKey, jpeg: "private-frame", capturedAt: now, isProtectedOrPrivate: true,
        secureInput: false))
    try require(
      !cache.store(
        key: safeKey, jpeg: "secure-input-frame", capturedAt: now, secureInput: true))
    try require(
      !cache.store(
        key: safeKey, jpeg: "pw-manager", capturedAt: now,
        bundleID: "com.1password.1password", secureInput: false))
    try require(
      !cache.store(
        key: safeKey, jpeg: "keychain", capturedAt: now,
        bundleID: "com.apple.keychainaccess", secureInput: false))
    try require(
      !cache.store(
        key: safeKey, jpeg: "incognito", capturedAt: now,
        bundleID: "com.google.Chrome", windowTitle: "New Incognito Window", secureInput: false))
    try require(
      !cache.store(
        key: safeKey, jpeg: "private-tab", capturedAt: now,
        bundleID: "com.brave.Browser", windowTitle: "New Private Tab - Brave", secureInput: false))
    try require(
      !cache.store(
        key: safeKey, jpeg: "pw-title", capturedAt: now,
        bundleID: "com.apple.Safari", windowTitle: "password: hunter2", secureInput: false))
    try require(cache.count == 0)

    // Eviction on privacy transition: previously safe window switches to private/secure input -> evicted!
    try require(
      cache.store(
        key: safeKey, jpeg: "safe-before", capturedAt: now,
        bundleID: "com.apple.Safari", windowTitle: "Docs", secureInput: false))
    try require(cache.count == 1)
    try require(
      cache.lookup(
        key: safeKey, now: now,
        bundleID: "com.apple.Safari", windowTitle: "Private Browsing", secureInput: false) == nil)
    // Entry was proactively evicted, so a follow-up lookup also misses
    try require(cache.count == 0)

    try require(cache.store(key: safeKey, jpeg: "safe-before-2", capturedAt: now, secureInput: false))
    try require(cache.lookup(key: safeKey, now: now, secureInput: true) == nil)
    try require(cache.count == 0)

    // 7. Thread-safety stress test
    let concurrentCache = VisionCache(maxEntries: 16, ttl: 20.0)
    DispatchQueue.concurrentPerform(iterations: 64) { i in
      let wid = CGWindowID(200 + (i % 24))
      let key = VisionCache.Key(windowID: wid, pixelHash: "hash-\(i % 24)", bounds: baseBounds)
      _ = concurrentCache.store(key: key, jpeg: "jpg-\(i)", capturedAt: now, secureInput: false)
      _ = concurrentCache.lookup(key: key, now: now, secureInput: false)
      if i % 9 == 0 {
        concurrentCache.invalidate(windowID: wid)
      }
    }
    try require(concurrentCache.count <= 16)

    print("VisionCache SHA-256 pixelHash, LRU, TTL, concurrency, and privacy checks passed.")
  }
}

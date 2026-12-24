import AppKit
import ApplicationServices
import Carbon
import ImageIO
import os

private let privacyLog = Logger(subsystem: "com.realaman90.saga", category: "privacy")

enum Sharing: String {
  case map, display
  private static let sensitiveTerms =
    /\b(?:passwords?|passcode|passkey|recovery (?:key|code|phrase)|api[ _-]?key|priva[tl]e[ _-]?key|access[ _-]?token|bearer |one.time (?:password|code)|two.fac[tl]or|ver[ir]fication code|authentication code|authenticator|banking|billing details|cred[il]t card|card number|enter your pin|security code|seed phrase|losenord|sakerhetskod|logga in med)\b/
  private static let sensitiveSequences =
    /(?:sk[-_]|gh[pousr]_|akia|xox[bp]-|eyj)[a-z0-9._-]{10,}|\b(?:\d[ -]?){13,19}\b/

  /// Anything about passwords, accounts or cards, even without the value. What Saga keeps for later is
  /// held to this. What it looks at for a task is held to `sensitive`.
  static func personal(_ value: String) -> Bool {
    let line = normalized(value)
    return line.firstMatch(
      of: sensitiveTerms
    ) != nil
      || line.firstMatch(
        of: sensitiveSequences
      ) != nil || GuardWords.isPersonal(GuardWords.words(value))
  }
  static func protectedApp(_ id: String) -> Bool {
    [
      "password", "keychain", "bitwarden", "lastpass", "dashlane", "authenticator", "keepass",
      "wallet", "systempreferences", "securityagent", "loginwindow",
    ].contains(where: { id.lowercased().contains($0) })
  }
  static func check(_ app: NSRunningApplication, _ view: Viewport) throws {
    let id = app.bundleIdentifier?.lowercased() ?? ""
    guard !secureTyping(in: app),
      !protectedApp(id),
      !sensitive(axValueOf(view.window, kAXTitleAttribute) as? String ?? "")
    else { throw Stop.sensitive }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    if let el = child(root, kAXFocusedUIElementAttribute),
      (axValueOf(el, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole
    {
      throw Stop.sensitive
    }
  }
}

// A synchronous Vision call can outlast the worker waiting on its private
// pipe. Never send a late frame, including after Stop or a privacy timeout.
enum ScreenCheck {
  typealias Scan = @Sendable () async throws -> String

  // A checked, bound control can still be useful when the window image
  // cannot be read. Never substitute labels for a visual answer, retry a
  // mutation, or downgrade a failed privacy, focus or permission check.
  static func canUseControls(
    after error: Error, observation: Bool, visualQuestion: Bool, hasButtons: Bool
  ) -> Bool {
    guard observation, !visualQuestion, hasButtons, let reason = error as? Stop else { return false }
    return reason == .unreadable || reason == .screenTimeout
  }

  // Both screen routes use the same recovery. Only a read-only observation
  // can fall back to a newly validated set of controls. An action receipt
  // and a request about the pixels always require the original evidence.
  @MainActor static func observation(
    until deadline: ContinuousClock.Instant, closeUp: Bool, observing: Bool,
    visualQuestion: Bool, hasControls: Bool,
    preparing: Bool = false,
    display: () async throws -> Scan, isolate: () async throws -> Scan,
    validateControls: () throws -> Void
  ) async throws -> (image: String, isolated: Bool)? {
    try Task.checkCancellation()
    // Avoid queuing a read behind a cold Vision model when current
    // controls suffice. A failed validation must propagate unchanged.
    if preparing && observing && !visualQuestion && hasControls {
      try validateControls()
      try Task.checkCancellation()
      return nil
    }
    do {
      if closeUp {
        let scan = try await isolate()
        return (try await bounded(until: deadline, scan), true)
      }
      let scan = try await display()
      return try await verified(until: deadline, display: scan, isolate: isolate)
    } catch {
      try Task.checkCancellation()
      guard canUseControls(
        after: error, observation: observing, visualQuestion: visualQuestion,
        hasButtons: hasControls)
      else { throw error }
      try validateControls()
      try Task.checkCancellation()
      return nil
    }
  }

  // A failed reader produces no usable image. Retry only with a fresh,
  // separately captured window, subject to the same deadline and checks.
  @MainActor static func verified(
    until deadline: ContinuousClock.Instant, display: @escaping Scan,
    isolate: () async throws -> Scan
  ) async throws -> (image: String, isolated: Bool) {
    var protectedDisplay = false
    do {
      return (try await bounded(until: deadline, display), false)
    } catch let reason as Stop {
      switch reason {
      case .sensitive: protectedDisplay = true
      case .unreadable: break
      default: throw reason
      }
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      // Vision can throw an opaque framework error while scanning.
    }
    try Task.checkCancellation()
    guard .now < deadline else { throw protectedDisplay ? Stop.sensitive : Stop.screenTimeout }
    do {
      let scan = try await isolate()
      return (try await bounded(until: deadline, scan), true)
    } catch let reason as Stop {
      if protectedDisplay && (reason == .unreadable || reason == .screenTimeout) {
        throw Stop.sensitive
      }
      throw reason
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      throw protectedDisplay ? Stop.sensitive : Stop.unreadable
    }
  }

  static func bounded<Value: Sendable>(
    until deadline: ContinuousClock.Instant,
    _ scan: @escaping @Sendable () async throws -> Value
  ) async throws -> Value {
    try Task.checkCancellation()
    guard .now < deadline else { throw Stop.screenTimeout }
    let (results, result) = AsyncThrowingStream<Value, Error>.makeStream()
    let reader = Task {
      do {
        let frame = try await scan()
        try Task.checkCancellation()
        result.yield(frame)
        result.finish()
      } catch { result.finish(throwing: error) }
    }
    let timer = Task {
      do {
        try await Task.sleep(until: deadline, clock: .continuous)
        result.finish(throwing: Stop.screenTimeout)
      } catch {}
    }
    defer {
      timer.cancel()
      reader.cancel()
      result.finish()
    }
    for try await value in results {
      try Task.checkCancellation()
      guard .now < deadline else { throw Stop.screenTimeout }
      return value
    }
    throw CancellationError()
  }
}

extension Frame {
  // Check the actual captured pixels, not a second capture. OCR is a
  // best-effort guard, not a guarantee of detecting every sensitive item.
  func checkedJPEG() async throws -> String {
    try await checkedJPEG(cache: .shared)
  }

  func checkedJPEG(cache: VisionCache?, excludedBundleIDs: [String]? = nil) async throws -> String {
    // Whatever led here, a private window never becomes a picture that can be sent.
    guard !protectedBackground, !isPrivateOrExcluded else {
      if windowID != kCGNullWindowID { cache?.invalidate(windowID: windowID) }
      throw Stop.sensitive
    }
    try Task.checkCancellation()
    let activeExcluded: [String]
    if let excludedBundleIDs {
      activeExcluded = excludedBundleIDs
    } else if cache != nil {
      activeExcluded = await MainActor.run { Preferences.shared.excludedBundleIDs }
    } else {
      activeExcluded = []
    }
    if let bundleID, !bundleID.isEmpty,
      PrivacyFilter.isExcludedBundle(bundleID, customExcluded: activeExcluded)
    {
      cache?.invalidate(windowID: windowID)
      throw Stop.sensitive
    }
    let secureNow = IsSecureEventInputEnabled()
    let cacheKey: VisionCache.Key?
    if let cache, windowID != kCGNullWindowID, !secureNow, !isPrivateOrExcluded,
      let bundle = bundleID, !bundle.isEmpty,
      !Sharing.protectedApp(bundle),
      !PrivacyFilter.isExcludedBundle(bundle, customExcluded: activeExcluded)
    {
      let key = VisionCache.Key(
        windowID: windowID, pixelHash: VisionCache.pixelHash(cgImage: pixels), bounds: bounds)
      if let hit = cache.lookup(
        key: key, isProtectedOrPrivate: protectedBackground || isPrivateOrExcluded,
        bundleID: bundle, windowTitle: windowTitle, secureInput: secureNow,
        excludedBundleIDs: activeExcluded)
      {
        return hit.jpeg
      }
      cacheKey = key
    } else {
      if windowID != kCGNullWindowID {
        cache?.invalidate(windowID: windowID)
      }
      cacheKey = nil
    }
    let image: CGImage
    do {
      image = try await covered()
    } catch Stop.sensitive {
      if windowID != kCGNullWindowID {
        cache?.invalidate(windowID: windowID)
      }
      throw Stop.sensitive
    }
    let encoded = try SharedPicture.jpeg(image)
    if let cache, let cacheKey, !isPrivateOrExcluded, let bundle = bundleID {
      cache.store(
        key: cacheKey, jpeg: encoded, isSensitive: false,
        isProtectedOrPrivate: protectedBackground || isPrivateOrExcluded,
        bundleID: bundle, windowTitle: windowTitle,
        secureInput: IsSecureEventInputEnabled(),
        excludedBundleIDs: activeExcluded)
    }
    return encoded
  }

  /// The picture with everything private in it covered. Throws when it may not be shared at all.
  func covered() async throws -> CGImage {
    guard !protectedBackground, !isPrivateOrExcluded else { throw Stop.sensitive }
    let words: [Reading]
    do {
      words = try await read()
    } catch let reason as Stop { throw reason }
    catch is CancellationError { throw CancellationError() }
    catch {
      try Task.checkCancellation()
      // Vision sometimes reports a framework error on a valid image.
      // Do not upload any part of an image we could not inspect.
      throw Stop.unreadable
    }
    guard let spots = PrivateSpots.find(in: words) else { throw Stop.sensitive }
    try Task.checkCancellation()
    let ratio = min(1, 1800.0 / Double(max(pixels.width, pixels.height)))
    let width = Int(Double(pixels.width) * ratio)
    let height = Int(Double(pixels.height) * ratio)
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Stop.unreadable }
    context.interpolationQuality = .high
    context.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
    PrivateSpots.cover(spots, of: bounds, in: context)
    if !spots.isEmpty {
      privacyLog.notice("covered private spots: \(spots.count, privacy: .public)")
    }
    guard let image = context.makeImage() else { throw Stop.unreadable }
    return image
  }
}

enum SharedPicture {
  static func jpeg(_ image: CGImage) throws -> String {
    let bytes = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil)
    else { throw Stop.unreadable }
    CGImageDestinationAddImage(
      destination, image, [kCGImageDestinationLossyCompressionQuality: 0.80] as CFDictionary)
    guard CGImageDestinationFinalize(destination), bytes.length < 1_800_000 else {
      throw Stop.unreadable
    }
    return (bytes as Data).base64EncodedString()
  }

  /// All screens in one picture, in the places they have on the desk. One that may not be shared
  /// stays grey.
  static func desk(_ screens: [(bounds: CGRect, image: CGImage?)]) throws -> CGImage {
    let whole = screens.reduce(CGRect.null) { $0.union($1.bounds) }
    guard !whole.isNull, whole.width > 0, whole.height > 0, screens.contains(where: { $0.image != nil })
    else { throw Stop.sensitive }
    let scale = min(2, 2400 / max(whole.width, whole.height))
    let width = Int(whole.width * scale), height = Int(whole.height * scale)
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { throw Stop.unreadable }
    context.interpolationQuality = .high
    context.setFillColor(gray: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for screen in screens {
      let place = CGRect(
        x: (screen.bounds.minX - whole.minX) * scale, y: (whole.maxY - screen.bounds.maxY) * scale,
        width: screen.bounds.width * scale, height: screen.bounds.height * scale)
      if let image = screen.image {
        context.draw(image, in: place)
      } else {
        context.setFillColor(gray: 0.5, alpha: 1)
        context.fill(place)
      }
    }
    guard let image = context.makeImage() else { throw Stop.unreadable }
    return image
  }
}

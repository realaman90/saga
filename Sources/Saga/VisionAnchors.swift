import AppKit
import ApplicationServices
import Carbon
import Vision

struct TrackedWindowState: Equatable, Sendable {
  let windowID: CGWindowID
  let bounds: CGRect
  let ownerPID: pid_t
  let bundleIdentifier: String?
  let layer: Int
  let isOnScreen: Bool
  let isFrontmostApp: Bool
  let alpha: Double

  /// Whether a window an app describes itself is this one on the screen.
  func covers(_ box: CGRect) -> Bool {
    abs(box.minX - bounds.minX) <= 2 && abs(box.minY - bounds.minY) <= 2
      && abs(box.width - bounds.width) <= 2 && abs(box.height - bounds.height) <= 2
  }
  /// The same, also when another window of the app lies exactly behind it.
  func shows(_ window: AXUIElement) -> Bool {
    guard let box = rect(window), covers(box) else { return false }
    return WindowSurface.visible(pid: ownerPID, bounds: bounds, window: window)?.number
      == Int64(windowID)
  }
}

struct HandAnchorDetection: Equatable, Sendable {
  let point: CGPoint
  let bounds: CGRect
  let landmark: OverlayHandLandmark
  let confidence: Float

  /// The spot itself. For a palm, `bounds` is the whole hand.
  var spot: CGRect { CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2) }
}

struct ResolvedAnchor: Equatable, Sendable {
  let rect: CGRect
  let point: CGPoint
  let source: OverlayAnchor.Kind
  let windowID: CGWindowID?
  let placement: OverlayPlacement?
}

struct AnchorResolutionContext {
  /// Top-left global Quartz coordinate frame of the active screen/surface.
  let screenFrame: CGRect
  /// All of that screen, the menu bar too. Notes stay out of the menu bar, but a circle or an arrow
  /// can be about something in it.
  let display: CGRect
  let targetWindowID: CGWindowID?
  let targetWindowBounds: CGRect?
  let frame: Frame?
  let app: NSRunningApplication?
  /// Optional deterministic overrides for offline tests (no ScreenCaptureKit / AX required).
  let injectedFaces: [CGRect]?
  let injectedHands: [HandAnchorDetection]?
  let injectedReadings: [Reading]?
  let windowLookup: ((CGWindowID) -> TrackedWindowState?)?
  /// What the last picture showed, when the places in it do not belong to the window.
  let picture: CGRect?
  /// Buttons and choices near what the scene is about.
  private(set) var options: [CGRect]

  init(
    screenFrame: CGRect,
    targetWindowID: CGWindowID? = nil,
    targetWindowBounds: CGRect? = nil,
    frame: Frame? = nil,
    app: NSRunningApplication? = nil,
    injectedFaces: [CGRect]? = nil,
    injectedHands: [HandAnchorDetection]? = nil,
    injectedReadings: [Reading]? = nil,
    windowLookup: ((CGWindowID) -> TrackedWindowState?)? = nil,
    picture: CGRect? = nil,
    display: CGRect? = nil,
    options: [CGRect] = []
  ) {
    self.screenFrame = screenFrame
    self.display = display.map { $0.union(screenFrame) } ?? screenFrame
    self.targetWindowID = targetWindowID
    self.targetWindowBounds = targetWindowBounds
    self.frame = frame
    self.app = app
    self.injectedFaces = injectedFaces
    self.injectedHands = injectedHands
    self.injectedReadings = injectedReadings
    self.windowLookup = windowLookup
    self.picture = picture
    self.options = options
  }

  func with(options: [CGRect]) -> AnchorResolutionContext {
    var copy = self
    copy.options = options
    return copy
  }

  /// Every place a model names comes from the picture it looked at.
  var pictured: CGRect { picture ?? targetWindowBounds ?? screenFrame }
}

enum VisionAnchors {
  /// The screen a drawing goes on: the one with the window or picture it is about. Saga's bar may
  /// still be on the other screen, where the request began, when the app comes forward.
  /// Everything counts from the top left.
  static func stage(
    for subject: CGRect?, screens: [(frame: CGRect, usable: CGRect)], otherwise area: CGRect
  ) -> CGRect {
    guard let subject, let index = BarPosition.display(for: subject, in: screens.map(\.frame))
    else { return area }
    return screens[index].usable
  }

  /// All of the screen `stage` is the free part of.
  static func display(of stage: CGRect, screens: [(frame: CGRect, usable: CGRect)]) -> CGRect {
    screens.first { $0.frame.contains(stage) }?.frame ?? stage
  }

  @MainActor static var screens: [(frame: CGRect, usable: CGRect)] {
    NSScreen.screens.map { (flip($0.frame), flip($0.visibleFrame)) }
  }

  // MARK: - Pure Coordinate Conversion Helpers

  /// Converts a Vision normalized bounding box (bottom-left origin, [0..1] x [0..1])
  /// into top-left screen points inside `containerBounds` (Quartz / ScreenCaptureKit / AX space).
  static func visionNormalizedToTopLeft(_ normalizedRect: CGRect, in containerBounds: CGRect)
    -> CGRect
  {
    guard containerBounds.width.isFinite, containerBounds.height.isFinite,
      containerBounds.minX.isFinite, containerBounds.minY.isFinite,
      containerBounds.width > 0, containerBounds.height > 0,
      normalizedRect.minX.isFinite, normalizedRect.minY.isFinite,
      normalizedRect.width.isFinite, normalizedRect.height.isFinite
    else {
      return .zero
    }
    let minX = min(max(normalizedRect.minX, 0), 1)
    let minY = min(max(normalizedRect.minY, 0), 1)
    let maxX = min(max(normalizedRect.maxX, minX), 1)
    let maxY = min(max(normalizedRect.maxY, minY), 1)
    let w = maxX - minX
    let h = maxY - minY
    return CGRect(
      x: containerBounds.minX + minX * containerBounds.width,
      y: containerBounds.minY + (1.0 - maxY) * containerBounds.height,
      width: w * containerBounds.width,
      height: h * containerBounds.height
    )
  }

  /// Converts a Vision normalized point (bottom-left origin, [0..1] x [0..1])
  /// into top-left screen points inside `containerBounds`.
  static func visionNormalizedPointToTopLeft(_ normalizedPoint: CGPoint, in containerBounds: CGRect)
    -> CGPoint
  {
    guard containerBounds.width.isFinite, containerBounds.height.isFinite,
      containerBounds.minX.isFinite, containerBounds.minY.isFinite,
      normalizedPoint.x.isFinite, normalizedPoint.y.isFinite
    else {
      return containerBounds.origin
    }
    let nx = min(max(normalizedPoint.x, 0), 1)
    let ny = min(max(normalizedPoint.y, 0), 1)
    return CGPoint(
      x: containerBounds.minX + nx * containerBounds.width,
      y: containerBounds.minY + (1.0 - ny) * containerBounds.height
    )
  }

  /// Converts a top-left global Quartz rect into AppKit bottom-left screen coordinates.
  static func topLeftToAppKit(_ topLeftRect: CGRect, primaryDisplayMaxY: CGFloat) -> CGRect {
    CGRect(
      x: topLeftRect.minX,
      y: primaryDisplayMaxY - topLeftRect.maxY,
      width: topLeftRect.width,
      height: topLeftRect.height
    )
  }

  /// Converts an AppKit bottom-left screen rect back into top-left global Quartz coordinates.
  static func appKitToTopLeft(_ appKitRect: CGRect, primaryDisplayMaxY: CGFloat) -> CGRect {
    CGRect(
      x: appKitRect.minX,
      y: primaryDisplayMaxY - appKitRect.maxY,
      width: appKitRect.width,
      height: appKitRect.height
    )
  }

  /// Resolves a normalized or absolute `OverlayRect` inside `container` (top-left Quartz coordinates).
  static func resolveOverlayRect(_ rect: OverlayRect, in container: CGRect) -> CGRect {
    switch rect.units {
    case .normalized:
      return CGRect(
        x: container.minX + CGFloat(rect.x) * container.width,
        y: container.minY + CGFloat(rect.y) * container.height,
        width: CGFloat(rect.width) * container.width,
        height: CGFloat(rect.height) * container.height
      )
    case .absolute:
      return CGRect(
        x: CGFloat(rect.x),
        y: CGFloat(rect.y),
        width: CGFloat(rect.width),
        height: CGFloat(rect.height)
      )
    }
  }

  /// Resolves a normalized or absolute `OverlayPoint` inside `container` (top-left Quartz coordinates).
  static func resolveOverlayPoint(_ point: OverlayPoint, in container: CGRect) -> CGPoint {
    switch point.units {
    case .normalized:
      return CGPoint(
        x: container.minX + CGFloat(point.x) * container.width,
        y: container.minY + CGFloat(point.y) * container.height
      )
    case .absolute:
      return CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))
    }
  }

  /// Picks a hand/fingertip anchor from detected top-left hand detections:
  /// - `handIndex != nil`: sorts hands left-to-right (`point.x`, then `point.y`) and selects index.
  /// - `handIndex == nil`: prefers the highest raised hand/tip (smallest top-left `point.y`),
  ///   tie-breaking by highest `confidence` then leftmost `point.x`.
  static func selectHand(from hands: [HandAnchorDetection], handIndex: Int?) -> HandAnchorDetection? {
    let valid = hands.filter {
      $0.point.x.isFinite && $0.point.y.isFinite && $0.confidence > 0
        && !$0.bounds.isNull && !$0.bounds.isEmpty
    }
    guard !valid.isEmpty else { return nil }
    if let index = handIndex {
      let ordered = valid.sorted { lhs, rhs in
        if abs(lhs.point.x - rhs.point.x) > 2 { return lhs.point.x < rhs.point.x }
        return lhs.point.y < rhs.point.y
      }
      guard index >= 0, index < ordered.count else { return nil }
      return ordered[index]
    }
    return valid.min { lhs, rhs in
      if abs(lhs.point.y - rhs.point.y) > 2 { return lhs.point.y < rhs.point.y }
      if abs(lhs.confidence - rhs.confidence) > 0.01 { return lhs.confidence > rhs.confidence }
      return lhs.point.x < rhs.point.x
    }
  }

  /// Picks a speaker face rectangle from detected top-left face rects:
  /// - `speakerIndex == nil`: selects the largest face by area (tie-broken left-to-right).
  /// - `speakerIndex != nil`: sorts faces left-to-right (`minX`, then `minY`) and selects index.
  static func selectFace(from faces: [CGRect], speakerIndex: Int?) -> CGRect? {
    let valid = faces.filter { !$0.isNull && !$0.isEmpty && $0.width > 0 && $0.height > 0 }
    guard !valid.isEmpty else { return nil }
    if let index = speakerIndex {
      let ordered = valid.sorted { lhs, rhs in
        if abs(lhs.minX - rhs.minX) > 2 { return lhs.minX < rhs.minX }
        return lhs.minY < rhs.minY
      }
      guard index >= 0, index < ordered.count else { return nil }
      return ordered[index]
    }
    return valid.max { lhs, rhs in
      let lhsArea = lhs.width * lhs.height
      let rhsArea = rhs.width * rhs.height
      if abs(lhsArea - rhsArea) > 1 { return lhsArea < rhsArea }
      return lhs.minX > rhs.minX
    }
  }

  /// Matches OCR `Reading` entries against `query` (case/diacritic/width insensitive).
  /// Exact matches rank ahead of substring matches; ties sort top-to-bottom then left-to-right.
  /// When the words are there more than once, the one `near` where they were seen is meant.
  static func matchTextAnchor(
    query: String, in readings: [Reading], occurrence: Int = 0, near seen: CGRect? = nil
  ) -> CGRect? {
    let needle = normalized(query)
    guard !needle.isEmpty, occurrence >= 0 else { return nil }
    func readingOrder(_ a: Reading, _ b: Reading) -> Bool {
      if abs(a.box.minY - b.box.minY) > 6 { return a.box.minY < b.box.minY }
      return a.box.minX < b.box.minX
    }
    let exact = readings.filter { normalized($0.text) == needle }.sorted(by: readingOrder)
    let partialOnly = readings.filter {
      let n = normalized($0.text)
      return n != needle && n.contains(needle)
    }.sorted(by: readingOrder)
    let ranked = exact + partialOnly
    if let seen, ranked.count > 1 {
      func distance(_ box: CGRect) -> CGFloat {
        let dx = max(0, seen.minX - box.midX, box.midX - seen.maxX)
        let dy = max(0, seen.minY - box.midY, box.midY - seen.maxY)
        // Two of them inside the same area: the one closer to its middle.
        return hypot(dx, dy) + hypot(box.midX - seen.midX, box.midY - seen.midY) * 0.05
      }
      // A button called just that beats a sentence next to it that also has the word.
      let costs = ranked.enumerated().map { distance($1.box) + ($0 < exact.count ? 0 : 24) }
      return costs.indices.min { costs[$0] < costs[$1] }.map { ranked[$0].box }
    }
    guard occurrence < ranked.count else { return nil }
    return ranked[occurrence].box
  }

  /// Computes a clamped top-left card frame for a floating element relative to an anchor rect or container.
  static func anchoredFrame(
    size: CGSize,
    placement: OverlayPlacement,
    relativeTo anchorRect: CGRect,
    within bounds: CGRect,
    inset: CGFloat = 16,
    gap: CGFloat = 12
  ) -> CGRect {
    let w = min(max(40, size.width), max(40, bounds.width - inset * 2))
    let h = min(max(32, size.height), max(32, bounds.height - inset * 2))
    let isContainerAnchor = anchorRect.equalTo(bounds)

    let origin: CGPoint
    if isContainerAnchor {
      switch placement {
      case .top:
        origin = CGPoint(x: bounds.midX - w / 2, y: bounds.minY + inset)
      case .bottom:
        origin = CGPoint(x: bounds.midX - w / 2, y: bounds.maxY - inset - h)
      case .left:
        origin = CGPoint(x: bounds.minX + inset, y: bounds.midY - h / 2)
      case .right:
        origin = CGPoint(x: bounds.maxX - inset - w, y: bounds.midY - h / 2)
      case .center:
        origin = CGPoint(x: bounds.midX - w / 2, y: bounds.midY - h / 2)
      case .topLeft:
        origin = CGPoint(x: bounds.minX + inset, y: bounds.minY + inset)
      case .topRight:
        origin = CGPoint(x: bounds.maxX - inset - w, y: bounds.minY + inset)
      case .bottomLeft:
        origin = CGPoint(x: bounds.minX + inset, y: bounds.maxY - inset - h)
      case .bottomRight:
        origin = CGPoint(x: bounds.maxX - inset - w, y: bounds.maxY - inset - h)
      }
    } else {
      switch placement {
      case .top:
        origin = CGPoint(x: anchorRect.midX - w / 2, y: anchorRect.minY - gap - h)
      case .bottom:
        origin = CGPoint(x: anchorRect.midX - w / 2, y: anchorRect.maxY + gap)
      case .left:
        origin = CGPoint(x: anchorRect.minX - gap - w, y: anchorRect.midY - h / 2)
      case .right:
        origin = CGPoint(x: anchorRect.maxX + gap, y: anchorRect.midY - h / 2)
      case .center:
        origin = CGPoint(x: anchorRect.midX - w / 2, y: anchorRect.midY - h / 2)
      case .topLeft:
        origin = CGPoint(x: anchorRect.minX + inset, y: anchorRect.minY + inset)
      case .topRight:
        origin = CGPoint(x: anchorRect.maxX - inset - w, y: anchorRect.minY + inset)
      case .bottomLeft:
        origin = CGPoint(x: anchorRect.minX + inset, y: anchorRect.maxY - inset - h)
      case .bottomRight:
        origin = CGPoint(x: anchorRect.maxX - inset - w, y: anchorRect.maxY - inset - h)
      }
    }

    let minX = bounds.minX + inset
    let maxX = max(minX, bounds.maxX - inset - w)
    let minY = bounds.minY + inset
    let maxY = max(minY, bounds.maxY - inset - h)
    return CGRect(
      x: min(max(origin.x, minX), maxX),
      y: min(max(origin.y, minY), maxY),
      width: w,
      height: h
    ).integral
  }

  // MARK: - Window Bounds Lookup (CGWindowListCopyWindowInfo)

  /// Looks up current top-left bounds & visibility metadata for a macOS window ID across any app.
  @MainActor
  static func windowSnapshot(for windowID: CGWindowID) -> TrackedWindowState? {
    guard windowID != kCGNullWindowID else { return nil }
    guard
      let rows = CGWindowListCopyWindowInfo(
        [.optionIncludingWindow], windowID) as? [[String: Any]],
      let row = rows.first
    else {
      return nil
    }
    guard let boundsDict = row[kCGWindowBounds as String] as? NSDictionary,
      let bounds = CGRect(dictionaryRepresentation: boundsDict),
      bounds.width > 1, bounds.height > 1
    else {
      return nil
    }
    let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
    let layer = (row[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
    let onScreen = (row[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
    let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
    let running = pid > 0 ? NSRunningApplication(processIdentifier: pid) : nil
    let bundleID = running?.bundleIdentifier
    let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let isFrontmost = pid > 0 && (frontPID == pid)
    return TrackedWindowState(
      windowID: windowID,
      bounds: bounds,
      ownerPID: pid,
      bundleIdentifier: bundleID,
      layer: layer,
      isOnScreen: onScreen && alpha > 0.01 && layer == 0,
      isFrontmostApp: isFrontmost,
      alpha: alpha
    )
  }

  @MainActor
  static func windowBounds(for windowID: CGWindowID) -> CGRect? {
    guard let state = windowSnapshot(for: windowID), state.isOnScreen else { return nil }
    return state.bounds
  }

  /// Finds the frontmost normal-layer window (excluding Saga itself) for a specific app.
  @MainActor
  static func frontmostWindowSnapshot(for app: NSRunningApplication?) -> TrackedWindowState? {
    let excluded = Preferences.shared.excludedBundleIDs
    guard let app,
      !app.isTerminated,
      app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
      !Sharing.protectedApp(app.bundleIdentifier ?? ""),
      !PrivacyFilter.isExcludedBundle(app.bundleIdentifier ?? "", customExcluded: excluded)
    else { return nil }
    guard
      let rows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return nil }
    let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    for row in rows {
      guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier,
        (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
        let rawID = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
        let boundsDict = row[kCGWindowBounds as String] as? NSDictionary,
        let bounds = CGRect(dictionaryRepresentation: boundsDict),
        bounds.width >= 60, bounds.height >= 60
      else { continue }
      let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
      guard alpha > 0.01 else { continue }
      return TrackedWindowState(
        windowID: CGWindowID(rawID),
        bounds: bounds,
        ownerPID: app.processIdentifier,
        bundleIdentifier: app.bundleIdentifier,
        layer: 0,
        isOnScreen: true,
        isFrontmostApp: frontPID == app.processIdentifier,
        alpha: alpha
      )
    }
    return nil
  }

  /// Finds the frontmost normal-layer window belonging to any non-Saga, non-protected Mac app
  /// in WindowServer front-to-back z-order (works even while Saga's notch/bar is frontmost).
  /// With `passingPrivate` off, a window that Saga must leave alone ends the search.
  @MainActor
  static func frontmostNonSagaWindowSnapshot(passingPrivate: Bool = true) -> TrackedWindowState? {
    let ownPID = ProcessInfo.processInfo.processIdentifier
    let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let excluded = Preferences.shared.excludedBundleIDs
    guard
      let rows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return nil }
    for row in rows {
      guard let pid = (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
        pid > 0, pid != ownPID,
        (row[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
        let rawID = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
        let boundsDict = row[kCGWindowBounds as String] as? NSDictionary,
        let bounds = CGRect(dictionaryRepresentation: boundsDict),
        bounds.width >= 60, bounds.height >= 60
      else { continue }
      let alpha = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
      guard alpha > 0.01 else { continue }
      guard let app = NSRunningApplication(processIdentifier: pid),
        !app.isTerminated,
        app.activationPolicy == .regular,
        let bundleID = app.bundleIdentifier
      else { continue }
      guard !Sharing.protectedApp(bundleID),
        !PrivacyFilter.isExcludedBundle(bundleID, customExcluded: excluded)
      else {
        if passingPrivate { continue }
        return nil
      }
      return TrackedWindowState(
        windowID: CGWindowID(rawID),
        bounds: bounds,
        ownerPID: pid,
        bundleIdentifier: bundleID,
        layer: 0,
        isOnScreen: true,
        isFrontmostApp: frontPID == pid,
        alpha: alpha
      )
    }
    return nil
  }

  /// Finds the frontmost normal-layer window (excluding Saga itself) and returns its window ID + bounds.
  @MainActor
  static func frontmostWindowSnapshot() -> TrackedWindowState? {
    frontmostWindowSnapshot(for: NSWorkspace.shared.frontmostApplication)
  }

  // MARK: - Apple Vision Face, Hand & Text Detection

  /// Every hand in the picture. When the Mac's fast path fails, the processor does it instead.
  nonisolated static func handPoses(in image: CGImage) async throws -> [VNHumanHandPoseObservation] {
    try Task.checkCancellation()
    func makeHandRequest(cpuOnly: Bool) -> VNDetectHumanHandPoseRequest {
      let req = VNDetectHumanHandPoseRequest()
      req.maximumHandCount = 4
      if cpuOnly,
        let devices = try? req.supportedComputeStageDevices[.main],
        let cpu = devices.first(where: {
          if case .cpu = $0 { return true }
          return false
        })
      {
        req.setComputeDevice(cpu, for: .main)
      }
      return req
    }
    let work = VisionWork()
    return try await withTaskCancellationHandler {
      let fast = makeHandRequest(cpuOnly: false)
      do {
        try work.run(fast, on: VNImageRequestHandler(cgImage: image, options: [:]))
        return fast.results ?? []
      } catch let error where !(error is CancellationError) {
        let slow = makeHandRequest(cpuOnly: true)
        try work.run(slow, on: VNImageRequestHandler(cgImage: image, options: [:]))
        return slow.results ?? []
      }
    } onCancel: {
      work.stop()
    }
  }

  /// Detects hands/fingertips locally on-device using `VNDetectHumanHandPoseRequest` and converts
  /// landmarks into top-left screen points inside `imageBounds`.
  static func detectHands(
    in image: CGImage, imageBounds: CGRect, landmark: OverlayHandLandmark = .anyTip
  ) async throws -> [HandAnchorDetection] {
    let hands = try await handPoses(in: image)

    let minConfidence: Float = 0.25
    let tipJoints: [(VNHumanHandPoseObservation.JointName, OverlayHandLandmark)] = [
      (.indexTip, .indexTip),
      (.middleTip, .middleTip),
      (.ringTip, .ringTip),
      (.littleTip, .littleTip),
      (.thumbTip, .thumbTip),
    ]

    return hands.compactMap { observation -> HandAnchorDetection? in
      func pointFor(_ joint: VNHumanHandPoseObservation.JointName) -> (CGPoint, Float)? {
        guard let recognized = try? observation.recognizedPoint(joint),
          recognized.confidence >= minConfidence
        else { return nil }
        let pt = visionNormalizedPointToTopLeft(recognized.location, in: imageBounds)
        return (pt, recognized.confidence)
      }

      let chosen: (point: CGPoint, confidence: Float, landmark: OverlayHandLandmark)?
      switch landmark {
      case .indexTip:
        chosen = pointFor(.indexTip).map { ($0.0, $0.1, .indexTip) }
      case .thumbTip:
        chosen = pointFor(.thumbTip).map { ($0.0, $0.1, .thumbTip) }
      case .middleTip:
        chosen = pointFor(.middleTip).map { ($0.0, $0.1, .middleTip) }
      case .ringTip:
        chosen = pointFor(.ringTip).map { ($0.0, $0.1, .ringTip) }
      case .littleTip:
        chosen = pointFor(.littleTip).map { ($0.0, $0.1, .littleTip) }
      case .wrist:
        chosen = pointFor(.wrist).map { ($0.0, $0.1, .wrist) }
      case .palm:
        // The palm lies between the wrist and the knuckles, and has no joint of its own.
        let ends = [pointFor(.middleMCP), pointFor(.wrist)].compactMap { $0 }
        chosen = ends.first.map { first in
          let last = ends[ends.count - 1]
          return (
            CGPoint(x: (first.0.x + last.0.x) / 2, y: (first.0.y + last.0.y) / 2),
            min(first.1, last.1), .palm
          )
        }
      case .anyTip:
        let tips = tipJoints.compactMap { joint, kind -> (CGPoint, Float, OverlayHandLandmark)? in
          guard let hit = pointFor(joint) else { return nil }
          return (hit.0, hit.1, kind)
        }
        if let highest = tips.min(by: { lhs, rhs in
          if abs(lhs.0.y - rhs.0.y) > 2 { return lhs.0.y < rhs.0.y }
          return lhs.1 > rhs.1
        }) {
          chosen = (highest.0, highest.1, .anyTip)
        } else {
          chosen =
            pointFor(.middleMCP).map { ($0.0, $0.1, .palm) }
            ?? pointFor(.wrist).map { ($0.0, $0.1, .wrist) }
        }
      }

      guard let picked = chosen else { return nil }

      let box: CGRect
      if landmark == .palm || landmark == .wrist {
        let allPoints = ((try? observation.recognizedPoints(.all)) ?? [:]).values
          .filter { $0.confidence >= minConfidence }
          .map { visionNormalizedPointToTopLeft($0.location, in: imageBounds) }
        if let first = allPoints.first {
          var minX = first.x
          var maxX = first.x
          var minY = first.y
          var maxY = first.y
          for p in allPoints.dropFirst() {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
          }
          let w = max(44, maxX - minX)
          let h = max(44, maxY - minY)
          box = CGRect(
            x: (minX + maxX) / 2 - w / 2,
            y: (minY + maxY) / 2 - h / 2,
            width: w,
            height: h)
        } else {
          box = CGRect(x: picked.point.x - 22, y: picked.point.y - 22, width: 44, height: 44)
        }
      } else {
        box = CGRect(x: picked.point.x - 14, y: picked.point.y - 14, width: 28, height: 28)
      }

      return HandAnchorDetection(
        point: picked.point,
        bounds: box,
        landmark: picked.landmark,
        confidence: picked.confidence)
    }
  }

  /// Detects faces in `image` using `VNDetectFaceRectanglesRequest` and converts each
  /// bounding box to top-left screen points inside `imageBounds`.
  static func detectFaces(in image: CGImage, imageBounds: CGRect) async throws -> [CGRect] {
    try Task.checkCancellation()
    func makeFaceRequest(cpuOnly: Bool) -> VNDetectFaceRectanglesRequest {
      let req = VNDetectFaceRectanglesRequest()
      if cpuOnly,
        let devices = try? req.supportedComputeStageDevices[.main],
        let cpu = devices.first(where: {
          if case .cpu = $0 { return true }
          return false
        })
      {
        req.setComputeDevice(cpu, for: .main)
      }
      return req
    }
    var request = makeFaceRequest(cpuOnly: false)
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      do {
        try autoreleasepool {
          try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        }
      } catch let error where !(error is CancellationError) {
        try Task.checkCancellation()
        let cpuReq = makeFaceRequest(cpuOnly: true)
        request = cpuReq
        try autoreleasepool {
          try VNImageRequestHandler(cgImage: image, options: [:]).perform([cpuReq])
        }
      }
      try Task.checkCancellation()
    } onCancel: {
      request.cancel()
    }
    return (request.results ?? []).map { observation in
      visionNormalizedToTopLeft(observation.boundingBox, in: imageBounds)
    }
  }

  /// Detects text occurrences matching `query` via `VNRecognizeTextRequest` and converts to top-left screen points.
  static func detectText(
    _ query: String, in image: CGImage, imageBounds: CGRect, occurrence: Int = 0,
    near seen: CGRect? = nil
  ) async throws -> CGRect? {
    try Task.checkCancellation()
    let needle = normalized(query)
    guard !needle.isEmpty, occurrence >= 0 else { return nil }

    func makeTextRequest(level: VNRequestTextRecognitionLevel, cpuOnly: Bool)
      -> VNRecognizeTextRequest
    {
      let req = VNRecognizeTextRequest()
      req.recognitionLevel = level
      req.usesLanguageCorrection = false
      req.minimumTextHeight = 0.004
      if cpuOnly,
        let devices = try? req.supportedComputeStageDevices[.main],
        let cpu = devices.first(where: {
          if case .cpu = $0 { return true }
          return false
        })
      {
        req.setComputeDevice(cpu, for: .main)
      }
      return req
    }

    var request = makeTextRequest(level: .accurate, cpuOnly: false)
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      do {
        try autoreleasepool {
          try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        }
      } catch let error where !(error is CancellationError) {
        try Task.checkCancellation()
        let cpuReq = makeTextRequest(level: .accurate, cpuOnly: true)
        request = cpuReq
        do {
          try autoreleasepool {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([cpuReq])
          }
        } catch let cpuErr where !(cpuErr is CancellationError) {
          try Task.checkCancellation()
          let fastReq = makeTextRequest(level: .fast, cpuOnly: true)
          request = fastReq
          try autoreleasepool {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([fastReq])
          }
        }
      }
      try Task.checkCancellation()
    } onCancel: {
      request.cancel()
    }

    let readings: [Reading] = (request.results ?? []).flatMap { observation -> [Reading] in
      guard let candidate = observation.topCandidates(1).first, candidate.confidence >= 0.35 else {
        return []
      }
      let label = candidate.string
      // The same words twice on one line are two places.
      var boxes: [CGRect] = []
      var rest = label.startIndex..<label.endIndex
      while let range = label.range(
        of: query, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
        range: rest), !range.isEmpty
      {
        if range != label.startIndex..<label.endIndex,
          let tight = try? candidate.boundingBox(for: range)
        {
          boxes.append(tight.boundingBox)
        }
        rest = range.upperBound..<label.endIndex
      }
      if boxes.isEmpty { boxes = [observation.boundingBox] }
      return boxes.map { Reading(text: label, box: visionNormalizedToTopLeft($0, in: imageBounds)) }
    }
    return matchTextAnchor(query: query, in: readings, occurrence: occurrence, near: seen)
  }

  // MARK: - May Saga look into this window?

  private enum Inside {
    case open(AXUIElement)
    /// A private window, or an app Saga must leave alone.
    case offLimits
    /// Not allowed to ask, or the app doesn't tell.
    case silent
  }

  /// What the last look for private signs came to.
  @MainActor private static var looked:
    (windows: [AXUIElement], titles: [String], open: Bool, at: ContinuousClock.Instant)?

  /// The window of `app` that has the focus, when nothing forbids looking into it. Every search
  /// through a window in this file starts here, so none of them can forget the private ones, and so
  /// does the name of the website that goes along with a request.
  @MainActor
  private static func inside(
    _ app: NSRunningApplication, patience: Float, again: Bool = false
  ) -> Inside {
    let excluded = Preferences.shared.excludedBundleIDs
    let id = app.bundleIdentifier ?? ""
    guard !Sharing.secureTyping, !Sharing.protectedApp(id),
      !PrivacyFilter.isExcludedBundle(id, customExcluded: excluded)
    else { return .offLimits }
    guard AXIsProcessTrusted() else { return .silent }
    // An app that is too slow to answer could be hiding a private window.
    struct Slow: Error {}
    func ask(_ element: AXUIElement, _ name: String) throws -> CFTypeRef? {
      var answer: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, name as CFString, &answer) != .cannotComplete
      else { throw Slow() }
      return answer
    }
    func part(_ element: AXUIElement, _ name: String) throws -> AXUIElement? {
      try ask(element, name).flatMap {
        CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil
      }
    }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, patience)
    do {
      guard let window = try part(root, kAXFocusedWindowAttribute) else { return .silent }
      var windows = [window]
      // A dialog has its own name, and says nothing about the private window it belongs to.
      if let main = try part(root, kAXMainWindowAttribute), !CFEqual(main, window) {
        windows.append(main)
      }
      let titles = try windows.map {
        AXUIElementSetMessagingTimeout($0, patience)
        return try ask($0, kAXTitleAttribute) as? String ?? ""
      }
      if let field = try part(root, kAXFocusedUIElementAttribute),
        try ask(field, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
      {
        return .offLimits
      }
      let open: Bool
      // The sign of a private window can be anywhere in the toolbar, and going through that takes a
      // moment. A drawing about several buttons does it once.
      if !again, let looked, looked.titles == titles,
        looked.windows.elementsEqual(windows, by: CFEqual),
        .now - looked.at < .seconds(1)
      {
        open = looked.open
      } else {
        open = zip(windows, titles).allSatisfy {
          PrivacyFilter.shouldCaptureForeground(
            app: app, window: $0, windowTitle: $1, excludedBundleIDs: excluded, forTask: true,
            whenSlow: false)
        }
        looked = (windows, titles, open, .now)
      }
      AXUIElementSetMessagingTimeout(window, patience)
      return open ? .open(window) : .offLimits
    } catch {
      return .silent
    }
  }

  /// Whether Saga may look into `window` of `app`. Only the window that has the focus can be. Always
  /// looks again: the private sign of a window that just opened can come a moment later.
  @MainActor
  static func mayLook(into window: AXUIElement, of app: NSRunningApplication) -> Bool {
    guard case .open(let front) = inside(app, patience: 0.25, again: true) else { return false }
    return CFEqual(front, window)
  }

  // MARK: - Accessibility (AX) Control Rect Fallback

  /// Searches the focused window of `app` for a matching control, and gives its place. Nil for a
  /// private window and an app Saga leaves alone, without reading what is in there. Without an app
  /// there is nothing to search: that is what a caller says when it was refused.
  @MainActor
  static func findAXControlRect(
    app: NSRunningApplication?, label: String?, role: String?, identifier: String?
  ) -> CGRect? {
    guard let app, !app.isTerminated, app != .current,
      case .open(let window) = inside(app, patience: 0.25)
    else { return nil }

    let wantLabel = label.map(normalized)
    let wantRole = role?.trimmingCharacters(in: .whitespacesAndNewlines)
    let wantID = identifier?.trimmingCharacters(in: .whitespacesAndNewlines)

    var queue: [(element: AXUIElement, depth: Int)] = [(window, 0)]
    var cursor = 0
    let maxNodes = 250
    let maxDepth = 8

    while cursor < queue.count, cursor < maxNodes {
      let current = queue[cursor]
      cursor += 1

      let el = current.element
      if (axValueOf(el, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole {
        continue
      }

      if matchesAXControl(el, wantLabel: wantLabel, wantRole: wantRole, wantID: wantID),
        let box = rect(el)
      {
        return box
      }

      guard current.depth < maxDepth else { continue }
      if let children = axValueOf(el, kAXChildrenAttribute) as? [AXUIElement] {
        for childEl in children {
          if queue.count >= maxNodes { break }
          queue.append((childEl, current.depth + 1))
        }
      }
    }
    return nil
  }

  // MARK: - What else can be chosen there

  /// How far around a target a note usually lands.
  private static let nearby = CGSize(width: 420, height: 300)

  /// The buttons, choices, fields and short labels around `targets`, so that a note about one of
  /// them doesn't cover the next. Only where they are, never what they say. A web page often keeps
  /// its buttons to itself, so the short words in `picture` count as well.
  @MainActor
  static func options(
    around targets: [CGRect], in app: NSRunningApplication?, picture: Frame?, on screen: CGRect
  ) async -> [CGRect] {
    // A whole window has nothing next to it.
    let near = targets.filter {
      !$0.isNull && $0.width * $0.height < screen.width * screen.height * 0.2
    }.map { $0.insetBy(dx: -nearby.width, dy: -nearby.height).intersection(screen) }
      .filter { !$0.isNull }
    guard !near.isEmpty else { return [] }
    // Not to be looked at now, and then an older picture of it isn't either.
    guard let told = options(near: near, in: app) else { return [] }
    guard let picture, canRunVision(on: picture) else { return told }
    let words = (try? await labels(in: picture.pixels, imageBounds: picture.bounds)) ?? []
    return told
      + words.filter { word in
        near.contains(where: word.intersects) && !told.contains { OverlaySeats.covers($0, word) }
      }.prefix(40)
  }

  /// Where short pieces of text are. The Mac finds them without reading them.
  static func labels(in image: CGImage, imageBounds: CGRect) async throws -> [CGRect] {
    let work = VisionWork()
    return try await withTaskCancellationHandler {
      let request = VNDetectTextRectanglesRequest()
      try work.run(request, on: VNImageRequestHandler(cgImage: image, options: [:]))
      return (request.results ?? []).map { visionNormalizedToTopLeft($0.boundingBox, in: imageBounds) }
        .filter { isOption(kAXStaticTextRole, $0) }
    } onCancel: {
      work.stop()
    }
  }

  /// Nil when the app or its window is private, empty when it just doesn't tell.
  @MainActor
  private static func options(near: [CGRect], in app: NSRunningApplication?) -> [CGRect]? {
    guard let app, !app.isTerminated, app != .current else { return [] }
    // A slow app must not hold up the drawing.
    let end = ContinuousClock.now + .milliseconds(120)
    let window: AXUIElement
    switch inside(app, patience: 0.05) {
    case .open(let found): window = found
    case .offLimits: return nil
    case .silent: return []
    }
    return options(near: near, from: window, limit: 600) { element in
      guard ContinuousClock.now < end else { return nil }
      AXUIElementSetMessagingTimeout(element, 0.05)
      return Listed(element)
    }
  }

  /// One thing in a window, as the app describes it.
  struct Listed<Element> {
    let role: String
    let box: CGRect?
    let children: [Element]
  }

  /// Walks down only where something can be near. `read` gives nil when it is time to stop.
  static func options<Element>(
    near: [CGRect], from top: Element, limit: Int, read: (Element) -> Listed<Element>?
  ) -> [CGRect] {
    var found: [CGRect] = []
    var queue: [(element: Element, seen: CGRect)] = [(top, .infinite)]
    var cursor = 0
    while cursor < queue.count, cursor < limit, found.count < 60,
      let item = read(queue[cursor].element)
    {
      var seen = queue[cursor].seen
      cursor += 1
      if let box = item.box, box.width > 1, box.height > 1 {
        guard near.contains(where: box.intersects) else { continue }
        if isOption(item.role, box) {
          // Scrolled out of its list, it is not on the screen.
          let part = box.intersection(seen)
          if part.width * part.height > box.width * box.height * 0.5 { found.append(part) }
          // An open menu hangs under its button.
          guard item.role == kAXPopUpButtonRole || item.role == kAXMenuButtonRole else { continue }
        } else if item.role == kAXScrollAreaRole || item.role == kAXWindowRole {
          seen = seen.intersection(box)
        }
      }
      queue += item.children.prefix(200).map { ($0, seen) }
    }
    return found
  }

  private static func isOption(_ role: String, _ box: CGRect) -> Bool {
    switch role {
    case kAXButtonRole, kAXRadioButtonRole, kAXCheckBoxRole, kAXPopUpButtonRole, kAXMenuButtonRole,
      kAXMenuItemRole, kAXComboBoxRole, kAXTextFieldRole, kAXSliderRole, kAXIncrementorRole,
      kAXDisclosureTriangleRole, kAXColorWellRole, "AXSwitch", "AXTab", "AXLink":
      return box.width < 700 && box.height < 240
    // The name beside or under a choice. A line of running text is longer.
    case kAXStaticTextRole: return box.width < 200 && box.height < 32
    default: return false
    }
  }

  private static func matchesAXControl(
    _ element: AXUIElement, wantLabel: String?, wantRole: String?, wantID: String?
  ) -> Bool {
    guard wantLabel != nil || wantRole != nil || wantID != nil else { return false }
    if let wantRole, !wantRole.isEmpty {
      let actualRole = axValueOf(element, kAXRoleAttribute) as? String ?? ""
      if actualRole.caseInsensitiveCompare(wantRole) != .orderedSame { return false }
    }
    if let wantID, !wantID.isEmpty {
      let actualID = axValueOf(element, kAXIdentifierAttribute) as? String ?? ""
      if actualID != wantID { return false }
    }
    if let wantLabel, !wantLabel.isEmpty {
      let candidates: [String] = [
        axValueOf(element, kAXTitleAttribute) as? String,
        axValueOf(element, kAXDescriptionAttribute) as? String,
        axValueOf(element, kAXHelpAttribute) as? String,
        axValueOf(element, kAXValueAttribute) as? String,
      ].compactMap { $0 }
      let matched = candidates.contains { normalized($0).contains(wantLabel) }
      if !matched { return false }
    }
    return true
  }

  // MARK: - Unified Anchor Resolution

  /// Synchronous anchor resolution (screen, window, injected face/text, AX control, and fallback rects).
  @MainActor
  static func resolveSync(_ anchor: OverlayAnchor, in context: AnchorResolutionContext)
    -> ResolvedAnchor?
  {
    switch anchor {
    case let .screen(rect, point, placement):
      if let rect {
        let r = resolveOverlayRect(rect, in: context.picture ?? context.screenFrame)
        return ResolvedAnchor(
          rect: r, point: CGPoint(x: r.midX, y: r.midY), source: .screen, windowID: nil,
          placement: placement)
      }
      if let point {
        let pt = resolveOverlayPoint(point, in: context.picture ?? context.screenFrame)
        return ResolvedAnchor(
          rect: CGRect(x: pt.x - 1, y: pt.y - 1, width: 2, height: 2), point: pt, source: .screen,
          windowID: nil, placement: placement)
      }
      return ResolvedAnchor(
        rect: context.screenFrame,
        point: CGPoint(x: context.screenFrame.midX, y: context.screenFrame.midY),
        source: .screen, windowID: nil, placement: placement ?? .topRight)

    case let .window(windowId, rect, point, placement):
      let resolvedID = windowId.map { CGWindowID($0) } ?? context.targetWindowID
      let winBounds: CGRect
      if let resolvedID {
        if let lookup = context.windowLookup, let state = lookup(resolvedID), state.isOnScreen {
          winBounds = state.bounds
        } else if let known = context.targetWindowBounds, resolvedID == context.targetWindowID {
          winBounds = known
        } else if let live = windowBounds(for: resolvedID) {
          winBounds = live
        } else {
          winBounds = context.targetWindowBounds ?? context.screenFrame
        }
      } else if let known = context.targetWindowBounds {
        winBounds = known
      } else {
        winBounds = context.screenFrame
      }
      if let rect {
        let r = resolveOverlayRect(rect, in: winBounds)
        return ResolvedAnchor(
          rect: r, point: CGPoint(x: r.midX, y: r.midY), source: .window, windowID: resolvedID,
          placement: placement)
      }
      if let point {
        let pt = resolveOverlayPoint(point, in: winBounds)
        return ResolvedAnchor(
          rect: CGRect(x: pt.x - 1, y: pt.y - 1, width: 2, height: 2), point: pt, source: .window,
          windowID: resolvedID, placement: placement)
      }
      return ResolvedAnchor(
        rect: winBounds, point: CGPoint(x: winBounds.midX, y: winBounds.midY), source: .window,
        windowID: resolvedID, placement: placement ?? .topRight)

    case let .face(speakerIndex, fallbackRect, placement):
      if let faces = context.injectedFaces,
        let face = selectFace(from: faces, speakerIndex: speakerIndex)
      {
        return ResolvedAnchor(
          rect: face, point: CGPoint(x: face.midX, y: face.midY), source: .face,
          windowID: context.targetWindowID, placement: placement ?? .bottom)
      }
      if let fallbackRect {
        let container = context.pictured
        let r = resolveOverlayRect(fallbackRect, in: container)
        return ResolvedAnchor(
          rect: r, point: CGPoint(x: r.midX, y: r.midY), source: .face,
          windowID: context.targetWindowID, placement: placement ?? .bottom)
      }
      return nil

    case let .hand(_, handIndex, fallbackRect, placement):
      if let hands = context.injectedHands,
        let hand = selectHand(from: hands, handIndex: handIndex)
      {
        return ResolvedAnchor(
          rect: hand.bounds, point: hand.point, source: .hand,
          windowID: context.targetWindowID, placement: placement ?? .top)
      }
      if let fallbackRect {
        let container = context.pictured
        let r = resolveOverlayRect(fallbackRect, in: container)
        return ResolvedAnchor(
          rect: r, point: CGPoint(x: r.midX, y: r.midY), source: .hand,
          windowID: context.targetWindowID, placement: placement ?? .top)
      }
      return nil

    case let .text(query, occurrence, fallbackRect, placement):
      if let readings = context.injectedReadings,
        let box = matchTextAnchor(
          query: query, in: readings, occurrence: occurrence ?? 0,
          near: fallbackRect.map { resolveOverlayRect($0, in: context.pictured) })
      {
        return ResolvedAnchor(
          rect: box, point: CGPoint(x: box.midX, y: box.midY), source: .text,
          windowID: context.targetWindowID, placement: placement)
      }
      if let fallbackRect {
        let container = context.pictured
        let r = resolveOverlayRect(fallbackRect, in: container)
        return ResolvedAnchor(
          rect: r, point: CGPoint(x: r.midX, y: r.midY), source: .text,
          windowID: context.targetWindowID, placement: placement)
      }
      return nil

    case let .control(label, role, identifier, fallbackRect, placement):
      if let axBox = findAXControlRect(
        app: context.app, label: label, role: role, identifier: identifier)
      {
        return ResolvedAnchor(
          rect: axBox, point: CGPoint(x: axBox.midX, y: axBox.midY), source: .control,
          windowID: context.targetWindowID, placement: placement)
      }
      if let fallbackRect {
        let container = context.pictured
        let r = resolveOverlayRect(fallbackRect, in: container)
        return ResolvedAnchor(
          rect: r, point: CGPoint(x: r.midX, y: r.midY), source: .control,
          windowID: context.targetWindowID, placement: placement)
      }
      return nil
    }
  }

  @MainActor
  private static func canRunVision(on frame: Frame?) -> Bool {
    guard let frame, !frame.protectedBackground, !frame.isPrivateOrExcluded,
      !Sharing.secureTyping
    else { return false }
    if let bundleID = frame.bundleID, !bundleID.isEmpty {
      guard !Sharing.protectedApp(bundleID),
        !PrivacyFilter.isExcludedBundle(
          bundleID, customExcluded: Preferences.shared.excludedBundleIDs)
      else { return false }
    }
    return true
  }

  /// Asynchronous anchor resolution that also runs Apple Vision face/hand/text requests on `context.frame`.
  @MainActor
  static func resolve(_ anchor: OverlayAnchor, in context: AnchorResolutionContext) async
    -> ResolvedAnchor?
  {
    switch anchor {
    case let .face(speakerIndex, fallbackRect, placement):
      if let faces = context.injectedFaces,
        let face = selectFace(from: faces, speakerIndex: speakerIndex)
      {
        return ResolvedAnchor(
          rect: face, point: CGPoint(x: face.midX, y: face.midY), source: .face,
          windowID: context.targetWindowID, placement: placement ?? .bottom)
      }
      if let frame = context.frame, canRunVision(on: frame) {
        let detected = (try? await detectFaces(in: frame.pixels, imageBounds: frame.bounds)) ?? []
        if let face = selectFace(from: detected, speakerIndex: speakerIndex) {
          return ResolvedAnchor(
            rect: face, point: CGPoint(x: face.midX, y: face.midY), source: .face,
            windowID: context.targetWindowID, placement: placement ?? .bottom)
        }
      }
      if let fallbackRect {
        let container = context.pictured
        let r = resolveOverlayRect(fallbackRect, in: container)
        return ResolvedAnchor(
          rect: r, point: CGPoint(x: r.midX, y: r.midY), source: .face,
          windowID: context.targetWindowID, placement: placement ?? .bottom)
      }
      return nil

    case let .hand(landmark, handIndex, fallbackRect, placement):
      if let hands = context.injectedHands,
        let hand = selectHand(from: hands, handIndex: handIndex)
      {
        return ResolvedAnchor(
          rect: hand.bounds, point: hand.point, source: .hand,
          windowID: context.targetWindowID, placement: placement ?? .top)
      }
      if let frame = context.frame, canRunVision(on: frame) {
        let detected =
          (try? await detectHands(in: frame.pixels, imageBounds: frame.bounds, landmark: landmark))
          ?? []
        if let hand = selectHand(from: detected, handIndex: handIndex) {
          return ResolvedAnchor(
            rect: hand.bounds, point: hand.point, source: .hand,
            windowID: context.targetWindowID, placement: placement ?? .top)
        }
      }
      if let fallbackRect {
        let container = context.pictured
        let r = resolveOverlayRect(fallbackRect, in: container)
        return ResolvedAnchor(
          rect: r, point: CGPoint(x: r.midX, y: r.midY), source: .hand,
          windowID: context.targetWindowID, placement: placement ?? .top)
      }
      return nil

    case let .text(query, occurrence, fallbackRect, placement):
      if let readings = context.injectedReadings,
        let box = matchTextAnchor(
          query: query, in: readings, occurrence: occurrence ?? 0,
          near: fallbackRect.map { resolveOverlayRect($0, in: context.pictured) })
      {
        return ResolvedAnchor(
          rect: box, point: CGPoint(x: box.midX, y: box.midY), source: .text,
          windowID: context.targetWindowID, placement: placement)
      }
      if let frame = context.frame, canRunVision(on: frame) {
        if let box = try? await detectText(
          query, in: frame.pixels, imageBounds: frame.bounds, occurrence: occurrence ?? 0,
          near: fallbackRect.map { resolveOverlayRect($0, in: context.pictured) })
        {
          return ResolvedAnchor(
            rect: box, point: CGPoint(x: box.midX, y: box.midY), source: .text,
            windowID: context.targetWindowID, placement: placement)
        }
      }
      if let fallbackRect {
        let container = context.pictured
        let r = resolveOverlayRect(fallbackRect, in: container)
        return ResolvedAnchor(
          rect: r, point: CGPoint(x: r.midX, y: r.midY), source: .text,
          windowID: context.targetWindowID, placement: placement)
      }
      return nil

    default:
      return resolveSync(anchor, in: context)
    }
  }
}

/// Runs Vision requests that can be stopped from another thread, also between two of them.
final class VisionWork: @unchecked Sendable {
  private let lock = NSLock()
  private var request: VNRequest?
  private var stopped = false

  func run(_ request: VNRequest, on handler: VNImageRequestHandler) throws {
    let go = lock.withLock { () -> Bool in
      self.request = request
      return !stopped
    }
    guard go else { throw CancellationError() }
    defer { lock.withLock { self.request = nil } }
    do { try autoreleasepool { try handler.perform([request]) } } catch {
      throw lock.withLock { stopped } ? CancellationError() : error
    }
    if lock.withLock({ stopped }) { throw CancellationError() }
  }

  func stop() {
    let running = lock.withLock { () -> VNRequest? in
      stopped = true
      return request
    }
    running?.cancel()
  }
}

extension VisionAnchors.Listed where Element == AXUIElement {
  /// Asks for everything at once: one question to the app instead of four.
  init(_ element: AXUIElement) {
    let keys = [kAXRoleAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute]
    var values: CFArray?
    AXUIElementCopyMultipleAttributeValues(element, keys as CFArray, [], &values)
    let list = values as? [AnyObject] ?? []
    func value(_ index: Int) -> AnyObject? { index < list.count ? list[index] : nil }
    role = value(0) as? String ?? ""
    var origin = CGPoint.zero
    var size = CGSize.zero
    func read<T>(_ index: Int, _ type: AXValueType, into result: inout T) -> Bool {
      guard let item = value(index), CFGetTypeID(item) == AXValueGetTypeID() else { return false }
      return AXValueGetValue(item as! AXValue, type, &result)
    }
    box =
      read(1, .cgPoint, into: &origin) && read(2, .cgSize, into: &size)
      ? CGRect(origin: origin, size: size) : nil
    children = value(3) as? [AXUIElement] ?? []
  }
}

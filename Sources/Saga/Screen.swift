import AppKit
import Carbon
import CoreML
import ScreenCaptureKit
import Vision
import os

private let eyesLog = Logger(subsystem: "com.realaman90.saga", category: "eyes")

// Sticky process-wide fallback when Apple Silicon E5RT/ANE Vision compilation
// or execution fails (e.g. E5RT Code 11 / Code 13 on macOS 27). Never bypasses
// Vision OCR; steps down to CPU device, prior revision, or fast OCR (which does
// not invoke E5RT) while keeping full privacy scanning active on every frame.
private final class VisionFallback: @unchecked Sendable {
  static let shared = VisionFallback()
  private let lock = NSLock()
  private var cpuOnly = false
  private var useFast = false
  private var overrideRevision: Int?

  func state() -> (cpuOnly: Bool, useFast: Bool, revision: Int?) {
    lock.lock()
    defer { lock.unlock() }
    return (cpuOnly, useFast, overrideRevision)
  }

  func set(cpuOnly: Bool? = nil, useFast: Bool? = nil, revision: Int? = nil) {
    lock.lock()
    if let cpuOnly { self.cpuOnly = cpuOnly }
    if let useFast { self.useFast = useFast }
    if let revision { self.overrideRevision = revision }
    lock.unlock()
  }
}

enum Stop: String, Error {
  case browser, coveredTarget, unverifiedTool, needsDisplay, windowNotReady
  case keyUnavailable, rateLimit, network, invalidModel, incompatible, blind, notConfigured
  case sensitive, unreadable, screenTimeout, timeout, model, sheet, sheetOpen
  case manual, screen, control, focus, uncertain, cancelled, unsupported, changed
  case providerRejected = "provider-rejected"
  case providerIncomplete = "provider-incomplete"
  case providerRefused = "provider-refused"
  case providerEnvelope = "provider-envelope"
  case providerJSON = "provider-json"
  case invalidJSON = "invalid-json"
  case invalidInstruction = "invalid-instruction"
  case blocked = "blocked-action"
  case noTarget = "missing-target"
  case pageControls = "page-controls"
  case incompleteControls = "incomplete-controls"
  case drawingControl = "drawing-control"
  case drawingTools = "drawing-tools"
  case editUnverified = "edit-unverified"
  case scrollArea = "scroll-area"
  case scrollAmbiguous = "scroll-ambiguous"
  case scrollLimit = "scroll-limit"
  case scrollUnverified = "scroll-unverified"
  case scrollRequest = "scroll-request"
  case bridge, unconfirmed
  case noProgress = "no-progress"
  case zoomControl = "zoom-control"
  case zoomUnverified = "zoom-unverified"
  case diagramTarget = "diagram-target"
  case diagramSave = "diagram-save"
  case alreadySet = "already-set"
  case fullScreenWindow = "full-screen-window"
  case leftFullScreen = "left-full-screen"
  case noRecentWindow = "no-recent-window"
  case noMinimizedWindow = "no-minimized-window"
  case multipleMinimized = "multiple-minimized"
  case windowDialog = "window-dialog"
  case restoreFocus = "restore-focus"
  case restoreFullScreen = "restore-full-screen"
  case windowInstruction = "window-instruction"
  case windowScope = "window-scope"
  case unsafeRequest = "unsafe-request"
  case unsafeResponse = "unsafe-response"
  case inputUnavailable = "input-unavailable"
  case appTarget = "app-target"
  case appUnavailable = "app-unavailable"
  case appAmbiguous = "app-ambiguous"
  case windowRequest = "window-request"
  case siteName = "site-name"
  case siteUnverified = "site-unverified"
  case privateWindow = "private-window"
  case privateAddress = "private-address"
  case privateUnverified = "private-unverified"
  case appRoute = "app-route"
  case paymentRequired = "payment-required"

  // Only the policy's fixed result codes can cross this boundary.
  static func policy(_ status: String?) -> Stop {
    switch status {
    case "needs-display": return .needsDisplay
    case "app-target": return .appTarget
    case "window-request": return .windowRequest
    case "window-instruction": return .windowInstruction
    case "window-scope": return .windowScope
    case "unsafe-request": return .unsafeRequest
    case "unsafe-response": return .unsafeResponse
    case "site-name": return .siteName
    case "site-unverified": return .siteUnverified
    case "private-window": return .privateWindow
    case "private-unverified": return .privateUnverified
    case "app-route": return .appRoute
    case "blocked": return .blocked
    case "missing-target": return .noTarget
    case "scroll-area": return .scrollArea
    case "scroll-request": return .scrollRequest
    case "scroll-unverified": return .scrollUnverified
    case "invalid-json": return .invalidJSON
    case "invalid-instruction": return .invalidInstruction
    case "unconfirmed": return .unconfirmed
    case "no-progress": return .noProgress
    case "zoom-control": return .zoomControl
    case "zoom-unverified": return .zoomUnverified
    case "diagram-target": return .diagramTarget
    case "diagram-save": return .diagramSave
    case "input-unavailable": return .inputUnavailable
    case "stale": return .changed
    case "no-key": return .keyUnavailable
    case "cancelled": return .cancelled
    default: return .bridge
    }
  }
  static func reason(for error: Error, phase: String, steps: Int) -> Stop {
    if error is CancellationError { return .cancelled }
    let status = error as? Stop ?? .uncertain
    guard case .uncertain = status else { return status }
    if phase == "privacy" || phase == "isolating" { return .unreadable }
    if steps == 0 && (phase == "planning" || phase == "reasoning") { return .bridge }
    return .uncertain
  }
  // Only a confirmed arrival can justify reporting progress. Do not echo
  // a page title, a search term or unchecked model output after losing focus.
  func explanation(after navigation: [String]) -> String {
    if navigation.last == "screenshot" {
      return translated("I verified a new diagram PNG on your Desktop.") + " " + explanation
    }
    if let last = navigation.last, let direction = ZoomDirection(rawValue: last) {
      return translated(direction == .zoomOut ? "I zoomed out." : "I zoomed in.") + " " + explanation
    }
    guard navigation.last == "homepage" else { return explanation }
    switch self {
    case .changed, .focus:
      return translated("I opened the site. It kept changing, so I stopped there. Ask me again and I’ll go on.")
    case .unsupported, .noTarget, .blocked:
      return translated("I opened the site. I couldn’t use the control needed for the next step.")
    case .screenTimeout:
      return translated("I opened the site. The screen check timed out, so I stopped before sharing that view.")
    case .uncertain, .unconfirmed:
      return translated("I opened the site. I’m not sure the next step worked. Have a look.")
    default: return explanation
    }
  }
  /// What the task model hears when it gets another look. Always English, and only for the stops
  /// that `TandemActions.isRecoverable` lets it recover from.
  var note: String {
    switch self {
    case .changed: return "The page changed before this step. Look at it again and go on."
    case .focus:
      return "Another window is in front now. Look at it, or bring the right app back, and go on."
    case .siteName:
      return "That address is not one the person named. Use the page that is open, or ask with stop."
    case .siteUnverified:
      return "The browser was asked to open the page, but it cannot be seen there yet. It may still be loading."
    case .uncertain, .unconfirmed:
      return "It is not clear if this step worked. Look at the screen before you do it again."
    case .noTarget: return "I couldn’t locate a unique visible target."
    case .inputUnavailable:
      return "I couldn’t verify that control or shortcut in the active window. I stopped before using it."
    case .coveredTarget: return "A window covers the target. Move it aside and try again."
    case .editUnverified:
      return "I tried the edit once but couldn’t verify the change. Check the drawing before trying again."
    case .scrollUnverified:
      return "I tried scrolling, but couldn’t verify movement in that pane. It may be at the edge."
    case .scrollLimit: return "That pane is already at the end in that direction."
    case .scrollArea: return "I couldn’t find that scrollable area in the front window."
    case .scrollAmbiguous: return "I found several panes. Tell me which one to scroll."
    case .alreadySet: return "That’s already in the requested state."
    case .incompleteControls: return "I couldn’t finish checking the controls in this window."
    case .pageControls: return "I couldn’t identify one active browser page to inspect."
    case .drawingControl:
      return "I found the drawing but couldn’t verify a clear command. The drawing may still be there."
    case .drawingTools:
      return "This page has no drawing tools Saga knows. Look at it with observe, then draw with dragAt and choose its tools with clickAt."
    case .unverifiedTool:
      return "I found the drawing tools, but couldn’t verify the selected control. I stopped before pressing it."
    default: return ""
    }
  }
  var explanation: String {
    switch self {
    case .appTarget:
      return translated("I couldn’t match the app name to your request. Please say or type its full name.")
    case .appUnavailable:
      return translated(
        "I couldn’t find that Mac app. Check its name, or say “open the website” for a web app.")
    case .appAmbiguous:
      return translated(
        "More than one app matches. Bring the one you want to the front and refer to this window.")
    case .appRoute:
      return translated(
        "I found a matching Mac app, but the model chose a different destination. I stopped before opening it.")
    case .windowRequest:
      return translated(
        "I couldn’t match the proposed step to one window. Try a single action with the app’s full name.")
    case .siteName:
      return translated("I’m not sure which website you mean. Say its address, like “chess.com”.")
    case .privateWindow:
      return translated(
        "I couldn’t verify a new private browser window. Check the browser’s private mode indicator.")
    case .privateAddress:
      return translated(
        "I verified the private window, but couldn’t confirm its address field. I stopped before pressing Return.")
    case .privateUnverified:
      return translated("I opened a private window but couldn’t verify that the requested site loaded there.")
    case .siteUnverified:
      return translated("I asked your browser to open the website, but I can’t see it there. Have a look.")
    case .alreadySet: return translated("That’s already in the requested state.")
    case .fullScreenWindow: return translated("I couldn’t verify the window’s full-screen state.")
    case .leftFullScreen:
      return translated(
        "I verified that the window left full screen. I couldn’t confirm minimization, so I stopped.")
    case .noRecentWindow:
      return translated("I don’t have a recent minimized window to bring back. Please name the app.")
    case .noMinimizedWindow:
      return translated("I couldn’t find a minimized window for that app.")
    case .multipleMinimized:
      return translated("That app has several minimized windows. I couldn’t tell which one to bring back.")
    case .windowDialog:
      return translated(
        "I couldn’t verify that the window was free of dialogs. Check the app before trying again.")
    case .restoreFocus:
      return translated("The window left the Dock, but I couldn’t verify it at the front.")
    case .restoreFullScreen:
      return translated("I brought the window back, but I couldn’t verify full screen.")
    case .windowInstruction:
      return translated("The model added an extra action to the window request. I stopped before changing it.")
    case .windowScope:
      return translated("I need one window and one clear action. Try naming the app and what you want done.")
    case .unsafeRequest:
      return translated(
        "That sounds like it has a password, a key or a card number in it, so I kept it on this Mac. Say it again without it.")
    case .unsafeResponse:
      return translated(
        "The answer had something like a password or a key in it, so I left it out.")
    case .inputUnavailable:
      return translated(
        "I couldn’t verify that control or shortcut in the active window. I stopped before using it.")
    case .needsDisplay:
      return translated("This step needs a screen image. Review display sharing in Saga Settings.")
    case .coveredTarget: return translated("A window covers the target. Move it aside and try again.")
    case .unverifiedTool:
      return translated(
        "I found the drawing tools, but couldn’t verify the selected control. I stopped before pressing it.")
    case .browser: return translated("I couldn’t match that browser on this Mac. Try its full name.")
    case .notConfigured: return translated("Choose a provider and model in Saga Settings, then save your key.")
    case .keyUnavailable: return translated("Check the key and account permissions in Saga Settings.")
    case .paymentRequired:
      return translated("Your provider declined the request (402). Check account credits and the key’s spending limit.")
    case .rateLimit: return translated("Your provider rate-limited the request (429). Wait before trying again.")
    case .network: return translated("I couldn’t reach your provider. Check the connection and try again.")
    case .invalidModel: return translated("Check the model ID and your access to it in Saga Settings.")
    case .incompatible:
      return translated(
        "This model couldn’t accept the view. Choose a vision model or turn off display sharing.")
    case .blind:
      return translated(
        "This model can’t look at pictures. From now on I work without them, so ask me again.")
    case .sheet: return translated("I couldn’t verify the new spreadsheet.")
    case .sheetOpen: return translated("The new workbook is saved. Check the spreadsheet app for a prompt.")
    case .sensitive:
      return PrivacyFilter.couldNotTell ? PrivacyFilter.notToldYet : PrivacyFilter.privateInFront
    case .unreadable:
      return ReaderPreparation.full
        ? ReaderPreparation.fullMessage
        : translated("I couldn’t check that window image. If this keeps happening, reopen Saga.")
    case .screenTimeout:
      return translated("The screen check took too long. I stopped without sharing that view.")
    case .timeout: return translated("The model took too long. Try again.")
    case .providerRejected: return translated("The provider rejected the request. Check the model and account.")
    case .providerIncomplete: return translated("The provider stopped before finishing its response.")
    case .providerRefused: return translated("The model declined this request.")
    case .providerEnvelope:
      return translated("I couldn’t identify a single text response from the provider. I stopped.")
    case .providerJSON: return translated("The provider returned an unreadable JSON response.")
    case .invalidJSON: return translated("The model’s next step wasn’t valid JSON. I stopped before using it.")
    case .invalidInstruction: return translated("The model’s response didn’t specify one valid next step.")
    case .blocked:
      return translated(
        "I wasn’t sure the next step was what you asked for, so I stopped before it. Tell me a bit more exactly.")
    case .bridge: return translated("Saga couldn’t validate the next step locally. Reopen Saga and try again.")
    case .unconfirmed:
      return translated("I did what I could, but I can’t tell if it worked. Have a look.")
    case .zoomControl: return translated("I couldn’t identify one available zoom control in this view.")
    case .zoomUnverified:
      return translated(
        "I tried zooming once but couldn’t verify the new scale. Check the view before trying again.")
    case .diagramTarget:
      return translated("I couldn’t isolate one visible diagram. Bring it into view with some space around it.")
    case .diagramSave: return translated("I couldn’t verify a new PNG on your Desktop. Check Desktop access.")
    case .noProgress:
      return translated("I stopped because the last steps kept repeating without making progress.")
    case .model: return translated("The model didn’t return a usable next step. Try again.")
    case .manual: return translated("I left this click to you.")
    case .screen: return translated("I couldn’t read that window. Bring it to the front and try again.")
    case .control: return translated("macOS couldn’t deliver the input. Quit and reopen this copy of Saga.")
    case .windowNotReady:
      return translated("The app opened, but its window wasn’t ready. Give it a moment, then try again.")
    case .focus:
      return translated("Another window came to the front, so I stopped there. Ask me again and I’ll go on.")
    case .noTarget: return translated("I couldn’t locate a unique visible target.")
    case .pageControls: return translated("I couldn’t identify one active browser page to inspect.")
    case .incompleteControls: return translated("I couldn’t finish checking the controls in this window.")
    case .drawingTools:
      return translated(
        "I couldn’t see the drawing toolbar. Bring the canvas to the front and close any open menus.")
    case .drawingControl:
      return translated(
        "I found the drawing but couldn’t verify a clear command. The drawing may still be there.")
    case .editUnverified:
      return translated(
        "I tried the edit once but couldn’t verify the change. Check the drawing before trying again.")
    case .scrollArea: return translated("I couldn’t find that scrollable area in the front window.")
    case .scrollAmbiguous: return translated("I found several panes. Tell me which one to scroll.")
    case .scrollLimit: return translated("That pane is already at the end in that direction.")
    case .scrollRequest: return translated("I couldn’t match the proposed action to your scroll request.")
    case .scrollUnverified:
      return translated("I tried scrolling, but couldn’t verify movement in that pane. It may be at the edge.")
    case .uncertain: return translated("I’m not sure the last step worked. Have a look.")
    case .cancelled: return translated("Stopped.")
    case .unsupported: return translated("I couldn’t safely carry out that desktop request.")
    case .changed:
      return translated("The screen kept changing, so I stopped there. Ask me again and I’ll go on.")
    }
  }
}

struct Reading {
  let text: String
  let box: CGRect
}

struct Frame {
  // All screen geometry uses Quartz points, with the origin at the top left.
  let pixels: CGImage
  let bounds: CGRect
  let display: CGDirectDisplayID
  let protectedBackground: Bool
  let windowID: CGWindowID
  let bundleID: String?
  let windowTitle: String?
  let isPrivateOrExcluded: Bool

  init(
    pixels: CGImage,
    bounds: CGRect,
    display: CGDirectDisplayID,
    protectedBackground: Bool,
    windowID: CGWindowID = kCGNullWindowID,
    bundleID: String? = nil,
    windowTitle: String? = nil,
    isPrivateOrExcluded: Bool = false
  ) {
    self.pixels = pixels
    self.bounds = bounds
    self.display = display
    self.protectedBackground = protectedBackground
    self.windowID = windowID
    self.bundleID = bundleID
    self.windowTitle = windowTitle
    self.isPrivateOrExcluded = isPrivateOrExcluded
  }

  func crop(in area: CGRect?) throws -> (CGImage, CGRect) {
    let clip = bounds.intersection(area ?? bounds)
    guard !clip.isNull, clip.width > 2, clip.height > 2 else { throw Stop.noTarget }
    let sx = CGFloat(pixels.width) / bounds.width
    let sy = CGFloat(pixels.height) / bounds.height
    guard
      let roi = pixels.cropping(
        to: CGRect(
          x: (clip.minX - bounds.minX) * sx,
          y: (clip.minY - bounds.minY) * sy, width: clip.width * sx, height: clip.height * sy))
    else {
      throw Stop.noTarget
    }
    return (roi, clip)
  }

  // Verify a visible glyph or display transition even where single-character
  // OCR is unreliable. Samples are discarded when the step ends.
  func samples(in area: CGRect, scrolling: Bool = false) throws -> [UInt8] {
    let (roi, _) = try crop(in: area)
    let w = scrolling ? ScrollMotion.width : 128
    let h = scrolling ? ScrollMotion.height : 64
    var buffer = [UInt8](repeating: 0, count: w * h)
    try buffer.withUnsafeMutableBytes { base in
      guard
        let ctx = CGContext(
          data: base.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
      else { throw Stop.screen }
      ctx.interpolationQuality = .high
      ctx.draw(roi, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return buffer
  }

  func read(
    in area: CGRect? = nil, fast: Bool = false, focus: String? = nil, clock: Bool = false,
    revision: Int? = nil
  )
    async throws -> [Reading]
  {
    try Task.checkCancellation()
    var version = revision
    if !fast && version == nil {
      version = try await ReaderPreparation.shared.revisionForFrame()
    }
    try Task.checkCancellation()
    let (roi, clip) = try crop(in: area)
    func makeRequest(rev: Int?, level: VNRequestTextRecognitionLevel, cpuOnly: Bool) throws
      -> VNRecognizeTextRequest
    {
      let req = VNRecognizeTextRequest()
      if let rev {
        guard VNRecognizeTextRequest.supportedRevisions.contains(rev) else {
          throw Stop.unreadable
        }
        req.revision = rev
      }
      req.recognitionLevel = level
      req.usesLanguageCorrection = level == .fast && !fast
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
    let sticky = VisionFallback.shared.state()
    let activeRevision = revision ?? sticky.revision ?? version
    let initialLevel: VNRequestTextRecognitionLevel = (fast || sticky.useFast) ? .fast : .accurate
    var request = try makeRequest(rev: activeRevision, level: initialLevel, cpuOnly: sticky.cpuOnly)
    try await withTaskCancellationHandler {
      try Task.checkCancellation()
      // Do not keep a frame's temporary Vision objects alive across a
      // long sequence of observations.
      do {
        try autoreleasepool {
          try VNImageRequestHandler(cgImage: roi, options: [:]).perform([request])
        }
      } catch let error where !(error is CancellationError) && !(error is Stop) {
        try Task.checkCancellation()
        // Step down cleanly when Vision hits E5RT errors (Code 11 / Code 13):
        // 1) MLComputeDevice CPU on current revision
        // 2) Prior compatible revision on CPU
        // 3) Fast Vision OCR on CPU (never invokes E5RT, ~10ms/frame)
        var recovered = false
        if !sticky.cpuOnly {
          let cpuReq = try makeRequest(rev: activeRevision, level: initialLevel, cpuOnly: true)
          request = cpuReq
          do {
            try autoreleasepool {
              try VNImageRequestHandler(cgImage: roi, options: [:]).perform([cpuReq])
            }
            VisionFallback.shared.set(cpuOnly: true)
            eyesLog.notice("vision recovered using ML-CPU")
            recovered = true
          } catch let cpuErr where !(cpuErr is CancellationError) && !(cpuErr is Stop) {}
        }
        if !recovered, initialLevel == .accurate, let prior = ReaderProbe.alternate(for: request) {
          let priorReq = try makeRequest(rev: prior, level: .accurate, cpuOnly: true)
          request = priorReq
          do {
            try autoreleasepool {
              try VNImageRequestHandler(cgImage: roi, options: [:]).perform([priorReq])
            }
            VisionFallback.shared.set(cpuOnly: true, revision: prior)
            eyesLog.notice(
              "vision recovered using prior revision=\(prior, privacy: .public) on ML-CPU")
            recovered = true
          } catch let priorErr where !(priorErr is CancellationError) && !(priorErr is Stop) {}
        }
        if !recovered, initialLevel == .accurate {
          let fastReq = try makeRequest(rev: activeRevision, level: .fast, cpuOnly: true)
          request = fastReq
          try autoreleasepool {
            try VNImageRequestHandler(cgImage: roi, options: [:]).perform([fastReq])
          }
          VisionFallback.shared.set(cpuOnly: true, useFast: true)
          eyesLog.notice("vision accurate failed (E5RT), switched to fast OCR fallback on ML-CPU")
          recovered = true
        }
        if !recovered { throw error }
      }
      try Task.checkCancellation()
    } onCancel: {
      request.cancel()
    }
    return (request.results ?? []).compactMap { observation in
      guard let item = observation.topCandidates(1).first, item.confidence >= 0.36 else {
        return nil
      }
      var b = observation.boundingBox
      var label = item.string
      let ranges: [Range<String.Index>]
      if clock {
        ranges = ClockFace.ranges(in: label)
        guard ranges.count == 1 else { return nil }
      } else if let focus,
        let range = label.range(
          of: focus, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive])
      {
        ranges = [range]
      } else {
        ranges = []
      }
      if let range = ranges.first, range != label.startIndex..<label.endIndex {
        if let tight = try? item.boundingBox(for: range) {
          b = tight.boundingBox
        } else if clock {
          return nil
        }
      }
      if clock, let range = ranges.first { label = String(label[range]) }
      return Reading(
        text: label,
        box: CGRect(
          x: clip.minX + b.minX * clip.width,
          y: clip.minY + (1 - b.maxY) * clip.height, width: b.width * clip.width,
          height: b.height * clip.height))
    }
  }
}

// A window can be returned at the requested size with only a portion
// populated, for example when a renderer supplies 1x pixels to a 2x surface.
// Validate the alpha plane, never the color. An all-black document is valid.
enum WindowPixels {
  static func complete(_ image: CGImage) -> Bool {
    let side = 24
    var coverage = [UInt8](repeating: 0, count: side * side * 4)
    return coverage.withUnsafeMutableBytes { raw in
      guard
        let ctx = CGContext(
          data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
          bytesPerRow: side * 4,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            | CGBitmapInfo.byteOrder32Big.rawValue)
      else { return false }
      ctx.interpolationQuality = .medium
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
      // Ignore rounded window corners and translucent glass sidebars/titlebars
      // (macOS Liquid Glass), while still rejecting half-rendered 1x-in-2x frames.
      let inner = 1..<(side - 1)
      let visible = inner.reduce(0) { count, y in
        count + inner.filter { raw[(y * side + $0) * 4 + 3] >= 48 }.count
      }
      return visible * 10 >= inner.count * inner.count * 6
    }
  }
}

struct IsolatedWindowCandidate: Equatable {
  let id: CGWindowID
  let frame: CGRect
  let title: String
  let isActive: Bool
}

@MainActor
final class Eyes {
  private(set) var count = 0
  private(set) var isolatedCount = 0

  static func selectWindow(
    owned: [IsolatedWindowCandidate], axBox: CGRect, axTitle: String,
    isFocused: Bool, zOrder: [CGWindowID: Int] = [:], alphas: [CGWindowID: Double] = [:]
  ) -> [IsolatedWindowCandidate] {
    let cleanTitle = axTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    let exact = owned.filter { $0.frame.equalTo(axBox) }
    var matches = exact.isEmpty ? owned.filter { w in
      abs(w.frame.minX - axBox.minX) <= 3 && abs(w.frame.minY - axBox.minY) <= 3
        && abs(w.frame.width - axBox.width) <= 3 && abs(w.frame.height - axBox.height) <= 3
    } : exact
    // Stacked maximized/same-size windows (e.g. two browser windows on one display)
    // produce multiple exact frame hits. Disambiguate by AX title, non-zero alpha,
    // SCWindow active state, and finally front-to-back WindowServer z-order when
    // the caller holds the focused frontmost window.
    if matches.count > 1 {
      if !cleanTitle.isEmpty {
        let byTitle = matches.filter {
          $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == cleanTitle
        }
        if !byTitle.isEmpty { matches = byTitle }
      }
      if matches.count > 1 {
        let visible = matches.filter { (alphas[$0.id] ?? 1) > 0 }
        if !visible.isEmpty { matches = visible }
      }
      if matches.count > 1 && isFocused {
        let active = matches.filter { $0.isActive }
        if active.count == 1 { matches = active }
      }
      if matches.count > 1 && isFocused {
        let ranked = matches.compactMap { candidate -> (IsolatedWindowCandidate, Int)? in
          guard let rank = zOrder[candidate.id] else { return nil }
          return (candidate, rank)
        }.sorted { $0.1 < $1.1 }
        if let front = ranked.first {
          matches = [front.0]
        }
      }
    }
    if matches.isEmpty, owned.count == 1, let sole = owned.first,
      sole.frame.width >= 80, sole.frame.height >= 80,
      axBox.isEmpty || sole.frame.intersects(axBox)
    {
      matches = [sole]
    }
    if matches.isEmpty, owned.count >= 2, !cleanTitle.isEmpty {
      let byTitle = owned.filter {
        $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == cleanTitle
      }
      if byTitle.count == 1 { matches = byTitle }
    }
    if matches.isEmpty, axBox.width > 0, axBox.height > 0 {
      // Fallback for Electron/tiled windows where AX frame differs slightly from
      // SCWindow.frame: require a clear unique overlap winner.
      let scored = owned.compactMap { w -> (IsolatedWindowCandidate, CGFloat)? in
        let inter = w.frame.intersection(axBox)
        guard !inter.isNull, !inter.isEmpty else { return nil }
        let interArea = inter.width * inter.height
        let unionArea = w.frame.width * w.frame.height + axBox.width * axBox.height - interArea
        guard unionArea > 0 else { return nil }
        let iou = interArea / unionArea
        return iou >= 0.70 ? (w, iou) : nil
      }.sorted { $0.1 > $1.1 }
      if scored.count == 1 || (scored.count >= 2 && scored[0].1 - scored[1].1 >= 0.10) {
        matches = [scored[0].0]
      }
    }
    return matches
  }

  // On a sensitive desktop, ask the compositor for only the front window.
  // Never send a crop of a blocked frame or include other windows on top.
  func isolated(
    _ app: NSRunningApplication, view: Viewport, maxDimension: CGFloat = 3400
  ) async throws -> Frame {
    try Task.checkCancellation()
    guard CGPreflightScreenCaptureAccess() else { throw Stop.screen }
    // The picture is found by its place, so the window has to be where it was.
    guard await WindowSide.settle(view.window, of: app) else { throw Stop.changed }
    try Task.checkCancellation()
    try Sharing.check(app, view)
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    let owned = content.windows.filter { w in
      w.owningApplication?.processID == app.processIdentifier && w.windowLayer == 0 && w.isOnScreen
    }
    let axTitle = (axValueOf(view.window, kAXTitleAttribute) as? String) ?? ""
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    let isFocused =
      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
      && child(root, kAXFocusedWindowAttribute).map({ CFEqual($0, view.window) }) == true
    let rows =
      CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var zOrder = [CGWindowID: Int]()
    var alphas = [CGWindowID: Double]()
    for (index, row) in rows.enumerated() {
      guard row[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
        row[kCGWindowLayer as String] as? Int == 0,
        let num = (row[kCGWindowNumber as String] as? NSNumber)?.uint32Value
      else { continue }
      let id = CGWindowID(num)
      if zOrder[id] == nil { zOrder[id] = index }
      alphas[id] = (row[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
    }
    let candidates = owned.map {
      IsolatedWindowCandidate(id: $0.windowID, frame: $0.frame, title: $0.title ?? "", isActive: $0.isActive)
    }
    let byID = Dictionary(uniqueKeysWithValues: owned.map { ($0.windowID, $0) })
    let matchedCandidates = Self.selectWindow(
      owned: candidates, axBox: view.box, axTitle: axTitle,
      isFocused: isFocused, zOrder: zOrder, alphas: alphas)
    let matches = matchedCandidates.compactMap { byID[$0.id] }
    let display = content.displays.first(where: { $0.frame.contains(view.box) })
      ?? content.displays.compactMap { d -> (SCDisplay, CGFloat)? in
        let overlap = d.frame.intersection(view.box)
        guard !overlap.isNull, !overlap.isEmpty else { return nil }
        return (d, overlap.width * overlap.height)
      }.max(by: { $0.1 < $1.1 })?.0
    guard matches.count == 1, let window = matches.first, let display else {
      let frames = owned.map {
        "(\(Int($0.frame.minX)),\(Int($0.frame.minY)),\(Int($0.frame.width))x\(Int($0.frame.height)))"
      }.joined(separator: ";")
      eyesLog.notice(
        "isolated window lookup failed: owned=\(owned.count, privacy: .public) matches=\(matches.count, privacy: .public) hasDisplay=\(display != nil, privacy: .public) focused=\(isFocused, privacy: .public) ax=(\(Int(view.box.minX), privacy: .public),\(Int(view.box.minY), privacy: .public),\(Int(view.box.width), privacy: .public)x\(Int(view.box.height), privacy: .public)) sc=[\(frames, privacy: .public)]"
      )
      throw Stop.unreadable
    }
    if let title = window.title, Sharing.sensitive(title) {
      throw Stop.sensitive
    }
    let filter = SCContentFilter(desktopIndependentWindow: window)
    let targetBox = window.frame.width > 0 && window.frame.height > 0 ? window.frame : view.box
    let scale = min(
      2, max(1, CGFloat(filter.pointPixelScale)),
      maxDimension / max(targetBox.width, targetBox.height))
    var lastSize = CGSize.zero
    var lastRequested = CGSize.zero
    var lastComplete = false
    var lastError: Error?
    for factor in scale > 1 ? [scale, 1] : [scale] {
      try Task.checkCancellation()
      try Sharing.check(app, view)
      let cfg = SCStreamConfiguration()
      cfg.width = max(1, Int((targetBox.width * factor).rounded()))
      cfg.height = max(1, Int((targetBox.height * factor).rounded()))
      cfg.showsCursor = false
      cfg.capturesAudio = false
      cfg.scalesToFit = true
      cfg.ignoreShadowsSingleWindow = true
      do {
        let pixels = try await SCScreenshotManager.captureImage(
          contentFilter: filter, configuration: cfg)
        try Task.checkCancellation()
        count += 1
        isolatedCount += 1
        let complete = WindowPixels.complete(pixels)
        lastSize = CGSize(width: pixels.width, height: pixels.height)
        lastRequested = CGSize(width: cfg.width, height: cfg.height)
        lastComplete = complete
        guard abs(pixels.width - cfg.width) <= 4, abs(pixels.height - cfg.height) <= 4, complete
        else { continue }
        try Sharing.check(app, view)
        let resolvedTitle = window.title ?? axTitle
        // The system and the app can have different names for one window.
        let blocked =
          PrivacyFilter.browserSaysPrivate(axTitle, browser: app.localizedName) == true
          || !PrivacyFilter.shouldCaptureForeground(
            app: app, window: view.window, windowTitle: resolvedTitle,
            excludedBundleIDs: Preferences.shared.excludedBundleIDs, forTask: true)
        return Frame(
          pixels: pixels, bounds: view.box, display: display.displayID, protectedBackground: false,
          windowID: window.windowID, bundleID: app.bundleIdentifier,
          windowTitle: resolvedTitle, isPrivateOrExcluded: blocked)
      } catch is CancellationError {
        throw CancellationError()
      } catch let stop as Stop {
        throw stop
      } catch {
        lastError = error
        break
      }
    }
    // Fallback for macOS multi-Space / Stage Manager / virtual-desktop windows where
    // SCContentFilter(desktopIndependentWindow:) fails display lookup because SCWindow.frame
    // carries an adjacent-Space offset while the window is active on `display`.
    // Still strictly isolates only `[window]` (zero desktop or background windows).
    let localRect = CGRect(
      x: view.box.minX - display.frame.minX,
      y: view.box.minY - display.frame.minY,
      width: view.box.width,
      height: view.box.height
    ).intersection(CGRect(origin: .zero, size: display.frame.size))
    if !localRect.isNull, localRect.width >= 60, localRect.height >= 60 {
      try Task.checkCancellation()
      try Sharing.check(app, view)
      let scopedFilter = SCContentFilter(display: display, including: [window])
      let scopedScale = min(
        2, max(1, CGFloat(scopedFilter.pointPixelScale)),
        maxDimension / max(localRect.width, localRect.height))
      let scopedCfg = SCStreamConfiguration()
      scopedCfg.sourceRect = localRect
      scopedCfg.width = max(1, Int((localRect.width * scopedScale).rounded()))
      scopedCfg.height = max(1, Int((localRect.height * scopedScale).rounded()))
      scopedCfg.showsCursor = false
      scopedCfg.capturesAudio = false
      scopedCfg.scalesToFit = true
      scopedCfg.ignoreShadowsSingleWindow = true
      if let pixels = try? await SCScreenshotManager.captureImage(
        contentFilter: scopedFilter, configuration: scopedCfg),
        WindowPixels.complete(pixels)
      {
        try Task.checkCancellation()
        count += 1
        isolatedCount += 1
        try Sharing.check(app, view)
        let resolvedTitle = window.title ?? axTitle
        // The system and the app can have different names for one window.
        let blocked =
          PrivacyFilter.browserSaysPrivate(axTitle, browser: app.localizedName) == true
          || !PrivacyFilter.shouldCaptureForeground(
            app: app, window: view.window, windowTitle: resolvedTitle,
            excludedBundleIDs: Preferences.shared.excludedBundleIDs, forTask: true)
        return Frame(
          pixels: pixels, bounds: view.box, display: display.displayID, protectedBackground: false,
          windowID: window.windowID, bundleID: app.bundleIdentifier,
          windowTitle: resolvedTitle, isPrivateOrExcluded: blocked)
      }
    }
    if let lastError {
      let ns = lastError as NSError
      eyesLog.notice(
        "isolated capture error: domain=\(ns.domain, privacy: .public) code=\(ns.code, privacy: .public)"
      )
      throw Stop.unreadable
    }
    eyesLog.notice(
      "isolated capture unreadable: got=\(Int(lastSize.width), privacy: .public)x\(Int(lastSize.height), privacy: .public) want=\(Int(lastRequested.width), privacy: .public)x\(Int(lastRequested.height), privacy: .public) complete=\(lastComplete, privacy: .public)"
    )
    throw Stop.unreadable
  }
  // Capture only on an explicit task. Only the task operator may share checked frames. The microphone bridge never sees them.
  /// `sharing`: the picture is going to leave the Mac. Then private windows and skipped apps are left
  /// out of it, apart from `front`, which was looked at before.
  func take(
    containing area: CGRect? = nil, forReply: Bool = false, sharing: Bool = false, strictly: Bool = false,
    front: CGWindowID? = nil
  ) async throws -> Frame {
    try Task.checkCancellation()
    guard CGPreflightScreenCaptureAccess() else { throw Stop.screen }
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    let pointer = CGEvent(source: nil)?.location ?? .zero
    guard
      let screen = content.displays.first(where: { d in
        if let area { return d.frame.contains(area) }
        return d.frame.contains(pointer)
      })
    else { throw Stop.noTarget }
    let protectedBackground = content.windows.contains { w in
      w.isOnScreen && w.frame.intersects(screen.frame) && w.frame.width > 80 && w.frame.height > 80
        && Sharing.protectedApp(w.owningApplication?.bundleIdentifier ?? "")
    }
    if forReply && (protectedBackground || IsSecureEventInputEnabled()) { throw Stop.sensitive }
    try Task.checkCancellation()
    let own = content.applications.filter {
      $0.processID == ProcessInfo.processInfo.processIdentifier
    }
    let shown = sharing ? UnseenWindows.rows(on: screen.frame) : []
    // The system lists at least the window that was asked about. Without a list there is no telling.
    if sharing && shown.isEmpty { throw Stop.unreadable }
    let names = Dictionary(
      content.applications.map { ($0.processID, $0.bundleIdentifier) }, uniquingKeysWith: { a, _ in a })
    let unseen = UnseenWindows.among(shown, besides: front, strictly: strictly, names: names)
    let gone = content.windows.filter { unseen.contains($0.windowID) }
    let filter =
      gone.isEmpty
      ? SCContentFilter(display: screen, excludingApplications: own, exceptingWindows: [])
      : SCContentFilter(
        display: screen,
        excludingWindows: gone
          + content.windows.filter {
            $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
          })
    if #available(macOS 14.2, *) { filter.includeMenuBar = true }
    let cfg = SCStreamConfiguration()
    let ratio = min(
      forReply ? 1 : 2, CGFloat(filter.pointPixelScale),
      (forReply ? 2560 : 4096) / max(screen.frame.width, screen.frame.height))
    cfg.width = Int(screen.frame.width * ratio)
    cfg.height = Int(screen.frame.height * ratio)
    cfg.showsCursor = false
    cfg.capturesAudio = false
    let pixels = try await SCScreenshotManager.captureImage(
      contentFilter: filter, configuration: cfg)
    try Task.checkCancellation()
    if forReply && IsSecureEventInputEnabled() { throw Stop.sensitive }
    if sharing {
      // One that opened just now is in the picture. Take another one.
      let now = UnseenWindows.rows(on: screen.frame)
      guard unseen.isSubset(of: gone.map(\.windowID)),
        Set(now) == Set(shown)
          || UnseenWindows.among(now, besides: front, strictly: strictly, names: names)
            .isSubset(of: gone.map(\.windowID))
      else { throw Stop.changed }
    }
    count += 1
    return Frame(
      pixels: pixels, bounds: screen.frame, display: screen.displayID,
      protectedBackground: protectedBackground)
  }
}

func normalized(_ text: String) -> String {
  text.folding(
    options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current
  )
  .split(whereSeparator: \.isWhitespace).joined(separator: " ")
}

func locate(_ phrase: String, in words: [Reading]) throws -> CGRect {
  let target = normalized(phrase)
  guard !target.isEmpty, target.count <= 100 else { throw Stop.unsupported }
  let exact = words.filter { normalized($0.text) == target }
  let matches = exact.isEmpty ? words.filter { normalized($0.text).contains(target) } : exact
  guard matches.count == 1, let box = matches.first?.box else { throw Stop.noTarget }
  return box
}

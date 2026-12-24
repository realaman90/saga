import AppKit
import QuartzCore

enum NotchKind: String, Equatable {
  case hardwareNotch = "mac-notch"
  case island = "mac-island"
}

// Pure geometry model separating MacBook hardware-notch math from external
// display top-center island placement so layout stays deterministic and testable.
struct NotchGeometry: Equatable {
  let screenFrame: CGRect
  let visibleFrame: CGRect
  let auxLeft: CGRect?
  let auxRight: CGRect?
  let kind: NotchKind
  let hardwareNotchRect: CGRect?

  var hasHardwareNotch: Bool { kind == .hardwareNotch }

  static let defaultIslandWidth: CGFloat = 186
  static let defaultIslandHeight: CGFloat = 32
  static let defaultIslandTopInset: CGFloat = 6

  init(
    screenFrame: CGRect,
    visibleFrame: CGRect,
    auxLeft: CGRect? = nil,
    auxRight: CGRect? = nil
  ) {
    self.screenFrame = screenFrame
    self.visibleFrame = visibleFrame
    self.auxLeft = auxLeft
    self.auxRight = auxRight

    if let notch = Self.detectHardwareNotch(
      screenFrame: screenFrame, auxLeft: auxLeft, auxRight: auxRight)
    {
      kind = .hardwareNotch
      hardwareNotchRect = notch
    } else {
      kind = .island
      hardwareNotchRect = nil
    }
  }

  init(screen: NSScreen) {
    self.init(
      screenFrame: screen.frame,
      visibleFrame: screen.visibleFrame,
      auxLeft: screen.auxiliaryTopLeftArea,
      auxRight: screen.auxiliaryTopRightArea)
  }

  private static func isValidRect(_ rect: CGRect) -> Bool {
    rect.origin.x.isFinite && rect.origin.y.isFinite
      && rect.size.width.isFinite && rect.size.height.isFinite
      && rect.size.width > 0 && rect.size.height > 0
  }

  private static func detectHardwareNotch(
    screenFrame: CGRect,
    auxLeft: CGRect?,
    auxRight: CGRect?
  ) -> CGRect? {
    guard isValidRect(screenFrame),
      let left = auxLeft, isValidRect(left),
      let right = auxRight, isValidRect(right)
    else { return nil }
    let gapWidth = right.minX - left.maxX
    let height = max(left.height, right.height)
    guard gapWidth > 1, height > 1,
      left.minX >= screenFrame.minX - 1,
      right.maxX <= screenFrame.maxX + 1,
      height <= screenFrame.height
    else { return nil }
    return CGRect(
      x: left.maxX,
      y: screenFrame.maxY - height,
      width: gapWidth,
      height: height)
  }

  func restedFrame(size: CGSize? = nil) -> CGRect {
    if let notch = hardwareNotchRect {
      let desired = size ?? notch.size
      let width = clamp(desired.width, min: 1, max: max(1, screenFrame.width))
      let height = clamp(desired.height, min: 1, max: max(1, screenFrame.height))
      let x = clamp(
        round(notch.midX - width / 2),
        min: screenFrame.minX,
        max: max(screenFrame.minX, screenFrame.maxX - width))
      let y = screenFrame.maxY - height
      return CGRect(x: x, y: y, width: width, height: height)
    }
    let area = Self.isValidRect(visibleFrame) ? visibleFrame : screenFrame
    let defaultWidth = min(Self.defaultIslandWidth, max(1, area.width - 24))
    let defaultHeight = min(Self.defaultIslandHeight, max(1, area.height))
    let desired = size ?? CGSize(width: defaultWidth, height: defaultHeight)
    return islandFrame(size: desired, in: area)
  }

  func expandedFrame(size: CGSize) -> CGRect {
    if let notch = hardwareNotchRect {
      let width = clamp(
        max(size.width, notch.width), min: 1, max: max(1, screenFrame.width))
      let height = clamp(
        max(size.height, notch.height), min: 1, max: max(1, screenFrame.height))
      let x = clamp(
        round(notch.midX - width / 2),
        min: screenFrame.minX,
        max: max(screenFrame.minX, screenFrame.maxX - width))
      let y = screenFrame.maxY - height
      return CGRect(x: x, y: y, width: width, height: height)
    }
    let area = Self.isValidRect(visibleFrame) ? visibleFrame : screenFrame
    return islandFrame(size: size, in: area)
  }

  private func islandFrame(size: CGSize, in area: CGRect) -> CGRect {
    let width = clamp(size.width, min: 1, max: max(1, area.width))
    let height = clamp(size.height, min: 1, max: max(1, area.height))
    let x = clamp(
      round(area.midX - width / 2),
      min: area.minX,
      max: max(area.minX, area.maxX - width))
    let preferredY = round(area.maxY - Self.defaultIslandTopInset - height)
    let y = clamp(preferredY, min: area.minY, max: max(area.minY, area.maxY - height))
    return CGRect(x: x, y: y, width: width, height: height)
  }

  private func clamp(_ value: CGFloat, min low: CGFloat, max high: CGFloat) -> CGFloat {
    guard value.isFinite else { return low }
    return Swift.min(Swift.max(value, low), high)
  }
}

private final class SolidNotchBackingView: NSView {
  static let viewIdentifier = NSUserInterfaceItemIdentifier("saga.notch.solidBlack")

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    identifier = Self.viewIdentifier
    autoresizingMask = [.width, .height]
    wantsLayer = true
    layer?.isOpaque = true
    layer?.backgroundColor = GlassNotch.dockedNotchTint.cgColor
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    identifier = Self.viewIdentifier
    autoresizingMask = [.width, .height]
    wantsLayer = true
    layer?.isOpaque = true
    layer?.backgroundColor = GlassNotch.dockedNotchTint.cgColor
  }

  override var isOpaque: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func draw(_ dirtyRect: NSRect) {
    GlassNotch.dockedNotchTint.setFill()
    dirtyRect.fill()
  }
}

enum GlassNotch {
  static let smokedDarkTint = NSColor(srgbRed: 0.045, green: 0.055, blue: 0.085, alpha: 0.80)
  static let smokedReplyDarkTint = NSColor(srgbRed: 0.045, green: 0.055, blue: 0.085, alpha: 0.82)
  static let dockedNotchTint = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1.0)
  static let dockedNotchRim = NSColor.clear
  static let dockedNotchFocusRim = NSColor.white.withAlphaComponent(0.18)
  static let dockedNotchAmberRim = NSColor(srgbRed: 0.96, green: 0.72, blue: 0.28, alpha: 0.62)
  static let smokedLightTint = NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.74)
  static let specularRimDark = NSColor.white.withAlphaComponent(0.24)
  static let specularRimLight = NSColor.black.withAlphaComponent(0.11)
  static let amberBorder = NSColor(srgbRed: 0.96, green: 0.68, blue: 0.22, alpha: 0.88)
  static let screenOnCaption = NSColor(srgbRed: 1.0, green: 0.84, blue: 0.42, alpha: 1.0)
  static let focusBorder = NSColor.systemBlue.withAlphaComponent(0.88)
  static let ribbonAccent = NSColor(srgbRed: 0.36, green: 0.74, blue: 1.0, alpha: 0.95)
  static let confirmAccent = NSColor(srgbRed: 0.30, green: 0.82, blue: 0.56, alpha: 0.90)

  private static let specularLayerName = "saga.glass.specular"

  @MainActor
  static func makeGlassSurface(
    frame: NSRect = .zero,
    cornerRadius: CGFloat = 18,
    topCornersFlush: Bool = false,
    screenOn: Bool = false,
    focused: Bool = false
  ) -> NSVisualEffectView {
    let view = NSVisualEffectView(frame: frame)
    view.appearance = NSAppearance(named: .darkAqua)
    view.material = .hudWindow
    view.blendingMode = .behindWindow
    view.state = .active
    view.wantsLayer = true
    applyGlassStyle(
      to: view,
      cornerRadius: cornerRadius,
      topCornersFlush: topCornersFlush,
      screenOn: screenOn,
      focused: focused)
    return view
  }

  @MainActor
  static func applyGlassStyle(
    to view: NSVisualEffectView,
    cornerRadius: CGFloat,
    topCornersFlush: Bool = false,
    screenOn: Bool = false,
    focused: Bool = false
  ) {
    view.wantsLayer = true
    guard let layer = view.layer else { return }
    layer.cornerCurve = .continuous
    layer.cornerRadius = max(0, cornerRadius)
    layer.masksToBounds = true
    layer.maskedCorners =
      topCornersFlush
      ? [.layerMinXMinYCorner, .layerMaxXMinYCorner]
      : [
        .layerMinXMinYCorner, .layerMaxXMinYCorner,
        .layerMinXMaxYCorner, .layerMaxXMaxYCorner,
      ]
    let existingFill = view.subviews.first { $0.identifier == SolidNotchBackingView.viewIdentifier }
    if topCornersFlush {
      // True solid pitch-black docked notch: disable behind-window translucency
      // and cover NSVisualEffectView's internal CUIMaterial layer with an opaque
      // #000000 subview strictly below notchMotion so emerald bling stays visible.
      view.blendingMode = .withinWindow
      view.state = .inactive
      layer.backgroundColor = dockedNotchTint.cgColor
      let fill: NSView
      if let existingFill {
        fill = existingFill
      } else {
        let created = SolidNotchBackingView(frame: view.bounds)
        if let first = view.subviews.first {
          view.addSubview(created, positioned: .below, relativeTo: first)
        } else {
          view.addSubview(created)
        }
        fill = created
      }
      fill.frame = view.bounds
      fill.isHidden = false
      fill.layer?.isOpaque = true
      fill.layer?.backgroundColor = dockedNotchTint.cgColor
      if screenOn {
        layer.borderColor = dockedNotchAmberRim.cgColor
        layer.borderWidth = 0.9
      } else if focused {
        layer.borderColor = dockedNotchFocusRim.cgColor
        layer.borderWidth = 0.65
      } else {
        layer.borderColor = dockedNotchRim.cgColor
        layer.borderWidth = 0
      }
      removeSpecularHairline(from: layer)
    } else {
      view.material = .hudWindow
      view.blendingMode = .behindWindow
      view.state = .active
      existingFill?.isHidden = true
      layer.backgroundColor = smokedDarkTint.cgColor
      if focused {
        layer.borderColor = focusBorder.cgColor
        layer.borderWidth = 1.15
      } else if screenOn {
        layer.borderColor = amberBorder.cgColor
        layer.borderWidth = 1.15
      } else {
        layer.borderColor = specularRimDark.cgColor
        layer.borderWidth = 0.8
      }
      installSpecularHairline(on: layer, bounds: view.bounds)
    }
  }

  static func removeSpecularHairline(from layer: CALayer) {
    layer.sublayers?.first { $0.name == specularLayerName }?.removeFromSuperlayer()
  }

  static func installSpecularHairline(on layer: CALayer, bounds: CGRect, light: Bool = false) {
    let existing = layer.sublayers?.first { $0.name == specularLayerName } as? CAGradientLayer
    let hairline = existing ?? CAGradientLayer()
    if existing == nil {
      hairline.name = specularLayerName
      hairline.startPoint = CGPoint(x: 0, y: 0.5)
      hairline.endPoint = CGPoint(x: 1, y: 0.5)
      hairline.zPosition = 2
      layer.addSublayer(hairline)
    }
    let edge = light ? NSColor.white.withAlphaComponent(0.65) : NSColor.white.withAlphaComponent(0.30)
    hairline.colors = [
      NSColor.clear.cgColor,
      edge.cgColor,
      NSColor.clear.cgColor,
    ]
    hairline.locations = [0.06, 0.5, 0.94]
    hairline.frame = CGRect(x: 0, y: max(0, bounds.height - 1), width: bounds.width, height: 1)
  }

  @MainActor
  static func setInvisibleOnShare(_ hidden: Bool, on window: NSWindow) {
    window.sharingType = hidden ? .none : .readOnly
  }

  @MainActor
  static func animateFrame(
    of window: NSWindow,
    to target: CGRect,
    alpha: CGFloat? = nil,
    expanded: Bool = true,
    reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
    completion: (() -> Void)? = nil
  ) {
    if reduceMotion {
      window.setFrame(target, display: true)
      if let alpha { window.alphaValue = alpha }
      completion?()
      return
    }
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.allowsImplicitAnimation = true
      ctx.duration = expanded ? 0.28 : 0.20
      ctx.timingFunction =
        expanded
        ? CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)
        : CAMediaTimingFunction(controlPoints: 0.40, 0.0, 0.85, 0.20)
      window.animator().setFrame(target, display: true)
      if let alpha { window.animator().alphaValue = alpha }
    } completionHandler: {
      Task { @MainActor in completion?() }
    }
  }

  static func makeSpringAnimation(
    keyPath: String,
    from: Any?,
    to: Any,
    damping: CGFloat = 18,
    stiffness: CGFloat = 260,
    mass: CGFloat = 0.9
  ) -> CASpringAnimation {
    let animation = CASpringAnimation(keyPath: keyPath)
    animation.fromValue = from
    animation.toValue = to
    animation.damping = damping
    animation.stiffness = stiffness
    animation.mass = mass
    animation.duration = animation.settlingDuration
    return animation
  }
}

// Pure classifier distinguishing routine completed-action confirmations (which
// deserve a subtle visual notch "bling" instead of a noisy "Done." text bubble)
// from real answers, clarifications, confirmations, hints, corrections, and errors.
enum CompletionFeedback {
  static func isRoutineCompletion(
    _ note: String?,
    phase: String,
    failure: Stop?,
    hint: AccessHint?,
    correction: String?,
    steps: Int = 0
  ) -> Bool {
    guard failure == nil, hint == nil, correction == nil else { return false }
    if phase == "answered" || phase == "limited"
      || phase == "reviewAction" || phase == "reviewWebsite"
    {
      return false
    }
    guard let raw = note?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return phase == "completed" || steps > 0
    }
    // Never swallow questions, multi-line answers, or substantive explanations.
    guard !raw.contains("?"), !raw.contains("\n"), raw.count <= 84 else { return false }
    let clean = normalized(raw)
    guard !clean.isEmpty else { return phase == "completed" || steps > 0 }
    if clean.wholeMatch(
      of:
        /^(?:done|all done|completed|completed and verified|task completed|task done|finished|all set|action completed|actions completed)[.!]*$/
    ) != nil {
      return true
    }
    if clean.wholeMatch(
      of:
        /^(?:done\s*[·:\-–—]\s*.+|(?:completed|finished)\s+\d+\s+(?:step|steps|action|actions)[.!]*|\d+\s+(?:step|steps|action|actions)\s+completed[.!]*|(?:opened|cleared|scrolled|closed|switched to|focused|minimized|restored|clicked|pressed|typed|selected|copied|pasted|undid|redid|reloaded|refreshed|zoomed)\s+.+)$/
    ) != nil {
      return true
    }
    return false
  }
}

enum NotchMotionState: String, Equatable, CaseIterable {
  case idle
  case listening
  case thinking
  case confirm
  case pointing
}

struct RiveNotchInputs: Equatable {
  var mode: NotchMotionState
  var audioLevel: CGFloat
  var screenOn: Bool
  var invisibleOnShare: Bool
}

@MainActor protocol NotchMotionView: AnyObject {
  var mode: NotchMotionState { get set }
  var audioLevel: CGFloat { get set }
  var screenOn: Bool { get set }
  var isAnimating: Bool { get }
  var view: NSView { get }
}

extension NotchMotionView where Self: NSView {
  var view: NSView { self }
}

// What the notch shows when the face can't load or is switched off.
// Native CoreAnimation surface with three strictly separated layers:
// - idle: 100% still, zero active animations, zero pulsing/blipping
// - listening: bottom-edge audio-level-reactive tapered ribbon
// - thinking: soft perimeter rim sheen glide
// - confirm: subtle single settle highlight
@MainActor final class NativeNotchMotionView: NSView, NotchMotionView {
  private let ribbonLayer = CAGradientLayer()
  private let sheenLayer = CAGradientLayer()
  private let sheenMask = CAShapeLayer()
  private let confirmLayer = CAGradientLayer()
  private let confirmBorderLayer = CAShapeLayer()
  private let hiddenLayer = CAShapeLayer()
  private let sheenKey = "saga.notch.sheen.glide"
  private let confirmKey = "saga.notch.confirm.glint"
  private let confirmBorderKey = "saga.notch.confirm.border"

  var reduceMotionOverride: Bool?
  var cornerRadius: CGFloat = 18 {
    didSet { updateGeometry() }
  }
  var topCornersFlush = false {
    didSet { updateGeometry() }
  }

  func motionSettingChanged() { refreshState() }

  private var _mode: NotchMotionState = .idle
  var mode: NotchMotionState {
    get { _mode }
    set {
      guard _mode != newValue else { return }
      _mode = newValue
      refreshState()
    }
  }

  private var _audioLevel: CGFloat = 0
  var audioLevel: CGFloat {
    get { _audioLevel }
    set {
      let clamped = Self.clampLevel(newValue)
      guard _audioLevel != clamped else { return }
      _audioLevel = clamped
      if _mode == .listening {
        updateRibbonFrameAndOpacity(animated: !effectiveReduceMotion)
      }
    }
  }

  private var _screenOn = false
  var screenOn: Bool {
    get { _screenOn }
    set {
      guard _screenOn != newValue else { return }
      _screenOn = newValue
      updateColors()
    }
  }

  // A dashed edge, like the dashed eyes of the face.
  var invisibleOnShare = false {
    didSet { hiddenLayer.isHidden = !invisibleOnShare }
  }

  private(set) var isAnimating = false

  private var effectiveReduceMotion: Bool {
    reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    configureLayers()
  }

  required init?(coder: NSCoder) {
    super.init(coder: coder)
    configureLayers()
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    updateGeometry()
    if _mode == .listening {
      updateRibbonFrameAndOpacity(animated: false)
    } else if _mode == .thinking && !effectiveReduceMotion {
      startSheenAnimationIfNeeded()
    }
  }

  func activeAnimationCount() -> Int {
    let layers: [CALayer?] = [
      layer, ribbonLayer, sheenLayer, sheenMask, confirmLayer, confirmBorderLayer,
    ]
    return layers.compactMap { $0?.animationKeys()?.count }.reduce(0, +)
  }

  private static func clampLevel(_ value: CGFloat) -> CGFloat {
    guard value.isFinite else { return 0 }
    return min(1, max(0, value))
  }

  private func configureLayers() {
    wantsLayer = true
    layer?.masksToBounds = true
    layer?.backgroundColor = NSColor.clear.cgColor

    ribbonLayer.startPoint = CGPoint(x: 0, y: 0.5)
    ribbonLayer.endPoint = CGPoint(x: 1, y: 0.5)
    ribbonLayer.opacity = 0
    ribbonLayer.cornerRadius = 1.5
    layer?.addSublayer(ribbonLayer)

    sheenLayer.startPoint = CGPoint(x: 0, y: 0.5)
    sheenLayer.endPoint = CGPoint(x: 1, y: 0.5)
    sheenLayer.opacity = 0
    sheenMask.fillColor = NSColor.clear.cgColor
    sheenMask.strokeColor = NSColor.white.cgColor
    sheenMask.lineWidth = 1.5
    sheenLayer.mask = sheenMask
    layer?.addSublayer(sheenLayer)

    confirmLayer.startPoint = CGPoint(x: 0, y: 0.5)
    confirmLayer.endPoint = CGPoint(x: 1, y: 0.5)
    confirmLayer.opacity = 0
    confirmLayer.cornerRadius = 1.5
    layer?.addSublayer(confirmLayer)

    confirmBorderLayer.fillColor = NSColor.clear.cgColor
    confirmBorderLayer.lineWidth = 1.25
    confirmBorderLayer.opacity = 0
    layer?.addSublayer(confirmBorderLayer)

    hiddenLayer.fillColor = NSColor.clear.cgColor
    hiddenLayer.strokeColor = NSColor.white.withAlphaComponent(0.5).cgColor
    hiddenLayer.lineWidth = 1.25
    hiddenLayer.lineDashPattern = [5, 4]
    hiddenLayer.isHidden = true
    layer?.addSublayer(hiddenLayer)

    updateColors()
    updateGeometry()
    refreshState()
  }

  private func updateColors() {
    let accent = _screenOn ? GlassNotch.amberBorder : GlassNotch.ribbonAccent
    let core = _screenOn ? NSColor(srgbRed: 1.0, green: 0.87, blue: 0.58, alpha: 1.0) : .white

    ribbonLayer.colors = [
      NSColor.clear.cgColor,
      accent.withAlphaComponent(0.72).cgColor,
      core.withAlphaComponent(0.96).cgColor,
      accent.withAlphaComponent(0.72).cgColor,
      NSColor.clear.cgColor,
    ]
    ribbonLayer.locations = [0, 0.24, 0.5, 0.76, 1]

    sheenLayer.colors = [
      NSColor.clear.cgColor,
      accent.withAlphaComponent(0.08).cgColor,
      core.withAlphaComponent(0.82).cgColor,
      accent.withAlphaComponent(0.28).cgColor,
      NSColor.clear.cgColor,
    ]
    sheenLayer.locations = [0, 0.35, 0.5, 0.65, 1]

    let confirmColor = GlassNotch.confirmAccent
    let glintCore = NSColor(srgbRed: 0.88, green: 1.0, blue: 0.94, alpha: 1.0)
    confirmLayer.colors = [
      NSColor.clear.cgColor,
      confirmColor.withAlphaComponent(0.65).cgColor,
      glintCore.cgColor,
      confirmColor.withAlphaComponent(0.65).cgColor,
      NSColor.clear.cgColor,
    ]
    confirmLayer.locations = [0.0, 0.30, 0.50, 0.70, 1.0]
    confirmBorderLayer.strokeColor = confirmColor.cgColor
  }

  private func updateGeometry() {
    let width = max(0, bounds.width)
    let height = max(0, bounds.height)
    let rimRect = bounds.insetBy(dx: 0.75, dy: 0.75)
    sheenLayer.frame = bounds
    confirmBorderLayer.frame = bounds
    hiddenLayer.frame = bounds
    if rimRect.width > 0 && rimRect.height > 0 {
      let radius = min(cornerRadius, min(rimRect.width, rimRect.height) / 2)
      let corners: UIRectCornerShim = topCornersFlush ? .bottomOnly : .all
      let rimPath = Self.roundedPath(in: rimRect, radius: radius, corners: corners)
      sheenMask.path = rimPath
      confirmBorderLayer.path = rimPath
      hiddenLayer.path = rimPath
    } else {
      sheenMask.path = nil
      confirmBorderLayer.path = nil
      hiddenLayer.path = nil
    }
    confirmLayer.frame = CGRect(x: 4, y: 1, width: max(0, width - 8), height: 2.5)
    if _mode != .listening {
      ribbonLayer.frame = CGRect(x: width * 0.28, y: 1, width: width * 0.44, height: 2.5)
    }
    _ = height
  }

  private func refreshState() {
    clearAllAnimations()
    let reduced = effectiveReduceMotion
    switch _mode {
    case .idle, .pointing:
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      ribbonLayer.opacity = 0
      sheenLayer.opacity = 0
      confirmLayer.opacity = 0
      confirmBorderLayer.opacity = 0
      CATransaction.commit()
      isAnimating = false

    case .listening:
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      sheenLayer.opacity = 0
      confirmLayer.opacity = 0
      confirmBorderLayer.opacity = 0
      CATransaction.commit()
      updateRibbonFrameAndOpacity(animated: false)
      isAnimating = !reduced && _audioLevel > 0

    case .thinking:
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      ribbonLayer.opacity = 0
      confirmLayer.opacity = 0
      confirmBorderLayer.opacity = 0
      sheenLayer.opacity = reduced ? 0.45 : 0.92
      CATransaction.commit()
      if reduced {
        isAnimating = false
      } else {
        startSheenAnimationIfNeeded()
        isAnimating = true
      }

    case .confirm:
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      ribbonLayer.opacity = 0
      sheenLayer.opacity = 0
      confirmLayer.opacity = reduced ? 0.72 : 0
      confirmBorderLayer.opacity = reduced ? 0.42 : 0
      CATransaction.commit()
      if reduced {
        isAnimating = false
      } else {
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.45, -0.25, -0.10, 0.05, 0.25]
        sweep.toValue = [0.75, 0.95, 1.10, 1.25, 1.45]
        sweep.duration = 0.85
        sweep.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)

        let glintFade = CAKeyframeAnimation(keyPath: "opacity")
        glintFade.values = [0.0, 0.96, 0.96, 0.0]
        glintFade.keyTimes = [0.0, 0.18, 0.72, 1.0]
        glintFade.duration = 0.85

        let group = CAAnimationGroup()
        group.animations = [sweep, glintFade]
        group.duration = 0.85
        group.isRemovedOnCompletion = true
        confirmLayer.add(group, forKey: confirmKey)

        let borderPulse = CAKeyframeAnimation(keyPath: "opacity")
        borderPulse.values = [0.0, 0.54, 0.24, 0.0]
        borderPulse.keyTimes = [0.0, 0.22, 0.68, 1.0]
        borderPulse.duration = 0.85
        borderPulse.isRemovedOnCompletion = true
        confirmBorderLayer.add(borderPulse, forKey: confirmBorderKey)
        isAnimating = true
      }
    }
  }

  private func updateRibbonFrameAndOpacity(animated: Bool) {
    let width = max(0, bounds.width)
    let level = _audioLevel
    let spanRatio: CGFloat = 0.28 + 0.62 * level
    let ribbonWidth = max(18, width * spanRatio)
    let ribbonHeight: CGFloat = 2.0 + 1.5 * level
    let x = round((width - ribbonWidth) / 2)
    let targetFrame = CGRect(x: x, y: 1, width: ribbonWidth, height: ribbonHeight)
    let targetOpacity: Float = level > 0.005 ? Float(0.35 + 0.65 * level) : 0.16

    CATransaction.begin()
    CATransaction.setDisableActions(!animated)
    CATransaction.setAnimationDuration(0.08)
    ribbonLayer.frame = targetFrame
    ribbonLayer.cornerRadius = ribbonHeight / 2
    ribbonLayer.opacity = targetOpacity
    CATransaction.commit()
    isAnimating = !effectiveReduceMotion && level > 0
  }

  private func startSheenAnimationIfNeeded() {
    guard sheenLayer.animation(forKey: sheenKey) == nil, bounds.width > 0 else { return }
    let glide = CABasicAnimation(keyPath: "locations")
    glide.fromValue = [-0.45, -0.25, -0.1, 0.05, 0.25]
    glide.toValue = [0.75, 0.95, 1.1, 1.25, 1.45]
    glide.duration = 1.6
    glide.repeatCount = .infinity
    glide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    sheenLayer.add(glide, forKey: sheenKey)
  }

  private func clearAllAnimations() {
    layer?.removeAllAnimations()
    ribbonLayer.removeAllAnimations()
    sheenLayer.removeAllAnimations()
    sheenMask.removeAllAnimations()
    confirmLayer.removeAllAnimations()
    confirmBorderLayer.removeAllAnimations()
  }

  private enum UIRectCornerShim {
    case all
    case bottomOnly
  }

  private static func roundedPath(
    in rect: CGRect, radius: CGFloat, corners: UIRectCornerShim
  ) -> CGPath {
    let path = CGMutablePath()
    switch corners {
    case .all:
      path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
    case .bottomOnly:
      let r = min(radius, min(rect.width / 2, rect.height))
      path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
      path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
      path.addArc(
        center: CGPoint(x: rect.minX + r, y: rect.minY + r),
        radius: r, startAngle: .pi, endAngle: .pi * 1.5, clockwise: false)
      path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
      path.addArc(
        center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
        radius: r, startAngle: .pi * 1.5, endAngle: 0, clockwise: false)
      path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    }
    return path
  }
}

// Drop-in adapter with the inputs shared by the website and the Windows app (mode,
// audioLevel 0...1, screenOn, invisibleOnShare). It shows the face from
// Resources/saga_face.json, or NativeNotchMotionView when there is none.
// RiveRuntime could take the face's place without touching a call site.
@MainActor final class RiveNotchAdapter: NSView, NotchMotionView {
  let assetName: String
  let stateMachineName: String
  let fallbackView = NativeNotchMotionView()
  private(set) var face: NotchFaceView?
  private(set) var faceStyle = NotchFaceStyle.off
  var usesRiveRuntime: Bool { false }

  var mode: NotchMotionState = .idle {
    didSet { pass() }
  }

  var audioLevel: CGFloat = 0 {
    didSet {
      let clamped = audioLevel.isFinite ? min(1, max(0, audioLevel)) : 0
      if audioLevel != clamped { audioLevel = clamped }
      pass()
    }
  }

  var screenOn = false {
    didSet { pass() }
  }

  var invisibleOnShare = false {
    didSet {
      if invisibleOnShare != oldValue { tellHidden() }
      pass()
    }
  }

  /// Dashed eyes say once that Saga is hidden from screen sharing. After that the face has its own
  /// eyes again, or every mood would look the same for as long as the setting is on.
  private(set) var showsHidden = false
  private var hiddenTold: Task<Void, Never>?
  static let hiddenMoment: Duration = .milliseconds(2400)

  private func tellHidden() {
    hiddenTold?.cancel()
    showsHidden = invisibleOnShare
    guard invisibleOnShare else { return }
    hiddenTold = Task { [weak self] in
      do { try await Task.sleep(for: Self.hiddenMoment) } catch { return }
      guard !Task.isCancelled, let self else { return }
      self.showsHidden = false
      self.pass()
    }
  }

  /// The mouth keeps moving with the voice while the eyes do something else.
  var voiced = false {
    didSet { pass() }
  }

  /// Where the eyes look: -1...1 from left to right and from top to bottom.
  var gaze = CGPoint(x: 0, y: 0.25) {
    didSet { pass() }
  }

  var cornerRadius: CGFloat {
    get { fallbackView.cornerRadius }
    set { fallbackView.cornerRadius = newValue }
  }

  var topCornersFlush: Bool {
    get { fallbackView.topCornersFlush }
    set { fallbackView.topCornersFlush = newValue }
  }

  var reduceMotionOverride: Bool? {
    get { fallbackView.reduceMotionOverride }
    set {
      fallbackView.reduceMotionOverride = newValue
      face?.reduceMotionOverride = newValue
    }
  }

  /// "Less motion" was switched on or off.
  func motionSettingChanged() {
    fallbackView.motionSettingChanged()
    face?.motionSettingChanged()
  }

  var inputs: RiveNotchInputs {
    RiveNotchInputs(
      mode: mode,
      audioLevel: audioLevel,
      screenOn: screenOn,
      invisibleOnShare: invisibleOnShare)
  }

  var isAnimating: Bool { face?.isMoving ?? fallbackView.isAnimating }

  init(
    frame frameRect: NSRect = .zero,
    assetName: String = "saga_notch.riv",
    stateMachineName: String = "SagaNotch"
  ) {
    self.assetName = assetName
    self.stateMachineName = stateMachineName
    super.init(frame: frameRect)
    prepare()
  }

  required init?(coder: NSCoder) {
    assetName = "saga_notch.riv"
    stateMachineName = "SagaNotch"
    super.init(coder: coder)
    prepare()
  }

  private func prepare() {
    wantsLayer = true
    layer?.backgroundColor = NSColor.clear.cgColor
    fallbackView.frame = bounds
    fallbackView.autoresizingMask = [.width, .height]
    addSubview(fallbackView)
    wear(FaceBook.bundled, style: .chosen)
  }

  /// Puts the face on, or takes it off when there is no face to show.
  func wear(_ book: FaceBook?, style: NotchFaceStyle) {
    face?.removeFromSuperview()
    face = nil
    faceStyle = .off
    if let book, style != .off {
      let view = NotchFaceView(book, frame: bounds)
      view.autoresizingMask = [.width, .height]
      view.reduceMotionOverride = reduceMotionOverride
      addSubview(view)
      face = view
      faceStyle = style
      fallbackView.mode = .idle
    }
    fallbackView.isHidden = face != nil
    pass()
  }

  private func pass() {
    if let face {
      face.show(
        mode, level: audioLevel, voiced: voiced, amber: screenOn, hidden: showsHidden,
        gaze: gaze)
    } else {
      fallbackView.mode = voiced && (mode == .idle || mode == .pointing) ? .listening : mode
      fallbackView.audioLevel = audioLevel
      fallbackView.screenOn = screenOn
      fallbackView.invisibleOnShare = invisibleOnShare
    }
  }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    fallbackView.frame = bounds
    face?.frame = bounds
  }

  func activeAnimationCount() -> Int {
    (layer?.animationKeys()?.count ?? 0)
      + (face?.activeAnimationCount() ?? fallbackView.activeAnimationCount())
  }
}

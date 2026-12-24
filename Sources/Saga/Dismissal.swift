import AppKit

// A floating card stays click-through. Only the small × accepts mouse events.
// An NSTrackingArea on a click-through panel would never see mouseEntered.
@MainActor final class ReplyDismissal: NSObject {
  private(set) var window = NSPanel(
    contentRect: .init(x: 0, y: 0, width: 21, height: 21),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private weak var current: ReplyPanel?
  private weak var owner: Writer?
  private var timer: Timer?
  /// Where the mouse is. Tests put it where they need it.
  var mouse: () -> CGPoint = { NSEvent.mouseLocation }

  override init() {
    super.init()
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hidesOnDeactivate = false
    window.hasShadow = false
    window.animationBehavior = .none
    window.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    GlassNotch.setInvisibleOnShare(Preferences.shared.invisibleOnShare, on: window)
    let button = NSButton(frame: window.contentView!.bounds)
    button.isBordered = false
    button.title = ""
    button.imagePosition = .imageOnly
    button.focusRingType = .none
    button.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: translated("Dismiss reply"))?
      .withSymbolConfiguration(.init(pointSize: 9, weight: .semibold))
    button.setAccessibilityLabel(translated("Dismiss reply"))
    button.toolTip = translated("Dismiss reply")
    button.contentTintColor = .white
    button.wantsLayer = true
    button.layer?.cornerRadius = 10.5
    button.layer?.borderWidth = 0.8
    button.layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
    button.layer?.backgroundColor = NSColor(white: 0.13, alpha: 0.87).cgColor
    button.target = self
    button.action = #selector(dismiss)
    window.contentView?.addSubview(button)
  }

  func setInvisibleOnShare(_ hidden: Bool) {
    GlassNotch.setInvisibleOnShare(hidden, on: window)
    if !hidden && window.sharingType != .readOnly {
      let old = window
      let wasVisible = old.isVisible
      let content = old.contentView
      let frame = old.frame
      let level = old.level
      let behavior = old.collectionBehavior
      old.contentView = nil
      old.orderOut(nil)

      let fresh = NSPanel(
        contentRect: frame,
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false)
      fresh.isOpaque = false
      fresh.backgroundColor = .clear
      fresh.hidesOnDeactivate = false
      fresh.hasShadow = false
      fresh.level = level
      fresh.collectionBehavior = behavior
      fresh.sharingType = .readOnly
      fresh.contentView = content
      window = fresh
      if wasVisible { fresh.orderFrontRegardless() }
    }
  }
  func track(_ host: Writer) {
    owner = host
    update(at: mouse())
    guard timer == nil else { return }
    timer = Timer.scheduledTimer(withTimeInterval: 1 / 24, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        self.update(at: self.mouse())
      }
    }
  }
  func stop() {
    timer?.invalidate()
    timer = nil
    current = nil
    window.orderOut(nil)
  }
  func update(at location: CGPoint) {
    guard let owner, !owner.replies.isEmpty else {
      stop()
      return
    }
    // Always the answer in front, where it is now: another one may have come, or the bar grown.
    guard let reply = owner.replies.last else { return }
    let frame = reply.restingFrame
    let over = frame.contains(location)
    owner.holdReply(over || window.isVisible && window.frame.contains(location))
    let near =
      current === reply
      && (frame.insetBy(dx: -3, dy: -4).contains(location)
        || window.frame.insetBy(dx: -4, dy: -5).contains(location))
    guard over || near else {
      if current != nil {
        window.orderOut(nil)
        current = nil
      }
      return
    }
    let place = corner(of: reply, owner)
    if window.frame.origin != place { window.setFrameOrigin(place) }
    guard current !== reply || !window.isVisible else { return }
    window.level = NSWindow.Level(
      rawValue: (reply.hung ? NSWindow.Level.statusBar : .floating).rawValue + 1)
    current = reply
    window.orderFrontRegardless()
  }

  private func corner(of reply: ReplyPanel, _ owner: Writer) -> CGPoint {
    let frame = reply.restingFrame
    // The margin right of the words is kept free for it.
    if reply.hung { return CGPoint(x: frame.maxX - 29, y: frame.maxY - reply.hungHeight - 31) }
    let raised = frame.maxY + 2
    let clear =
      raised + 21 < (reply.pane.screen?.visibleFrame.maxY ?? 0)
      && !owner.win.frame.intersects(CGRect(x: frame.minX, y: raised, width: 24, height: 22))
    return CGPoint(x: frame.minX + (clear ? 4 : -8), y: clear ? raised : frame.maxY - 15)
  }
  @objc func dismiss() {
    guard let owner, current != nil, let front = owner.replies.last else { return }
    stop()
    owner.closeReply(front)
    if !owner.replies.isEmpty { track(owner) }
  }
}

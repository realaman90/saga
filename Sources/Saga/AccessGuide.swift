import AppKit

// The entire file row is a native drag source, including its text and margins.
// The pasteboard gets only the running application URL, never a bitmap or label.
final class SagaDropTile: NSView, NSDraggingSource {
  override var mouseDownCanMoveWindow: Bool { false }
  override var intrinsicContentSize: NSSize { NSSize(width: 500, height: 44) }
  weak var setup: Setup?
  var title = "" { didSet { needsDisplay = true } }
  private var dragging = false
  private var origin: NSPoint?
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
  override func accessibilityPerformPress() -> Bool {
    guard let setup else { return false }
    setup.openCurrentPane()
    return true
  }
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9)
    let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    NSColor(white: dark ? 0.095 : 1, alpha: dark ? 0.91 : 0.88).setFill()
    path.fill()
    SagaArtwork.icon.draw(in: NSRect(x: 10, y: bounds.midY - 14, width: 28, height: 28))
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineBreakMode = .byTruncatingMiddle
    let label = NSAttributedString(
      string: title,
      attributes: [
        .font: NSFont.systemFont(ofSize: 15, weight: .medium),
        .foregroundColor: dark ? NSColor.white : NSColor.black,
        .paragraphStyle: paragraph,
      ])
    let height = ceil(label.size().height)
    label.draw(
      in: NSRect(
        x: 49, y: bounds.midY - height / 2, width: max(0, bounds.width - 63), height: height))
  }
  static func writer(_ app: URL) -> NSURL? {
    guard app.isFileURL, app.pathExtension == "app" else { return nil }
    return app as NSURL
  }
  override func mouseDown(with event: NSEvent) {
    origin = event.locationInWindow
    dragging = false
  }
  override func mouseUp(with event: NSEvent) {
    if !dragging, origin != nil { setup?.openCurrentPane() }
    origin = nil
  }
  override func mouseDragged(with event: NSEvent) {
    guard let origin, !dragging, let setup, let writer = Self.writer(setup.permissionBundle) else {
      return
    }
    let current = event.locationInWindow
    guard hypot(origin.x - current.x, origin.y - current.y) >= 3 else { return }
    let item = NSDraggingItem(pasteboardWriter: writer)
    let preview = NSImage(size: bounds.size)
    if let bitmap = bitmapImageRepForCachingDisplay(in: bounds) {
      cacheDisplay(in: bounds, to: bitmap)
      preview.addRepresentation(bitmap)
      item.setDraggingFrame(bounds, contents: preview)
    } else {
      let point = convert(current, from: nil)
      item.setDraggingFrame(
        NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32), contents: SagaArtwork.icon)
    }
    dragging = true
    self.origin = nil
    setup.draggingFile = true
    let session = beginDraggingSession(with: [item], event: event, source: self)
    session.animatesToStartingPositionsOnCancelOrFail = true
    setup.openCurrentPane(dragging: true)
  }
  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    context == .outsideApplication ? [.copy, .generic, .link] : []
  }
  func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    // Drop success does not prove that the user or macOS approved the grant.
    dragging = false
    setup?.finishDrag(at: screenPoint, accepted: !operation.isEmpty)
  }
}

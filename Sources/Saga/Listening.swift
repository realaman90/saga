import AppKit

// Meter only. Keep neither the audio nor the transcript in the UI.
final class LevelMeter {
  private let lock = NSLock()
  private var amplitude: CGFloat = 0

  func push(_ samples: UnsafeBufferPointer<Int16>) {
    guard !samples.isEmpty else { return }
    let energy = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
    let rms = sqrt(energy / Double(samples.count)) / 32768
    lock.lock()
    amplitude = max(amplitude, min(1, sqrt(max(0, rms - 0.002) * 9)))
    lock.unlock()
  }
  func read() -> CGFloat {
    lock.lock()
    defer { lock.unlock() }
    let result = amplitude
    amplitude *= 0.76
    return result
  }
}

// Read the signed app's icon once. This keeps the listening badge and the
// permission guide in sync, even when the OS icon cache still has an old build.
@MainActor enum SagaArtwork {
  static let icon: NSImage =
    Bundle.main.url(forResource: "Saga", withExtension: "icns")
    .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage
}

final class VoiceGlyph: NSButton {
  enum Style { case badge, bars }
  var style: Style = .badge
  private var strength: CGFloat = 0
  private var phase: CGFloat = 0

  func update(level: CGFloat, time: TimeInterval, reduceMotion: Bool) {
    let next = reduceMotion ? 0 : min(1, max(0, level))
    let clock: CGFloat = reduceMotion ? 0 : time
    guard next != strength || clock != phase else { return }
    strength = next
    phase = clock
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    let cx = bounds.midX
    let cy = bounds.midY
    if style == .bars {
      NSColor.white.setFill()
      for i in 0...3 {
        let level = strength * (0.76 + 0.24 * sin(phase * 9 + CGFloat(i) * 1.65))
        let height = (i == 1 || i == 2 ? 8 : 4) + level * 10
        let box = CGRect(
          x: cx + CGFloat(i) * 4.5 - 8, y: cy - height / 2, width: 2.5, height: height)
        NSBezierPath(roundedRect: box, xRadius: 1.25, yRadius: 1.25).fill()
      }
      return
    }
    // Only the light around the S+ moves. Keep the artwork at a stable size
    // and position so the small plus and pointer stay crisp on every frame.
    let size = min(bounds.width, bounds.height)
    let side = size - 6
    let box = NSRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
    let pulse = (sin(phase * 2.8) + 1) / 2
    let light = 0.14 + 0.08 * pulse + strength * 0.7
    let cyan = NSColor(srgbRed: 0.16, green: 0.86, blue: 1, alpha: light)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = cyan
    shadow.shadowBlurRadius = 3 + strength * 2
    shadow.shadowOffset = .zero
    shadow.set()
    SagaArtwork.icon.draw(
      in: box, from: .zero, operation: .sourceOver, fraction: 1,
      respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    NSGraphicsContext.restoreGraphicsState()
  }
}

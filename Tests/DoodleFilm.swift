import AppKit
import Metal
import QuartzCore

extension NativeChecks {
  /// How a character really comes: the same layers and moves as on the screen, frame by frame, but
  /// without showing a window. It ends up in .build/doodles-film.png.
  @MainActor static func doodleFilm() throws {
    try withDoodles { book in
      guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
        return print("No graphics here, so no film of the characters.")
      }
      let names: [DoodleName] = [.cat, .mouse, .frog, .bird, .peek, .eyes]
      let times: [Double] = [0.03, 0.25, 0.5, 0.8, 1.3, 5]
      let cell = 200
      let page = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: cell * 2 * times.count, pixelsHigh: cell * 2 * names.count,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
      let context = NSGraphicsContext(bitmapImageRep: page)!.cgContext
      context.setFillColor(NSColor(red: 0.55, green: 0.72, blue: 0.86, alpha: 1).cgColor)
      context.fill(CGRect(x: 0, y: 0, width: page.pixelsWide, height: page.pixelsHigh))
      for (row, name) in names.enumerated() {
        guard let doodle = book.drawing(name, pet: nil) else { throw Stop.noTarget }
        var style = DoodleStyle()
        if doodle.seat == .wrap { style.wraps = (CGSize(width: 96, height: 40), 200) }
        let view = DoodleView(
          doodle, size: 150, style: style, face: book.face, reduceMotion: false)
        let start = CACurrentMediaTime()
        view.arrive(after: 0)
        // Without a visible window the view also paints itself, finished. On the screen it doesn't,
        // so this films only its layers. They count from the top, as the view does.
        guard let stage = view.layer?.sublayers?.first else { throw Stop.noTarget }
        let layer = CALayer()
        layer.isGeometryFlipped = true
        layer.bounds = view.bounds
        layer.addSublayer(stage)
        let size = CGSize(width: ceil(view.frame.width) * 2, height: ceil(view.frame.height) * 2)
        let plan = MTLTextureDescriptor.texture2DDescriptor(
          pixelFormat: .bgra8Unorm, width: Int(size.width), height: Int(size.height), mipmapped: false)
        plan.usage = [.renderTarget, .shaderRead]
        plan.storageMode = .shared
        let root = CALayer()
        root.frame = CGRect(origin: .zero, size: size)
        // Twice as big, around the lower left corner.
        let zoom = CALayer()
        zoom.anchorPoint = .zero
        zoom.bounds = CGRect(origin: .zero, size: view.frame.size)
        zoom.transform = CATransform3DMakeScale(2, 2, 1)
        root.addSublayer(zoom)
        layer.anchorPoint = .zero
        layer.position = .zero
        zoom.addSublayer(layer)
        // Its clock stands still and is set by hand, so a slow Mac films the same thing.
        root.speed = 0
        root.timeOffset = start
        var inked: [Int] = []
        for (column, time) in times.enumerated() {
          guard let texture = device.makeTexture(descriptor: plan) else { throw Stop.noTarget }
          let renderer = CARenderer(
            mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
          root.timeOffset = start + time
          renderer.layer = root
          renderer.bounds = root.bounds
          CATransaction.flush()
          renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
          renderer.addUpdate(renderer.bounds)
          renderer.render()
          renderer.endFrame()
          renderer.layer = nil
          let fence = queue.makeCommandBuffer()!
          fence.commit()
          fence.waitUntilCompleted()
          let row4 = texture.width * 4
          var bytes = [UInt8](repeating: 0, count: row4 * texture.height)
          texture.getBytes(
            &bytes, bytesPerRow: row4,
            from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
          inked.append(stride(from: 3, to: bytes.count, by: 16).filter { bytes[$0] > 128 }.count)
          let image = CGImage(
            width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: row4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(
              rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent)!
          let box = CGRect(
            x: column * cell * 2, y: (names.count - 1 - row) * cell * 2, width: cell * 2, height: cell * 2)
          let fit = min(box.width / size.width, box.height / size.height, 1)
          // The renderer writes the lowest line first.
          context.saveGState()
          context.translateBy(x: box.midX, y: box.midY)
          context.scaleBy(x: fit, y: -fit)
          context.draw(
            image,
            in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
          context.restoreGState()
        }
        // First only the eyes, then everything else around them.
        guard inked[0] > 0, inked[0] * 10 < inked[5] * (name == .eyes ? 9 : 4) else {
          fatalError("\(name) does not draw itself: \(inked)")
        }
      }
      try page.representation(using: .png, properties: [:])?
        .write(to: URL(fileURLWithPath: ".build/doodles-film.png"))
      print("The film is in .build/doodles-film.png")
    }
  }
}

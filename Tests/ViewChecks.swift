import AppKit
import CoreText
import ImageIO

extension NativeChecks {
  static func sampleView(
    dark: Bool = false, marks: [CGRect], scale: Int = 2,
    hidden: Bool = false, partial: Bool = false
  ) throws -> Frame {
    let width = 840
    let height = 544
    guard
      let ctx = CGContext(
        data: nil, width: width * scale, height: height * scale,
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw Stop.screen }
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    ctx.setFillColor(gray: dark ? 0.1 : 0.99, alpha: 1)
    ctx.fill(
      CGRect(x: 0, y: 0, width: partial ? width / 2 : width, height: partial ? height / 2 : height))
    ctx.setStrokeColor(gray: dark ? 0.95 : 0.15, alpha: 1)
    ctx.setLineWidth(2.5)
    for (index, box) in marks.enumerated() {
      if index % 2 == 0 {
        ctx.setFillColor(red: 0.68, green: 0.6, blue: 0.92, alpha: 1)
      } else {
        ctx.setFillColor(red: 0.44, green: 0.83, blue: 0.84, alpha: 1)
      }
      ctx.addPath(CGPath(roundedRect: box, cornerWidth: 7, cornerHeight: 7, transform: nil))
      ctx.drawPath(using: .fillStroke)
    }
    guard let image = ctx.makeImage() else { throw Stop.screen }
    return Frame(
      pixels: image, bounds: CGRect(x: -842, y: 54, width: width, height: height), display: 1,
      protectedBackground: hidden)
  }

  static func cropChecks() throws {
    let partial = try sampleView(marks: [], partial: true)
    precondition(!WindowPixels.complete(partial.pixels))
    let a = CGRect(x: 120, y: 106, width: 170, height: 68)
    let b = CGRect(x: 332, y: 106, width: 118, height: 68)
    let arrow = CGRect(x: 293, y: 138, width: 38, height: 3)
    let tool = CGRect(x: 145, y: 16, width: 320, height: 45)
    let distant = CGRect(x: 605, y: 349, width: 175, height: 80)
    let box = a.union(b).offsetBy(dx: -842, dy: 54)
    let toolbar = tool.offsetBy(dx: -842, dy: 54)
    let folder = try memoryFiles().root.deletingLastPathComponent()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: folder) }
    let output = DiagramFile(folder: folder)
    var first: DiagramCrop?
    for dark in [true, false] {
      for scale in [1, 2] {
        let frame = try sampleView(dark: dark, marks: [a, b, arrow, tool], scale: scale)
        precondition(WindowPixels.complete(frame.pixels))
        let crop = try DiagramCrop(frame: frame, area: frame.bounds, avoiding: [toolbar])
        precondition(crop.ink.contains(box) && crop.region.contains(crop.ink))
        precondition(abs(crop.ink.width - box.width) < 6 && abs(crop.ink.minY - box.minY) < 3)
        precondition(!crop.region.intersects(toolbar) && crop.region.width <= box.width + 32)
        if let first { precondition(first.sameLayout(as: crop)) }
        first = crop
        let image = try frame.crop(in: crop.region).0
        precondition(abs(Double(image.width) - crop.region.width * Double(scale)) <= 2)
        let data = try DiagramFile.png(image)
        let id = UUID()
        let url = try output.save(data, width: image.width, height: image.height, id: id)
        precondition(url.pathExtension == "png" && url.lastPathComponent.hasPrefix("Saga Diagram "))
        try require(try Data(contentsOf: url) == data)
        let meta = try fm.attributesOfItem(atPath: url.path)
        precondition((meta[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        precondition(!DiagramFile.valid(data, width: image.width + 1, height: image.height))
        precondition(
          (try? output.save(data, width: image.width, height: image.height, id: id)) == nil)
        precondition(
          (try? output.save(Data([1, 2, 3]), width: image.width, height: image.height)) == nil)
        let linkID = UUID()
        let name = "Saga Diagram " + linkID.uuidString.prefix(8) + ".png"
        try fm.createSymbolicLink(
          at: folder.appendingPathComponent(String(name)), withDestinationURL: url)
        precondition(
          (try? output.save(data, width: image.width, height: image.height, id: linkID)) == nil)
        try require(try Data(contentsOf: url) == data)
        let indirect = folder.appendingPathComponent(UUID().uuidString)
        try fm.createSymbolicLink(at: indirect, withDestinationURL: folder)
        precondition(
          (try? DiagramFile(folder: indirect).save(data, width: image.width, height: image.height))
            == nil)
      }
    }
    for marks in [
      [], [tool], [a, b, distant],
      (0..<26).map { CGRect(x: 100 + 10 * $0, y: 168, width: 6, height: 9) },
    ] {
      let frame = try sampleView(marks: marks)
      precondition((try? DiagramCrop(frame: frame, area: frame.bounds, avoiding: [toolbar])) == nil)
    }
    let frame = try sampleView(marks: [a, b, arrow])
    precondition((try? DiagramCrop(frame: frame, area: frame.bounds, avoiding: [box])) == nil)
    let protected = try sampleView(marks: [a, b], hidden: true)
    precondition((try? DiagramCrop(frame: protected, area: protected.bounds, avoiding: [])) == nil)
    let subsection = frame.bounds.insetBy(dx: 75, dy: 75)
    let clipped = try DiagramCrop(frame: frame, area: subsection, avoiding: [])
    precondition(clipped.ink.contains(box) && first?.sameLayout(as: clipped) == true)
  }

  // Use only generated type, including a sensitive label outside the
  // intended selection. Never open a window or read from the display.
  static func cropTextChecks() async throws {
    let bounds = CGRect(x: 0, y: 0, width: 720, height: 128)
    guard let ctx = CGContext(
      data: nil, width: 720, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw Stop.screen }
    ctx.setFillColor(gray: 1, alpha: 1)
    ctx.fill(bounds)
    for (x, label) in [(25, "Sketch"), (378, "PIN 48213")] {
      ctx.textPosition = CGPoint(x: x, y: 48)
      let text = NSAttributedString(string: label, attributes: [
        .font: CTFontCreateWithName("Helvetica" as CFString, 46, nil),
        .foregroundColor: CGColor(gray: 0, alpha: 1),
      ])
      CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
    }
    guard let image = ctx.makeImage() else { throw Stop.screen }
    let frame = Frame(pixels: image, bounds: bounds, display: 1, protectedBackground: false)
    let safe = CGRect(x: 0, y: 0, width: 320, height: 128)
    let output = try await DiagramFile.checkedCrop(frame, region: safe)
    precondition(DiagramFile.valid(output.bytes, width: 320, height: 128))
    do {
      _ = try await DiagramFile.checkedCrop(frame, region: bounds)
      preconditionFailure("A real code inside the local crop should interrupt the save")
    } catch Stop.sensitive {}
    let protected = Frame(pixels: image, bounds: bounds, display: 1, protectedBackground: true)
    do {
      _ = try await DiagramFile.checkedCrop(protected, region: safe)
      preconditionFailure("A protected capture should not be saved")
    } catch Stop.sensitive {}
  }

  @MainActor static func viewPolicyChecks() async throws {
    let defaults = UserDefaults.forTest()
    let scratch = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: scratch.root.deletingLastPathComponent()) }
    let prefs = Preferences(
      defaults: defaults, vault: TestVault(), memory: MemoryStore(files: scratch))
    for provider in [Provider.openAI, .ollama] {
      try prefs.save(
        provider, credential: Credential("fixture-" + UUID().uuidString, for: provider))
    }
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    prefs.chooseQuick(.ollama, model: "clef-2:35b-a3b")
    prefs.share(true)
    for delegated in [false, true] {
      var answers = [Payload]()
      if delegated {
        prefs.selectMode(.native, live: .openAI)
        prefs.setLiveTask(true)
      }
      let live =
        delegated
        ? LiveTurn(
          settings: prefs, video: false, id: "test",
          frame: { _ in preconditionFailure("image was not requested") },
          respond: { _, reply in answers.append(reply) }) : nil
      let network = FixtureTransport()
      network.replies = [
        message(#"{"op":"zoomOut"}"#), judgement("c1"),
        message(#"{"op":"press","target":"zoom-2"}"#),
        message(#"{"op":"screenshot","target":"diagram"}"#),
      ]
      let brain = try Brain(preferences: prefs, transport: network, bundle: policy, liveTurn: live)
      precondition(brain.quick)
      let step = try await brain.ask([
        "mode": "live", "input": "voice", "sharing": delegated ? "map" : "display",
        "quick": brain.quick,
        "text": "Zoom out a little and then screenshot this diagram.",
        "recentTurns": [["request": "Explain previous wording", "outcome": "answered"]],
      ])
      precondition(
        step["op"] == "inspectZoom" && step["turn"] == "1" && step["deferScreen"] == "true")
      let change = try await brain.ask([
        "turn": 1, "controls": [String](), "result": "observed",
        "zoomControls": [
          ["id": "zoom-1", "label": "Zoom in", "source": "document"],
          ["id": "zoom-2", "label": "Zoom out", "source": "document"],
        ],
      ])
      precondition(
        change["op"] == "zoomOut" && change["target"] == "zoom-2" && change["turn"] == "2")
      let shot = try await brain.ask([
        "turn": 2, "controls": [String](), "result": "changed",
        "zoomed": ["id": "zoom-2", "op": "zoomOut", "evidence": "percentage"],
      ])
      precondition(shot["op"] == "screenshot" && shot["target"] == "diagram" && shot["turn"] == "3")
      let done = try await brain.ask([
        "turn": 3, "controls": [String](), "result": "saved",
        "capture": [
          "scope": "diagram", "destination": "desktop", "format": "png", "verified": true,
        ] as Payload,
      ])
      precondition(done["type"] == "complete")
      brain.close()
      live?.finish(verified: true)
      precondition(answers.count == (delegated ? 1 : 0))
      if delegated { precondition(answers.first?["status"] as? String == "verified") }
      precondition(network.calls.count == 4 && prefs.latest?.plannerCount == 3)
      precondition(
        prefs.latest?.frames == 0 && prefs.latest?.decisionCount == 1
          && prefs.latest?.suggestions == 1)
      for (i, request) in network.calls.enumerated() {
        let body = String(decoding: request.httpBody!, as: UTF8.self)
        precondition(
          !body.contains("previous wording") && !body.contains("image_url")
            && !body.contains("data:image"))
        if i == 1 {
          precondition(body.contains("clef-2:35b-a3b") && !body.contains("screenshot this diagram"))
        } else {
          precondition(body.contains("gpt-6.2-sol"))
        }
      }
    }
  }

  @MainActor static func viewChecks() async throws {
    precondition(ZoomReceipt(direction: .zoomOut, percent: 90).message == "Zoomed out to 90%.")
    precondition(ZoomReceipt(direction: .zoomIn, percent: nil).message == "Zoomed in one step.")
    let original = "https://studio.example/board?view=1#shape"
    let beforePlan = ViewDocument(URL(string: original))
    precondition(beforePlan == ViewDocument(original))
    for changed in [
      "https://studio.example/board?view=2#shape",
      "https://studio.example/board?view=1#other", "https://other.example/board",
    ] {
      precondition(beforePlan != ViewDocument(changed))
    }
    precondition(beforePlan != ViewDocument(nil))
    for name in ["Zoom Out", "decrease zoom", "Zoom out (⌘-)", "Zoom out — Ctrl+-"] {
      precondition(ZoomDirection.label(name) == .zoomOut)
    }
    for name in ["Zoom In", "Increase zoom", "Zoom In (Command +)"] {
      precondition(ZoomDirection.label(name) == .zoomIn)
    }
    for name in ["Zoom", "Zoom out and mail", "Delete", "−", "Zoom out of account", "Reset zoom"] {
      precondition(ZoomDirection.label(name) == nil)
    }
    precondition(ZoomDirection.symbol("−") == .zoomOut && ZoomDirection.symbol("+") == .zoomIn)
    precondition(
      ZoomDirection.reading("Zoom level: 95.5%") == 95.5 && ZoomDirection.reading("139% off") == nil
    )
    precondition(ZoomDirection.disclosure(["Zoom: 100%", "Zoom: 100%"]) == 100)
    precondition(ZoomDirection.disclosure(["Zoom", "85%"]) == 85)
    for labels in [
      ["100%"], ["Zoom"], ["Opacity", "100%"], ["Zoom: 100%", "Zoom: 90%"],
      ["Zoom: 110%", "Upload"], ["100% off"], ["Zoom: 0%"],
    ] {
      precondition(ZoomDirection.disclosure(labels) == nil)
    }
    let trigger = CGRect(x: 16, y: 711, width: 60, height: 36)
    let choices = CGRect(x: 16, y: 509, width: 213, height: 194)
    precondition(ZoomControl.adjacent(choices, to: trigger))
    precondition(!ZoomControl.adjacent(choices.offsetBy(dx: 400, dy: 0), to: trigger))
    let surface = CGRect(x: -830, y: 120, width: 820, height: 640)
    func layer(_ role: String, _ count: Int, _ box: CGRect? = nil, subrole: String = "") -> ZoomControl.Layer? {
      ZoomControl.layer(DestinationKind(role, subrole), box: box ?? surface, region: surface, count: count)
    }
    precondition(layer("AXGroup", 1) == .wrapper)
    precondition(layer("AXCanvas", 0) == .drawing && layer("AXImage", 0) == .drawing)
    precondition(layer("AXGroup", 0) == nil && layer("AXGroup", 2) == nil)
    precondition(layer("AXButton", 1) == nil && layer("AXImage", 1) == nil)
    precondition(layer("AXGroup", 1, subrole: "AXDialog") == nil)
    precondition(layer("AXGroup", 1, trigger) == nil && layer("AXImage", 0, choices) == nil)
    let caption = DestinationKind("AXStaticText", "")
    precondition(ZoomControl.backgroundText(caption, bounds: choices, over: trigger))
    precondition(!ZoomControl.backgroundText(caption, bounds: trigger, over: trigger))
    precondition(!ZoomControl.backgroundText(caption, bounds: nil, over: trigger))
    precondition(!ZoomControl.backgroundText(DestinationKind("AXLink", ""), bounds: choices, over: trigger))
    let meter = ZoomMeter(box: CGRect(x: 100, y: 180, width: 60, height: 40), value: 100)
    precondition(meter.nearby(CGRect(x: 69, y: 180, width: 30, height: 38)))
    precondition(!meter.nearby(CGRect(x: 69, y: 245, width: 30, height: 38)))
    let rect = CGRect(x: 1, y: 25, width: 120, height: 60)
    let shrink = CGRect(x: 45, y: 100, width: 108, height: 54)
    precondition(ScaleEvidence.change(rect, shrink, .zoomOut) == 0.9)
    precondition(ScaleEvidence.change(rect, shrink, .zoomIn) == nil)
    precondition(ScaleEvidence.change(rect, rect.offsetBy(dx: 80, dy: 0), .zoomOut) == nil)
    precondition(
      ScaleEvidence.change(rect, CGRect(x: 1, y: 1, width: 108, height: 60), .zoomOut) == nil)
    precondition(ScaleEvidence.text(["a": rect], ["a": shrink], .zoomOut) == nil)
    precondition(
      ScaleEvidence.text(["a": rect, "b": rect], ["a": shrink, "b": shrink], .zoomOut) == 0.9)
    try cropChecks()
    try await cropTextChecks()
    try await viewPolicyChecks()
    print(
      "Zoom evidence, isolated PNG crops, verified writes and both Sol + Clef routes passed with fixtures."
    )
  }
}

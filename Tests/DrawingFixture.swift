import AppKit

// No window is ordered on screen. Exercise AppKit button actions,
// the real renderer and the same pixel proof used by the Mac operator.
@MainActor private final class DrawingFixture: NSView {
  let menuButton = NSButton(title: "More tools", target: nil, action: nil)
  let clear = NSButton(title: "Clear drawing", target: nil, action: nil)
  let confirm = NSButton(title: "Clear", target: nil, action: nil)
  var dialog = false
  var removed = false
  var selected = false
  var noEffect = false
  var presses = [String]()

  init(scale: CGFloat) {
    super.init(frame: CGRect(x: 0, y: 0, width: 500 * scale, height: 275 * scale))
    menuButton.target = self
    menuButton.action = #selector(reveal)
    clear.target = self
    clear.action = #selector(ask)
    confirm.target = self
    confirm.action = #selector(approve)
    clear.isHidden = true
    confirm.isHidden = true
    for button in [menuButton, clear, confirm] { addSubview(button) }
  }
  required init?(coder: NSCoder) { nil }

  @objc private func reveal() {
    presses.append("menuButton")
    clear.isHidden = false
  }
  @objc private func ask() {
    presses.append("clear")
    clear.isHidden = true
    dialog = true
    confirm.isHidden = false
  }
  @objc private func approve() {
    guard dialog else { return }
    presses.append("confirm")
    removed = !noEffect
    dialog = false
    confirm.isHidden = true
  }

  func capture() throws -> DrawingSample {
    let frame = Frame(pixels: try render(), bounds: bounds, display: 0, protectedBackground: false)
    return try DrawingSample(frame: frame, region: bounds)
  }

  func render() throws -> CGImage {
    let w = Int(bounds.width)
    let h = Int(bounds.height)
    guard
      let context = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw Stop.screen }
    context.setFillColor((selected ? NSColor.black : NSColor.white).cgColor)
    context.fill(bounds)
    context.scaleBy(x: bounds.width / 500, y: bounds.height / 275)
    if !removed {
      context.setStrokeColor((selected ? NSColor.white : NSColor.black).cgColor)
      if selected {
        context.stroke(CGRect(x: 18, y: 39, width: 182, height: 149))
        context.setFillColor(NSColor.systemPurple.cgColor)
        for x: CGFloat in [14, 196] {
          for y: CGFloat in [35, 184] { context.fill(CGRect(x: x, y: y, width: 8, height: 8)) }
        }
      }
      context.setLineWidth(2)
      for x: CGFloat in [24, 290] { context.stroke(CGRect(x: x, y: 45, width: 170, height: 137)) }
      context.move(to: CGPoint(x: 204, y: 111))
      context.addLine(to: CGPoint(x: 275, y: 111))
      context.addLine(to: CGPoint(x: 258, y: 119))
      context.move(to: CGPoint(x: 275, y: 111))
      context.addLine(to: CGPoint(x: 258, y: 103))
      context.strokePath()
    }
    // Distinct views let the transport test detect reuse of the initial
    // image after opening the menu or revealing a confirmation.
    if !clear.isHidden || dialog {
      context.setFillColor(NSColor.systemIndigo.cgColor)
      let box = dialog ? CGRect(x: 125, y: 80, width: 250, height: 110)
        : CGRect(x: 8, y: 192, width: 148, height: 46)
      context.fill(box)
      context.setFillColor(NSColor.white.cgColor)
      context.fill(box.insetBy(dx: 18, dy: box.height / 2 - 4))
    }
    guard let image = context.makeImage() else { throw Stop.screen }
    return image
  }
}

extension NativeChecks {
  // Use the real speech token parser without opening a socket. A partial
  // hypothesis and translation must never become part of the task goal.
  static func drawingCommand() throws -> String {
    var speech = SonioxResult()
    let partial = try speech.receive(Data(
      #"{"tokens":[{"text":"Open the menu","is_final":false},{"text":"Clear the","is_final":true}]}"#.utf8))
    precondition(partial == nil)
    let final = try speech.receive(Data(
      #"{"tokens":[{"text":" entire drawing","is_final":true},{"text":"other","translation_status":"translation","is_final":true},{"text":"<end>","is_final":true}],"finished":true}"#.utf8))
    var turn = SpeechTurn()
    let version = turn.begin()
    guard let final, let text = turn.final(final, version: version),
      text == "Clear the entire drawing" else { throw Stop.model }
    return text
  }

  // Run the same task through the actual wire/adapter and policy code with
  // scripted replies. The view and its AppKit actions never enter a window.
  @MainActor static func drawingRoutes() async throws {
    let defaults = UserDefaults.forTest()
    let scratch = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: scratch.root.deletingLastPathComponent()) }
    let prefs = Preferences(
      defaults: defaults, vault: TestVault(), memory: MemoryStore(files: scratch))
    for provider in [Provider.openAI, .ollama] {
      try prefs.save(provider, credential: Credential("fixture-" + UUID().uuidString, for: provider))
    }
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    prefs.chooseQuick(.ollama, model: "clef-2:35b-a3b")
    prefs.share(true)

    for status in [LiveViewStatus.sharing, .unavailable] {
      for route in ["standard", "client", "automatic", "guided", "guided-live",
        "guided-window", "guided-window-live", "guided-off", "guided-off-live"] {
        let automatic = route == "automatic"
        let guided = route.hasPrefix("guided")
        let inspect = !guided || route.hasPrefix("guided-window") || route.hasPrefix("guided-off")
        let shared = !route.hasPrefix("guided-off")
        let includeWindow = guided && shared && status == .sharing
        let native = automatic || route == "client" || route.hasSuffix("-live")
        prefs.selectMode(native ? .native : .standard, live: .openAI)
        prefs.setLiveTask(native && !automatic)
        prefs.chooseQuick(.ollama, model: guided || automatic ? "clef-2:35b-a3b" : "nimble")
        prefs.share(shared)
        precondition(prefs.usesVisualDecision == guided)
        let scripted = [
          !inspect ? #"{"op":"observe"}"# : #"{"op":"inspectUI","next":["menu"]}"#,
          #"{"op":"click","target":"More tools"}"#,
          #"{"op":"press","target":"Clear drawing Shift Option C"}"#,
          #"{"op":"press","target":"button-2-1"}"#,
          #"{"op":"press","target":"Clear"}"#,
        ]
        let network = FixtureTransport()
        var supplied = 0
        var verified = false
        weak var waiting: LiveTurn?
        let live: LiveTurn? = native ? LiveTurn(
          settings: prefs, video: shared, id: "initial",
          frame: { _ in preconditionFailure("An inspection does not need a picture") },
          respond: { _, output in
            if output["status"] as? String == "verified" {
              verified = true
              return
            }
            guard automatic, let ticket = output["ticket"] as? String,
              supplied < scripted.count, let waiting else { preconditionFailure() }
            supplied += 1
            let call = LiveWire.Call(
              id: "step-\(supplied)", ticket: ticket, instruction: scripted[supplied - 1])
            precondition(waiting.accept(call))
          }) : nil
        waiting = live
        live?.updateView(status)
        if !automatic {
          network.replies = scripted.map(message)
          if guided {
            // A replan for an invented shortcut cannot trigger a second helper call.
            network.replies.insert(judgement("c0"), at: 4)
            network.replies.insert(judgement("c0"), at: 2)
          }
          network.replies.insert(judgement("c0"), at: 1)
        }
        let brain = try Brain(preferences: prefs, transport: network, bundle: policy, liveTurn: live)
        precondition(brain.quick == !automatic)
        let drawing = DrawingFixture(scale: 1)
        drawing.selected = status == .unavailable
        let baseline = try drawing.capture()
        let text = native ? "Clear the entire drawing" : try drawingCommand()
        // A real encoded image from the fixture, never from a desktop.
        // The image reader result is scripted independently below.
        let raster = NSBitmapImageRep(cgImage: try drawing.render())
        var frames = [String]()
        let saveExample = route == "guided" && drawing.selected
          && CommandLine.arguments.contains("--preview")
        if saveExample {
          try raster.representation(using: .png, properties: [:])!.write(
            to: root.appendingPathComponent("drawing-before.png"))
        }
        let step = try await brain.ask([
          "mode": "live", "text": text, "input": "voice", "sharing": shared ? "display" : "map",
          "quick": brain.quick,
        ])
        precondition(step["op"] == (!inspect ? "observe" : "inspectUI"))
        precondition(step["inspectWindow"] == (guided && shared && inspect ? "true" : nil))
        var state = DrawingProgress()
        state.inspect(hasDrawing: true, request: text)
        var packet: Payload = ["turn": 1, "controls": [String](), "result": "observed"]
        for (index, control) in [drawing.menuButton, drawing.clear, drawing.confirm].enumerated() {
          let id = "button-\(index + 1)-1"
          guard
            let button = ButtonPolicy.offer(
              names: [control.title], role: kAXButtonRole, disclosure: index == 0,
              selected: nil, palette: false, drawing: true, singleSelection: false,
              direct: false, dialog: index == 2, whole: ButtonPolicy.wholeDrawing(text))
          else { throw Stop.drawingControl }
          packet["buttons"] = [button.wire(id)]
          var boxes = ControlGeometry(application: "Studio")
          if guided && index == 0 {
            let other: Payload = ["id":"button-1-2", "role":"tool", "label":"rectangle",
              "effect":"select", "review":false]
            packet["buttons"] = [button.wire(id), other]
            boxes.buttons = [id: CGRect(x:-300,y:30,width:95,height:35),
              "button-1-2": CGRect(x:40,y:30,width:110,height:35)]
          }
          if guided && shared {
            let frame = NSBitmapImageRep(cgImage: try drawing.render())
            let jpg = frame.representation(using: .jpeg, properties: [:])!.base64EncodedString()
            precondition(jpg.hasPrefix("/9j/") && !frames.contains(jpg))
            frames.append(jpg)
            var fresh = 0
            let checked = try await ScreenCheck.observation(
              until: .now.advanced(by: .seconds(2)), closeUp: true, observing: true,
              visualQuestion: false, hasControls: true, display: { preconditionFailure() },
              isolate: {
                if includeWindow { return { jpg } }
                return { throw Stop.unreadable }
              }, validateControls: { fresh += 1 })
            if let checked {
              precondition(includeWindow && fresh == 0 && checked.isolated)
              packet["image"] = checked.image
              packet["isolated"] = true
            } else {
              precondition(!includeWindow && fresh == 1)
              brain.usedControlsOnly()
            }
          }
          let chosen = try await brain.ask(packet, geometry: boxes)
          precondition(chosen["op"] == "press" && chosen["target"] == id && chosen["confirm"] == nil)
          precondition(chosen["inspectWindow"] == (guided && shared && index < 2 ? "true" : nil))
          precondition(!control.isHidden && control.window == nil)
          control.performClick(nil)
          let effect: String
          switch button.effect {
          case .reveal:
            precondition(!drawing.clear.isHidden && !drawing.removed)
            effect = "revealed"
          case .clear:
            precondition(drawing.dialog && !drawing.confirm.isHidden && !drawing.removed)
            effect = "dialog"
          case .confirmClear:
            let after = try drawing.capture()
            precondition(drawing.removed && baseline.cleared(to: after))
            try require(after.unchanged(try drawing.capture()))
            if saveExample {
              let blank = NSBitmapImageRep(cgImage: try drawing.render())
              try blank.representation(using: .png, properties: [:])!.write(
                to: root.appendingPathComponent("drawing-after.png"))
            }
            effect = "cleared"
          default: preconditionFailure()
          }
          packet = [
            "turn": index + 2, "controls": [String](), "result": "changed",
            "pressed": ["id": id, "effect": effect, "approved": false] as Payload,
          ]
          state.record(packet)
        }
        packet["buttons"] = [Payload]()
        let end = try await brain.ask(packet)
        try state.verifyCompletion()
        precondition(end["type"] == "complete" && drawing.presses == ["menuButton","clear","confirm"])
        live?.finish(verified: true)
        brain.close()
        guard let log = prefs.latest else { throw Stop.bridge }
        precondition(log.sawClear && log.frames == (includeWindow ? 3 : 0))
        precondition(log.liveModel == (native ? .openAI : nil) && log.viewStatus == (native && shared ? status : .off))
        if native { precondition(verified && log.detail.contains("GPT-Live")) }
        if automatic {
          precondition(log.livePlans == 5 && log.requestCount == 0 && network.calls.isEmpty)
          precondition(log.summary.contains("Luna") && !log.summary.contains("0 task calls"))
        } else if guided {
          precondition(log.plannerCount == 5 && log.guidedSteps == 3 && log.decisionCount == 3)
          precondition(log.decisionMaps == 1 && log.decisionWindows == (includeWindow ? 3 : 0))
          precondition(log.controlFallbacks == (shared && !includeWindow ? 3 : 0) && log.suggestions == 3)
          precondition(network.calls.count == 8 && network.replies.isEmpty)
          for (turn, index) in [1,3,6].enumerated() {
            let decision = try wire(network.calls[index])
            let task = String(decoding: network.calls[index+1].httpBody!, as: UTF8.self)
            let proposed = try taskAdvice(network.calls[index+1])
            let context = try JSONSerialization.jsonObject(
              with: Data((decision["state"] as! String).utf8)) as! Payload
            let prior: [String?] = [nil, "revealed", "dialog"]
            precondition(context["goal"] as? String == text)
            precondition(context["lastVerifiedEffect"] as? String == prior[turn])
            let images = decision["images"] as? [String] ?? []
            precondition(!task.contains("iVBOR"))
            precondition(context["application"] as? String == "Studio")
            let jpgs = images.filter { $0.hasPrefix("/9j/") }
            precondition(jpgs == (includeWindow ? [frames[turn]] : []))
            let taskBody = try wire(network.calls[index+1])
            let fields = taskBody["input"] as? [Payload]
            let parts = fields?.flatMap { $0["content"] as? [Payload] ?? [] } ?? []
            let urls = parts.compactMap { $0["image_url"] as? String }
            precondition(urls == jpgs.map { "data:image/jpeg;base64," + $0 })
            if saveExample && turn == 0 {
              try Data(base64Encoded: images[0])!.write(
                to: root.appendingPathComponent("decision-map.png"))
            }
            if turn != 0 { precondition(images.count == jpgs.count) }
            precondition(proposed == ["op":"press","target":"button-\(turn+1)-1"])
          }
          try require(try taskAdvice(network.calls[5]) == nil)
        } else {
          precondition(log.plannerCount == 5 && log.decisionCount == 1 && log.suggestions == 1)
          precondition(network.calls.count == 6 && log.livePlans == 0)
          let match = String(decoding: network.calls[1].httpBody!, as: UTF8.self)
          precondition(match.contains("nimble") && !match.contains(text))
        }
      }
    }
    print("Eighteen offscreen drawing routes passed including paired guidance, isolated images, unreadable image recovery, selected shapes and menu correction.")
  }

  @MainActor static func hiddenDrawing() throws {
    for scale: CGFloat in [0.8, 1, 2] {
      for state in ["direct", "confirmed", "declined", "noEffect"] {
        let drawing = DrawingFixture(scale: scale)
        drawing.noEffect = state == "noEffect"
        let initial = try drawing.capture()
        precondition(drawing.window == nil && drawing.clear.isHidden && drawing.confirm.isHidden)
        drawing.menuButton.performClick(nil)
        precondition(!drawing.clear.isHidden && drawing.confirm.isHidden)
        let offer = ButtonPolicy.offer(
          names: [drawing.clear.title], role: kAXButtonRole, disclosure: false,
          selected: nil, palette: false, drawing: true, singleSelection: false,
          direct: false, dialog: false, warning: state == "confirmed" || state == "declined")!
        var reply = ReviewChoice(offer)
        if offer.review {
          reply.hear("Yes")
          precondition(reply.accepted == nil)
          reply.hear(state == "declined" ? "No" : "Yes, clear this drawing.")
        }
        if !offer.review || reply.accepted == true {
          drawing.clear.performClick(nil)
          precondition(drawing.dialog && !drawing.confirm.isHidden && !drawing.removed)
          let confirm = ButtonPolicy.offer(
            names: [drawing.confirm.title], role: kAXButtonRole, disclosure: false,
            selected: nil, palette: false, drawing: true, singleSelection: false,
            direct: false, dialog: true)
          precondition(confirm?.effect == .confirmClear)
          drawing.confirm.performClick(nil)
        }
        let after = try drawing.capture()
        precondition(initial.cleared(to: after) == (state == "confirmed" || state == "direct"))
        precondition(
          drawing.presses == (state == "declined" ? ["menuButton"] : ["menuButton", "clear", "confirm"]))
        precondition(drawing.window == nil && !drawing.dialog)
        try require(after.unchanged(try drawing.capture()))
      }
    }
    print("Twelve offscreen AppKit drawing tests passed with direct, confirmed, declined and no-effect actions.")
  }
}

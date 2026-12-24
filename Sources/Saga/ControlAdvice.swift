import AppKit
import CoreText
import ImageIO

// Use the visual decision route automatically for compatible models.
// Screen pixels still require the current task's sharing permission.
enum DecisionGuidance {
  static func acceptsImages(_ route: QuickRoute, model: String) -> Bool {
    guard route == .ollama, route.allows(model) else { return false }
    let family = String(model.prefix { $0 != ":" })
    return ["clef", "clef-2", "clef-flash"].contains(family)
  }

  static func supportsControlAdvice(_ route: QuickRoute, model: String) -> Bool {
    route != .off && route.allows(model)
  }

  static func eligible(_ text: String, recent: [[String: String]]) -> Bool {
    guard !BrowsingMode.isPrivate(text, recent: recent), !MemoryFact.wantsWrite(text),
      Conversation.allowed(text),
      (try? InputIntent(text))?.insertion == nil,
      text.firstMatch(of: /[\p{Cf}\/\\@]|[[:alnum:]]\.[[:alnum:]]/) == nil
    else { return false }
    return true
  }
}

// Geometry travels from the local observation to the renderer only. It
// never becomes a click coordinate or a field supplied by either model.
struct ControlGeometry {
  var application: String?
  var window: CGRect?
  var tools: [String: CGRect] = [:]
  var buttons: [String: CGRect] = [:]
  var navigation: [String: CGRect] = [:]
  var pointerTargets: [String: CGRect] = [:]
  var destinations: Set<String> = []

  // Keep the relative location useful even when there is just one
  // control or overlapping rectangles make a diagram ambiguous.
  func position(_ box: CGRect?) -> String? {
    guard let window, !window.isInfinite, !window.isEmpty, let box,
      !box.isEmpty, window.contains(box)
    else { return nil }
    let x = (box.midX - window.minX) / window.width
    let y = (box.midY - window.minY) / window.height
    let column = x < 1 / 3.0 ? "left" : x > 2 / 3.0 ? "right" : "center"
    let row = y < 1 / 3.0 ? "upper" : y > 2 / 3.0 ? "lower" : "middle"
    return row + " " + column
  }
}

struct ControlAdvice {
  struct Option {
    let action: String
    let target: String
    let title: String
    let box: CGRect?
    let review: Bool
    // Clearing or removing always goes to the task model, with this pick as
    // its suggestion. The policy refuses it as a direct step anyway.
    var destructive = false
  }
  let choices: [Option]
  let turn: Int
  let lastEffect: String?
  let application: String?

  // The decision provider receives just the goal on the first pass.
  // These are read-only capabilities, never commands to send input.
  init?(firstLook: [String]) {
    turn = 0
    application = nil
    lastEffect = nil
    choices = [
      Option(
        action: "inspectUI", target: "", title: "Inspect buttons, menus, tools or tabs", box: nil,
        review: false),
      Option(
        action: "inspect", target: "", title: "Inspect mouse, field, slider or keyboard actions",
        box: nil, review: false),
      Option(
        action: "canvas", target: "", title: "Inspect the current canvas to draw shapes", box: nil,
        review: false),
    ].filter { firstLook.contains($0.action) }
    if choices.isEmpty { return nil }
  }

  init?(_ view: Payload, geometry: ControlGeometry) {
    guard let turn = view["turn"] as? Int, turn > 0 else { return nil }
    self.turn = turn
    if let name = geometry.application, name.count <= 64,
      name.wholeMatch(of: /[\p{L}\p{M}\p{N} .+&’'()_-]+/) != nil, !Sharing.personal(name)
    {
      application = name
    } else { application = nil }
    if let effect = (view["pressed"] as? Payload)?["effect"] as? String,
      ["revealed", "dialog", "selected", "acted"].contains(effect)
    {
      lastEffect = effect
    } else if let scroll = (view["scrolled"] as? Payload)?["op"] as? String,
      ["scrollDown", "scrollUp"].contains(scroll)
    {
      lastEffect = scroll
    } else if view["draft"] != nil, view["result"] as? String == "changed" {
      lastEffect = "gesture"
    } else {
      lastEffect = nil
    }
    var candidates = [Option]()
    var used = Set<String>()
    func add(
      _ op: String, _ target: String, _ title: String, _ box: CGRect? = nil, review: Bool = false,
      destructive: Bool = false
    ) {
      guard !target.isEmpty, !title.isEmpty, title.utf16.count <= 140,
        Conversation.allowed(title), !title.contains("@"), !title.contains("://"),
        used.insert(op + "\n" + target).inserted
      else { return }
      let whereOnScreen = geometry.position(box).map { " · " + $0 } ?? ""
      candidates.append(
        Option(
          action: op, target: target, title: title + whereOnScreen, box: box, review: review,
          destructive: destructive || (["click", "press"].contains(op) && Self.wipes(title))))
    }
    if let tools = (view["draft"] as? Payload)?["tools"] as? [String] {
      for name in tools {
        add("gesture", name, "drawing tool · \(name)", geometry.tools[name])
      }
    }
    for button in view["buttons"] as? [Payload] ?? [] {
      guard let id = button["id"] as? String, id.hasPrefix("button-\(turn)-"),
        let label = button["label"] as? String, let role = button["role"] as? String,
        let effect = button["effect"] as? String
      else { return nil }
      let needsReview = button["review"] as? Bool == true
      add(
        "press", id, "\(role) · \(label) · \(effect)", geometry.buttons[id], review: needsReview,
        destructive: ["clear", "remove", "confirmClear"].contains(effect))
    }
    for nav in view["navigation"] as? [Payload] ?? [] {
      guard let name = nav["label"] as? String, let role = nav["role"] as? String,
        role != "destination", role != "choice", nav["selected"] as? Bool != true,
        nav["expanded"] as? Bool != true, (view["controls"] as? [String])?.contains(name) == true
      else { continue }
      let rect = geometry.navigation[name]
      if let rect, candidates.contains(where: { $0.box == rect }) { continue }
      add("click", name, "\(role) · \(name)", rect)
    }
    for input in view["inputs"] as? [Payload] ?? [] {
      guard let op = input["op"] as? String, let target = input["target"] as? String,
        !geometry.destinations.contains(target),
        ["moveMouse", "click", "rightClick", "doubleClick", "shortcut", "drag"].contains(op)
      else { continue }
      let rect = geometry.pointerTargets[op + "\n" + target]
      add(op, target, "\(op) · \(target)", rect)
    }
    for area in view["scrollAreas"] as? [Payload] ?? [] {
      guard let id = area["id"] as? String, let kind = area["kind"] as? String,
        let position = area["position"] as? String
      else { continue }
      for op in ["scrollDown", "scrollUp"] {
        add(op, id, "\(op) · \(position) \(kind)")
      }
    }
    guard !candidates.isEmpty else { return nil }
    choices = candidates
  }

  var options: [[String: String]] {
    choices.enumerated().map { ["key": "c\($0.offset)", "description": $0.element.title] }
  }

  var compactIndex: CompactControlIndex {
    CompactControlIndex(adviceOptions: choices)
  }
  // Ollama allows 26 options per question. Reserve one for abstention
  // and send all groups together in a single request with shared images.
  var groups: [(name: String, options: [[String: String]])] {
    let rows = options
    return stride(from: 0, to: rows.count, by: 25).map { start in
      let name = start == 0 ? "control" : "control\(start / 25)"
      return (name, Array(rows[start...].prefix(25)))
    }
  }
  func recommendation(_ key: String) -> [String: String]? {
    guard let index = options.firstIndex(where: { $0["key"] == key }) else { return nil }
    return ["op": choices[index].action, "target": choices[index].target]
  }

  // Whatever effect a control reports, these names can lose work.
  static func wipes(_ name: String) -> Bool {
    normalized(name).firstMatch(
      of: /\b(?:clear|reset|erase|wipe|empty|discard|remove|delete|trash)\b/) != nil
  }

  // System 1 direct fast-path: high-confidence routine Tier 0/1 UI steps execute
  // directly without invoking System 2. Tier 2 / review actions always go to System 2.
  func fastAction(for key: String, score: Double, confidence: Double) -> [String: String]? {
    guard score >= 0.92, confidence >= 0.85,
      let index = options.firstIndex(where: { $0["key"] == key })
    else { return nil }
    let picked = choices[index]
    guard !picked.review, !picked.destructive,
      ["press", "click", "scrollDown", "scrollUp"].contains(picked.action)
    else { return nil }
    return ["op": picked.action, "target": picked.target]
  }

  // Draw only temporary IDs. The descriptions travel as structured options.
  // Never draw the desktop, a window title, document pixels or editable text.
  func layout() -> String? {
    let located: [(Int, CGRect)] = choices.enumerated().compactMap { index, item in
      guard let r = item.box, !r.isEmpty, !r.isInfinite, r.minX.isFinite, r.minY.isFinite,
        r.width.isFinite, r.height.isFinite
      else { return nil }
      return (index, r)
    }
    guard located.count >= 2 else { return nil }
    let area = located.reduce(CGRect.null) { $0.union($1.1) }
    guard area.width.isFinite, area.height.isFinite, area.width > 0, area.height > 0 else {
      return nil
    }
    let scale = min(3, 1190 / area.width, 860 / area.height)
    let w = Int(ceil(area.width * scale)) + 32
    let h = Int(ceil(area.height * scale)) + 32
    guard
      let canvas = CGContext(
        data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { return nil }
    canvas.setFillColor(gray: 1, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: w, height: h))
    var boxes = [CGRect]()
    for (index, r) in located {
      let rect = CGRect(
        x: (r.minX - area.minX) * scale + 16,
        y: CGFloat(h) - 16 - (r.maxY - area.minY) * scale,
        width: r.width * scale, height: r.height * scale)
      guard rect.width >= 18, rect.height >= 14,
        !boxes.contains(where: { $0.insetBy(dx: 1, dy: 1).intersects(rect) })
      else { return nil }
      boxes.append(rect)
      let fontSize = min(20, rect.height * 0.68, rect.width / (index < 10 ? 1.5 : 2.2))
      let text = NSAttributedString(
        string: "c\(index)",
        attributes: [
          .font: CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil),
          .foregroundColor: CGColor(gray: 0.06, alpha: 1),
        ])
      let line = CTLineCreateWithAttributedString(text)
      let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
      canvas.setFillColor(red: 0.89, green: 0.94, blue: 1, alpha: 1)
      canvas.fill(rect)
      canvas.setStrokeColor(gray: 0.2, alpha: 1)
      canvas.stroke(rect)
      canvas.textPosition = CGPoint(x: rect.midX - width / 2, y: rect.midY - fontSize * 0.34)
      CTLineDraw(line, canvas)
    }
    let data = NSMutableData()
    guard let image = canvas.makeImage(),
      let writer = CGImageDestinationCreateWithData(
        data, "public.png" as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(writer, image, nil)
    guard CGImageDestinationFinalize(writer), data.length < 400_000 else { return nil }
    return (data as Data).base64EncodedString()
  }
}

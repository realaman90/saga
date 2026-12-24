import AppKit
import ApplicationServices

// Transient feedback for the person at the Mac. The actual percentage
// stays out of the model context, saved memories and Last task.
struct ZoomReceipt {
  let direction: ZoomDirection
  let percent: Double?
  var message: String {
    guard let percent else {
      return translated(direction == .zoomOut ? "Zoomed out one step." : "Zoomed in one step.")
    }
    let scale = percent.formatted(
      .number.precision(.fractionLength(0...2)).locale(SagaLanguage.locale))
    return translated(direction == .zoomOut ? "Zoomed out to \(scale)%." : "Zoomed in to \(scale)%.")
  }
}

enum ScaleEvidence {
  static func change(_ before: CGRect, _ after: CGRect, _ direction: ZoomDirection) -> Double? {
    guard !before.isEmpty && !after.isEmpty else { return nil }
    let x = after.width / before.width
    let y = after.height / before.height
    guard abs(x - y) <= 0.045, abs(x - 1) >= 0.025, abs(y - 1) >= 0.025,
      (0.32...3.1).contains(x), direction.confirms(1, x), direction.confirms(1, y)
    else { return nil }
    return (x + y) / 2
  }

  static func text(
    _ before: [String: CGRect], _ after: [String: CGRect],
    _ direction: ZoomDirection
  ) -> Double? {
    let ratios = before.compactMap { name, box -> Double? in
      guard let fresh = after[name] else { return nil }
      return change(box, fresh, direction)
    }.sorted()
    guard ratios.count >= 2, let low = ratios.first, let high = ratios.last, high - low < 0.055
    else { return nil }
    return ratios[ratios.count / 2]
  }
}

@MainActor struct ZoomSession {
  enum Source {
    case document(ViewMap.Button)
    case menu(ApplicationMenu, String)
  }
  struct Offer {
    let direction: ZoomDirection
    let source: Source
    var scope: String {
      switch source {
      case .document: "document"
      case .menu: "menu"
      }
    }
  }
  let binding: ViewBinding
  private let offers: [Offer]
  private let popup: ViewMap.Disclosure?

  private static func menu(_ app: NSRunningApplication) throws -> ApplicationMenu {
    try ApplicationMenu(app, sections: ["view", "zoom", "display", "format"]) {
      ZoomDirection.label($0) != nil
    }
  }

  init(_ binding: ViewBinding, op: Operator) async throws {
    self.binding = binding
    var map = try ViewMap(binding)
    if map.buttons.isEmpty && !map.disclosures.isEmpty {
      guard map.disclosures.count == 1, let disclosure = map.disclosures.first
      else { throw Stop.zoomControl }
      map = try await ZoomControl.reveal(disclosure, in: binding, op: op)
      popup = disclosure
    } else if map.buttons.contains(where: { $0.menu }) {
      guard let disclosure = map.disclosures.first, try ZoomControl.linked(map, disclosure)
      else { throw Stop.zoomControl }
      popup = disclosure
    } else {
      popup = nil
    }
    var found = [Offer]()
    if !map.buttons.isEmpty {
      for direction in ZoomDirection.allCases {
        let options = map.buttons.filter { $0.direction == direction }
        guard options.count <= 1 else { throw Stop.zoomControl }
        if let button = options.first, button.enabled {
          found.append(Offer(direction: direction, source: .document(button)))
        }
      }
    } else {
      let commands = try Self.menu(binding.app)
      for (index, command) in commands.commands.enumerated() {
        guard let direction = ZoomDirection.label(command.label) else { continue }
        guard !found.contains(where: { $0.direction == direction }) else { throw Stop.zoomControl }
        found.append(Offer(direction: direction, source: .menu(commands, "command-\(index+1)")))
      }
    }
    guard !found.isEmpty else { throw Stop.zoomControl }
    offers = found
  }

  func payload() -> Payload {
    let choices = offers.enumerated().map { index, item in
      ["id": "zoom-\(index+1)", "label": item.direction.label, "source": item.scope]
    }
    return ["turn": 1, "controls": [String](), "result": "observed", "zoomControls": choices]
  }

  private func scale(_ map: ViewMap, _ op: Operator) async throws -> DiagramCrop? {
    guard let region = map.diagramRegion else { return nil }
    let frame = try await binding.capture(op.eyes)
    return try? DiagramCrop(frame: frame, area: region, avoiding: map.ignored)
  }

  private func press(_ button: ViewMap.Button, meter: ZoomMeter?, op: Operator) async throws {
    try await ZoomControl.press(
      button.element, box: button.box, in: binding, op: op, menu: popup != nil
    ) { fresh in
      let targets = fresh.buttons.filter { $0.direction == button.direction }
      guard targets.count == 1, targets[0].same(button) else { return false }
      if let popup { return try ZoomControl.linked(fresh, popup) && meter == popup.meter }
      return fresh.meter(near: button.box) == meter
    }
  }

  func perform(_ action: ZoomDirection, target: String, op: Operator) async throws -> Payload {
    guard let n = offers.indices.first(where: { target == "zoom-\($0+1)" }),
      offers[n].direction == action
    else { throw Stop.zoomControl }
    op.buttonPresses.requested += 1
    let offer = offers[n]
    let before = try ViewMap(binding)
    let button: CGRect?
    switch offer.source {
    case .document(let bound): button = bound.box
    case .menu: button = nil
    }
    if let popup {
      guard try ZoomControl.linked(before, popup) else { throw Stop.changed }
    }
    let meter = popup?.meter ?? button.flatMap { before.meter(near: $0) }
    let sample = meter == nil ? try await scale(before, op) : nil
    try binding.validate()
    switch offer.source {
    case .document(let bound):
      try await press(bound, meter: meter, op: op)
    case .menu(let original, let id):
      let command = try original.resolve(id, rechecking: Self.menu(binding.app))
      if let box = rect(command.section) { try await op.pointer.move(to: box) }
      let fresh = try original.resolve(id, rechecking: Self.menu(binding.app))
      let map = try ViewMap(binding)
      guard !op.newerSpeech, action == ZoomDirection.label(fresh.label),
        map.buttons.isEmpty, map.disclosures.isEmpty
      else {
        throw Stop.changed
      }
      try binding.validate()
      try ActionGuard.inputReady()
      try Task.checkCancellation()
      op.buttonPresses.sent += 1
      guard AXUIElementPerformAction(fresh.element, kAXPressAction as CFString) == .success
      else { throw Stop.zoomUnverified }
    }
    try op.tick("verifying")
    var last: (String, Double)?
    for _ in 0..<8 {
      try await Task.sleep(for: .milliseconds(140))
      let after = try ViewMap(binding)
      let evidence: (String, Double)?
      if let meter {
        // A hover state, page movement or a newly revealed button cannot
        // stand in for a directional change in the editor's zoom value.
        let reading: ZoomMeter?
        if popup != nil {
          reading = after.disclosures.count == 1 ? after.disclosures.first?.meter : nil
        } else {
          reading = after.meter(near: meter.box)
        }
        if let target = reading, target.matches(meter),
          action.confirms(meter.value, target.value)
        {
          evidence = ("percentage", target.value)
        } else {
          evidence = nil
        }
      } else if let sample, let changed = try await scale(after, op),
        let ratio = ScaleEvidence.change(sample.ink, changed.ink, action)
      {
        evidence = ("scale", ratio)
      } else if let ratio = ScaleEvidence.text(before.textFrames, after.textFrames, action) {
        evidence = ("scale", ratio)
      } else {
        evidence = nil
      }
      if let last, let evidence, last.0 == evidence.0, abs(last.1 - evidence.1) < 0.002 {
        try binding.validate()
        op.steps += 1
        op.buttonPresses.verified += 1
        op.verifiedZoom = ZoomReceipt(
          direction: action, percent: evidence.0 == "percentage" ? evidence.1 : nil)
        op.navigationSteps.append(action.rawValue)
        if let box = popup?.meter.box ?? button { op.pointer.showVerified(at: box) }
        return [
          "turn": 2, "controls": [String](), "result": "changed",
          "zoomed": ["id": target, "op": action.rawValue, "evidence": evidence.0],
        ]
      }
      last = evidence
    }
    throw Stop.zoomUnverified
  }
}

extension Operator {
  func saveDiagram(in binding: ViewBinding, to output: DiagramFile) async throws -> URL {
    try tick("isolating")
    let map = try ViewMap(binding)
    guard let area = map.diagramRegion else { throw Stop.diagramTarget }
    let start = try await binding.capture(eyes)
    let initial = try DiagramCrop(frame: start, area: area, avoiding: map.ignored)
    try await Task.sleep(for: .milliseconds(130))
    let check = try ViewMap(binding)
    guard check.diagramRegion == area else { throw Stop.changed }
    let fresh = try await binding.capture(eyes)
    let final = try DiagramCrop(frame: fresh, area: area, avoiding: check.ignored)
    guard initial.sameLayout(as: final),
      try DrawingSample(frame: start, region: final.region).unchanged(
        DrawingSample(frame: fresh, region: final.region))
    else { throw Stop.changed }
    try tick("privacy")
    let crop = final.region
    // OCR covers only the proposed crop. An unlabeled drawing can have
    // no words at all. No pixels or extracted text enter the next request.
    try map.checkLabels(in: crop)
    try check.checkLabels(in: crop)
    let saved = try await DiagramFile.checkedCrop(fresh, region: crop)
    try tick("savingDiagram")
    guard !newerSpeech else { throw Stop.cancelled }
    try binding.validate()
    let url = try output.save(saved.bytes, width: saved.width, height: saved.height)
    steps += 1
    navigationSteps.append("screenshot")
    return url
  }
}

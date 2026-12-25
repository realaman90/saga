import AppKit
import Carbon
import QuartzCore
import os

private let overlayLog = Logger(subsystem: "com.realaman90.saga", category: "overlay")

// MARK: - Validation Constants & Helpers (mirrors Engine/overlay.ts)

enum OverlayValidationError: Error, Equatable {
  case unsupportedVersion(Int)
  case payloadTooLarge(Int)
  case tooManyPrimitives(Int)
  case duplicatePrimitiveID(String)
  case invalidIdentifier(String)
  case invalidText(String)
  case invalidColor(String)
  case nonFiniteNumber
  case outOfBounds(String)
  case invalidAnchor(String)
  case duplicateChecklistItemID(String)
  case emptyChecklist
  case tooManyChecklistItems(Int)
  case emptySketch
  case missingDoodle(DoodleName)
  case tooManyPoints(Int)
  case tooManySketchStrokes(Int)
  case invalidSketchPath(Int)
  case unknownKey(String)
}

enum OverlayLimits {
  static let schemaVersion = 1
  static let maxPrimitives = 24
  static let maxChecklistItems = 16
  static let maxIDLength = 64
  static let maxShortTextLength = 140
  static let maxLabelLength = 180
  static let maxCalloutBodyLength = 600
  static let maxStickyBodyLength = 1200
  static let maxBubbleTextLength = 2000
  static let maxJSONBytes = 131_072
  static let minTTLMs = 500
  static let maxTTLMs = 300_000
  static let maxAbsCoord: Double = 16_384
  static let maxSketchStrokes = 48
  static let maxSketchPathPoints = 32
  static let minSketchSize: Double = 40
  static let maxSketchSize: Double = 640
  static let doodleSize: Double = 120
  static let maxSketchTextLength = 40
  static let maxPointAskLength = 200
}

private struct OverlayAnyKey: CodingKey {
  var stringValue: String
  var intValue: Int?
  init?(stringValue: String) {
    self.stringValue = stringValue
    self.intValue = nil
  }
  init?(intValue: Int) {
    self.stringValue = String(intValue)
    self.intValue = intValue
  }
}

enum OverlayValidation {
  private static let idRegex = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}$/
  private static let disallowedURISchemes = /\b(?:javascript|data|file):/
  private static let sensitiveTokenPattern =
    /(?:sk[-_]|gh[pousr]_|akia|xox[bp]-|eyj|bearer\s+)[a-z0-9._-]{10,}/

  static func rejectUnknownKeys(in decoder: Decoder, allowed: Set<String>) throws {
    let raw = try decoder.container(keyedBy: OverlayAnyKey.self)
    for key in raw.allKeys where !allowed.contains(key.stringValue) {
      throw OverlayValidationError.unknownKey(key.stringValue)
    }
  }

  static func validateID(_ id: String) throws -> String {
    guard id.count >= 1, id.count <= OverlayLimits.maxIDLength,
      id.wholeMatch(of: idRegex) != nil
    else {
      throw OverlayValidationError.invalidIdentifier(id)
    }
    return id
  }

  static func isSafeText(_ value: String, allowNewlines: Bool) -> Bool {
    for scalar in value.unicodeScalars {
      let v = scalar.value
      if v == 0x7F || (v >= 0x80 && v <= 0x9F) { return false }
      if (v >= 0x202A && v <= 0x202E) || (v >= 0x2066 && v <= 0x2069) { return false }
      if v < 0x20 {
        if allowNewlines && (v == 0x09 || v == 0x0A || v == 0x0D) { continue }
        return false
      }
    }
    let lowered = value.precomposedStringWithCompatibilityMapping.lowercased()
    if lowered.firstMatch(of: disallowedURISchemes) != nil { return false }
    if lowered.firstMatch(of: sensitiveTokenPattern) != nil { return false }
    return true
  }

  static func validateText(_ raw: String, maxLength: Int, allowNewlines: Bool) throws -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= maxLength,
      isSafeText(trimmed, allowNewlines: allowNewlines)
    else {
      throw OverlayValidationError.invalidText(String(trimmed.prefix(32)))
    }
    return trimmed
  }

  static func validateFinite(_ value: Double, min low: Double, max high: Double, name: String)
    throws -> Double
  {
    guard value.isFinite else { throw OverlayValidationError.nonFiniteNumber }
    guard value >= low, value <= high else {
      throw OverlayValidationError.outOfBounds("\(name)=\(value)")
    }
    return value
  }

  static func validateTTL(_ ttlMs: Int?) throws -> Int? {
    guard let ttlMs else { return nil }
    guard ttlMs >= OverlayLimits.minTTLMs, ttlMs <= OverlayLimits.maxTTLMs else {
      throw OverlayValidationError.outOfBounds("ttlMs=\(ttlMs)")
    }
    return ttlMs
  }

  static func validateOpacity(_ opacity: Double?) throws -> Double? {
    guard let opacity else { return nil }
    return try validateFinite(opacity, min: 0.05, max: 1.0, name: "opacity")
  }
}

// MARK: - Declarative Cross-Platform Overlay Models

enum OverlayUnits: String, Codable, Equatable, Sendable {
  case normalized
  case absolute
}

enum OverlayAccent: String, Codable, Equatable, Sendable, CaseIterable {
  case blue, teal, green, amber, coral, purple, neutral

  var nsColor: NSColor {
    switch self {
    case .blue: return NSColor(srgbRed: 0.24, green: 0.56, blue: 1.0, alpha: 1.0)
    case .teal: return NSColor(srgbRed: 0.16, green: 0.80, blue: 0.82, alpha: 1.0)
    case .green: return NSColor(srgbRed: 0.20, green: 0.82, blue: 0.48, alpha: 1.0)
    case .amber: return NSColor(srgbRed: 0.98, green: 0.72, blue: 0.18, alpha: 1.0)
    case .coral: return Pen.coral
    case .purple: return NSColor(srgbRed: 0.68, green: 0.46, blue: 0.98, alpha: 1.0)
    case .neutral: return NSColor(srgbRed: 0.78, green: 0.82, blue: 0.88, alpha: 1.0)
    }
  }
}

struct OverlayColor: Codable, Equatable, Sendable {
  let rawValue: String

  static let namedColors: Set<String> = [
    "white", "black", "blue", "teal", "green", "amber", "coral",
    "purple", "pink", "brown", "gold", "cream", "neutral",
  ]
  private static let hexRegex = /^#[0-9A-Fa-f]{6}$/

  init(_ rawValue: String) throws {
    guard Self.isValid(rawValue) else {
      throw OverlayValidationError.invalidColor(rawValue)
    }
    self.rawValue = rawValue
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    let raw = try c.decode(String.self)
    try self.init(raw)
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    try c.encode(rawValue)
  }

  static func isValid(_ value: String) -> Bool {
    namedColors.contains(value) || value.wholeMatch(of: hexRegex) != nil
  }

  var nsColor: NSColor {
    switch rawValue {
    case "white": return NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    case "black": return NSColor(srgbRed: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)
    case "blue": return OverlayAccent.blue.nsColor
    case "teal": return OverlayAccent.teal.nsColor
    case "green": return OverlayAccent.green.nsColor
    case "amber": return OverlayAccent.amber.nsColor
    case "coral": return OverlayAccent.coral.nsColor
    case "purple": return OverlayAccent.purple.nsColor
    case "pink": return NSColor(srgbRed: 0.98, green: 0.45, blue: 0.72, alpha: 1.0)
    case "brown": return NSColor(srgbRed: 0.58, green: 0.36, blue: 0.20, alpha: 1.0)
    case "gold": return NSColor(srgbRed: 1.0, green: 0.82, blue: 0.24, alpha: 1.0)
    case "cream": return NSColor(srgbRed: 0.99, green: 0.95, blue: 0.86, alpha: 1.0)
    case "neutral": return OverlayAccent.neutral.nsColor
    default:
      guard rawValue.count == 7, rawValue.first == "#",
        let value = UInt32(rawValue.dropFirst(), radix: 16)
      else {
        return OverlayAccent.neutral.nsColor
      }
      let r = CGFloat((value >> 16) & 0xFF) / 255.0
      let g = CGFloat((value >> 8) & 0xFF) / 255.0
      let b = CGFloat(value & 0xFF) / 255.0
      return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
  }
}

enum OverlayHandLandmark: String, Codable, Equatable, Sendable, CaseIterable {
  case anyTip
  case indexTip
  case thumbTip
  case middleTip
  case ringTip
  case littleTip
  case palm
  case wrist
}

enum OverlayPlacement: String, Codable, Equatable, Sendable, CaseIterable {
  case top, bottom, left, right, center, topLeft, topRight, bottomLeft, bottomRight
}

struct OverlayPoint: Codable, Equatable, Sendable {
  let x: Double
  let y: Double
  let units: OverlayUnits

  private enum CodingKeys: String, CodingKey { case x, y, units }

  init(x: Double, y: Double, units: OverlayUnits = .normalized) throws {
    self.x = x
    self.y = y
    self.units = units
    try Self.validate(x: x, y: y, units: units)
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(in: decoder, allowed: ["x", "y", "units"])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let x = try c.decode(Double.self, forKey: .x)
    let y = try c.decode(Double.self, forKey: .y)
    let units = try c.decodeIfPresent(OverlayUnits.self, forKey: .units) ?? .normalized
    try Self.validate(x: x, y: y, units: units)
    self.x = x
    self.y = y
    self.units = units
  }

  private static func validate(x: Double, y: Double, units: OverlayUnits) throws {
    guard x.isFinite, y.isFinite else { throw OverlayValidationError.nonFiniteNumber }
    switch units {
    case .normalized:
      guard x >= 0, x <= 1, y >= 0, y <= 1 else {
        throw OverlayValidationError.outOfBounds("point normalized (\(x), \(y))")
      }
    case .absolute:
      let limit = OverlayLimits.maxAbsCoord
      guard x >= -limit, x <= limit, y >= -limit, y <= limit else {
        throw OverlayValidationError.outOfBounds("point absolute (\(x), \(y))")
      }
    }
  }
}

struct OverlayRect: Codable, Equatable, Sendable {
  let x: Double
  let y: Double
  let width: Double
  let height: Double
  let units: OverlayUnits

  private enum CodingKeys: String, CodingKey { case x, y, width, height, units }

  init(x: Double, y: Double, width: Double, height: Double, units: OverlayUnits = .normalized)
    throws
  {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
    self.units = units
    try Self.validate(x: x, y: y, width: width, height: height, units: units)
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder, allowed: ["x", "y", "width", "height", "units"])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let x = try c.decode(Double.self, forKey: .x)
    let y = try c.decode(Double.self, forKey: .y)
    let width = try c.decode(Double.self, forKey: .width)
    let height = try c.decode(Double.self, forKey: .height)
    let units = try c.decodeIfPresent(OverlayUnits.self, forKey: .units) ?? .normalized
    try Self.validate(x: x, y: y, width: width, height: height, units: units)
    self.x = x
    self.y = y
    self.width = width
    self.height = height
    self.units = units
  }

  private static func validate(
    x: Double, y: Double, width: Double, height: Double, units: OverlayUnits
  ) throws {
    guard x.isFinite, y.isFinite, width.isFinite, height.isFinite else {
      throw OverlayValidationError.nonFiniteNumber
    }
    switch units {
    case .normalized:
      let eps = 1e-6
      guard x >= 0, x <= 1, y >= 0, y <= 1, width > 0, width <= 1, height > 0, height <= 1,
        x + width <= 1 + eps, y + height <= 1 + eps
      else {
        throw OverlayValidationError.outOfBounds("rect normalized (\(x),\(y),\(width),\(height))")
      }
    case .absolute:
      let limit = OverlayLimits.maxAbsCoord
      guard x >= -limit, x <= limit, y >= -limit, y <= limit,
        width > 0, width <= limit, height > 0, height <= limit
      else {
        throw OverlayValidationError.outOfBounds("rect absolute (\(x),\(y),\(width),\(height))")
      }
    }
  }
}

enum OverlayAnchor: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Equatable, Sendable {
    case screen, window, face, text, control, hand
  }

  case screen(rect: OverlayRect? = nil, point: OverlayPoint? = nil, placement: OverlayPlacement? = nil)
  case window(
    windowId: UInt32? = nil, rect: OverlayRect? = nil, point: OverlayPoint? = nil,
    placement: OverlayPlacement? = nil)
  case face(
    speakerIndex: Int? = nil, fallbackRect: OverlayRect? = nil, placement: OverlayPlacement? = nil)
  case text(
    query: String, occurrence: Int? = nil, fallbackRect: OverlayRect? = nil,
    placement: OverlayPlacement? = nil)
  case control(
    label: String? = nil, role: String? = nil, identifier: String? = nil,
    fallbackRect: OverlayRect? = nil, placement: OverlayPlacement? = nil)
  case hand(
    landmark: OverlayHandLandmark = .anyTip, handIndex: Int? = nil,
    fallbackRect: OverlayRect? = nil, placement: OverlayPlacement? = nil)

  var kind: Kind {
    switch self {
    case .screen: return .screen
    case .window: return .window
    case .face: return .face
    case .text: return .text
    case .control: return .control
    case .hand: return .hand
    }
  }

  private enum CodingKeys: String, CodingKey {
    case kind, rect, point, placement, windowId, speakerIndex, fallbackRect, query, occurrence
    case label, role, identifier, landmark, handIndex
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try c.decode(Kind.self, forKey: .kind)
    switch kind {
    case .screen:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder, allowed: ["kind", "rect", "point", "placement"])
      let rect = try c.decodeIfPresent(OverlayRect.self, forKey: .rect)
      let point = try c.decodeIfPresent(OverlayPoint.self, forKey: .point)
      let placement = try c.decodeIfPresent(OverlayPlacement.self, forKey: .placement)
      guard rect != nil || point != nil || placement != nil else {
        throw OverlayValidationError.invalidAnchor("screen anchor requires rect, point, or placement")
      }
      self = .screen(rect: rect, point: point, placement: placement)

    case .window:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder, allowed: ["kind", "windowId", "rect", "point", "placement"])
      let windowId = try c.decodeIfPresent(UInt32.self, forKey: .windowId)
      if let windowId, windowId == 0 {
        throw OverlayValidationError.outOfBounds("windowId=0")
      }
      let rect = try c.decodeIfPresent(OverlayRect.self, forKey: .rect)
      let point = try c.decodeIfPresent(OverlayPoint.self, forKey: .point)
      let placement = try c.decodeIfPresent(OverlayPlacement.self, forKey: .placement)
      self = .window(windowId: windowId, rect: rect, point: point, placement: placement)

    case .face:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder, allowed: ["kind", "speakerIndex", "fallbackRect", "placement"])
      let speakerIndex = try c.decodeIfPresent(Int.self, forKey: .speakerIndex)
      if let speakerIndex, speakerIndex < 0 || speakerIndex > 15 {
        throw OverlayValidationError.outOfBounds("speakerIndex=\(speakerIndex)")
      }
      let fallbackRect = try c.decodeIfPresent(OverlayRect.self, forKey: .fallbackRect)
      let placement = try c.decodeIfPresent(OverlayPlacement.self, forKey: .placement)
      self = .face(speakerIndex: speakerIndex, fallbackRect: fallbackRect, placement: placement)

    case .text:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder, allowed: ["kind", "query", "occurrence", "fallbackRect", "placement"])
      let query = try OverlayValidation.validateText(
        c.decode(String.self, forKey: .query),
        maxLength: OverlayLimits.maxShortTextLength,
        allowNewlines: false)
      let occurrence = try c.decodeIfPresent(Int.self, forKey: .occurrence)
      if let occurrence, occurrence < 0 || occurrence > 15 {
        throw OverlayValidationError.outOfBounds("occurrence=\(occurrence)")
      }
      let fallbackRect = try c.decodeIfPresent(OverlayRect.self, forKey: .fallbackRect)
      let placement = try c.decodeIfPresent(OverlayPlacement.self, forKey: .placement)
      self = .text(
        query: query, occurrence: occurrence, fallbackRect: fallbackRect, placement: placement)

    case .control:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder,
        allowed: ["kind", "label", "role", "identifier", "fallbackRect", "placement"])
      let label = try c.decodeIfPresent(String.self, forKey: .label).map {
        try OverlayValidation.validateText(
          $0, maxLength: OverlayLimits.maxShortTextLength, allowNewlines: false)
      }
      let role = try c.decodeIfPresent(String.self, forKey: .role).map {
        try OverlayValidation.validateText($0, maxLength: 64, allowNewlines: false)
      }
      let identifier = try c.decodeIfPresent(String.self, forKey: .identifier).map {
        try OverlayValidation.validateText($0, maxLength: 128, allowNewlines: false)
      }
      let fallbackRect = try c.decodeIfPresent(OverlayRect.self, forKey: .fallbackRect)
      let placement = try c.decodeIfPresent(OverlayPlacement.self, forKey: .placement)
      guard label != nil || role != nil || identifier != nil || fallbackRect != nil else {
        throw OverlayValidationError.invalidAnchor(
          "control anchor requires label, role, identifier, or fallbackRect")
      }
      self = .control(
        label: label, role: role, identifier: identifier, fallbackRect: fallbackRect,
        placement: placement)

    case .hand:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder, allowed: ["kind", "landmark", "handIndex", "fallbackRect", "placement"])
      let landmark =
        try c.decodeIfPresent(OverlayHandLandmark.self, forKey: .landmark) ?? .anyTip
      let handIndex = try c.decodeIfPresent(Int.self, forKey: .handIndex)
      if let handIndex, handIndex < 0 || handIndex > 3 {
        throw OverlayValidationError.outOfBounds("handIndex=\(handIndex)")
      }
      let fallbackRect = try c.decodeIfPresent(OverlayRect.self, forKey: .fallbackRect)
      let placement = try c.decodeIfPresent(OverlayPlacement.self, forKey: .placement)
      self = .hand(
        landmark: landmark, handIndex: handIndex, fallbackRect: fallbackRect, placement: placement)
    }
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(kind, forKey: .kind)
    switch self {
    case let .screen(rect, point, placement):
      try c.encodeIfPresent(rect, forKey: .rect)
      try c.encodeIfPresent(point, forKey: .point)
      try c.encodeIfPresent(placement, forKey: .placement)
    case let .window(windowId, rect, point, placement):
      try c.encodeIfPresent(windowId, forKey: .windowId)
      try c.encodeIfPresent(rect, forKey: .rect)
      try c.encodeIfPresent(point, forKey: .point)
      try c.encodeIfPresent(placement, forKey: .placement)
    case let .face(speakerIndex, fallbackRect, placement):
      try c.encodeIfPresent(speakerIndex, forKey: .speakerIndex)
      try c.encodeIfPresent(fallbackRect, forKey: .fallbackRect)
      try c.encodeIfPresent(placement, forKey: .placement)
    case let .text(query, occurrence, fallbackRect, placement):
      try c.encode(query, forKey: .query)
      try c.encodeIfPresent(occurrence, forKey: .occurrence)
      try c.encodeIfPresent(fallbackRect, forKey: .fallbackRect)
      try c.encodeIfPresent(placement, forKey: .placement)
    case let .control(label, role, identifier, fallbackRect, placement):
      try c.encodeIfPresent(label, forKey: .label)
      try c.encodeIfPresent(role, forKey: .role)
      try c.encodeIfPresent(identifier, forKey: .identifier)
      try c.encodeIfPresent(fallbackRect, forKey: .fallbackRect)
      try c.encodeIfPresent(placement, forKey: .placement)
    case let .hand(landmark, handIndex, fallbackRect, placement):
      try c.encode(landmark, forKey: .landmark)
      try c.encodeIfPresent(handIndex, forKey: .handIndex)
      try c.encodeIfPresent(fallbackRect, forKey: .fallbackRect)
      try c.encodeIfPresent(placement, forKey: .placement)
    }
  }
}

enum OverlayHighlightShape: String, Codable, Equatable, Sendable {
  case band
  case circle
  case roundedRect
}

struct OverlayChecklistItem: Codable, Equatable, Sendable, Identifiable {
  let id: String
  let label: String
  var done: Bool

  private enum CodingKeys: String, CodingKey { case id, label, done }

  init(id: String, label: String, done: Bool) {
    self.id = id
    self.label = label
    self.done = done
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(in: decoder, allowed: ["id", "label", "done"])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    self.label = try OverlayValidation.validateText(
      c.decode(String.self, forKey: .label),
      maxLength: OverlayLimits.maxLabelLength,
      allowNewlines: false)
    self.done = try c.decode(Bool.self, forKey: .done)
  }
}

struct BubbleOverlay: Codable, Equatable, Sendable, Identifiable {
  let id: String
  var text: String
  var sourceText: String?
  let anchor: OverlayAnchor
  var streaming: Bool
  let maxWidth: Double
  let accent: OverlayAccent?
  let opacity: Double?
  let ttlMs: Int?

  private enum CodingKeys: String, CodingKey {
    case kind, id, text, sourceText, anchor, streaming, maxWidth, accent, opacity, ttlMs
  }

  init(
    id: String, text: String, sourceText: String? = nil, anchor: OverlayAnchor,
    streaming: Bool = false, maxWidth: Double = 360, accent: OverlayAccent? = nil,
    opacity: Double? = nil, ttlMs: Int? = nil
  ) {
    self.id = id
    self.text = text
    self.sourceText = sourceText
    self.anchor = anchor
    self.streaming = streaming
    self.maxWidth = maxWidth
    self.accent = accent
    self.opacity = opacity
    self.ttlMs = ttlMs
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder,
      allowed: [
        "kind", "id", "text", "sourceText", "anchor", "streaming", "maxWidth", "accent", "opacity",
        "ttlMs",
      ])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    self.text = try OverlayValidation.validateText(
      c.decode(String.self, forKey: .text),
      maxLength: OverlayLimits.maxBubbleTextLength, allowNewlines: true)
    self.sourceText = try c.decodeIfPresent(String.self, forKey: .sourceText).map {
      try OverlayValidation.validateText(
        $0, maxLength: OverlayLimits.maxBubbleTextLength, allowNewlines: true)
    }
    self.anchor = try c.decode(OverlayAnchor.self, forKey: .anchor)
    self.streaming = try c.decodeIfPresent(Bool.self, forKey: .streaming) ?? false
    self.maxWidth = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .maxWidth) ?? 360,
      min: 160, max: 640, name: "maxWidth")
    self.accent = try c.decodeIfPresent(OverlayAccent.self, forKey: .accent)
    self.opacity = try OverlayValidation.validateOpacity(
      c.decodeIfPresent(Double.self, forKey: .opacity))
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("bubble", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(text, forKey: .text)
    try c.encodeIfPresent(sourceText, forKey: .sourceText)
    try c.encode(anchor, forKey: .anchor)
    try c.encode(streaming, forKey: .streaming)
    try c.encode(maxWidth, forKey: .maxWidth)
    try c.encodeIfPresent(accent, forKey: .accent)
    try c.encodeIfPresent(opacity, forKey: .opacity)
    try c.encodeIfPresent(ttlMs, forKey: .ttlMs)
  }
}

struct SpotlightOverlay: Codable, Equatable, Sendable, Identifiable {
  let id: String
  let target: OverlayAnchor
  let padding: Double
  let cornerRadius: Double
  let scrimOpacity: Double
  let label: String?
  let accent: OverlayAccent?
  let opacity: Double?
  let ttlMs: Int?

  private enum CodingKeys: String, CodingKey {
    case kind, id, target, padding, cornerRadius, scrimOpacity, label, accent, opacity, ttlMs
  }

  init(
    id: String, target: OverlayAnchor, padding: Double = 10, cornerRadius: Double = 14,
    scrimOpacity: Double = 0.48, label: String? = nil, accent: OverlayAccent? = nil,
    opacity: Double? = nil, ttlMs: Int? = nil
  ) {
    self.id = id
    self.target = target
    self.padding = padding
    self.cornerRadius = cornerRadius
    self.scrimOpacity = scrimOpacity
    self.label = label
    self.accent = accent
    self.opacity = opacity
    self.ttlMs = ttlMs
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder,
      allowed: [
        "kind", "id", "target", "padding", "cornerRadius", "scrimOpacity", "label", "accent",
        "opacity", "ttlMs",
      ])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    self.target = try c.decode(OverlayAnchor.self, forKey: .target)
    self.padding = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .padding) ?? 10, min: 0, max: 64, name: "padding")
    self.cornerRadius = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 14,
      min: 0, max: 48, name: "cornerRadius")
    self.scrimOpacity = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .scrimOpacity) ?? 0.48,
      min: 0.1, max: 0.85, name: "scrimOpacity")
    self.label = try c.decodeIfPresent(String.self, forKey: .label).map {
      try OverlayValidation.validateText(
        $0, maxLength: OverlayLimits.maxShortTextLength, allowNewlines: false)
    }
    self.accent = try c.decodeIfPresent(OverlayAccent.self, forKey: .accent)
    self.opacity = try OverlayValidation.validateOpacity(
      c.decodeIfPresent(Double.self, forKey: .opacity))
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("spotlight", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(target, forKey: .target)
    try c.encode(padding, forKey: .padding)
    try c.encode(cornerRadius, forKey: .cornerRadius)
    try c.encode(scrimOpacity, forKey: .scrimOpacity)
    try c.encodeIfPresent(label, forKey: .label)
    try c.encodeIfPresent(accent, forKey: .accent)
    try c.encodeIfPresent(opacity, forKey: .opacity)
    try c.encodeIfPresent(ttlMs, forKey: .ttlMs)
  }
}

struct CalloutOverlay: Codable, Equatable, Sendable, Identifiable {
  let id: String
  let step: Int
  let title: String
  let body: String?
  let anchor: OverlayAnchor
  let accent: OverlayAccent?
  let opacity: Double?
  let ttlMs: Int?

  private enum CodingKeys: String, CodingKey {
    case kind, id, step, title, body, anchor, accent, opacity, ttlMs
  }

  init(
    id: String, step: Int, title: String, body: String? = nil, anchor: OverlayAnchor,
    accent: OverlayAccent? = nil, opacity: Double? = nil, ttlMs: Int? = nil
  ) {
    self.id = id
    self.step = step
    self.title = title
    self.body = body
    self.anchor = anchor
    self.accent = accent
    self.opacity = opacity
    self.ttlMs = ttlMs
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder,
      allowed: ["kind", "id", "step", "title", "body", "anchor", "accent", "opacity", "ttlMs"])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    let step = try c.decode(Int.self, forKey: .step)
    guard step >= 1, step <= 99 else {
      throw OverlayValidationError.outOfBounds("step=\(step)")
    }
    self.step = step
    self.title = try OverlayValidation.validateText(
      c.decode(String.self, forKey: .title),
      maxLength: OverlayLimits.maxShortTextLength, allowNewlines: false)
    self.body = try c.decodeIfPresent(String.self, forKey: .body).map {
      try OverlayValidation.validateText(
        $0, maxLength: OverlayLimits.maxCalloutBodyLength, allowNewlines: true)
    }
    self.anchor = try c.decode(OverlayAnchor.self, forKey: .anchor)
    self.accent = try c.decodeIfPresent(OverlayAccent.self, forKey: .accent)
    self.opacity = try OverlayValidation.validateOpacity(
      c.decodeIfPresent(Double.self, forKey: .opacity))
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("callout", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(step, forKey: .step)
    try c.encode(title, forKey: .title)
    try c.encodeIfPresent(body, forKey: .body)
    try c.encode(anchor, forKey: .anchor)
    try c.encodeIfPresent(accent, forKey: .accent)
    try c.encodeIfPresent(opacity, forKey: .opacity)
    try c.encodeIfPresent(ttlMs, forKey: .ttlMs)
  }
}

/// How an arrow gets there: one line, or little steps.
enum ArrowStyle: String, Codable, Equatable, Sendable, CaseIterable { case line, paws }

struct ArrowOverlay: Codable, Equatable, Sendable, Identifiable {
  let id: String
  let from: OverlayAnchor
  let to: OverlayAnchor
  let curvature: Double
  let strokeWidth: Double
  let style: ArrowStyle
  let label: String?
  let accent: OverlayAccent?
  let opacity: Double?
  let ttlMs: Int?

  private enum CodingKeys: String, CodingKey {
    case kind, id, from, to, curvature, strokeWidth, style, label, accent, opacity, ttlMs
  }

  init(
    id: String, from: OverlayAnchor, to: OverlayAnchor, curvature: Double = 0.22,
    strokeWidth: Double = 3.5, style: ArrowStyle = .line, label: String? = nil,
    accent: OverlayAccent? = nil, opacity: Double? = nil, ttlMs: Int? = nil
  ) {
    self.id = id
    self.from = from
    self.to = to
    self.curvature = curvature
    self.strokeWidth = strokeWidth
    self.style = style
    self.label = label
    self.accent = accent
    self.opacity = opacity
    self.ttlMs = ttlMs
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder,
      allowed: [
        "kind", "id", "from", "to", "curvature", "strokeWidth", "style", "label", "accent",
        "opacity", "ttlMs",
      ])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    self.from = try c.decode(OverlayAnchor.self, forKey: .from)
    self.to = try c.decode(OverlayAnchor.self, forKey: .to)
    self.curvature = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .curvature) ?? 0.22,
      min: -1.0, max: 1.0, name: "curvature")
    self.strokeWidth = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 3.5,
      min: 1.5, max: 10.0, name: "strokeWidth")
    self.style = try c.decodeIfPresent(ArrowStyle.self, forKey: .style) ?? .line
    self.label = try c.decodeIfPresent(String.self, forKey: .label).map {
      try OverlayValidation.validateText($0, maxLength: 80, allowNewlines: false)
    }
    self.accent = try c.decodeIfPresent(OverlayAccent.self, forKey: .accent)
    self.opacity = try OverlayValidation.validateOpacity(
      c.decodeIfPresent(Double.self, forKey: .opacity))
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("arrow", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(from, forKey: .from)
    try c.encode(to, forKey: .to)
    try c.encode(curvature, forKey: .curvature)
    try c.encode(strokeWidth, forKey: .strokeWidth)
    try c.encode(style, forKey: .style)
    try c.encodeIfPresent(label, forKey: .label)
    try c.encodeIfPresent(accent, forKey: .accent)
    try c.encodeIfPresent(opacity, forKey: .opacity)
    try c.encodeIfPresent(ttlMs, forKey: .ttlMs)
  }
}

struct HighlightOverlay: Codable, Equatable, Sendable, Identifiable {
  let id: String
  let target: OverlayAnchor
  let shape: OverlayHighlightShape
  let padding: Double
  let strokeWidth: Double
  let label: String?
  let accent: OverlayAccent?
  let opacity: Double?
  let ttlMs: Int?

  private enum CodingKeys: String, CodingKey {
    case kind, id, target, shape, padding, strokeWidth, label, accent, opacity, ttlMs
  }

  init(
    id: String, target: OverlayAnchor, shape: OverlayHighlightShape = .roundedRect,
    padding: Double = 6, strokeWidth: Double = 2.5, label: String? = nil,
    accent: OverlayAccent? = nil, opacity: Double? = nil, ttlMs: Int? = nil
  ) {
    self.id = id
    self.target = target
    self.shape = shape
    self.padding = padding
    self.strokeWidth = strokeWidth
    self.label = label
    self.accent = accent
    self.opacity = opacity
    self.ttlMs = ttlMs
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder,
      allowed: [
        "kind", "id", "target", "shape", "padding", "strokeWidth", "label", "accent", "opacity",
        "ttlMs",
      ])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    self.target = try c.decode(OverlayAnchor.self, forKey: .target)
    self.shape = try c.decodeIfPresent(OverlayHighlightShape.self, forKey: .shape) ?? .roundedRect
    self.padding = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .padding) ?? 6, min: 0, max: 48, name: "padding")
    self.strokeWidth = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 2.5,
      min: 0, max: 8, name: "strokeWidth")
    self.label = try c.decodeIfPresent(String.self, forKey: .label).map {
      try OverlayValidation.validateText($0, maxLength: 80, allowNewlines: false)
    }
    self.accent = try c.decodeIfPresent(OverlayAccent.self, forKey: .accent)
    self.opacity = try OverlayValidation.validateOpacity(
      c.decodeIfPresent(Double.self, forKey: .opacity))
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("highlight", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(target, forKey: .target)
    try c.encode(shape, forKey: .shape)
    try c.encode(padding, forKey: .padding)
    try c.encode(strokeWidth, forKey: .strokeWidth)
    try c.encodeIfPresent(label, forKey: .label)
    try c.encodeIfPresent(accent, forKey: .accent)
    try c.encodeIfPresent(opacity, forKey: .opacity)
    try c.encodeIfPresent(ttlMs, forKey: .ttlMs)
  }
}

struct ChecklistOverlay: Codable, Equatable, Sendable, Identifiable {
  let id: String
  let title: String?
  var items: [OverlayChecklistItem]
  let anchor: OverlayAnchor
  let interactive: Bool
  let accent: OverlayAccent?
  let opacity: Double?
  let ttlMs: Int?

  private enum CodingKeys: String, CodingKey {
    case kind, id, title, items, anchor, interactive, accent, opacity, ttlMs
  }

  init(
    id: String, title: String? = nil, items: [OverlayChecklistItem], anchor: OverlayAnchor,
    interactive: Bool = true, accent: OverlayAccent? = nil, opacity: Double? = nil,
    ttlMs: Int? = nil
  ) {
    self.id = id
    self.title = title
    self.items = items
    self.anchor = anchor
    self.interactive = interactive
    self.accent = accent
    self.opacity = opacity
    self.ttlMs = ttlMs
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder,
      allowed: [
        "kind", "id", "title", "items", "anchor", "interactive", "accent", "opacity", "ttlMs",
      ])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    self.title = try c.decodeIfPresent(String.self, forKey: .title).map {
      try OverlayValidation.validateText(
        $0, maxLength: OverlayLimits.maxShortTextLength, allowNewlines: false)
    }
    let items = try c.decode([OverlayChecklistItem].self, forKey: .items)
    guard !items.isEmpty else { throw OverlayValidationError.emptyChecklist }
    guard items.count <= OverlayLimits.maxChecklistItems else {
      throw OverlayValidationError.tooManyChecklistItems(items.count)
    }
    var seen = Set<String>()
    for item in items {
      guard seen.insert(item.id).inserted else {
        throw OverlayValidationError.duplicateChecklistItemID(item.id)
      }
    }
    self.items = items
    self.anchor = try c.decode(OverlayAnchor.self, forKey: .anchor)
    self.interactive = try c.decodeIfPresent(Bool.self, forKey: .interactive) ?? true
    self.accent = try c.decodeIfPresent(OverlayAccent.self, forKey: .accent)
    self.opacity = try OverlayValidation.validateOpacity(
      c.decodeIfPresent(Double.self, forKey: .opacity))
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("checklist", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(title, forKey: .title)
    try c.encode(items, forKey: .items)
    try c.encode(anchor, forKey: .anchor)
    try c.encode(interactive, forKey: .interactive)
    try c.encodeIfPresent(accent, forKey: .accent)
    try c.encodeIfPresent(opacity, forKey: .opacity)
    try c.encodeIfPresent(ttlMs, forKey: .ttlMs)
  }
}

struct StickyOverlay: Codable, Equatable, Sendable, Identifiable {
  let id: String
  let title: String?
  let body: String
  let windowId: UInt32?
  let anchor: OverlayAnchor?
  let accent: OverlayAccent?
  let opacity: Double?
  let ttlMs: Int?

  private enum CodingKeys: String, CodingKey {
    case kind, id, title, body, windowId, anchor, accent, opacity, ttlMs
  }

  init(
    id: String, title: String? = nil, body: String, windowId: UInt32? = nil,
    anchor: OverlayAnchor? = nil, accent: OverlayAccent? = nil, opacity: Double? = nil,
    ttlMs: Int? = nil
  ) {
    self.id = id
    self.title = title
    self.body = body
    self.windowId = windowId
    self.anchor = anchor
    self.accent = accent
    self.opacity = opacity
    self.ttlMs = ttlMs
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder,
      allowed: ["kind", "id", "title", "body", "windowId", "anchor", "accent", "opacity", "ttlMs"])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    self.title = try c.decodeIfPresent(String.self, forKey: .title).map {
      try OverlayValidation.validateText(
        $0, maxLength: OverlayLimits.maxShortTextLength, allowNewlines: false)
    }
    self.body = try OverlayValidation.validateText(
      c.decode(String.self, forKey: .body),
      maxLength: OverlayLimits.maxStickyBodyLength, allowNewlines: true)
    let windowId = try c.decodeIfPresent(UInt32.self, forKey: .windowId)
    if let windowId, windowId == 0 {
      throw OverlayValidationError.outOfBounds("windowId=0")
    }
    self.windowId = windowId
    self.anchor = try c.decodeIfPresent(OverlayAnchor.self, forKey: .anchor)
    self.accent = try c.decodeIfPresent(OverlayAccent.self, forKey: .accent)
    self.opacity = try OverlayValidation.validateOpacity(
      c.decodeIfPresent(Double.self, forKey: .opacity))
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("sticky", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encodeIfPresent(title, forKey: .title)
    try c.encode(body, forKey: .body)
    try c.encodeIfPresent(windowId, forKey: .windowId)
    try c.encodeIfPresent(anchor, forKey: .anchor)
    try c.encodeIfPresent(accent, forKey: .accent)
    try c.encodeIfPresent(opacity, forKey: .opacity)
    try c.encodeIfPresent(ttlMs, forKey: .ttlMs)
  }
}

enum SketchMotion: String, Codable, Equatable, Sendable, CaseIterable {
  case draw, bounce, wiggle, sparkle, pulse
}

enum SketchStroke: Codable, Equatable, Sendable {
  enum Kind: String, Codable, Equatable, Sendable {
    case path, circle, ellipse, arc, dot, text
  }

  case path(
    points: [[Double]], smooth: Bool = true, closed: Bool = false,
    color: OverlayColor? = nil, fill: OverlayColor? = nil, strokeWidth: Double = 3)
  case circle(
    cx: Double, cy: Double, r: Double,
    color: OverlayColor? = nil, fill: OverlayColor? = nil, strokeWidth: Double = 3)
  case ellipse(
    cx: Double, cy: Double, rx: Double, ry: Double, rotation: Double = 0,
    color: OverlayColor? = nil, fill: OverlayColor? = nil, strokeWidth: Double = 3)
  case arc(
    cx: Double, cy: Double, r: Double, startAngle: Double, endAngle: Double,
    color: OverlayColor? = nil, strokeWidth: Double = 3)
  case dot(cx: Double, cy: Double, r: Double = 3.5, color: OverlayColor? = nil)
  case text(
    x: Double, y: Double, text: String, size: Double = 14, color: OverlayColor? = nil)

  var type: Kind {
    switch self {
    case .path: return .path
    case .circle: return .circle
    case .ellipse: return .ellipse
    case .arc: return .arc
    case .dot: return .dot
    case .text: return .text
    }
  }

  private enum CodingKeys: String, CodingKey {
    case type, points, smooth, closed, color, fill, strokeWidth
    case cx, cy, r, rx, ry, rotation, startAngle, endAngle
    case x, y, text, size
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try c.decode(Kind.self, forKey: .type)
    switch kind {
    case .path:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder, allowed: ["type", "points", "smooth", "closed", "color", "fill", "strokeWidth"])
      let points = try c.decode([[Double]].self, forKey: .points)
      guard points.count >= 2, points.count <= OverlayLimits.maxSketchPathPoints else {
        throw OverlayValidationError.invalidSketchPath(points.count)
      }
      for pair in points {
        guard pair.count == 2 else { throw OverlayValidationError.invalidSketchPath(pair.count) }
        _ = try OverlayValidation.validateFinite(pair[0], min: 0, max: 100, name: "path.x")
        _ = try OverlayValidation.validateFinite(pair[1], min: 0, max: 100, name: "path.y")
      }
      let smooth = try c.decodeIfPresent(Bool.self, forKey: .smooth) ?? true
      let closed = try c.decodeIfPresent(Bool.self, forKey: .closed) ?? false
      let color = try c.decodeIfPresent(OverlayColor.self, forKey: .color)
      let fill = try c.decodeIfPresent(OverlayColor.self, forKey: .fill)
      let strokeWidth = try OverlayValidation.validateFinite(
        c.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 3,
        min: 0, max: 12, name: "strokeWidth")
      self = .path(
        points: points, smooth: smooth, closed: closed, color: color, fill: fill,
        strokeWidth: strokeWidth)

    case .circle:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder, allowed: ["type", "cx", "cy", "r", "color", "fill", "strokeWidth"])
      let cx = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .cx), min: 0, max: 100, name: "cx")
      let cy = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .cy), min: 0, max: 100, name: "cy")
      let r = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .r), min: 0.5, max: 50, name: "r")
      let color = try c.decodeIfPresent(OverlayColor.self, forKey: .color)
      let fill = try c.decodeIfPresent(OverlayColor.self, forKey: .fill)
      let strokeWidth = try OverlayValidation.validateFinite(
        c.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 3,
        min: 0, max: 12, name: "strokeWidth")
      self = .circle(cx: cx, cy: cy, r: r, color: color, fill: fill, strokeWidth: strokeWidth)

    case .ellipse:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder,
        allowed: ["type", "cx", "cy", "rx", "ry", "rotation", "color", "fill", "strokeWidth"])
      let cx = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .cx), min: 0, max: 100, name: "cx")
      let cy = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .cy), min: 0, max: 100, name: "cy")
      let rx = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .rx), min: 0.5, max: 50, name: "rx")
      let ry = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .ry), min: 0.5, max: 50, name: "ry")
      let rotation = try OverlayValidation.validateFinite(
        c.decodeIfPresent(Double.self, forKey: .rotation) ?? 0,
        min: -360, max: 360, name: "rotation")
      let color = try c.decodeIfPresent(OverlayColor.self, forKey: .color)
      let fill = try c.decodeIfPresent(OverlayColor.self, forKey: .fill)
      let strokeWidth = try OverlayValidation.validateFinite(
        c.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 3,
        min: 0, max: 12, name: "strokeWidth")
      self = .ellipse(
        cx: cx, cy: cy, rx: rx, ry: ry, rotation: rotation, color: color, fill: fill,
        strokeWidth: strokeWidth)

    case .arc:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder,
        allowed: ["type", "cx", "cy", "r", "startAngle", "endAngle", "color", "strokeWidth"])
      let cx = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .cx), min: 0, max: 100, name: "cx")
      let cy = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .cy), min: 0, max: 100, name: "cy")
      let r = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .r), min: 0.5, max: 50, name: "r")
      let startAngle = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .startAngle), min: -360, max: 360, name: "startAngle")
      let endAngle = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .endAngle), min: -360, max: 360, name: "endAngle")
      let color = try c.decodeIfPresent(OverlayColor.self, forKey: .color)
      let strokeWidth = try OverlayValidation.validateFinite(
        c.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 3,
        min: 1, max: 12, name: "strokeWidth")
      self = .arc(
        cx: cx, cy: cy, r: r, startAngle: startAngle, endAngle: endAngle, color: color,
        strokeWidth: strokeWidth)

    case .dot:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder, allowed: ["type", "cx", "cy", "r", "color"])
      let cx = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .cx), min: 0, max: 100, name: "cx")
      let cy = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .cy), min: 0, max: 100, name: "cy")
      let r = try OverlayValidation.validateFinite(
        c.decodeIfPresent(Double.self, forKey: .r) ?? 3.5, min: 1, max: 16, name: "r")
      let color = try c.decodeIfPresent(OverlayColor.self, forKey: .color)
      self = .dot(cx: cx, cy: cy, r: r, color: color)

    case .text:
      try OverlayValidation.rejectUnknownKeys(
        in: decoder, allowed: ["type", "x", "y", "text", "size", "color"])
      let x = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .x), min: 0, max: 100, name: "x")
      let y = try OverlayValidation.validateFinite(
        c.decode(Double.self, forKey: .y), min: 0, max: 100, name: "y")
      let text = try OverlayValidation.validateText(
        c.decode(String.self, forKey: .text),
        maxLength: OverlayLimits.maxSketchTextLength, allowNewlines: false)
      let size = try OverlayValidation.validateFinite(
        c.decodeIfPresent(Double.self, forKey: .size) ?? 14, min: 8, max: 40, name: "size")
      let color = try c.decodeIfPresent(OverlayColor.self, forKey: .color)
      self = .text(x: x, y: y, text: text, size: size, color: color)
    }
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(type, forKey: .type)
    switch self {
    case let .path(points, smooth, closed, color, fill, strokeWidth):
      try c.encode(points, forKey: .points)
      try c.encode(smooth, forKey: .smooth)
      try c.encode(closed, forKey: .closed)
      try c.encodeIfPresent(color, forKey: .color)
      try c.encodeIfPresent(fill, forKey: .fill)
      try c.encode(strokeWidth, forKey: .strokeWidth)
    case let .circle(cx, cy, r, color, fill, strokeWidth):
      try c.encode(cx, forKey: .cx)
      try c.encode(cy, forKey: .cy)
      try c.encode(r, forKey: .r)
      try c.encodeIfPresent(color, forKey: .color)
      try c.encodeIfPresent(fill, forKey: .fill)
      try c.encode(strokeWidth, forKey: .strokeWidth)
    case let .ellipse(cx, cy, rx, ry, rotation, color, fill, strokeWidth):
      try c.encode(cx, forKey: .cx)
      try c.encode(cy, forKey: .cy)
      try c.encode(rx, forKey: .rx)
      try c.encode(ry, forKey: .ry)
      try c.encode(rotation, forKey: .rotation)
      try c.encodeIfPresent(color, forKey: .color)
      try c.encodeIfPresent(fill, forKey: .fill)
      try c.encode(strokeWidth, forKey: .strokeWidth)
    case let .arc(cx, cy, r, startAngle, endAngle, color, strokeWidth):
      try c.encode(cx, forKey: .cx)
      try c.encode(cy, forKey: .cy)
      try c.encode(r, forKey: .r)
      try c.encode(startAngle, forKey: .startAngle)
      try c.encode(endAngle, forKey: .endAngle)
      try c.encodeIfPresent(color, forKey: .color)
      try c.encode(strokeWidth, forKey: .strokeWidth)
    case let .dot(cx, cy, r, color):
      try c.encode(cx, forKey: .cx)
      try c.encode(cy, forKey: .cy)
      try c.encode(r, forKey: .r)
      try c.encodeIfPresent(color, forKey: .color)
    case let .text(x, y, text, size, color):
      try c.encode(x, forKey: .x)
      try c.encode(y, forKey: .y)
      try c.encode(text, forKey: .text)
      try c.encode(size, forKey: .size)
      try c.encodeIfPresent(color, forKey: .color)
    }
  }
}

struct SketchOverlay: Codable, Equatable, Sendable, Identifiable {
  let id: String
  let anchor: OverlayAnchor
  let width: Double
  let height: Double
  /// A ready-made drawing from Doodles.swift, in place of strokes.
  let name: DoodleName?
  /// What the person's own cat or dog looks like. Saga remembers it.
  let pet: DoodlePet?
  let strokes: [SketchStroke]
  let motion: SketchMotion
  let caption: String?
  let trackLive: Bool
  let accent: OverlayAccent?
  let opacity: Double?
  let ttlMs: Int?

  private enum CodingKeys: String, CodingKey {
    case kind, id, anchor, width, height, name, pet, strokes, motion, caption, trackLive, accent
    case opacity, ttlMs
  }

  init(
    id: String, anchor: OverlayAnchor, width: Double = 150, height: Double = 150,
    name: DoodleName? = nil, pet: DoodlePet? = nil, strokes: [SketchStroke] = [],
    motion: SketchMotion = .draw, caption: String? = nil,
    trackLive: Bool? = nil, accent: OverlayAccent? = nil, opacity: Double? = nil,
    ttlMs: Int? = nil
  ) {
    self.id = id
    self.anchor = Self.anchor(anchor, for: name)
    self.width = width
    self.height = height
    self.name = name
    self.pet = pet
    self.strokes = strokes
    self.motion = motion
    self.caption = caption
    self.trackLive = trackLive ?? (anchor.kind == .hand || anchor.kind == .face)
    self.accent = accent
    self.opacity = opacity
    self.ttlMs = ttlMs
  }

  /// A high five goes on the palm, whatever part of the hand was named.
  private static func anchor(_ anchor: OverlayAnchor, for name: DoodleName?) -> OverlayAnchor {
    guard name == .hand, case let .hand(_, handIndex, fallbackRect, _) = anchor else { return anchor }
    return .hand(
      landmark: .palm, handIndex: handIndex, fallbackRect: fallbackRect, placement: .center)
  }

  /// The place itself, not the whole hand around it.
  var onPalm: Bool { name == .hand && anchor.kind == .hand }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder,
      allowed: [
        "kind", "id", "anchor", "width", "height", "name", "pet", "strokes", "motion", "caption",
        "trackLive", "accent", "opacity", "ttlMs",
      ])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    let name = try c.decodeIfPresent(DoodleName.self, forKey: .name)
    self.name = name
    let anchor = Self.anchor(try c.decode(OverlayAnchor.self, forKey: .anchor), for: name)
    self.anchor = anchor
    let usual = name == nil ? 150 : OverlayLimits.doodleSize
    self.width = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .width) ?? usual,
      min: OverlayLimits.minSketchSize, max: OverlayLimits.maxSketchSize, name: "width")
    self.height = try OverlayValidation.validateFinite(
      c.decodeIfPresent(Double.self, forKey: .height) ?? usual,
      min: OverlayLimits.minSketchSize, max: OverlayLimits.maxSketchSize, name: "height")
    let strokes = try c.decodeIfPresent([SketchStroke].self, forKey: .strokes) ?? []
    // Either a name or strokes, never both and never neither.
    guard strokes.isEmpty == (name != nil), name == nil || !c.contains(.strokes) else {
      throw OverlayValidationError.emptySketch
    }
    let pet = try c.decodeIfPresent(DoodlePet.self, forKey: .pet)
    guard pet == nil || name == .pet else { throw OverlayValidationError.emptySketch }
    self.pet = pet
    if let name, DoodleBook.shared?.drawing(name, pet: pet ?? DoodlePet.saved) == nil {
      throw OverlayValidationError.missingDoodle(name)
    }
    guard strokes.count <= OverlayLimits.maxSketchStrokes else {
      throw OverlayValidationError.tooManySketchStrokes(strokes.count)
    }
    self.strokes = strokes
    self.motion = try c.decodeIfPresent(SketchMotion.self, forKey: .motion) ?? .draw
    self.caption = try c.decodeIfPresent(String.self, forKey: .caption).map {
      try OverlayValidation.validateText($0, maxLength: 80, allowNewlines: false)
    }
    self.trackLive =
      try c.decodeIfPresent(Bool.self, forKey: .trackLive)
      ?? (anchor.kind == .hand || anchor.kind == .face)
    self.accent = try c.decodeIfPresent(OverlayAccent.self, forKey: .accent)
    self.opacity = try OverlayValidation.validateOpacity(
      c.decodeIfPresent(Double.self, forKey: .opacity))
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("sketch", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(anchor, forKey: .anchor)
    try c.encode(width, forKey: .width)
    try c.encode(height, forKey: .height)
    try c.encodeIfPresent(name, forKey: .name)
    try c.encodeIfPresent(pet, forKey: .pet)
    if name == nil { try c.encode(strokes, forKey: .strokes) }
    try c.encode(motion, forKey: .motion)
    try c.encodeIfPresent(caption, forKey: .caption)
    try c.encode(trackLive, forKey: .trackLive)
    try c.encodeIfPresent(accent, forKey: .accent)
    try c.encodeIfPresent(opacity, forKey: .opacity)
    try c.encodeIfPresent(ttlMs, forKey: .ttlMs)
  }
}

/// Not a drawing but a way of working: Saga follows what is pointed at, circles it and answers
/// `ask` beside it. PointTracker.swift does the following.
struct PointOverlay: Codable, Equatable, Sendable, Identifiable {
  enum Source: String, Codable, Equatable, Sendable { case auto, mouse, finger }
  let id: String
  let ask: String
  let source: Source
  /// False answers once, for the spot that was pointed at when the request was made.
  let follow: Bool
  let accent: OverlayAccent?
  let opacity: Double?
  let ttlMs: Int?

  private enum CodingKeys: String, CodingKey {
    case kind, id, ask, source, follow, accent, opacity, ttlMs
  }

  init(
    id: String, ask: String, source: Source = .auto, follow: Bool = true,
    accent: OverlayAccent? = nil, opacity: Double? = nil, ttlMs: Int? = nil
  ) {
    self.id = id
    self.ask = ask
    self.source = source
    self.follow = follow
    self.accent = accent
    self.opacity = opacity
    self.ttlMs = ttlMs
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder,
      allowed: ["kind", "id", "ask", "source", "follow", "accent", "opacity", "ttlMs"])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = try OverlayValidation.validateID(c.decode(String.self, forKey: .id))
    self.ask = try OverlayValidation.validateText(
      c.decode(String.self, forKey: .ask), maxLength: OverlayLimits.maxPointAskLength,
      allowNewlines: false)
    self.source = try c.decodeIfPresent(Source.self, forKey: .source) ?? .auto
    self.follow = try c.decodeIfPresent(Bool.self, forKey: .follow) ?? true
    self.accent = try c.decodeIfPresent(OverlayAccent.self, forKey: .accent)
    self.opacity = try OverlayValidation.validateOpacity(
      c.decodeIfPresent(Double.self, forKey: .opacity))
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode("point", forKey: .kind)
    try c.encode(id, forKey: .id)
    try c.encode(ask, forKey: .ask)
    try c.encode(source, forKey: .source)
    try c.encode(follow, forKey: .follow)
    try c.encodeIfPresent(accent, forKey: .accent)
    try c.encodeIfPresent(opacity, forKey: .opacity)
    try c.encodeIfPresent(ttlMs, forKey: .ttlMs)
  }
}

enum OverlayPrimitive: Codable, Equatable, Sendable, Identifiable {
  enum Kind: String, Codable, Equatable, Sendable {
    case bubble, spotlight, callout, arrow, highlight, checklist, sticky, sketch, point
  }

  case bubble(BubbleOverlay)
  case spotlight(SpotlightOverlay)
  case callout(CalloutOverlay)
  case arrow(ArrowOverlay)
  case highlight(HighlightOverlay)
  case checklist(ChecklistOverlay)
  case sticky(StickyOverlay)
  case sketch(SketchOverlay)
  case point(PointOverlay)

  var id: String {
    switch self {
    case let .bubble(v): return v.id
    case let .spotlight(v): return v.id
    case let .callout(v): return v.id
    case let .arrow(v): return v.id
    case let .highlight(v): return v.id
    case let .checklist(v): return v.id
    case let .sticky(v): return v.id
    case let .sketch(v): return v.id
    case let .point(v): return v.id
    }
  }

  /// Whether it puts a piece of paper or a ring on the screen that could cover something nearby.
  var coversNearby: Bool {
    switch self {
    case .bubble, .callout, .checklist, .sticky: return true
    case let .spotlight(v): return v.label?.isEmpty == false
    case let .arrow(v): return v.label?.isEmpty == false
    case let .highlight(v): return v.shape != .band || v.label?.isEmpty == false
    case .sketch, .point: return false
    }
  }

  var kind: Kind {
    switch self {
    case .bubble: return .bubble
    case .spotlight: return .spotlight
    case .callout: return .callout
    case .arrow: return .arrow
    case .highlight: return .highlight
    case .checklist: return .checklist
    case .sticky: return .sticky
    case .sketch: return .sketch
    case .point: return .point
    }
  }

  var ttlMs: Int? {
    switch self {
    case let .bubble(v): return v.ttlMs
    case let .spotlight(v): return v.ttlMs
    case let .callout(v): return v.ttlMs
    case let .arrow(v): return v.ttlMs
    case let .highlight(v): return v.ttlMs
    case let .checklist(v): return v.ttlMs
    case let .sticky(v): return v.ttlMs
    case let .sketch(v): return v.ttlMs
    case let .point(v): return v.ttlMs
    }
  }

  private enum KindKey: String, CodingKey { case kind }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: KindKey.self)
    let kind = try c.decode(Kind.self, forKey: .kind)
    switch kind {
    case .bubble: self = .bubble(try BubbleOverlay(from: decoder))
    case .spotlight: self = .spotlight(try SpotlightOverlay(from: decoder))
    case .callout: self = .callout(try CalloutOverlay(from: decoder))
    case .arrow: self = .arrow(try ArrowOverlay(from: decoder))
    case .highlight: self = .highlight(try HighlightOverlay(from: decoder))
    case .checklist: self = .checklist(try ChecklistOverlay(from: decoder))
    case .sticky: self = .sticky(try StickyOverlay(from: decoder))
    case .sketch: self = .sketch(try SketchOverlay(from: decoder))
    case .point: self = .point(try PointOverlay(from: decoder))
    }
  }

  func encode(to encoder: Encoder) throws {
    switch self {
    case let .bubble(v): try v.encode(to: encoder)
    case let .spotlight(v): try v.encode(to: encoder)
    case let .callout(v): try v.encode(to: encoder)
    case let .arrow(v): try v.encode(to: encoder)
    case let .highlight(v): try v.encode(to: encoder)
    case let .checklist(v): try v.encode(to: encoder)
    case let .sticky(v): try v.encode(to: encoder)
    case let .sketch(v): try v.encode(to: encoder)
    case let .point(v): try v.encode(to: encoder)
    }
  }
}

struct OverlayScene: Codable, Equatable, Sendable {
  let version: Int
  let sceneId: String?
  let replace: Bool
  let ttlMs: Int?
  let primitives: [OverlayPrimitive]

  private enum CodingKeys: String, CodingKey {
    case version, sceneId, replace, ttlMs, primitives
  }

  init(
    version: Int = OverlayLimits.schemaVersion,
    sceneId: String? = nil,
    replace: Bool = true,
    ttlMs: Int? = nil,
    primitives: [OverlayPrimitive]
  ) {
    self.version = version
    self.sceneId = sceneId
    self.replace = replace
    self.ttlMs = ttlMs
    self.primitives = primitives
  }

  init(from decoder: Decoder) throws {
    try OverlayValidation.rejectUnknownKeys(
      in: decoder, allowed: ["version", "sceneId", "replace", "ttlMs", "primitives"])
    let c = try decoder.container(keyedBy: CodingKeys.self)
    let version = try c.decodeIfPresent(Int.self, forKey: .version) ?? OverlayLimits.schemaVersion
    guard version == OverlayLimits.schemaVersion else {
      throw OverlayValidationError.unsupportedVersion(version)
    }
    self.version = version
    self.sceneId = try c.decodeIfPresent(String.self, forKey: .sceneId).map {
      try OverlayValidation.validateID($0)
    }
    self.replace = try c.decodeIfPresent(Bool.self, forKey: .replace) ?? true
    self.ttlMs = try OverlayValidation.validateTTL(c.decodeIfPresent(Int.self, forKey: .ttlMs))
    let primitives = try c.decode([OverlayPrimitive].self, forKey: .primitives)
    guard primitives.count <= OverlayLimits.maxPrimitives else {
      throw OverlayValidationError.tooManyPrimitives(primitives.count)
    }
    var seen = Set<String>()
    for primitive in primitives {
      guard seen.insert(primitive.id).inserted else {
        throw OverlayValidationError.duplicatePrimitiveID(primitive.id)
      }
    }
    let points = primitives.filter { $0.kind == .point }.count
    guard points <= 1 else { throw OverlayValidationError.tooManyPoints(points) }
    self.primitives = primitives
  }

  static func decode(from data: Data) throws -> OverlayScene {
    guard !data.isEmpty, data.count <= OverlayLimits.maxJSONBytes else {
      throw OverlayValidationError.payloadTooLarge(data.count)
    }
    return try JSONDecoder().decode(OverlayScene.self, from: data)
  }

  static func decode(from json: String) throws -> OverlayScene {
    try decode(from: Data(json.utf8))
  }
}

// MARK: - Ink & Paper Views (the marker and the paper live in OverlayPen.swift)

final class FloatingBubbleView: PaperView {
  private let sourceLabel = NSTextField(wrappingLabelWithString: "")
  private let mainLabel = NSTextField(wrappingLabelWithString: "")
  private let streamDot = NSView()
  private(set) var text: String
  private(set) var sourceText: String?
  private(set) var streaming: Bool
  private let maxWidth: CGFloat
  private var cardSize: CGSize = .zero
  private var sourceSize: CGSize = .zero
  private var mainSize: CGSize = .zero
  private static let pad = CGSize(width: 17, height: 12)
  /// A caption keeps one width, so the card does not jump with every word.
  var steadyWidth: CGFloat = 0 { didSet { if steadyWidth != oldValue { _ = update(text: text) } } }

  init(_ bubble: BubbleOverlay) {
    self.text = bubble.text
    self.sourceText = bubble.sourceText
    self.streaming = bubble.streaming
    self.maxWidth = CGFloat(bubble.maxWidth)
    super.init(frame: .zero)
    radius = 18
    Paper.style(sourceLabel, Pen.font(12.5, .semibold), 0.62)
    Paper.style(mainLabel, Pen.font(15.5, .bold))
    streamDot.wantsLayer = true
    streamDot.layer?.cornerRadius = 3.5
    streamDot.layer?.backgroundColor = Pen.ink(bubble.accent).cgColor
    addSubview(sourceLabel)
    addSubview(mainLabel)
    addSubview(streamDot)
    _ = update(text: bubble.text, sourceText: bubble.sourceText, streaming: bubble.streaming)
  }

  required init?(coder: NSCoder) { nil }

  /// Returns the size of the card. A tail, if there is one, adds to that on its own side.
  @discardableResult
  func update(text: String, sourceText: String? = nil, streaming: Bool? = nil) -> CGSize {
    self.text = text
    if let sourceText { self.sourceText = sourceText }
    if let streaming { self.streaming = streaming }
    mainLabel.stringValue = self.text
    sourceLabel.stringValue = self.sourceText ?? ""
    sourceLabel.isHidden = (self.sourceText ?? "").isEmpty
    streamDot.isHidden = !self.streaming
    if steadyWidth > 0 {
      for label in [mainLabel, sourceLabel] {
        let rtl = Self.readsRightToLeft(label.stringValue)
        label.baseWritingDirection = rtl ? .rightToLeft : .leftToRight
        label.alignment = rtl ? .right : .left
      }
    }

    let dotSpace: CGFloat = self.streaming ? 14 : 0
    let gap: CGFloat = sourceLabel.isHidden ? 0 : 4
    // A long message gets a wider card before it gets a very tall one.
    for width in [maxWidth, max(maxWidth, 480), max(maxWidth, 620)] {
      let inner = max(120, width - Self.pad.width * 2 - dotSpace)
      mainSize = Paper.fit(mainLabel, maxWidth: inner, maxHeight: 420)
      sourceSize = Paper.fit(sourceLabel, maxWidth: inner, maxHeight: 180)
      cardSize = CGSize(
        width: max(
          64, steadyWidth, max(mainSize.width, sourceSize.width) + Self.pad.width * 2 + dotSpace),
        height: max(42, Self.pad.height * 2 + sourceSize.height + gap + mainSize.height))
      if cardSize.height <= 420 { break }
    }
    if steadyWidth > 0 {
      // The full width, so text that reads from the right starts at the right edge.
      let inner = cardSize.width - Self.pad.width * 2 - dotSpace
      mainSize.width = inner
      sourceSize.width = inner
    }
    arrange()
    return cardSize
  }

  static func readsRightToLeft(_ text: String) -> Bool {
    var count = 0
    for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
      let rtl = (0x0590...0x08FF).contains(scalar.value) || (0xFB1D...0xFEFC).contains(scalar.value)
      count += rtl ? 1 : -1
    }
    return count > 0
  }

  func point(_ tail: PaperTail?) {
    self.tail = tail
    arrange()
  }

  /// The dot beats while the answer is on its way.
  func beat(_ on: Bool) {
    guard on else { return streamDot.layer?.removeAnimation(forKey: "beat") ?? () }
    let beat = CABasicAnimation(keyPath: "opacity")
    beat.fromValue = 1
    beat.toValue = 0.25
    beat.duration = 0.42
    beat.autoreverses = true
    beat.repeatCount = .infinity
    streamDot.layer?.add(beat, forKey: "beat")
  }

  private func arrange() {
    let room = tail?.room ?? NSEdgeInsets()
    frame = CGRect(
      x: 0, y: 0, width: cardSize.width + room.left + room.right,
      height: cardSize.height + room.top + room.bottom)
    let x = room.left + Self.pad.width
    let gap: CGFloat = sourceLabel.isHidden ? 0 : 4
    var y = room.top + (cardSize.height - sourceSize.height - gap - mainSize.height) / 2
    if !sourceLabel.isHidden {
      sourceLabel.frame = CGRect(origin: CGPoint(x: x, y: y), size: sourceSize)
      y += sourceSize.height + gap
    }
    mainLabel.frame = CGRect(origin: CGPoint(x: x, y: y), size: mainSize)
    streamDot.frame = CGRect(
      x: room.left + cardSize.width - Self.pad.width - 3, y: room.top + Self.pad.height + 4,
      width: 7, height: 7)
  }
}

private final class SpotlightOverlayView: MarkerView {
  let cutoutRect: CGRect
  private let cornerRadius: CGFloat
  private let scrimOpacity: CGFloat

  init(
    frame: CGRect, cutoutRect: CGRect, cornerRadius: CGFloat, scrimOpacity: CGFloat,
    accent: OverlayAccent?, label: String?, tag spot: CGPoint?, animate: Bool
  ) {
    self.cutoutRect = cutoutRect
    self.cornerRadius = cornerRadius
    self.scrimOpacity = scrimOpacity
    super.init(frame: frame)
    lay(
      [
        Pen.Stroke(
          points: Pen.box(around: cutoutRect.insetBy(dx: -1, dy: -1), within: bounds),
          color: Pen.ink(accent), duration: 0.5)
      ], animate: animate)
    if let label, let spot {
      let tag = PaperTag(label)
      tag.setFrameOrigin(spot)
      addSubview(tag)
    }
  }

  /// Where the words go: above the lit part, or below it when there is no room above.
  static func spot(for label: String, about cutout: CGRect, within screen: CGRect) -> CGRect {
    let tag = PaperTag(label)
    let half = tag.frame.height / 2
    let above = cutout.minY - tag.frame.height - 22
    let y = above > screen.minY + 6 ? above + half : cutout.maxY + 22 + half
    tag.center(at: CGPoint(x: cutout.midX, y: y), in: screen)
    return tag.frame
  }

  required init?(coder: NSCoder) { nil }

  override func draw(_ dirtyRect: NSRect) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    let outer = CGMutablePath()
    outer.addRect(bounds)
    let radius = max(0, min(cornerRadius, min(cutoutRect.width, cutoutRect.height) / 2))
    outer.addPath(
      CGPath(roundedRect: cutoutRect, cornerWidth: radius, cornerHeight: radius, transform: nil))
    ctx.setFillColor(Pen.navy.withAlphaComponent(scrimOpacity).cgColor)
    ctx.addPath(outer)
    ctx.fillPath(using: .evenOdd)
    super.draw(dirtyRect)
  }
}

/// One step: an inked number on paper, and a line that ties the card to what it is about.
final class CalloutCardView: MarkerView {
  static let margin: CGFloat = PaperTag.shade
  static let reach: CGFloat = 46
  let paper = PaperView()
  let ring = MarkerView(frame: CGRect(x: 7, y: 5, width: 46, height: 46))
  private let accent: NSColor

  init(_ callout: CalloutOverlay) {
    accent = Pen.ink(callout.accent)
    super.init(frame: .zero)
    let badge = NSTextField(labelWithString: String(callout.step))
    let titleLabel = NSTextField(wrappingLabelWithString: callout.title)
    let bodyLabel = NSTextField(wrappingLabelWithString: callout.body ?? "")
    bodyLabel.isHidden = (callout.body ?? "").isEmpty
    Paper.style(badge, Pen.font(17, .heavy))
    badge.alignment = .center
    Paper.style(titleLabel, Pen.font(15, .heavy))
    Paper.style(bodyLabel, Pen.font(13.5, .medium), 0.82)
    [titleLabel, bodyLabel, ring, badge].forEach { paper.addSubview($0) }
    addSubview(paper)
    paper.castShadow()

    let x: CGFloat = 58
    let titleSize = Paper.fit(titleLabel, maxWidth: 246, maxHeight: 160)
    let bodySize = Paper.fit(bodyLabel, maxWidth: 246, maxHeight: 380)
    let gap: CGFloat = bodyLabel.isHidden ? 0 : 2
    let words = titleSize.height + gap + bodySize.height
    paper.frame.size = CGSize(
      width: ceil(x + max(titleSize.width, bodySize.width) + 17), height: max(56, words + 28))
    let top = bodyLabel.isHidden ? (paper.frame.height - words) / 2 : 14
    titleLabel.frame = CGRect(origin: CGPoint(x: x, y: top), size: titleSize)
    bodyLabel.frame = CGRect(
      origin: CGPoint(x: x, y: top + titleSize.height + gap), size: bodySize)
    let badgeSize = badge.cell?.cellSize ?? CGSize(width: 24, height: 21)
    badge.frame = CGRect(
      x: ring.frame.midX - 23, y: ring.frame.midY - badgeSize.height / 2, width: 46,
      height: badgeSize.height)
  }

  required init?(coder: NSCoder) { nil }

  /// The panel this card needs, given where the card goes and what it is about.
  /// The place beside a circled thing. `hint` is where the model wanted the card: its side is
  /// kept, and as much of the distance as the line back to the circle can bridge.
  static func place(_ size: CGSize, beside mark: CGRect, hint: CGRect, within screen: CGRect)
    -> CGRect
  {
    let room = screen.insetBy(dx: OverlaySeats.edge, dy: OverlaySeats.edge)
    let away = [
      hint.minX - mark.maxX, mark.minX - hint.maxX, hint.minY - mark.maxY, mark.minY - hint.maxY,
    ]
    let first = away.indices.max { away[$0] < away[$1] } ?? 0
    let sides = away[first] > 0 ? [first] + (0..<4).filter { $0 != first } : [0, 1, 2, 3]
    let y = min(max(mark.midY - size.height / 2, room.minY), room.maxY - size.height)
    let x = min(max(mark.midX - size.width / 2, room.minX), room.maxX - size.width)
    for side in sides {
      for distance in [min(max(reach, away[side]), 140), reach, 20] {
        let origin =
          switch side {
          case 0: CGPoint(x: mark.maxX + distance, y: y)
          case 1: CGPoint(x: mark.minX - distance - size.width, y: y)
          case 2: CGPoint(x: x, y: mark.maxY + distance)
          default: CGPoint(x: x, y: mark.minY - distance - size.height)
          }
        let card = CGRect(origin: origin, size: size)
        if room.insetBy(dx: -0.5, dy: -0.5).contains(card) { return card }
      }
    }
    return CGRect(origin: CGPoint(x: x, y: y), size: size)
  }

  static func plan(
    card: CGRect, about target: CGRect?, within screen: CGRect, avoiding others: [CGRect] = []
  ) -> (panel: CGRect, tie: [CGPoint]) {
    var tie: [CGPoint] = []
    if let target, let tail = PaperTail(card: card, about: target, reach: 160) {
      let start: CGPoint
      switch tail.side {
      case .top: start = CGPoint(x: card.minX + tail.at, y: card.minY - 3)
      case .bottom: start = CGPoint(x: card.minX + tail.at, y: card.maxY + 3)
      case .left: start = CGPoint(x: card.minX - 3, y: card.minY + tail.at)
      case .right: start = CGPoint(x: card.maxX + 3, y: card.minY + tail.at)
      }
      let aim = CGPoint(
        x: min(max(start.x, target.minX + min(10, target.width / 2)), target.maxX - min(10, target.width / 2)),
        y: min(max(start.y, target.minY + min(6, target.height / 2)), target.maxY - min(6, target.height / 2)))
      let end = Pen.stop(before: target, from: start, aiming: aim, gap: 5)
      let length = hypot(end.x - start.x, end.y - start.y)
      if length > 10 {
        let bow = min(6, length * 0.1)
        let mid = CGPoint(
          x: (start.x + end.x) / 2 - (end.y - start.y) / length * bow,
          y: (start.y + end.y) / 2 + (end.x - start.x) / length * bow)
        tie = Pen.curve([start, mid, end])
      }
    }
    // No line at all is better than one that runs over another note.
    if tie.contains(where: { p in others.contains { $0.insetBy(dx: -3, dy: -3).contains(p) } }) {
      tie = []
    }
    var panel = card.insetBy(dx: -margin, dy: -margin)
    if !tie.isEmpty { panel = panel.union(Pen.Stroke(points: tie).bounds) }
    return (panel.intersection(screen.insetBy(dx: -margin, dy: -margin)).integral, tie)
  }

  func arrange(card: CGRect, tie: [CGPoint], in panel: CGRect, animate: Bool) {
    frame = CGRect(origin: .zero, size: panel.size)
    paper.setFrameOrigin(CGPoint(x: card.minX - panel.minX, y: card.minY - panel.minY))
    lift()
    lay(
      [
        Pen.Stroke(
          points: tie.map { CGPoint(x: $0.x - panel.minX, y: $0.y - panel.minY) }, width: 4.5,
          color: accent, from: 0.7, to: 0.55, duration: 0.24, delay: 0.1)
      ], animate: animate)
    ring.lift()
    ring.lay(
      [
        Pen.Stroke(
          points: Pen.loop(around: CGRect(x: 21, y: 16, width: 4, height: 14)), width: 4,
          color: accent, edge: 0, duration: 0.36, delay: 0.24)
      ], animate: animate)
  }

  override func wipeInk() -> CFTimeInterval {
    ring.wipeInk()
    return max(super.wipeInk(), Pen.wipe)
  }
}

/// An arrow that starts at its words, stops just short of the target and nudges once.
final class ArrowOverlayView: MarkerView {
  struct Plan {
    let line: [CGPoint]
    let head: [CGPoint]
    let angle: CGFloat
    /// Where the words go. Nil without words.
    let tag: CGRect?
    let bounds: CGRect

    func moved(dx: CGFloat, dy: CGFloat) -> Plan {
      let shift = { (p: CGPoint) in CGPoint(x: p.x + dx, y: p.y + dy) }
      return Plan(
        line: line.map(shift), head: head.map(shift), angle: angle,
        tag: tag?.offsetBy(dx: dx, dy: dy), bounds: bounds.offsetBy(dx: dx, dy: dy))
    }
  }

  private(set) var nudges = false
  /// Little steps in place of the line.
  private(set) var prints: [CGPath] = []
  private var ink = Pen.coral
  var activeAnimationCount: Int { inkAnimationCount }

  static func width(_ strokeWidth: Double) -> CGFloat { min(11, max(4, CGFloat(strokeWidth) * 1.45)) }

  static func plan(
    from: CGRect, start: CGPoint, to: CGRect, end: CGPoint, curvature: Double, label: String?,
    width: CGFloat, within screen: CGRect, on display: CGRect? = nil,
    seat: (CGRect) -> CGRect? = { $0 }
  ) -> Plan {
    let fromThing = from.width > 6 && from.height > 6 && !from.contains(end)
    let size = label.flatMap { $0.isEmpty ? nil : PaperTag.size(of: $0) }
    let headLength = max(13, width * 2.8)
    func clamp(_ r: CGRect) -> CGRect {
      CGRect(
        x: min(max(r.minX, screen.minX + 8), max(screen.minX + 8, screen.maxX - r.width - 8)),
        y: min(max(r.minY, screen.minY + 8), max(screen.minY + 8, screen.maxY - r.height - 8)),
        width: r.width, height: r.height)
    }
    func around(_ p: CGPoint, _ s: CGSize) -> CGRect {
      clamp(CGRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height))
    }
    func attempt(_ p0: CGPoint) -> (line: [CGPoint], tag: CGRect?) {
      var tag: CGRect?
      var a = p0
      if let size, !fromThing, let r = seat(around(p0, size)) {
        tag = r
        a = CGPoint(x: r.midX, y: r.midY)
      }
      let dx = end.x - a.x
      let dy = end.y - a.y
      let distance = max(0.5, hypot(dx, dy))
      let bend = CGFloat(curvature) * min(240, max(24, distance * 0.45))
      let control = CGPoint(
        x: (a.x + end.x) / 2 - dy / distance * bend, y: (a.y + end.y) / 2 + dx / distance * bend)
      var line = (0...60).map { i -> CGPoint in
        let t = CGFloat(i) / 60
        let u = 1 - t
        return CGPoint(
          x: u * u * a.x + 2 * u * t * control.x + t * t * end.x,
          y: u * u * a.y + 2 * u * t * control.y + t * t * end.y)
      }
      let goal = to.contains(a) ? CGRect(x: end.x - 9, y: end.y - 9, width: 18, height: 18)
        : to.insetBy(dx: -9, dy: -9)
      if let last = line.firstIndex(where: goal.contains) { line.removeSubrange(last...) }
      let leave = tag?.insetBy(dx: -7, dy: -7) ?? (fromThing ? from.insetBy(dx: -7, dy: -7) : nil)
      if let leave, let out = line.lastIndex(where: leave.contains) { line.removeSubrange(...out) }
      return (line, tag)
    }
    func length(_ l: [CGPoint]) -> CGFloat {
      zip(l, l.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }
    var made = attempt(start)
    if length(made.line) < 26 {
      // The words sat on top of the target. Step back so there is room for an arrow.
      var away = CGPoint(x: screen.midX - end.x, y: screen.midY - end.y)
      if hypot(away.x, away.y) < 40 { away = CGPoint(x: -0.6, y: 0.8) }
      let d = hypot(away.x, away.y)
      let step = 70 + max(size?.width ?? 0, max(to.width, to.height)) / 2
      made = attempt(CGPoint(x: end.x + away.x / d * step, y: end.y + away.y / d * step))
    }
    var line = made.line
    if line.count < 2 { line = [CGPoint(x: end.x - 30, y: end.y - 20), CGPoint(x: end.x - 9, y: end.y - 6)] }
    let tip = line[line.count - 1]
    let before = line[max(0, line.count - 5)]
    let angle = atan2(tip.y - before.y, tip.x - before.x)
    let head = Pen.head(at: tip, angle: angle, length: headLength)

    var tag = made.tag
    if let size, tag == nil {
      // Both ends are things on the screen, so the words sit beside the middle of the line.
      let mid = line[line.count / 2]
      let dx = tip.x - line[0].x
      let dy = tip.y - line[0].y
      let d = max(0.001, hypot(dx, dy)) * (curvature < 0 ? -1 : 1)
      // Straight out from the line, on the side it bends towards.
      let n = CGPoint(x: -dy / d, y: dx / d)
      let off = abs(n.x) * size.width / 2 + abs(n.y) * size.height / 2 + 12
      // Further out only when the words would touch the arrow, for example near a screen edge.
      let sides = [1, -1, 1.7, -1.7, 2.6, -2.6].map {
        around(CGPoint(x: mid.x + n.x * off * $0, y: mid.y + n.y * off * $0), size)
      }
      let ink = line + head
      let seats = sides.compactMap(seat)
      tag =
        seats.first { side in !ink.contains(where: side.insetBy(dx: -4, dy: -4).contains) }
        ?? seats.first
    }
    var bounds = Pen.Stroke(points: line, width: width).bounds
      .union(Pen.Stroke(points: head, width: width).bounds).insetBy(dx: -10, dy: -10)
    if let tag { bounds = bounds.union(tag.insetBy(dx: -PaperTag.shade, dy: -PaperTag.shade)) }
    return Plan(
      line: line, head: head, angle: angle, tag: tag,
      bounds: bounds.intersection(display ?? screen).integral)
  }

  /// `plan` is in this view's own coordinates.
  init(
    frame: CGRect, plan: Plan, width: CGFloat, accent: OverlayAccent?, label: String?,
    paw: DoodleDrawing? = nil, animate: Bool
  ) {
    super.init(frame: frame)
    let ink = Pen.ink(accent)
    self.ink = ink
    if let paw {
      prints = PawPrints.spots(along: plan.line).map { PawPrints.path(at: $0, paw) }
      PawPrints.lay(prints, ink: ink, on: inkLayer, in: bounds, animate: animate)
    }
    lay(
      paw != nil ? [] : [
        Pen.Stroke(points: plan.line, width: width, color: ink, from: 0.6, to: 0.75, duration: 0.32),
        Pen.Stroke(
          points: plan.head, width: width, color: ink, from: 0.7, to: 0.7, duration: 0.16,
          delay: 0.28),
      ], animate: animate)
    if let label, let box = plan.tag {
      let tag = PaperTag(label)
      tag.setFrameOrigin(box.origin)
      addSubview(tag)
    }
    guard animate, paw == nil else { return }
    let nudge = CAKeyframeAnimation(keyPath: "position")
    nudge.isAdditive = true
    let out = CGPoint(x: cos(plan.angle) * 7, y: sin(plan.angle) * 7)
    nudge.values = [CGPoint.zero, out, .zero].map { NSValue(point: $0) }
    nudge.keyTimes = [0, 0.45, 1]
    nudge.duration = 0.44
    nudge.beginTime = inkLayer.convertTime(CACurrentMediaTime(), from: nil) + 0.52
    nudge.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    inkLayer.add(nudge, forKey: "nudge")
    nudges = true
  }

  override func paintInk(in ctx: CGContext) {
    super.paintInk(in: ctx)
    PawPrints.paint(prints, ink: ink, in: ctx)
  }

  required init?(coder: NSCoder) { nil }
}

/// A loop around a thing, a box around it, or a highlighter swipe over it.
final class HighlightOverlayView: MarkerView {
  /// Room the ink needs around its target.
  static let margin: CGFloat = 24
  var activeAnimationCount: Int { inkAnimationCount }

  /// How far a ring may reach: up to the next choice above and below, but never into its own words.
  static func lane(around target: CGRect, options: [CGRect], within display: CGRect) -> CGRect {
    var (top, bottom) = (display.minY, display.maxY)
    for r in options where r.minX < target.maxX + 12 && r.maxX > target.minX - 12 {
      if r.maxY <= target.minY + 1 { top = max(top, r.maxY) }
      if r.minY >= target.maxY - 1 { bottom = min(bottom, r.minY) }
    }
    top = max(display.minY, min(top, target.minY - 6))
    bottom = min(display.maxY, max(bottom, target.maxY + 6))
    return CGRect(x: display.minX, y: top, width: display.width, height: max(0, bottom - top))
  }

  /// Where the words go: at the end of a highlighter swipe, otherwise above, or below when there
  /// is no room above.
  static func spot(
    for label: String, shape: OverlayHighlightShape, about target: CGRect, within screen: CGRect
  ) -> CGRect {
    let size = PaperTag.size(of: label)
    let room = screen.insetBy(dx: 8, dy: 8)
    if shape == .band, target.maxX + 12 + size.width <= room.maxX {
      let y = min(max(target.midY - size.height / 2, room.minY), max(room.minY, room.maxY - size.height))
      return CGRect(origin: CGPoint(x: target.maxX + 12, y: y.rounded()), size: size)
    }
    let gap: CGFloat = shape == .band ? 8 : 16
    let above = target.minY - gap - size.height
    let x = min(max(target.midX - size.width / 2, room.minX), max(room.minX, room.maxX - size.width))
    return CGRect(
      x: x.rounded(), y: above >= room.minY ? above : max(target.maxY + gap, room.minY), width: size.width,
      height: size.height)
  }

  init(
    frame: CGRect, targetRect: CGRect, shape: OverlayHighlightShape, strokeWidth: CGFloat,
    accent: OverlayAccent?, label: String?, animate: Bool = false, tag spot: CGPoint? = nil,
    lane: CGRect? = nil
  ) {
    super.init(frame: frame)
    // In the menu bar, or between two choices, there is hardly room for a line above the words.
    let lane = lane?.intersection(bounds) ?? bounds
    let tight = !lane.contains(targetRect.insetBy(dx: -8, dy: -8))
    let width = min(tight ? 4 : 12, max(3.5, strokeWidth * 2))
    switch shape {
    case .circle:
      lay(
        [
          Pen.Stroke(
            points: Pen.loop(
              around: targetRect.insetBy(
                dx: min(5, targetRect.width / 4), dy: min(5, targetRect.height / 4)),
              room: CGSize(width: 11, height: 8), within: lane,
              // The hand slips further to the side than up or down.
              edge: CGSize(width: width / 2 + 3.5, height: width / 2 + 2)), width: width,
            color: Pen.ink(accent), duration: 0.5)
        ], animate: animate)
    case .roundedRect:
      lay(
        [
          Pen.Stroke(
            points: Pen.box(
              around: targetRect.insetBy(dx: -3, dy: -3), within: lane, edge: width / 2 + 2),
            width: width,
            color: Pen.ink(accent), duration: 0.5)
        ], animate: animate)
    case .band:
      lay(
        Pen.swipes(over: targetRect).map {
          var swipe = $0
          if let accent { swipe.color = accent.nsColor }
          return swipe
        }, animate: animate)
    }
    if let label, !label.isEmpty {
      let tag = PaperTag(label)
      tag.setFrameOrigin(
        spot ?? Self.spot(for: label, shape: shape, about: targetRect, within: bounds).origin)
      addSubview(tag)
    }
  }

  required init?(coder: NSCoder) { nil }
}

/// A doodle: the same marker, with a white edge around the whole thing like a sticker.
final class SketchOverlayView: NSView {
  static let canvasPadding: CGFloat = 12
  static let edge: CGFloat = 3

  private let sketch: SketchOverlay
  private let canvasRect: CGRect
  private let defaultAccent: NSColor
  private let reduceMotion: Bool
  private let motionContainer = CALayer()
  private let edgeContainer = CALayer()
  private var masks: [CAShapeLayer] = []
  private let preparedStrokes: [PreparedStroke]

  private struct PreparedStroke {
    let cgPath: CGPath?
    let strokeColor: NSColor?
    let fillColor: NSColor?
    let lineWidth: CGFloat
    let textItem: (point: CGPoint, text: String, font: NSFont, color: NSColor)?
    /// Open lines get the marker's pressure. Closed shapes keep an even outline.
    var pen: Pen.Stroke?

    /// White, unless the ink itself is nearly white.
    var edgeColor: NSColor {
      guard let c = (strokeColor ?? fillColor ?? textItem?.color)?.usingColorSpace(.sRGB) else {
        return .white
      }
      let light = 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
      return light > 0.86 && (fillColor == nil || strokeColor == nil) ? Pen.navy : .white
    }
  }

  var activeAnimationCount: Int { countLayerAnimations(layer) }

  init(_ sketch: SketchOverlay, reduceMotion: Bool) {
    self.sketch = sketch
    self.reduceMotion = reduceMotion
    self.defaultAccent = Pen.ink(sketch.accent)
    let pad = Self.canvasPadding
    let caption = sketch.caption.flatMap { $0.isEmpty ? nil : PaperTag($0) }
    let captionH: CGFloat = caption.map { $0.frame.height + 12 } ?? 0
    let w = CGFloat(sketch.width)
    let h = CGFloat(sketch.height)
    let total = max(w + pad * 2, (caption?.frame.width ?? 0) + 40)
    let canvas = CGRect(x: (total - w) / 2, y: pad, width: w, height: h)
    self.canvasRect = canvas
    let totalSize = CGSize(width: ceil(total), height: ceil(h + pad * 2 + captionH))
    self.preparedStrokes = Self.buildPreparedStrokes(
      sketch.strokes, in: canvas, defaultColor: self.defaultAccent)

    super.init(frame: CGRect(origin: .zero, size: totalSize))
    wantsLayer = true
    layer?.masksToBounds = false

    buildLayers()
    if let caption {
      caption.center(
        at: CGPoint(x: bounds.midX, y: canvas.maxY + 6 + caption.frame.height / 2), in: bounds)
      addSubview(caption)
    }
  }

  required init?(coder: NSCoder) { nil }
  override var isFlipped: Bool { true }

  private static func mapPoint(_ x: Double, _ y: Double, in canvas: CGRect) -> CGPoint {
    CGPoint(
      x: canvas.minX + CGFloat(x) / 100.0 * canvas.width,
      y: canvas.minY + CGFloat(y) / 100.0 * canvas.height)
  }

  private static func buildSmoothPath(_ pts: [CGPoint], smooth: Bool, closed: Bool) -> CGPath {
    let p = CGMutablePath()
    guard let first = pts.first else { return p }
    if !smooth || pts.count <= 2 {
      p.move(to: first)
      for pt in pts.dropFirst() { p.addLine(to: pt) }
      if closed { p.closeSubpath() }
      return p
    }
    if closed {
      let last = pts[pts.count - 1]
      let startMid = CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2)
      p.move(to: startMid)
      for i in 0..<pts.count {
        let cur = pts[i]
        let next = pts[(i + 1) % pts.count]
        let mid = CGPoint(x: (cur.x + next.x) / 2, y: (cur.y + next.y) / 2)
        p.addQuadCurve(to: mid, control: cur)
      }
      p.closeSubpath()
      return p
    }
    p.move(to: first)
    for i in 1..<(pts.count - 1) {
      let cur = pts[i]
      let next = pts[i + 1]
      let mid = CGPoint(x: (cur.x + next.x) / 2, y: (cur.y + next.y) / 2)
      p.addQuadCurve(to: mid, control: cur)
    }
    p.addLine(to: pts[pts.count - 1])
    return p
  }

  private static func buildPreparedStrokes(
    _ strokes: [SketchStroke], in canvas: CGRect, defaultColor: NSColor
  ) -> [PreparedStroke] {
    let unitScale = min(canvas.width, canvas.height) / 100.0
    let strokeScale = max(0.75, min(2.2, unitScale / 1.5))

    return strokes.map { stroke in
      switch stroke {
      case let .path(points, smooth, closed, color, fill, strokeWidth):
        let mapped = points.map { mapPoint($0[0], $0[1], in: canvas) }
        let cgPath = buildSmoothPath(mapped, smooth: smooth, closed: closed)
        let sColor = strokeWidth > 0 ? (color?.nsColor ?? defaultColor) : nil
        let width = CGFloat(strokeWidth) * strokeScale
        let pen = sColor.flatMap { ink in
          fill == nil && !closed && mapped.count > 1
            ? Pen.Stroke(
              points: smooth ? Pen.curve(mapped) : Self.dense(mapped), width: width * 1.25, color: ink, edge: 0)
            : nil
        }
        return PreparedStroke(
          cgPath: cgPath, strokeColor: sColor, fillColor: fill?.nsColor, lineWidth: width,
          textItem: nil, pen: pen)

      case let .circle(cx, cy, r, color, fill, strokeWidth):
        let center = mapPoint(cx, cy, in: canvas)
        let rad = CGFloat(r) * unitScale
        let rect = CGRect(x: center.x - rad, y: center.y - rad, width: rad * 2, height: rad * 2)
        let cgPath = CGPath(ellipseIn: rect, transform: nil)
        let sColor = strokeWidth > 0 ? (color?.nsColor ?? defaultColor) : nil
        return PreparedStroke(
          cgPath: cgPath, strokeColor: sColor, fillColor: fill?.nsColor,
          lineWidth: CGFloat(strokeWidth) * strokeScale, textItem: nil)

      case let .ellipse(cx, cy, rx, ry, rotation, color, fill, strokeWidth):
        let center = mapPoint(cx, cy, in: canvas)
        let radX = CGFloat(rx) * unitScale
        let radY = CGFloat(ry) * unitScale
        let localOval = CGRect(x: -radX, y: -radY, width: radX * 2, height: radY * 2)
        var t = CGAffineTransform(translationX: center.x, y: center.y)
          .rotated(by: CGFloat(rotation) * .pi / 180.0)
        let cgPath = CGPath(ellipseIn: localOval, transform: &t)
        let sColor = strokeWidth > 0 ? (color?.nsColor ?? defaultColor) : nil
        return PreparedStroke(
          cgPath: cgPath, strokeColor: sColor, fillColor: fill?.nsColor,
          lineWidth: CGFloat(strokeWidth) * strokeScale, textItem: nil)

      case let .arc(cx, cy, r, startAngle, endAngle, color, strokeWidth):
        let center = mapPoint(cx, cy, in: canvas)
        let rad = CGFloat(r) * unitScale
        let p = CGMutablePath()
        let startRad = CGFloat(startAngle) * .pi / 180.0
        let endRad = CGFloat(endAngle) * .pi / 180.0
        p.addArc(
          center: center, radius: rad, startAngle: startRad, endAngle: endRad,
          clockwise: endAngle < startAngle)
        let ink = color?.nsColor ?? defaultColor
        let width = CGFloat(strokeWidth) * strokeScale
        let points = (0...36).map { i -> CGPoint in
          let angle = startRad + (endRad - startRad) * CGFloat(i) / 36
          return CGPoint(x: center.x + cos(angle) * rad, y: center.y + sin(angle) * rad)
        }
        return PreparedStroke(
          cgPath: p, strokeColor: ink, fillColor: nil, lineWidth: width, textItem: nil,
          pen: Pen.Stroke(points: points, width: width * 1.25, color: ink, edge: 0))

      case let .dot(cx, cy, r, color):
        let center = mapPoint(cx, cy, in: canvas)
        let rad = max(1.5, CGFloat(r) * unitScale)
        let rect = CGRect(x: center.x - rad, y: center.y - rad, width: rad * 2, height: rad * 2)
        let cgPath = CGPath(ellipseIn: rect, transform: nil)
        return PreparedStroke(
          cgPath: cgPath, strokeColor: nil, fillColor: color?.nsColor ?? defaultColor,
          lineWidth: 0, textItem: nil)

      case let .text(x, y, text, size, color):
        let pt = mapPoint(x, y, in: canvas)
        let fontSize = min(44, max(9, CGFloat(size) * max(0.75, unitScale / 1.35)))
        let font = Pen.font(fontSize, .heavy)
        let ink = color?.nsColor ?? defaultColor
        // Letters become shapes so they can wear the same edge. Emoji have no outline and stay text.
        if let letters = Self.outline(of: text, font: font, center: pt) {
          return PreparedStroke(
            cgPath: letters, strokeColor: nil, fillColor: ink, lineWidth: 0, textItem: nil)
        }
        return PreparedStroke(
          cgPath: nil, strokeColor: nil, fillColor: nil, lineWidth: 0,
          textItem: (point: pt, text: text, font: font, color: ink))
      }
    }
  }

  /// Straight lines, with enough points along them for the pressure to show.
  private static func dense(_ points: [CGPoint]) -> [CGPoint] {
    zip(points, points.dropFirst()).flatMap { a, b in
      (0..<8).map { i in
        let t = CGFloat(i) / 8
        return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
      }
    } + points.suffix(1)
  }

  private static func outline(of text: String, font: NSFont, center: CGPoint) -> CGPath? {
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(string: text, attributes: [.font: font]))
    let path = CGMutablePath()
    for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
      let count = CTRunGetGlyphCount(run)
      var glyphs = [CGGlyph](repeating: 0, count: count)
      var spots = [CGPoint](repeating: .zero, count: count)
      CTRunGetGlyphs(run, CFRange(), &glyphs)
      CTRunGetPositions(run, CFRange(), &spots)
      let used = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName as String]
      let runFont = (used as? NSFont) ?? font
      if CTFontGetSymbolicTraits(runFont).contains(.traitColorGlyphs) { return nil }
      for (glyph, spot) in zip(glyphs, spots) {
        guard let shape = CTFontCreatePathForGlyph(runFont, glyph, nil) else { continue }
        path.addPath(shape, transform: CGAffineTransform(translationX: spot.x, y: spot.y))
      }
    }
    let box = path.boundingBoxOfPath
    guard !path.isEmpty, box.width > 0 else { return nil }
    var place = CGAffineTransform(translationX: center.x, y: center.y).scaledBy(x: 1, y: -1)
      .translatedBy(x: -box.midX, y: -font.capHeight / 2)
    return path.copy(using: &place)
  }

  /// The ink runs off along its own lines. Fills and letters go with the panel's fade.
  @discardableResult
  func wipeInk() -> CFTimeInterval {
    for mask in masks {
      let wipe = CABasicAnimation(keyPath: "strokeStart")
      wipe.fromValue = 0
      wipe.toValue = 1
      wipe.duration = Pen.wipe
      wipe.fillMode = .forwards
      wipe.isRemovedOnCompletion = false
      mask.add(wipe, forKey: "wipe")
    }
    return Pen.wipe
  }

  private func buildLayers() {
    guard let root = layer else { return }
    motionContainer.bounds = bounds
    motionContainer.position = CGPoint(x: bounds.midX, y: bounds.midY)
    motionContainer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    motionContainer.masksToBounds = false
    root.addSublayer(motionContainer)

    edgeContainer.frame = bounds
    edgeContainer.shadowColor = Pen.navy.cgColor
    edgeContainer.shadowOpacity = 0.28
    edgeContainer.shadowRadius = 3
    edgeContainer.shadowOffset = CGSize(width: 0, height: 1.5)
    motionContainer.addSublayer(edgeContainer)

    let now = CACurrentMediaTime()
    let strokeDuration: CFTimeInterval = 0.24
    let stagger: CFTimeInterval = 0.055

    func arrive(_ layer: CALayer, _ key: String, from: Double = 0, delay: CFTimeInterval) {
      guard !reduceMotion else { return }
      let go = CABasicAnimation(keyPath: key)
      go.fromValue = from
      go.toValue = 1.0
      go.duration = strokeDuration
      go.beginTime = now + delay
      go.timingFunction = CAMediaTimingFunction(name: .easeOut)
      go.fillMode = .backwards
      layer.add(go, forKey: key)
    }

    for (idx, item) in preparedStrokes.enumerated() {
      let delay = Double(idx) * stagger
      if let pen = item.pen {
        for (home, color, extra) in [
          (edgeContainer, item.edgeColor, Self.edge), (motionContainer, pen.color, CGFloat(0)),
        ] {
          let ribbon = MarkerView.shape(
            pen.ribbon, in: bounds, fill: color, line: color, width: 1 + extra * 2)
          let mask = MarkerView.shape(
            pen.spine, in: bounds, fill: nil, line: .black, width: pen.reach + extra * 2)
          ribbon.mask = mask
          masks.append(mask)
          home.addSublayer(ribbon)
          arrive(mask, "strokeEnd", delay: delay)
        }
      } else if let cgPath = item.cgPath {
        let outer = item.lineWidth + Self.edge * 2
        let edge = MarkerView.shape(
          cgPath, in: bounds, fill: item.fillColor == nil ? nil : item.edgeColor, line: item.edgeColor,
          width: outer)
        edgeContainer.addSublayer(edge)
        arrive(edge, "opacity", delay: delay)
        if let fillColor = item.fillColor {
          let fill = MarkerView.shape(cgPath, in: bounds, fill: fillColor, line: nil, width: 0)
          motionContainer.addSublayer(fill)
          arrive(fill, "opacity", delay: delay)
        }
        if let strokeColor = item.strokeColor, item.lineWidth > 0 {
          let line = MarkerView.shape(
            cgPath, in: bounds, fill: nil, line: strokeColor, width: item.lineWidth)
          motionContainer.addSublayer(line)
          arrive(line, "strokeEnd", delay: delay)
        }
      } else if let textItem = item.textItem {
        let textLayer = CATextLayer()
        textLayer.contentsScale = 2
        textLayer.string = NSAttributedString(
          string: textItem.text,
          attributes: [.font: textItem.font, .foregroundColor: textItem.color])
        let size = (textItem.text as NSString).size(withAttributes: [.font: textItem.font])
        textLayer.frame = CGRect(
          x: textItem.point.x - size.width / 2 - 4,
          y: textItem.point.y - size.height / 2 - 2,
          width: ceil(size.width) + 8,
          height: ceil(size.height) + 4)
        textLayer.alignmentMode = .center
        motionContainer.addSublayer(textLayer)
        arrive(textLayer, "opacity", delay: delay)
      }
    }

    guard !reduceMotion else { return }

    let totalDrawTime = Double(max(0, preparedStrokes.count - 1)) * stagger + strokeDuration
    switch sketch.motion {
    case .draw:
      break

    case .bounce:
      let bob = CAKeyframeAnimation(keyPath: "transform.translation.y")
      bob.values = [0.0, -6.0, 0.0]
      bob.keyTimes = [0, 0.5, 1]
      bob.duration = 1.4
      bob.beginTime = now + totalDrawTime
      bob.repeatCount = .infinity
      bob.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      motionContainer.add(bob, forKey: "sketchBounce")

    case .wiggle:
      let tilt = CAKeyframeAnimation(keyPath: "transform.rotation.z")
      tilt.values = [-0.055, 0.055, -0.055]
      tilt.keyTimes = [0, 0.5, 1]
      tilt.duration = 1.2
      tilt.beginTime = now + totalDrawTime
      tilt.repeatCount = .infinity
      tilt.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      motionContainer.add(tilt, forKey: "sketchWiggle")

    case .pulse:
      let pulse = CAKeyframeAnimation(keyPath: "transform.scale")
      pulse.values = [1.0, 1.055, 1.0]
      pulse.keyTimes = [0, 0.5, 1]
      pulse.duration = 1.4
      pulse.beginTime = now + totalDrawTime
      pulse.repeatCount = .infinity
      pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      motionContainer.add(pulse, forKey: "sketchPulse")

    case .sparkle:
      let corners: [CGPoint] = [
        CGPoint(x: canvasRect.minX + 10, y: canvasRect.minY + 10),
        CGPoint(x: canvasRect.maxX - 10, y: canvasRect.minY + 12),
        CGPoint(x: canvasRect.minX + 12, y: canvasRect.maxY - 10),
        CGPoint(x: canvasRect.maxX - 10, y: canvasRect.maxY - 12),
      ]
      for (idx, center) in corners.enumerated() {
        let star = Self.makeFourPointStarLayer(
          center: center, outerRadius: idx.isMultiple(of: 2) ? 7.5 : 5.5, color: .white)
        motionContainer.addSublayer(star)
        let twinkle = CAKeyframeAnimation(keyPath: "opacity")
        twinkle.values = [0.15, 1.0, 0.15]
        twinkle.keyTimes = [0, 0.5, 1]
        let pop = CAKeyframeAnimation(keyPath: "transform.scale")
        pop.values = [0.65, 1.15, 0.65]
        pop.keyTimes = [0, 0.5, 1]
        let group = CAAnimationGroup()
        group.animations = [twinkle, pop]
        group.duration = 1.1
        group.beginTime = now + totalDrawTime + Double(idx) * 0.24
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        star.add(group, forKey: "sparkleStar\(idx)")
      }
    }
  }

  private static func makeFourPointStarLayer(
    center: CGPoint, outerRadius: CGFloat, color: NSColor
  ) -> CAShapeLayer {
    let inner = outerRadius * 0.32
    let p = CGMutablePath()
    let side = outerRadius * 2
    let c = CGPoint(x: outerRadius, y: outerRadius)
    for i in 0..<8 {
      let angle = CGFloat(i) * .pi / 4.0 - .pi / 2.0
      let r = i.isMultiple(of: 2) ? outerRadius : inner
      let pt = CGPoint(x: c.x + cos(angle) * r, y: c.y + sin(angle) * r)
      if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
    }
    p.closeSubpath()
    let star = CAShapeLayer()
    star.bounds = CGRect(x: 0, y: 0, width: side, height: side)
    star.position = center
    star.contentsScale = 2
    star.path = p
    star.fillColor = color.cgColor
    star.shadowColor = NSColor.black.cgColor
    star.shadowOpacity = 0.45
    star.shadowRadius = 3
    star.shadowOffset = .zero
    return star
  }

  override func draw(_ dirtyRect: NSRect) {
    // When rendering offscreen (e.g. cacheDisplay bitmaps where the window is not visible),
    // paint crisp final strokes directly into the graphics context so pixels are always visible.
    // On visible windows (including reduceMotion), motionContainer's layers render the strokes once.
    if window?.isVisible != true, let ctx = NSGraphicsContext.current?.cgContext {
      ctx.saveGState()
      ctx.setLineCap(.round)
      ctx.setLineJoin(.round)
      func paint(_ path: CGPath, fill: NSColor?, line: NSColor?, width: CGFloat) {
        if let fill {
          ctx.setFillColor(fill.cgColor)
          ctx.addPath(path)
          ctx.fillPath()
        }
        if let line, width > 0 {
          ctx.setStrokeColor(line.cgColor)
          ctx.setLineWidth(width)
          ctx.addPath(path)
          ctx.strokePath()
        }
      }
      for item in preparedStrokes {
        if let pen = item.pen {
          paint(pen.ribbon, fill: item.edgeColor, line: item.edgeColor, width: 1 + Self.edge * 2)
        } else if let path = item.cgPath {
          paint(
            path, fill: item.fillColor == nil ? nil : item.edgeColor, line: item.edgeColor,
            width: item.lineWidth + Self.edge * 2)
        }
      }
      for item in preparedStrokes {
        if let pen = item.pen {
          paint(pen.ribbon, fill: pen.color, line: pen.color, width: 1)
        } else if let path = item.cgPath {
          paint(path, fill: item.fillColor, line: item.strokeColor, width: item.lineWidth)
        } else if let textItem = item.textItem {
          let attr = NSAttributedString(
            string: textItem.text,
            attributes: [.font: textItem.font, .foregroundColor: textItem.color])
          let sz = attr.size()
          attr.draw(at: CGPoint(x: textItem.point.x - sz.width / 2, y: textItem.point.y - sz.height / 2))
        }
      }
      ctx.restoreGState()
    }
  }
}

/// The box, the tick and the line through a finished row, all drawn by hand.
private final class ChecklistRowInk: MarkerView {
  private let accent: NSColor
  private let strike: CGRect?
  private static let boxRect = CGRect(x: 5, y: 5, width: 17, height: 17)

  init(frame: CGRect, accent: NSColor, strike: CGRect?) {
    self.accent = accent
    self.strike = strike
    super.init(frame: frame)
  }

  required init?(coder: NSCoder) { nil }
  // Clicks belong to the row's button underneath.
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func show(done: Bool, animate: Bool) {
    lift()
    lay(
      [
        Pen.Stroke(
          points: Pen.square(in: Self.boxRect), width: 2.6, color: Pen.navy, edge: 0, from: 0.9,
          to: 0.8)
      ], animate: false)
    guard done else { return }
    var marks = [
      Pen.Stroke(
        points: Pen.tick(in: Self.boxRect.insetBy(dx: 0, dy: -1)), width: 4.4, color: accent, edge: 0,
        from: 0.7, to: 0.5, duration: 0.22)
    ]
    if let strike {
      let y = strike.midY + 1
      marks.append(
        Pen.Stroke(
          points: Pen.curve([
            CGPoint(x: strike.minX - 2, y: y + 1), CGPoint(x: strike.minX + strike.width * 0.35, y: y - 1.2),
            CGPoint(x: strike.minX + strike.width * 0.65, y: y + 0.4),
            CGPoint(x: strike.maxX + 3, y: y - 1.6),
          ]), width: 2.4, color: accent, edge: 0, duration: 0.25, delay: 0.14))
    }
    lay(marks, animate: animate)
  }
}

final class ChecklistHUDView: PaperView {
  private let titleLabel: NSTextField
  private let progressLabel = NSTextField(labelWithString: "")
  private var rows:
    [(item: OverlayChecklistItem, button: NSButton, label: NSTextField, ink: ChecklistRowInk)] = []
  private var onToggle: (String) -> Void
  private let accent: NSColor

  init(_ checklist: ChecklistOverlay, onToggle: @escaping (String) -> Void) {
    self.titleLabel = NSTextField(wrappingLabelWithString: checklist.title ?? translated("Checklist"))
    self.accent = Pen.ink(checklist.accent)
    self.onToggle = onToggle
    super.init(frame: .zero)
    radius = 18
    Paper.style(titleLabel, Pen.font(17, .heavy))
    Paper.style(progressLabel, Pen.font(13, .heavy), 0.6)
    progressLabel.alignment = .right
    addSubview(titleLabel)
    addSubview(progressLabel)
    build(items: checklist.items, interactive: checklist.interactive)
  }

  required init?(coder: NSCoder) { nil }

  var items: [OverlayChecklistItem] { rows.map(\.item) }

  func button(for itemID: String) -> NSButton? {
    rows.first(where: { $0.item.id == itemID })?.button
  }

  func setItemDone(itemID: String, done: Bool) -> Bool {
    guard let idx = rows.firstIndex(where: { $0.item.id == itemID }) else { return false }
    let changed = rows[idx].item.done != done
    rows[idx].item.done = done
    style(at: idx, animate: changed)
    updateProgress()
    return true
  }

  private func build(items: [OverlayChecklistItem], interactive: Bool) {
    // A long list gets a wider card, so each thing on it still says what it is.
    let width: CGFloat = items.count > 8 ? 390 : 292
    let padX: CGFloat = 18
    let textX = padX + 30
    let titleSize = Paper.fit(titleLabel, maxWidth: width - padX * 2 - 62)
    titleLabel.frame = CGRect(origin: CGPoint(x: padX - 2, y: 13), size: titleSize)
    progressLabel.frame = CGRect(x: width - padX - 60, y: 16, width: 62, height: 18)
    var y = 13 + titleSize.height + 7

    for (index, item) in items.enumerated() {
      let label = NSTextField(wrappingLabelWithString: item.label)
      Paper.style(label, Pen.font(14.5, .bold))
      // Sixteen long lines still have to fit on a small laptop.
      let size = Paper.fit(
        label, maxWidth: width - textX - padX,
        maxHeight: max(20, 560 / CGFloat(max(1, items.count)) - 7))
      let height = max(27, size.height + 7)
      let oneLine = size.height < (label.font?.pointSize ?? 14) * 2
      label.frame = CGRect(
        x: textX, y: y + (oneLine ? (27 - size.height) / 2 : 4), width: size.width, height: size.height)

      // The whole row is the button, so there is no small target to hit.
      let button = NSButton(title: "", target: self, action: #selector(handleRowClick(_:)))
      button.tag = index
      button.isBordered = false
      button.isTransparent = true
      button.isEnabled = interactive
      button.setButtonType(.momentaryChange)
      button.setAccessibilityRole(.checkBox)
      button.setAccessibilityLabel(item.label)
      button.frame = CGRect(x: padX - 4, y: y, width: width - padX * 2 + 8, height: height)

      let ink = ChecklistRowInk(
        frame: CGRect(x: padX - 5, y: y, width: width - padX, height: height), accent: accent,
        strike: oneLine
          ? label.frame.offsetBy(dx: -(padX - 5), dy: -y).insetBy(dx: 2, dy: 0) : nil)
      addSubview(label)
      addSubview(button)
      addSubview(ink)
      rows.append((item: item, button: button, label: label, ink: ink))
      style(at: index, animate: false)
      y += height + 2
    }
    frame = CGRect(x: 0, y: 0, width: width, height: max(62, y + 11))
    updateProgress()
  }

  private func style(at index: Int, animate: Bool) {
    let row = rows[index]
    let done = row.item.done
    let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    row.ink.show(done: done, animate: animate && motion && window?.isVisible == true)
    row.button.setAccessibilityValue(NSNumber(value: done))
    var look: [NSAttributedString.Key: Any] = [
      .font: row.label.font ?? Pen.font(14.5, .bold),
      .foregroundColor: Pen.navy.withAlphaComponent(done ? 0.55 : 1),
    ]
    if done, row.label.frame.height >= 30 {
      look[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
      look[.strikethroughColor] = accent
    }
    row.label.attributedStringValue = NSAttributedString(string: row.item.label, attributes: look)
  }

  private func updateProgress() {
    let done = rows.filter(\.item.done).count
    progressLabel.stringValue = translated("\(done) of \(rows.count)")
  }

  @objc private func handleRowClick(_ sender: NSButton) {
    guard rows.indices.contains(sender.tag) else { return }
    onToggle(rows[sender.tag].item.id)
  }
}

private final class WindowStickyView: PaperView {
  init(_ sticky: StickyOverlay) {
    super.init(frame: .zero)
    radius = 14
    let titleLabel = NSTextField(wrappingLabelWithString: sticky.title ?? "")
    let bodyLabel = NSTextField(wrappingLabelWithString: sticky.body)
    titleLabel.isHidden = (sticky.title ?? "").isEmpty
    Paper.style(titleLabel, Pen.font(15, .heavy))
    Paper.style(bodyLabel, Pen.font(13.5, .medium), 0.9)
    addSubview(titleLabel)
    addSubview(bodyLabel)

    let pad: CGFloat = 16
    var titleSize = CGSize.zero
    var bodySize = CGSize.zero
    var height: CGFloat = 0
    let gap: CGFloat = titleLabel.isHidden ? 0 : 11
    for width: CGFloat in [280, 400, 540] {
      titleSize = Paper.fit(titleLabel, maxWidth: width - pad * 2, maxHeight: 120)
      bodySize = Paper.fit(bodyLabel, maxWidth: width - pad * 2, maxHeight: 440)
      height = 12 + titleSize.height + gap + bodySize.height + 14
      if height <= 360 { break }
    }
    let width = max(150, max(titleSize.width, bodySize.width) + pad * 2)
    frame = CGRect(x: 0, y: 0, width: width, height: max(50, height))
    titleLabel.frame = CGRect(origin: CGPoint(x: pad, y: 12), size: titleSize)
    let top = titleLabel.isHidden ? (frame.height - bodySize.height) / 2 : 12 + titleSize.height + gap
    bodyLabel.frame = CGRect(origin: CGPoint(x: pad, y: top), size: bodySize)
    guard !titleLabel.isHidden else { return }
    let line = MarkerView(frame: CGRect(x: 0, y: 12 + titleSize.height - 2, width: width, height: 12))
    let end = pad + min(titleSize.width, width - pad * 2)
    line.lay(
      [
        Pen.Stroke(
          points: Pen.curve([
            CGPoint(x: pad + 1, y: 5.5), CGPoint(x: (pad + end) / 2, y: 4), CGPoint(x: end, y: 5),
          ]), width: 3.2, color: Pen.ink(sticky.accent), edge: 0)
      ], animate: false)
    addSubview(line)
  }

  required init?(coder: NSCoder) { nil }
}

// MARK: - OverlayController

private final class WorkspaceObserverHandle {
  private var token: NSObjectProtocol?
  init(_ token: NSObjectProtocol) { self.token = token }
  func invalidate() {
    if let token {
      NSWorkspace.shared.notificationCenter.removeObserver(token)
      self.token = nil
    }
  }
  deinit { invalidate() }
}

@MainActor
final class OverlayController {
  private struct MountedEntry {
    let id: String
    let kind: OverlayPrimitive.Kind
    var panel: NSPanel
    var isShown: Bool
    var topLeftFrame: CGRect
    var bubble: BubbleOverlay?
    var bubbleView: FloatingBubbleView?
    var bubbleAnchorRect: CGRect?
    var bubblePlacement: OverlayPlacement?
    var checklist: ChecklistOverlay?
    var checklistView: ChecklistHUDView?
    var sticky: StickyOverlay?
    var stickyWindowID: CGWindowID?
    var stickyPlacement: OverlayPlacement?
    var liveAnchor: OverlayAnchor?
    var trackLive: Bool = false
    var trackedPlacement: OverlayPlacement?
    var trackedAnchorRect: CGRect?
    var trackedInset: CGFloat = 16
    var trackedGap: CGFloat = 12
    /// It lies on the palm itself, so it follows that and not the whole hand.
    var onPalm = false
    /// Where the card sits inside its panel, when a tail or a line needs room beside it.
    var card: CGRect?
    /// Where the words of an arrow, a circle or a spotlight are.
    var tag: CGRect?
    var opacity: CGFloat = 1
    /// It grew or moved and there is no free place for it now, so it waits out of sight.
    var waits = false
    var tracker: PointTracker?
    var ttlTask: Task<Void, Never>?
  }

  private let presentOnScreen: Bool
  private var entries: [String: MountedEntry] = [:]
  private var orderedIDs: [String] = [] {
    didSet { if orderedIDs != oldValue { onChange?() } }
  }
  private var lastScreenFrame: CGRect = .zero
  private var sceneTTLTask: Task<Void, Never>?
  private var stickyPollTask: Task<Void, Never>?
  private var visionTrackTask: Task<Void, Never>?
  private var trackedApp: NSRunningApplication?
  private var trackedAppPID: pid_t?
  private var allowLiveVisionTracking: Bool = false
  private var workspaceObserver: WorkspaceObserverHandle?
  /// Panels whose ink is still wiping itself away. They no longer count as overlays.
  private var leaving: [NSPanel] = []
  /// What each overlay points at or draws. Notes leave those parts of the screen free.
  private var marks: [String: [CGRect]] = [:]
  /// Where the characters are. No note ever goes over one, and they don't make room themselves:
  /// their feet or finger have to touch the thing.
  private(set) var characters: [String: CGRect] = [:]
  /// The room that captions keep for all the words they may get.
  private var berths: [String: Berth] = [:]
  /// Buttons and choices around what this scene points at. A note leaves those readable as well.
  private var options: [CGRect] = []
  /// Whether drawings are hidden from a shared screen, as last switched. A request that began before
  /// that still knows the old setting.
  private(set) var hides: Bool?
  /// Whether drawings are switched on, also for a request that began before.
  var enabled = true
  /// How often everything was wiped away.
  private var cleared = 0
  /// Whether it is looking for the place of a drawing right now.
  private(set) var placing = false
  /// Notes that belong to a circle, while a scene is put up.
  private var circled: [String: (mark: CGRect, hint: CGRect)] = [:]
  /// Where the mouse was when the person last asked for something, for "what is this?".
  private var askedAt: (point: CGPoint, time: TimeInterval)?

  private(set) var invisibleOnShare: Bool = false
  private(set) var currentScene: OverlayScene?
  /// Pointing reads the screen for as long as it is on, so it asks each time whether it still may.
  var sharesScreen: () -> Bool = { false }
  /// Brings Saga's eyes to a character and home again.
  var flight: EyeFlight?
  /// Saga's own bar and answers, and what is drawn elsewhere. A note never goes under them.
  var inTheWay: () -> OverlaySeats.Taken = { [] }
  /// Questions with buttons. A character that moves goes out of sight behind them, like behind a note.
  var questions: () -> [CGRect] = { [] }
  /// A character, an answer or a caption came or moved here. What is drawn elsewhere may have to go
  /// around it.
  var onTaken: (() -> Void)?
  /// An overlay came or went.
  var onChange: (() -> Void)?
  var onChecklistToggle: ((_ overlayID: String, _ itemID: String, _ done: Bool) -> Void)?

  init(presentOnScreen: Bool = true) {
    self.presentOnScreen = presentOnScreen
  }

  /// Called when a request comes in, before the person moves on.
  func rememberPointer() {
    // Saga listens and thinks with its own face, so the character that has its eyes goes home.
    for id in orderedIDs {
      if let view = entries[id]?.panel.contentView as? DoodleView, view === flight?.guest { hide(id: id) }
    }
    let p = NSEvent.mouseLocation
    askedAt = (
      CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y),
      ProcessInfo.processInfo.systemUptime
    )
  }

  func pointTracker(for id: String) -> PointTracker? { entries[id]?.tracker }

  /// Pure exponential moving-average smoothing between two rects (`alpha` clamped to `[0, 1]`).
  nonisolated static func smoothRect(previous: CGRect, target: CGRect, alpha: CGFloat = 0.5)
    -> CGRect
  {
    let a = min(max(alpha.isFinite ? alpha : 0.5, 0), 1)
    return CGRect(
      x: previous.minX + (target.minX - previous.minX) * a,
      y: previous.minY + (target.minY - previous.minY) * a,
      width: previous.width + (target.width - previous.width) * a,
      height: previous.height + (target.height - previous.height) * a
    )
  }

  var activeIDs: [String] { orderedIDs }

  /// What an overlay is pointing out right now, so Saga's face can look that way.
  var pointedAt: CGRect? {
    for entry in orderedIDs.compactMap({ entries[$0] }) {
      switch entry.kind {
      case .spotlight:
        let view = entry.panel.contentView as? SpotlightOverlayView
        return view?.cutoutRect.offsetBy(dx: entry.topLeftFrame.minX, dy: entry.topLeftFrame.minY)
          ?? entry.topLeftFrame
      case .callout, .arrow, .highlight, .sketch, .point:
        return entry.trackedAnchorRect ?? entry.topLeftFrame
      case .bubble, .checklist, .sticky: continue
      }
    }
    return nil
  }

  /// Every piece of paper with words on it, from the top left of the screen. Not what waits out of
  /// sight, or belongs to a window that is hidden: that looks for a place again when it comes back.
  var papers: [(id: String, box: CGRect, tail: CGRect?)] {
    orderedIDs.compactMap { entries[$0] }.compactMap { entry in
      guard entry.isShown, !entry.waits, let box = Self.paper(of: entry) else { return nil }
      return (entry.id, box, (entry.bubbleView ?? entry.tracker?.stage.card)?.tail?.box(on: box))
    }
  }

  /// All the places with paper on them, the tails too.
  var paper: [CGRect] { papers.map(\.box) + papers.compactMap(\.tail) }

  private static func paper(of entry: MountedEntry) -> CGRect? {
    switch entry.kind {
    case .bubble, .callout:
      return entry.card?.offsetBy(dx: entry.topLeftFrame.minX, dy: entry.topLeftFrame.minY)
        ?? entry.topLeftFrame
    case .checklist, .sticky: return entry.topLeftFrame
    case .arrow, .highlight, .spotlight: return entry.tag
    case .point: return entry.tracker?.stage.paper
    case .sketch: return nil
    }
  }

  /// Everything that is drawn here, for whoever draws elsewhere.
  var taken: OverlaySeats.Taken { drawn() }

  private func taken(without id: String) -> OverlaySeats.Taken { drawn(without: id) + inTheWay() }

  private func drawn(without id: String? = nil) -> OverlaySeats.Taken {
    let others = papers.filter { $0.id != id }
    return OverlaySeats.Taken(
      cards: others.map { berths[$0.id]?.box ?? $0.box } + characters.filter { $0.key != id }.values,
      tails: others.compactMap(\.tail))
  }

  /// Whether a note can stay where it is: it is there, that is still on a screen, and nothing came over
  /// it or its tail.
  func rests(_ id: String, on screens: [CGRect]) -> Bool {
    guard let paper = papers.first(where: { $0.id == id }),
      screens.contains(where: { $0.contains(paper.box) })
    else { return false }
    return OverlaySeats.fits(paper.box, tail: paper.tail, among: taken(without: id), room: 0)
  }

  /// The place for a note, as close as possible to where it wants to be.
  private func seat(
    _ wanted: CGRect, for id: String, about target: CGRect?, sparing spared: CGRect? = nil,
    tailed: Bool = false, within screen: CGRect
  ) -> CGRect? {
    let own = target.map { $0.insetBy(dx: -4, dy: -4) }
    let clear = marks.filter { $0.key != id }.values.flatMap { $0 }.filter { mark in
      // A whole window or slide is not something to stay away from.
      mark.width * mark.height < screen.width * screen.height * 0.2
        && !(own.map { OverlaySeats.covers($0, mark) } ?? false)
    }
    let around = (own ?? wanted).union(wanted).insetBy(dx: -420, dy: -300)
    let taken = taken(without: id)
    return OverlaySeats.seat(
      wanted, about: target, taken: taken.cards, tails: taken.tails, tailed: tailed,
      clear: clear + [spared].compactMap { $0 },
      options: options.filter(around.intersects), within: screen)
  }

  /// An answer opened here, or a character came. It is the newest, so older notes under it go away.
  /// Where somebody is still pointing, the card steps aside instead.
  func makeRoom(for box: CGRect) {
    for paper in papers where OverlaySeats.covers(paper.box, box) && entries[paper.id]?.kind != .point {
      hide(id: paper.id, wipe: false)
    }
    giveWay(to: box)
  }

  /// Something came over the tail of a note and not over its words. Then only the tail goes.
  private func giveWay(to box: CGRect) {
    pointStage?.stepAside(for: box)
    for paper in papers where paper.tail.map({ OverlaySeats.covers($0, box) }) ?? false {
      guard var entry = entries[paper.id], let view = entry.bubbleView else { continue }
      view.point(nil)
      entry.topLeftFrame = paper.box
      entry.card = CGRect(origin: .zero, size: paper.box.size)
      entry.panel.setFrame(
        convertTopLeftToAppKit(paper.box, screenFrame: lastScreenFrame), display: true, animate: false)
      entry.panel.invalidateShadow()
      entries[paper.id] = entry
    }
    onTaken?()
  }

  /// Something came that is drawn elsewhere. A pointing card that is still on its way doesn't glide
  /// over it.
  func stepAside() { pointStage?.stepAside() }

  private var pointStage: PointStage? { entries.values.lazy.compactMap { $0.tracker?.stage }.first }

  private func wait(_ id: String) {
    guard var entry = entries[id] else { return }
    entry.waits = true
    entry.panel.alphaValue = 0
    entries[id] = entry
  }

  var activePanels: [NSPanel] {
    orderedIDs.compactMap { entries[$0]?.panel }
  }

  func panel(for id: String) -> NSPanel? {
    entries[id]?.panel
  }

  func bubble(for id: String) -> BubbleOverlay? {
    entries[id]?.bubble
  }

  func isPanelShown(id: String) -> Bool {
    entries[id]?.isShown ?? false
  }

  func checklistState(overlayID: String) -> [OverlayChecklistItem]? {
    entries[overlayID]?.checklistView?.items ?? entries[overlayID]?.checklist?.items
  }

  func checklistButton(overlayID: String, itemID: String) -> NSButton? {
    entries[overlayID]?.checklistView?.button(for: itemID)
  }

  func setInvisibleOnShare(_ hidden: Bool) {
    hides = hidden
    share(hidden: hidden)
  }

  private func share(hidden: Bool) {
    invisibleOnShare = hidden
    let sharingType: NSWindow.SharingType = hidden ? .none : .readOnly
    dropLeaving()
    for id in orderedIDs {
      guard var entry = entries[id] else { continue }
      entry.panel.sharingType = sharingType
      // macOS 27.2.1 latches sharingType = .none on an existing NSWindow instance;
      // when transitioning back to .readOnly, recreate the panel while preserving
      // the mounted contentView and geometry so screen capture can see it again.
      if !hidden && entry.panel.sharingType != .readOnly {
        let oldPanel = entry.panel
        let contentView = oldPanel.contentView
        let interactive = !oldPanel.ignoresMouseEvents
        let alpha = oldPanel.alphaValue
        let frame = oldPanel.frame
        let level = oldPanel.level
        let behavior = oldPanel.collectionBehavior
        oldPanel.contentView = nil
        oldPanel.orderOut(nil)

        let fresh = NSPanel(
          contentRect: frame,
          styleMask: [.borderless, .nonactivatingPanel],
          backing: .buffered,
          defer: false)
        fresh.ignoresMouseEvents = !interactive
        fresh.backgroundColor = .clear
        fresh.isOpaque = false
        fresh.hasShadow = oldPanel.hasShadow
        fresh.hidesOnDeactivate = false
        fresh.isReleasedWhenClosed = false
        fresh.level = level
        fresh.collectionBehavior = behavior
        fresh.sharingType = .readOnly
        fresh.alphaValue = alpha
        fresh.contentView = contentView
        if entry.isShown && presentOnScreen {
          fresh.orderFrontRegardless()
        }
        entry.panel = fresh
        entries[id] = entry
      }
    }
  }

  func render(
    _ scene: OverlayScene,
    on screenFrame: CGRect,
    targetWindowID: CGWindowID? = nil,
    invisibleOnShare: Bool = false
  ) {
    let context = AnchorResolutionContext(
      screenFrame: screenFrame,
      targetWindowID: targetWindowID,
      targetWindowBounds: targetWindowID.flatMap { VisionAnchors.windowBounds(for: $0) }
    )
    render(scene, context: context, invisibleOnShare: invisibleOnShare)
  }

  func renderResolved(
    _ scene: OverlayScene,
    on screenFrame: CGRect,
    targetWindowID: CGWindowID? = nil,
    targetWindowBounds: CGRect? = nil,
    invisibleOnShare: Bool = false,
    frame: Frame? = nil,
    app: NSRunningApplication? = nil,
    picture: CGRect? = nil,
    display: CGRect? = nil,
    glance: Frame? = nil,
    allowLiveTracking: Bool = false
  ) async {
    let (before, hidden) = (cleared, self.invisibleOnShare)
    placing = true
    defer { placing = false }
    let resolvedBounds =
      targetWindowBounds ?? frame?.bounds ?? targetWindowID.flatMap { VisionAnchors.windowBounds(for: $0) }
    var context = AnchorResolutionContext(
      screenFrame: screenFrame,
      targetWindowID: targetWindowID,
      targetWindowBounds: resolvedBounds,
      frame: frame,
      app: app,
      picture: picture,
      display: display
    )
    var resolvedAnchors: [String: (primary: ResolvedAnchor?, secondary: ResolvedAnchor?)] = [:]
    for primitive in scene.primitives {
      switch primitive {
      case let .bubble(b):
        resolvedAnchors[b.id] = (await VisionAnchors.resolve(b.anchor, in: context), nil)
      case let .spotlight(s):
        resolvedAnchors[s.id] = (await VisionAnchors.resolve(s.target, in: context), nil)
      case let .callout(c):
        resolvedAnchors[c.id] = (await VisionAnchors.resolve(c.anchor, in: context), nil)
      case let .arrow(a):
        let fromR = await VisionAnchors.resolve(a.from, in: context)
        let toR = await VisionAnchors.resolve(a.to, in: context)
        resolvedAnchors[a.id] = (fromR, toR)
      case let .highlight(h):
        resolvedAnchors[h.id] = (await VisionAnchors.resolve(h.target, in: context), nil)
      case let .checklist(c):
        resolvedAnchors[c.id] = (await VisionAnchors.resolve(c.anchor, in: context), nil)
      case let .sticky(st):
        let anchor =
          st.anchor
          ?? .window(windowId: st.windowId, rect: nil, point: nil, placement: .topRight)
        resolvedAnchors[st.id] = (await VisionAnchors.resolve(anchor, in: context), nil)
      case let .sketch(sk):
        resolvedAnchors[sk.id] = (await VisionAnchors.resolve(sk.anchor, in: context), nil)
      case .point: break
      }
    }
    // Stopped while it looked for the spots. Nothing may appear or start reading the screen now.
    guard !Task.isCancelled else { return }
    if scene.primitives.contains(where: \.coversNearby) {
      let about = resolvedAnchors.values.flatMap { [$0.primary?.rect, $0.secondary?.rect] }
      context = context.with(
        options: await VisionAnchors.options(
          around: about.compactMap { $0 }, in: app, picture: frame ?? glance, on: screenFrame))
      guard !Task.isCancelled else { return }
    }
    // Drawings were switched off or wiped away meanwhile, so this one is too late.
    guard cleared == before else { return }
    // And when hiding from a shared screen was switched meanwhile, that is what counts.
    let share = self.invisibleOnShare == hidden ? invisibleOnShare : self.invisibleOnShare
    self.trackedApp = app
    self.trackedAppPID = app?.processIdentifier
    self.allowLiveVisionTracking = allowLiveTracking
    mountScene(scene, context: context, invisibleOnShare: share, preResolved: resolvedAnchors)
  }

  func render(
    _ scene: OverlayScene,
    context: AnchorResolutionContext,
    invisibleOnShare: Bool = false
  ) {
    mountScene(scene, context: context, invisibleOnShare: invisibleOnShare, preResolved: nil)
  }

  @discardableResult
  func updateBubble(
    id: String, text: String, sourceText: String? = nil, streaming: Bool? = nil
  ) -> Bool {
    guard var entry = entries[id], entry.kind == .bubble,
      let bubbleView = entry.bubbleView,
      var bubble = entry.bubble
    else { return false }
    guard
      let cleanText = try? OverlayValidation.validateText(
        text, maxLength: OverlayLimits.maxBubbleTextLength, allowNewlines: true)
    else { return false }
    let cleanSource: String?
    if let sourceText {
      guard
        let validated = try? OverlayValidation.validateText(
          sourceText, maxLength: OverlayLimits.maxBubbleTextLength, allowNewlines: true)
      else { return false }
      cleanSource = validated
    } else {
      cleanSource = nil
    }

    bubble.text = cleanText
    if let cleanSource { bubble.sourceText = cleanSource }
    if let streaming { bubble.streaming = streaming }
    bubbleView.update(text: cleanText, sourceText: cleanSource, streaming: streaming)
    let anchorRect = entry.bubbleAnchorRect ?? lastScreenFrame
    let placement = entry.bubblePlacement ?? .bottom
    let bounds = lastScreenFrame.isEmpty ? CGRect(x: 0, y: 0, width: 1440, height: 900) : lastScreenFrame
    guard
      let (topLeft, card) = place(
        bubbleView, id: id, placement: placement, about: anchorRect, within: bounds)
    else {
      entry.bubble = bubble
      entries[id] = entry
      wait(id)
      return true
    }
    entry.card = card
    if entry.waits {
      entry.waits = false
      entry.panel.alphaValue = entry.opacity
    }
    let appKitRect = convertTopLeftToAppKit(topLeft, screenFrame: bounds)
    // Update the existing panel in place — never recreate, never orderOut, never flash alpha.
    entry.panel.setFrame(appKitRect, display: true, animate: false)
    entry.panel.invalidateShadow()
    entry.topLeftFrame = topLeft
    entry.bubble = bubble
    entries[id] = entry
    if let scene = currentScene {
      let updatedPrimitives = scene.primitives.map { primitive -> OverlayPrimitive in
        if case .bubble = primitive, primitive.id == id {
          return .bubble(bubble)
        }
        return primitive
      }
      currentScene = OverlayScene(
        version: scene.version,
        sceneId: scene.sceneId,
        replace: scene.replace,
        ttlMs: scene.ttlMs,
        primitives: updatedPrimitives)
    }
    return true
  }

  @discardableResult
  func toggleChecklistItem(overlayID: String, itemID: String) -> Bool? {
    guard var entry = entries[overlayID], entry.kind == .checklist,
      var checklist = entry.checklist,
      let idx = checklist.items.firstIndex(where: { $0.id == itemID })
    else { return nil }
    let nextDone = !checklist.items[idx].done
    checklist.items[idx].done = nextDone
    _ = entry.checklistView?.setItemDone(itemID: itemID, done: nextDone)
    entry.checklist = checklist
    entries[overlayID] = entry
    onChecklistToggle?(overlayID, itemID, nextDone)
    return nextDone
  }

  @discardableResult
  func setChecklistItem(overlayID: String, itemID: String, done: Bool) -> Bool {
    guard var entry = entries[overlayID], entry.kind == .checklist,
      var checklist = entry.checklist,
      let idx = checklist.items.firstIndex(where: { $0.id == itemID })
    else { return false }
    checklist.items[idx].done = done
    _ = entry.checklistView?.setItemDone(itemID: itemID, done: done)
    entry.checklist = checklist
    entries[overlayID] = entry
    return true
  }

  func syncTrackedStickies(using provider: ((CGWindowID) -> TrackedWindowState?)? = nil) {
    let lookup = provider ?? { VisionAnchors.windowSnapshot(for: $0) }
    let screenBounds =
      lastScreenFrame.isEmpty ? CGRect(x: 0, y: 0, width: 1440, height: 900) : lastScreenFrame
    let ownPID = ProcessInfo.processInfo.processIdentifier

    for id in orderedIDs {
      guard var entry = entries[id], entry.kind == .sticky, let windowID = entry.stickyWindowID
      else { continue }
      guard let state = lookup(windowID),
        state.isOnScreen,
        !Sharing.protectedApp(state.bundleIdentifier ?? ""),
        state.isFrontmostApp || state.ownerPID == ownPID
      else {
        if entry.isShown {
          entry.panel.orderOut(nil)
          entry.isShown = false
          entries[id] = entry
        }
        continue
      }

      let size = entry.panel.contentView?.frame.size ?? entry.topLeftFrame.size
      let placement = entry.stickyPlacement ?? .topRight
      let wanted = VisionAnchors.anchoredFrame(
        size: size, placement: placement, relativeTo: state.bounds, within: screenBounds, inset: 12)
      guard let topLeft = seat(wanted, for: id, about: state.bounds, within: screenBounds) else {
        wait(id)
        continue
      }
      if entry.waits {
        entry.waits = false
        entry.panel.alphaValue = entry.opacity
      }
      entry.topLeftFrame = topLeft
      entry.panel.setFrame(
        convertTopLeftToAppKit(topLeft, screenFrame: screenBounds), display: true, animate: false)
      if !entry.isShown {
        entry.isShown = true
        if presentOnScreen {
          entry.panel.orderFrontRegardless()
        }
      }
      entries[id] = entry
    }
  }

  /// Takes the overlay away. `wipe` lets its ink run off the screen first; the overlay itself is
  /// gone from the moment this returns.
  func hide(id: String, wipe: Bool = true) {
    marks[id] = nil
    characters[id] = nil
    berths[id] = nil
    guard let entry = entries.removeValue(forKey: id) else { return }
    entry.ttlTask?.cancel()
    entry.tracker?.stop()
    retire(entry.panel, wipe: wipe && entry.isShown)
    orderedIDs.removeAll { $0 == id }
    if !hasTrackedStickies {
      stopStickyTracking()
    }
    if !hasLiveTrackedEntries {
      stopVisionTracking()
    }
  }

  func stopPointing() {
    for id in orderedIDs where entries[id]?.tracker != nil { hide(id: id) }
  }

  func clear(wipe: Bool = true) {
    cleared += 1
    options = []
    sceneTTLTask?.cancel()
    sceneTTLTask = nil
    stopStickyTracking()
    stopVisionTracking()
    trackedApp = nil
    trackedAppPID = nil
    allowLiveVisionTracking = false
    for id in orderedIDs {
      if let entry = entries[id] {
        entry.ttlTask?.cancel()
        entry.tracker?.stop()
        retire(entry.panel, wipe: wipe && entry.isShown)
      }
    }
    if !wipe { dropLeaving() }
    entries.removeAll()
    marks.removeAll()
    characters.removeAll()
    berths.removeAll()
    orderedIDs.removeAll()
    currentScene = nil
  }

  private func retire(_ panel: NSPanel, wipe: Bool) {
    panel.ignoresMouseEvents = true
    let animated =
      wipe && presentOnScreen && panel.isVisible
      && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if let view = panel.contentView as? DoodleView {
      flight?.back(from: view, in: panel.frame, hop: animated, hidden: invisibleOnShare)
    }
    guard animated else {
      panel.orderOut(nil)
      return
    }
    let ink =
      (panel.contentView as? MarkerView)?.wipeInk()
      ?? (panel.contentView as? SketchOverlayView)?.wipeInk()
      ?? (panel.contentView as? DoodleView)?.wipeInk() ?? 0
    leaving.append(panel)
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = max(0.16, ink)
      ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
      panel.animator().alphaValue = 0
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        panel.orderOut(nil)
        self?.leaving.removeAll { $0 === panel }
      }
    }
  }

  private func dropLeaving() {
    leaving.forEach { $0.orderOut(nil) }
    leaving.removeAll()
  }

  /// A bubble's card goes where the words are, and its tail reaches back towards them.
  private func place(
    _ view: FloatingBubbleView, id: String, placement: OverlayPlacement, about target: CGRect,
    within screen: CGRect
  ) -> (panel: CGRect, card: CGRect)? {
    view.point(nil)
    guard
      let card = berths[id] == nil
        ? seat(
          VisionAnchors.anchoredFrame(
            size: view.frame.size, placement: placement, relativeTo: target, within: screen),
          for: id, about: target, tailed: true, within: screen)
        : berth(view.frame.size, id: id, placement: placement, about: target, within: screen)
    else { return nil }
    guard !target.contains(screen),
      let tail = OverlaySeats.tail(card, about: target, taken: taken(without: id), within: screen)
    else {
      return (card, CGRect(origin: .zero, size: card.size))
    }
    view.point(tail)
    let room = tail.room
    let panel = CGRect(
      x: card.minX - room.left, y: card.minY - room.top, width: view.frame.width,
      height: view.frame.height)
    return (panel, CGRect(origin: CGPoint(x: room.left, y: room.top), size: card.size))
  }

  // MARK: - Internal Mounting

  private var hasTrackedStickies: Bool {
    entries.values.contains { $0.kind == .sticky && $0.stickyWindowID != nil }
  }

  private var hasLiveTrackedEntries: Bool {
    entries.values.contains {
      $0.trackLive && ($0.liveAnchor?.kind == .hand || $0.liveAnchor?.kind == .face)
    }
  }

  private func mountScene(
    _ scene: OverlayScene,
    context: AnchorResolutionContext,
    invisibleOnShare: Bool,
    preResolved: [String: (primary: ResolvedAnchor?, secondary: ResolvedAnchor?)]?
  ) {
    self.invisibleOnShare = invisibleOnShare
    self.lastScreenFrame = context.screenFrame
    self.currentScene = scene
    // A scene that is added leaves the notes of the last one where they are.
    options = scene.replace ? context.options : (options + context.options).suffix(400)
    sceneTTLTask?.cancel()
    sceneTTLTask = nil

    if scene.replace {
      let keepIDs = Set(scene.primitives.map(\.id))
      for existingID in orderedIDs where !keepIDs.contains(existingID) {
        hide(id: existingID)
      }
      // Replace non-bubble or changed-kind primitives cleanly while preserving live bubble panels in place.
      for primitive in scene.primitives {
        if let existing = entries[primitive.id],
          !(existing.kind == .bubble && primitive.kind == .bubble)
        {
          hide(id: primitive.id, wipe: false)
        }
      }
    }

    let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    // First everything that gets pointed at, so the first note doesn't sit on what the last is about.
    var spots = preResolved ?? [:]
    for primitive in scene.primitives {
      let found = Self.onSpot(primitive, spots[primitive.id] ?? Self.resolve(primitive, in: context))
      spots[primitive.id] = found
      marks[primitive.id] = Self.marks(of: primitive, at: found, within: context.screenFrame)
      characters[primitive.id] = Self.character(
        primitive, around: found.primary?.rect ?? context.targetWindowBounds ?? context.screenFrame,
        within: context.screenFrame)
    }
    circled = pairs(in: scene, at: spots, within: context.screenFrame)
    defer { circled = [:] }
    for id in circled.keys { marks[id] = nil }
    for primitive in scene.primitives {
      mountPrimitive(
        primitive, context: context, preResolved: spots[primitive.id], reduceMotion: reduceMotion)
    }
    pointStage?.stepAside()

    share(hidden: invisibleOnShare)

    if let ttlMs = scene.ttlMs {
      sceneTTLTask = Task { @MainActor [weak self] in
        do {
          try await Task.sleep(nanoseconds: UInt64(ttlMs) * 1_000_000)
          self?.clear()
        } catch {}
      }
    }

    if presentOnScreen && hasTrackedStickies {
      startStickyTracking()
    } else if !hasTrackedStickies {
      stopStickyTracking()
    }

    if presentOnScreen && allowLiveVisionTracking && hasLiveTrackedEntries {
      startVisionTracking()
    } else {
      stopVisionTracking()
    }
  }

  /// One circle and one note belong together. The model often gives the empty spot where the card
  /// should go instead of what it is about, and then nothing tied the two to each other.
  private func pairs(
    in scene: OverlayScene,
    at spots: [String: (primary: ResolvedAnchor?, secondary: ResolvedAnchor?)],
    within screen: CGRect
  ) -> [String: (mark: CGRect, hint: CGRect)] {
    var rings: [CGRect] = []
    var notes: [CalloutOverlay] = []
    for primitive in scene.primitives {
      switch primitive {
      case .highlight, .spotlight: rings += marks[primitive.id] ?? []
      case let .callout(c): notes.append(c)
      default: break
      }
    }
    guard rings.count == 1, notes.count == 1, let ring = rings.first, let note = notes.first,
      ring.width * ring.height < screen.width * screen.height * 0.3,
      let hint = spots[note.id]?.primary?.rect
    else { return [:] }
    // A note on its own words, button or face somewhere else stays there.
    let place = note.anchor.kind == .window || note.anchor.kind == .screen
    guard place || hint.intersects(ring) else { return [:] }
    return [note.id: (ring, hint)]
  }

  private func noRoom(_ id: String) {
    marks[id] = nil
    overlayLog.notice("a note was left out: no free place on the screen")
  }

  /// The palm of the hand that was found, for a drawing that goes right on it.
  private static func onSpot(
    _ primitive: OverlayPrimitive, _ found: (primary: ResolvedAnchor?, secondary: ResolvedAnchor?)
  ) -> (primary: ResolvedAnchor?, secondary: ResolvedAnchor?) {
    guard case let .sketch(s) = primitive, s.onPalm, let hand = found.primary else { return found }
    let palm = CGRect(x: hand.point.x - 1, y: hand.point.y - 1, width: 2, height: 2)
    return (
      ResolvedAnchor(
        rect: palm, point: hand.point, source: hand.source, windowID: hand.windowID,
        placement: hand.placement), found.secondary
    )
  }

  private static func resolve(_ primitive: OverlayPrimitive, in context: AnchorResolutionContext)
    -> (primary: ResolvedAnchor?, secondary: ResolvedAnchor?)
  {
    let find = { VisionAnchors.resolveSync($0, in: context) }
    switch primitive {
    case let .bubble(b): return (find(b.anchor), nil)
    case let .spotlight(s): return (find(s.target), nil)
    case let .callout(c): return (find(c.anchor), nil)
    case let .arrow(a): return (find(a.from), find(a.to))
    case let .highlight(h): return (find(h.target), nil)
    case let .checklist(c): return (find(c.anchor), nil)
    case let .sketch(s): return (find(s.anchor), nil)
    case .sticky, .point: return (nil, nil)
    }
  }

  /// Eyes on a whole slide or window are all around it. Notes about what is in there still fit.
  private static func body(in frame: CGRect, wraps: Bool, within screen: CGRect) -> CGRect? {
    let body = frame.insetBy(dx: DoodleView.padding, dy: DoodleView.padding)
    return wraps && body.width * body.height >= screen.width * screen.height * 0.2 ? nil : body
  }

  static func character(
    _ primitive: OverlayPrimitive, around target: CGRect, within screen: CGRect
  ) -> CGRect? {
    guard case let .sketch(s) = primitive, let name = s.name,
      let doodle = DoodleBook.shared?.drawing(name, pet: s.pet ?? DoodlePet.saved)
    else { return nil }
    let spot = DoodleView.place(doodle, s, around: target, within: screen).spot
    return body(in: spot.frame, wraps: doodle.seat == .wrap, within: screen)
  }

  private static func marks(
    of primitive: OverlayPrimitive, at found: (primary: ResolvedAnchor?, secondary: ResolvedAnchor?),
    within screen: CGRect
  ) -> [CGRect] {
    switch primitive {
    case .spotlight, .callout: return [found.primary?.rect].compactMap { $0 }
    case let .highlight(h):
      let pad = CGFloat(h.padding) + 6
      return [found.primary?.rect.insetBy(dx: -pad, dy: -pad)].compactMap { $0 }
    case .arrow: return [found.primary?.rect, found.secondary?.rect].compactMap { $0 }
    case let .sketch(s):
      guard let spot = found.primary else { return [] }
      if s.name != nil { return [spot.rect] }
      return [
        VisionAnchors.anchoredFrame(
          size: CGSize(width: s.width, height: s.height), placement: spot.placement ?? .center,
          relativeTo: spot.rect, within: screen, inset: 8, gap: 8)
      ]
    case .bubble, .checklist, .sticky, .point: return []
    }
  }

  private func mountPrimitive(
    _ primitive: OverlayPrimitive,
    context: AnchorResolutionContext,
    preResolved: (primary: ResolvedAnchor?, secondary: ResolvedAnchor?)?,
    reduceMotion: Bool
  ) {
    let screenFrame = context.screenFrame

    switch primitive {
    case let .bubble(bubble):
      let resolved =
        preResolved?.primary ?? VisionAnchors.resolveSync(bubble.anchor, in: context)
        ?? ResolvedAnchor(
          rect: screenFrame, point: CGPoint(x: screenFrame.midX, y: screenFrame.midY),
          source: .screen, windowID: nil, placement: .topRight)
      let placement = resolved.placement ?? .bottom
      if var existing = entries[bubble.id], existing.kind == .bubble,
        let bubbleView = existing.bubbleView
      {
        bubbleView.update(
          text: bubble.text, sourceText: bubble.sourceText, streaming: bubble.streaming)
        guard
          let (topLeft, card) = place(
            bubbleView, id: bubble.id, placement: placement, about: resolved.rect,
            within: screenFrame)
        else { return hide(id: bubble.id) }
        existing.card = card
        existing.waits = false
        existing.opacity = CGFloat(bubble.opacity ?? 1.0)
        existing.panel.setFrame(
          convertTopLeftToAppKit(topLeft, screenFrame: screenFrame), display: true, animate: false)
        existing.panel.invalidateShadow()
        existing.panel.alphaValue = CGFloat(bubble.opacity ?? 1.0)
        existing.topLeftFrame = topLeft
        existing.bubble = bubble
        existing.bubbleAnchorRect = resolved.rect
        existing.bubblePlacement = placement
        existing.ttlTask?.cancel()
        existing.ttlTask = scheduleTTL(for: bubble.id, ttlMs: bubble.ttlMs)
        entries[bubble.id] = existing
        return
      }
      let view = FloatingBubbleView(bubble)
      guard
        let (topLeft, card) = place(
          view, id: bubble.id, placement: placement, about: resolved.rect, within: screenFrame)
      else { return noRoom(bubble.id) }
      let panel = makePanel(
        topLeftFrame: topLeft, screenFrame: screenFrame, interactive: false,
        opacity: bubble.opacity ?? 1.0, paper: true)
      panel.contentView = view
      showPanel(panel, opacity: bubble.opacity ?? 1.0, reduceMotion: reduceMotion)
      let trackBubble = bubble.anchor.kind == .hand || bubble.anchor.kind == .face
      var entry = MountedEntry(
        id: bubble.id, kind: .bubble, panel: panel, isShown: true, topLeftFrame: topLeft,
        bubble: bubble, bubbleView: view, bubbleAnchorRect: resolved.rect,
        bubblePlacement: placement,
        liveAnchor: trackBubble ? bubble.anchor : nil,
        trackLive: trackBubble,
        trackedPlacement: placement,
        trackedAnchorRect: resolved.rect,
        card: card)
      entry.opacity = CGFloat(bubble.opacity ?? 1.0)
      entry.ttlTask = scheduleTTL(for: bubble.id, ttlMs: bubble.ttlMs)
      store(entry)

    case let .spotlight(spotlight):
      guard
        let resolved = preResolved?.primary
          ?? VisionAnchors.resolveSync(spotlight.target, in: context)
      else { return }
      // A small button keeps a tight ring, so the buttons beside it stay readable.
      let small = min(resolved.rect.width, resolved.rect.height)
      let pad = min(CGFloat(spotlight.padding), 5 + small * 0.1)
      let lit = resolved.rect.insetBy(dx: -pad, dy: -pad)
      // The menu bar only goes dark when the light is on something in it.
      let middle = CGPoint(x: lit.midX, y: lit.midY)
      let area = screenFrame.contains(middle) ? screenFrame : context.display
      let localCutout = lit.offsetBy(dx: -area.minX, dy: -area.minY)
      let tag = spotlight.label.flatMap { label in
        label.isEmpty
          ? nil
          : seat(
            SpotlightOverlayView.spot(for: label, about: lit, within: screenFrame),
            for: spotlight.id, about: lit, within: screenFrame)
      }
      let view = SpotlightOverlayView(
        frame: CGRect(origin: .zero, size: area.size),
        cutoutRect: localCutout,
        cornerRadius: CGFloat(spotlight.cornerRadius),
        scrimOpacity: CGFloat(spotlight.scrimOpacity),
        accent: spotlight.accent,
        label: spotlight.label,
        tag: tag.map { CGPoint(x: $0.minX - area.minX, y: $0.minY - area.minY) },
        animate: !reduceMotion && presentOnScreen)
      let panel = makePanel(
        topLeftFrame: area, screenFrame: screenFrame, interactive: false,
        opacity: spotlight.opacity ?? 1.0)
      panel.contentView = view
      showPanel(panel, opacity: spotlight.opacity ?? 1.0, reduceMotion: reduceMotion)
      var entry = MountedEntry(
        id: spotlight.id, kind: .spotlight, panel: panel, isShown: true, topLeftFrame: area)
      entry.tag = tag
      entry.ttlTask = scheduleTTL(for: spotlight.id, ttlMs: spotlight.ttlMs)
      store(entry)

    case let .callout(callout):
      let resolved =
        preResolved?.primary ?? VisionAnchors.resolveSync(callout.anchor, in: context)
        ?? ResolvedAnchor(
          rect: screenFrame, point: CGPoint(x: screenFrame.midX, y: screenFrame.midY),
          source: .screen, windowID: nil, placement: .topRight)
      let view = CalloutCardView(callout)
      let placement = resolved.placement ?? .right
      let pair = circled[callout.id]
      let wanted =
        pair.map {
          CalloutCardView.place(
            view.paper.frame.size, beside: $0.mark, hint: $0.hint, within: screenFrame)
        }
        ?? VisionAnchors.anchoredFrame(
          size: view.paper.frame.size, placement: placement, relativeTo: resolved.rect,
          within: screenFrame, gap: CalloutCardView.reach)
      let about = pair?.mark ?? (resolved.rect.contains(screenFrame) ? nil : resolved.rect)
      guard
        let cardFrame = seat(
          wanted, for: callout.id, about: about, sparing: pair?.mark, within: screenFrame)
      else {
        return noRoom(callout.id)
      }
      let (topLeft, tie) = CalloutCardView.plan(
        card: cardFrame, about: about, within: screenFrame, avoiding: taken(without: callout.id).all)
      view.arrange(
        card: cardFrame, tie: tie, in: topLeft, animate: !reduceMotion && presentOnScreen)
      let panel = makePanel(
        topLeftFrame: topLeft, screenFrame: screenFrame, interactive: false,
        opacity: callout.opacity ?? 1.0)
      panel.contentView = view
      showPanel(panel, opacity: callout.opacity ?? 1.0, reduceMotion: reduceMotion)
      let trackCallout = callout.anchor.kind == .hand || callout.anchor.kind == .face
      var entry = MountedEntry(
        id: callout.id, kind: .callout, panel: panel, isShown: true, topLeftFrame: topLeft,
        liveAnchor: trackCallout ? callout.anchor : nil,
        trackLive: trackCallout,
        trackedPlacement: placement,
        trackedAnchorRect: pair?.mark ?? resolved.rect,
        trackedGap: CalloutCardView.reach,
        card: cardFrame.offsetBy(dx: -topLeft.minX, dy: -topLeft.minY))
      entry.opacity = CGFloat(callout.opacity ?? 1.0)
      entry.ttlTask = scheduleTTL(for: callout.id, ttlMs: callout.ttlMs)
      store(entry)

    case let .arrow(arrow):
      guard
        let fromResolved = preResolved?.primary
          ?? VisionAnchors.resolveSync(arrow.from, in: context),
        let toResolved = preResolved?.secondary
          ?? VisionAnchors.resolveSync(arrow.to, in: context)
      else { return }
      let width = ArrowOverlayView.width(arrow.strokeWidth)
      let plan = ArrowOverlayView.plan(
        from: fromResolved.rect, start: fromResolved.point, to: toResolved.rect,
        end: toResolved.point, curvature: arrow.curvature, label: arrow.label, width: width,
        within: screenFrame, on: context.display,
        seat: { self.seat($0, for: arrow.id, about: toResolved.rect, within: screenFrame) })
      let clampedBounds = plan.bounds
      guard !clampedBounds.isNull, clampedBounds.width >= 8, clampedBounds.height >= 8 else { return }
      let view = ArrowOverlayView(
        frame: CGRect(origin: .zero, size: clampedBounds.size),
        plan: plan.moved(dx: -clampedBounds.minX, dy: -clampedBounds.minY),
        width: width, accent: arrow.accent, label: arrow.label,
        paw: arrow.style == .paws ? DoodleBook.shared?.paw : nil,
        animate: !reduceMotion && presentOnScreen)
      let panel = makePanel(
        topLeftFrame: clampedBounds, screenFrame: screenFrame, interactive: false,
        opacity: arrow.opacity ?? 1.0)
      panel.contentView = view
      showPanel(panel, opacity: arrow.opacity ?? 1.0, reduceMotion: reduceMotion)
      var entry = MountedEntry(
        id: arrow.id, kind: .arrow, panel: panel, isShown: true, topLeftFrame: clampedBounds)
      entry.tag = plan.tag
      entry.ttlTask = scheduleTTL(for: arrow.id, ttlMs: arrow.ttlMs)
      store(entry)

    case let .highlight(highlight):
      guard
        let resolved = preResolved?.primary
          ?? VisionAnchors.resolveSync(highlight.target, in: context)
      else { return }
      let pad = CGFloat(highlight.padding)
      let padded = resolved.rect.insetBy(dx: -pad, dy: -pad)
      let margin = HighlightOverlayView.margin
      var outer = padded.insetBy(dx: -margin, dy: -margin)
      let spot = highlight.label.flatMap { label in
        label.isEmpty
          ? nil
          : seat(
            HighlightOverlayView.spot(
              for: label, shape: highlight.shape, about: padded, within: screenFrame),
            for: highlight.id, about: padded, within: screenFrame)
      }
      if let spot { outer = outer.union(spot.insetBy(dx: -PaperTag.shade, dy: -PaperTag.shade)) }
      outer = outer.intersection(context.display).integral
      guard !outer.isNull, outer.width >= 6, outer.height >= 6 else { return }
      let localTarget = padded.offsetBy(dx: -outer.minX, dy: -outer.minY)
      let view = HighlightOverlayView(
        frame: CGRect(origin: .zero, size: outer.size),
        targetRect: localTarget,
        shape: highlight.shape,
        strokeWidth: CGFloat(highlight.strokeWidth),
        accent: highlight.accent,
        label: spot == nil ? nil : highlight.label,
        animate: !reduceMotion && presentOnScreen,
        tag: spot.map { CGPoint(x: $0.minX - outer.minX, y: $0.minY - outer.minY) },
        lane: HighlightOverlayView.lane(around: resolved.rect, options: options, within: context.display)
          .offsetBy(dx: -outer.minX, dy: -outer.minY))
      let panel = makePanel(
        topLeftFrame: outer, screenFrame: screenFrame, interactive: false,
        opacity: highlight.opacity ?? 1.0)
      panel.contentView = view
      showPanel(panel, opacity: highlight.opacity ?? 1.0, reduceMotion: reduceMotion)
      var entry = MountedEntry(
        id: highlight.id, kind: .highlight, panel: panel, isShown: true, topLeftFrame: outer)
      entry.tag = spot
      entry.ttlTask = scheduleTTL(for: highlight.id, ttlMs: highlight.ttlMs)
      store(entry)

    case let .checklist(checklist):
      let resolved =
        preResolved?.primary ?? VisionAnchors.resolveSync(checklist.anchor, in: context)
        ?? ResolvedAnchor(
          rect: screenFrame, point: CGPoint(x: screenFrame.midX, y: screenFrame.midY),
          source: .screen, windowID: nil, placement: .topRight)
      let overlayID = checklist.id
      let view = ChecklistHUDView(checklist) { [weak self] itemID in
        _ = self?.toggleChecklistItem(overlayID: overlayID, itemID: itemID)
      }
      let placement = resolved.placement ?? .topRight
      let wanted = VisionAnchors.anchoredFrame(
        size: view.frame.size, placement: placement, relativeTo: resolved.rect, within: screenFrame)
      guard let topLeft = seat(wanted, for: checklist.id, about: resolved.rect, within: screenFrame)
      else { return noRoom(checklist.id) }
      // ChecklistHUD owns its tightly bounded panel; ONLY interactive checklist panels accept clicks.
      let panel = makePanel(
        topLeftFrame: topLeft, screenFrame: screenFrame, interactive: checklist.interactive,
        opacity: checklist.opacity ?? 1.0, paper: true)
      panel.contentView = view
      showPanel(panel, opacity: checklist.opacity ?? 1.0, reduceMotion: reduceMotion)
      var entry = MountedEntry(
        id: checklist.id, kind: .checklist, panel: panel, isShown: true, topLeftFrame: topLeft,
        checklist: checklist, checklistView: view)
      entry.ttlTask = scheduleTTL(for: checklist.id, ttlMs: checklist.ttlMs)
      store(entry)

    case let .sticky(sticky):
      let anchor =
        sticky.anchor
        ?? .window(windowId: sticky.windowId, rect: nil, point: nil, placement: .topRight)
      let resolved =
        preResolved?.primary ?? VisionAnchors.resolveSync(anchor, in: context)
        ?? ResolvedAnchor(
          rect: context.targetWindowBounds ?? screenFrame,
          point: CGPoint(x: screenFrame.midX, y: screenFrame.midY),
          source: .window,
          windowID: sticky.windowId.map { CGWindowID($0) } ?? context.targetWindowID,
          placement: .topRight)
      let boundWindowID =
        sticky.windowId.map { CGWindowID($0) } ?? resolved.windowID ?? context.targetWindowID
      let view = WindowStickyView(sticky)
      let placement = resolved.placement ?? .topRight
      let wanted = VisionAnchors.anchoredFrame(
        size: view.frame.size, placement: placement, relativeTo: resolved.rect, within: screenFrame,
        inset: 12)
      guard let topLeft = seat(wanted, for: sticky.id, about: resolved.rect, within: screenFrame)
      else { return noRoom(sticky.id) }
      let panel = makePanel(
        topLeftFrame: topLeft, screenFrame: screenFrame, interactive: false,
        opacity: sticky.opacity ?? 1.0, paper: true)
      panel.contentView = view

      var shouldShow = true
      if let boundWindowID, let lookup = context.windowLookup {
        if let state = lookup(boundWindowID) {
          shouldShow =
            state.isOnScreen && state.isFrontmostApp
            && !Sharing.protectedApp(state.bundleIdentifier ?? "")
        } else {
          shouldShow = false
        }
      }
      if shouldShow {
        showPanel(panel, opacity: sticky.opacity ?? 1.0, reduceMotion: reduceMotion)
      }
      var entry = MountedEntry(
        id: sticky.id, kind: .sticky, panel: panel, isShown: shouldShow, topLeftFrame: topLeft,
        sticky: sticky, stickyWindowID: boundWindowID, stickyPlacement: placement)
      entry.opacity = CGFloat(sticky.opacity ?? 1.0)
      entry.ttlTask = scheduleTTL(for: sticky.id, ttlMs: sticky.ttlMs)
      store(entry)

    case let .sketch(sketch):
      let fallbackContainer = context.targetWindowBounds ?? screenFrame
      let defaultPlacement: OverlayPlacement = sketch.anchor.kind == .hand ? .top : .center
      let resolved =
        preResolved?.primary ?? VisionAnchors.resolveSync(sketch.anchor, in: context)
        ?? ResolvedAnchor(
          rect: fallbackContainer,
          point: CGPoint(x: fallbackContainer.midX, y: fallbackContainer.midY),
          source: sketch.anchor.kind, windowID: context.targetWindowID,
          placement: defaultPlacement)
      let view: NSView
      let placement: OverlayPlacement
      let inset: CGFloat
      let gap: CGFloat
      let topLeft: CGRect
      if let name = sketch.name, let book = DoodleBook.shared {
        if let pet = sketch.pet { DoodlePet.saved = pet }
        guard let doodle = book.drawing(name, pet: sketch.pet ?? DoodlePet.saved) else { return }
        let (drawn, spot) = DoodleView.seat(
          doodle, sketch, book: book, around: resolved.rect, within: screenFrame,
          reduceMotion: reduceMotion)
        (view, placement, inset, gap, topLeft) =
          (drawn, spot.placement, spot.inset, spot.gap, spot.frame)
        characters[sketch.id] = Self.body(in: topLeft, wraps: drawn.wraps, within: screenFrame)
        if let body = characters[sketch.id] { makeRoom(for: body) }
      } else {
        view = SketchOverlayView(sketch, reduceMotion: reduceMotion)
        placement = resolved.placement ?? defaultPlacement
        inset = 8
        gap = sketch.anchor.kind == .hand ? 4 : 8
        topLeft = VisionAnchors.anchoredFrame(
          size: view.frame.size, placement: placement, relativeTo: resolved.rect,
          within: screenFrame, inset: inset, gap: gap)
      }
      let panel = makePanel(
        topLeftFrame: topLeft, screenFrame: screenFrame, interactive: false,
        opacity: sketch.opacity ?? 1.0)
      panel.contentView = view
      if let doodle = view as? DoodleView {
        let area = convertTopLeftToAppKit(screenFrame, screenFrame: screenFrame)
        let eyes = flight.flatMap {
          presentOnScreen
            ? $0.leave(for: doodle, in: panel.frame, on: area, hidden: invisibleOnShare) : nil
        }
        doodle.arrive(after: eyes ?? 0)
      }
      showPanel(panel, opacity: sketch.opacity ?? 1.0, reduceMotion: reduceMotion)
      let shouldTrack =
        sketch.trackLive && (sketch.anchor.kind == .hand || sketch.anchor.kind == .face)
      var entry = MountedEntry(
        id: sketch.id, kind: .sketch, panel: panel, isShown: true, topLeftFrame: topLeft,
        liveAnchor: shouldTrack ? sketch.anchor : nil,
        trackLive: shouldTrack,
        trackedPlacement: placement,
        trackedAnchorRect: resolved.rect,
        trackedInset: inset,
        trackedGap: gap,
        onPalm: sketch.onPalm)
      entry.ttlTask = scheduleTTL(for: sketch.id, ttlMs: sketch.ttlMs)
      store(entry)

    case let .point(point):
      let mouse = askedAt.flatMap {
        ProcessInfo.processInfo.systemUptime - $0.time < 60 ? $0.point : nil
      }
      let screen = presentOnScreen ? mouse.flatMap(PointStage.screen) : nil
      let (area, free) = screen ?? (context.display, screenFrame)
      let stage = PointStage(area: area, free: free, accent: point.accent, still: reduceMotion)
      let panel = makePanel(
        topLeftFrame: area, screenFrame: screenFrame, interactive: false,
        opacity: point.opacity ?? 1.0)
      panel.contentView = stage
      showPanel(panel, opacity: point.opacity ?? 1.0, reduceMotion: true)
      let tracker = PointTracker(
        point, stage: stage, reader: PointReader(allowed: sharesScreen), answers: PointAnswer())
      let id = point.id
      stage.taken = { [weak self] in self?.taken(without: id) ?? .init() }
      tracker.onEnd = { [weak self] in self?.hide(id: id) }
      var entry = MountedEntry(
        id: id, kind: .point, panel: panel, isShown: true, topLeftFrame: area, tracker: tracker)
      entry.ttlTask = scheduleTTL(for: id, ttlMs: point.ttlMs)
      store(entry)
      if presentOnScreen { tracker.start(asked: mouse) }
    }
  }

  private func makePanel(
    topLeftFrame: CGRect, screenFrame: CGRect, interactive: Bool, opacity: Double,
    paper: Bool = false
  ) -> NSPanel {
    let appKitRect = convertTopLeftToAppKit(topLeftFrame, screenFrame: screenFrame)
    let panel = NSPanel(
      contentRect: appKitRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false)
    panel.ignoresMouseEvents = !interactive
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = paper
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.sharingType = invisibleOnShare ? .none : .readOnly
    panel.alphaValue = CGFloat(opacity)
    return panel
  }

  private func showPanel(_ panel: NSPanel, opacity: Double, reduceMotion: Bool) {
    let targetAlpha = CGFloat(opacity)
    guard presentOnScreen else {
      panel.alphaValue = targetAlpha
      return
    }
    if reduceMotion {
      panel.alphaValue = targetAlpha
      panel.orderFrontRegardless()
    } else {
      panel.alphaValue = 0.01
      panel.orderFrontRegardless()
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.16
        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
        panel.animator().alphaValue = targetAlpha
      }
      if panel.contentView is PaperView { Self.pop(panel) }
    }
  }

  /// Paper lands: it grows the last few percent, once.
  private static func pop(_ panel: NSPanel) {
    guard let view = panel.contentView, let layer = view.layer else { return }
    let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
    let small = CATransform3DTranslate(
      CATransform3DScale(CATransform3DMakeTranslation(c.x, c.y, 0), 0.93, 0.93, 1), -c.x, -c.y, 0)
    let grow = CABasicAnimation(keyPath: "transform")
    grow.fromValue = NSValue(caTransform3D: small)
    grow.toValue = NSValue(caTransform3D: CATransform3DIdentity)
    grow.duration = 0.24
    grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 1.1, 0.4, 1)
    layer.add(grow, forKey: "pop")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak panel] in
      panel?.invalidateShadow()
    }
  }

  private func store(_ entry: MountedEntry) {
    // Whatever had this name goes completely: its panel, its timer and its watching.
    if let old = entries[entry.id], old.panel !== entry.panel {
      let kept = (marks[entry.id], characters[entry.id])
      hide(id: entry.id, wipe: false)
      (marks[entry.id], characters[entry.id]) = kept
    }
    if entry.kind == .point {
      for id in orderedIDs where id != entry.id && entries[id]?.kind == .point { hide(id: id) }
    }
    let fresh = entries[entry.id] == nil
    entries[entry.id] = entry
    if fresh { orderedIDs.append(entry.id) }
  }

  private func scheduleTTL(for id: String, ttlMs: Int?) -> Task<Void, Never>? {
    guard let ttlMs else { return nil }
    return Task { @MainActor [weak self] in
      do {
        try await Task.sleep(nanoseconds: UInt64(ttlMs) * 1_000_000)
        self?.hide(id: id)
      } catch {}
    }
  }

  private func startStickyTracking() {
    if workspaceObserver == nil {
      let token = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didActivateApplicationNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor [weak self] in
          self?.syncTrackedStickies()
        }
      }
      workspaceObserver = WorkspaceObserverHandle(token)
    }
    if stickyPollTask == nil {
      stickyPollTask = Task { @MainActor [weak self] in
        while !Task.isCancelled {
          do {
            try await Task.sleep(nanoseconds: 120_000_000)
          } catch {
            break
          }
          guard let self, self.hasTrackedStickies else { break }
          self.syncTrackedStickies()
        }
      }
    }
  }

  private func stopStickyTracking() {
    stickyPollTask?.cancel()
    stickyPollTask = nil
    workspaceObserver?.invalidate()
    workspaceObserver = nil
  }

  private func startVisionTracking() {
    guard visionTrackTask == nil else { return }
    visionTrackTask = Task { @MainActor [weak self] in
      let trackerEyes = Eyes()
      while !Task.isCancelled {
        do {
          try await Task.sleep(nanoseconds: 220_000_000)
        } catch {
          break
        }
        guard let self, self.presentOnScreen, self.allowLiveVisionTracking,
          self.hasLiveTrackedEntries
        else { break }
        guard !Sharing.secureTyping, CGPreflightScreenCaptureAccess() else {
          self.stopVisionTracking()
          break
        }
        guard let targetApp = self.trackedApp, !targetApp.isTerminated,
          let targetPID = self.trackedAppPID
        else {
          self.stopVisionTracking()
          break
        }
        let excluded = Preferences.shared.excludedBundleIDs
        if Sharing.protectedApp(targetApp.bundleIdentifier ?? "")
          || PrivacyFilter.isExcludedBundle(
            targetApp.bundleIdentifier ?? "", customExcluded: excluded)
        {
          self.stopVisionTracking()
          break
        }
        if let front = NSWorkspace.shared.frontmostApplication {
          if Sharing.protectedApp(front.bundleIdentifier ?? "")
            || PrivacyFilter.isExcludedBundle(
              front.bundleIdentifier ?? "", customExcluded: excluded)
          {
            self.stopVisionTracking()
            break
          }
          if front != .current && front.processIdentifier != targetPID {
            self.stopVisionTracking()
            break
          }
        }
        let targetView: Viewport?
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID {
          targetView = try? Viewport.read(targetApp)
        } else if let snap = VisionAnchors.frontmostWindowSnapshot(for: targetApp),
          AXIsProcessTrusted()
        {
          let root = AXUIElementCreateApplication(targetApp.processIdentifier)
          AXUIElementSetMessagingTimeout(root, 0.25)
          if let axWin = child(root, kAXFocusedWindowAttribute) {
            targetView = Viewport(window: axWin, box: snap.bounds)
          } else {
            targetView = nil
          }
        } else {
          targetView = nil
        }
        guard let view = targetView else { continue }
        guard await WindowSide.settle(view.window, of: targetApp) else { continue }
        let axTitle = (axValueOf(view.window, kAXTitleAttribute) as? String) ?? ""
        guard (try? Sharing.check(targetApp, view)) != nil,
          PrivacyFilter.shouldCaptureForeground(
            app: targetApp, window: view.window, windowTitle: axTitle,
            excludedBundleIDs: excluded, forTask: true)
        else {
          self.stopVisionTracking()
          break
        }
        guard
          let frame = try? await trackerEyes.isolated(targetApp, view: view, maxDimension: 640),
          !Task.isCancelled
        else { continue }
        guard !frame.protectedBackground, !frame.isPrivateOrExcluded else {
          self.stopVisionTracking()
          break
        }

        var handCache: [OverlayHandLandmark: [HandAnchorDetection]] = [:]
        var faceCache: [CGRect]?
        let screenBounds =
          self.lastScreenFrame.isEmpty
          ? CGRect(x: 0, y: 0, width: 1440, height: 900) : self.lastScreenFrame

        for id in self.orderedIDs {
          guard let entry = self.entries[id], entry.trackLive, let anchor = entry.liveAnchor
          else { continue }
          let freshRect: CGRect?
          switch anchor {
          case let .hand(landmark, handIndex, _, _):
            let hands: [HandAnchorDetection]
            if let cached = handCache[landmark] {
              hands = cached
            } else {
              let detected =
                (try? await VisionAnchors.detectHands(
                  in: frame.pixels, imageBounds: frame.bounds, landmark: landmark)) ?? []
              handCache[landmark] = detected
              hands = detected
            }
            let hand = VisionAnchors.selectHand(from: hands, handIndex: handIndex)
            freshRect = entry.onPalm ? hand?.spot : hand?.bounds
          case let .face(speakerIndex, _, _):
            let faces: [CGRect]
            if let cached = faceCache {
              faces = cached
            } else {
              let detected =
                (try? await VisionAnchors.detectFaces(
                  in: frame.pixels, imageBounds: frame.bounds)) ?? []
              faceCache = detected
              faces = detected
            }
            freshRect = VisionAnchors.selectFace(from: faces, speakerIndex: speakerIndex)
          default:
            freshRect = nil
          }
          if let freshRect { self.follow(id, to: freshRect, within: screenBounds) }
        }
      }
      // A stopped loop must not switch off the one that took its place.
      if !Task.isCancelled { self?.visionTrackTask = nil }
    }
  }

  /// Moves an overlay along with the hand or face it belongs to. The words may have changed, or the
  /// overlay may have gone, while the picture was being read, so this starts from what is there now.
  func follow(_ id: String, to fresh: CGRect, within screen: CGRect) {
    guard var entry = entries[id], entry.trackLive else { return }
    let target =
      entry.trackedAnchorRect.map { Self.smoothRect(previous: $0, target: fresh, alpha: 0.5) } ?? fresh
    entry.trackedAnchorRect = target
    let old = entry.topLeftFrame.size
    if let view = entry.bubbleView {
      entry.bubbleAnchorRect = target
      guard
        let (topLeft, card) = place(
          view, id: id, placement: entry.trackedPlacement ?? .bottom, about: target, within: screen)
      else {
        entries[id] = entry
        return wait(id)
      }
      (entry.topLeftFrame, entry.card) = (topLeft, card)
    } else {
      let whole = entry.panel.contentView?.frame.size ?? old
      let card = entry.card ?? CGRect(origin: .zero, size: whole)
      let doodle = entry.panel.contentView as? DoodleView
      let beside =
        entry.liveAnchor?.kind == .face && doodle?.wraps == false
        ? DoodleView.head(around: target) : target
      func at(_ side: OverlayPlacement, _ gap: CGFloat) -> CGRect {
        VisionAnchors.anchoredFrame(
          size: card.size, placement: side, relativeTo: beside, within: screen,
          inset: entry.trackedInset, gap: gap)
      }
      let side = entry.trackedPlacement ?? (entry.liveAnchor?.kind == .hand ? .top : .bottom)
      var wanted = at(side, entry.trackedGap)
      if doodle != nil, [.top, .left, .right].contains(side) {
        // The face went to the edge of the screen and would push it onto itself.
        func hides(_ r: CGRect, _ thing: CGRect) -> Bool {
          let over = r.insetBy(dx: DoodleView.padding, dy: DoodleView.padding).intersection(thing)
          return !over.isNull && over.width > 4 && over.height > 4
        }
        let gap = 6 - DoodleView.padding
        let sides: [OverlayPlacement] = [.left, .right]
        // On top of the head it sits in the hair, and only the face counts.
        if hides(wanted, side == .top ? target : beside),
          let other = sides.first(where: { $0 != side && !hides(at($0, gap), beside) })
        {
          wanted = at(other, gap)
          (entry.trackedPlacement, entry.trackedGap) = (other, gap)
        }
      }
      if let view = entry.panel.contentView as? CalloutCardView {
        marks[id] = [target]
        guard let spot = seat(wanted, for: id, about: target, within: screen) else {
          entries[id] = entry
          return wait(id)
        }
        let (topLeft, tie) = CalloutCardView.plan(
          card: spot, about: target, within: screen, avoiding: taken(without: id).all)
        view.arrange(card: spot, tie: tie, in: topLeft, animate: false)
        entry.topLeftFrame = topLeft
        entry.card = spot.offsetBy(dx: -topLeft.minX, dy: -topLeft.minY)
      } else {
        entry.topLeftFrame = CGRect(
          origin: CGPoint(x: wanted.minX - card.minX, y: wanted.minY - card.minY), size: whole)
        if let doodle {
          let body = Self.body(in: entry.topLeftFrame, wraps: doodle.wraps, within: screen)
          if let body, (papers.map(\.box) + questions()).contains(where: { OverlaySeats.covers($0, body) }) {
            // Its hand or face went under a note. It comes back on the other side.
            (marks[id], characters[id]) = (nil, nil)
            entries[id] = entry
            return wait(id)
          }
          (marks[id], characters[id]) = ([target], body)
          if let body { giveWay(to: body) }
        } else {
          marks[id] = [entry.topLeftFrame]
        }
      }
    }
    if entry.waits {
      entry.waits = false
      entry.panel.alphaValue = entry.opacity
    }
    let resized = entry.topLeftFrame.size != old
    entry.panel.setFrame(
      convertTopLeftToAppKit(entry.topLeftFrame, screenFrame: screen), display: resized, animate: false)
    if resized { entry.panel.invalidateShadow() }
    entries[id] = entry
  }

  private func stopVisionTracking() {
    visionTrackTask?.cancel()
    visionTrackTask = nil
  }

  private func convertTopLeftToAppKit(_ topLeft: CGRect, screenFrame: CGRect) -> CGRect {
    let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? screenFrame.maxY
    return VisionAnchors.topLeftToAppKit(topLeft, primaryDisplayMaxY: primaryMaxY)
  }
}

// MARK: - Captions

/// The room a caption keeps, as tall as it can get. So it never grows into a note, and doesn't move
/// while the words come in.
private struct Berth {
  var size: CGSize
  var box: CGRect?
  /// The words start at the top of it, and not at the bottom.
  var hangs = true
}

extension OverlayController {
  /// Puts a caption somewhere else without touching its words, and keeps it one width. `height` is how
  /// tall it can get. False when the whole screen is full: then it waits out of sight.
  @discardableResult
  func dock(
    _ id: String, about rect: CGRect, placement: OverlayPlacement, within screen: CGRect,
    width: CGFloat, height: CGFloat = 0
  ) -> Bool {
    guard var entry = entries[id], let view = entry.bubbleView else { return false }
    view.steadyWidth = width
    lastScreenFrame = screen
    if height > 0, berths[id] == nil { berths[id] = Berth(size: CGSize(width: width, height: height)) }
    entry.bubbleAnchorRect = rect
    entry.bubblePlacement = placement
    guard let (panel, card) = place(view, id: id, placement: placement, about: rect, within: screen)
    else {
      entries[id] = entry
      wait(id)
      return false
    }
    // A caption asks a few times a second whether it is still in the right place.
    let (frame, now) = (convertTopLeftToAppKit(panel, screenFrame: screen), entry.panel.frame)
    let stays =
      !entry.waits && now.size == frame.size && hypot(now.minX - frame.minX, now.minY - frame.minY) < 1
    (entry.topLeftFrame, entry.card) = (panel, card)
    if entry.waits {
      entry.waits = false
      entry.panel.alphaValue = entry.opacity
    }
    if !stays {
      entry.panel.setFrame(frame, display: true, animate: false)
      entry.panel.invalidateShadow()
    }
    entries[id] = entry
    if !stays { onTaken?() }
    return true
  }

  /// Where the words of a caption go in the room it keeps. The room goes where it belongs when that is
  /// free. Otherwise it stays where it is, and grows there, for as long as it can, unless a place much
  /// closer is free.
  private func berth(
    _ size: CGSize, id: String, placement: OverlayPlacement, about target: CGRect, within screen: CGRect
  ) -> CGRect? {
    guard var berth = berths[id] else { return nil }
    let height = ceil(size.height)
    // Some scripts need taller lines than others.
    berth.size.height = max(berth.size.height, height)
    func wanted(_ height: CGFloat) -> CGRect {
      VisionAnchors.anchoredFrame(
        size: CGSize(width: berth.size.width, height: height), placement: placement, relativeTo: target,
        within: screen)
    }
    func seat(_ wanted: CGRect) -> CGRect? {
      self.seat(wanted, for: id, about: target, tailed: true, within: screen)
    }
    let own = wanted(berth.size.height)
    let best = seat(own)
    func away(_ box: CGRect) -> CGFloat { hypot(box.midX - own.midX, box.midY - own.midY) }
    func hides(_ box: CGRect) -> Bool { OverlaySeats.covers(box, target) }
    // Taller, from the side where the words start.
    func grown(_ box: CGRect) -> CGRect {
      let more = max(0, (best == nil ? height : berth.size.height) - box.height)
      return CGRect(
        x: box.minX, y: berth.hangs ? box.minY : box.minY - more, width: box.width, height: box.height + more)
    }
    if let old = berth.box.map(grown), best != own, screen.contains(old),
      OverlaySeats.fits(old, among: taken(without: id), room: 0),
      best.map({ away(old) <= away($0) + 60 && (!hides(old) || hides($0)) }) ?? true
    {
      berth.box = old
    } else {
      // With no room for all it may get, it goes where it can grow most, and at least fits now.
      let less = stride(from: berth.size.height - 8, to: height, by: -8).lazy
      berth.box = best ?? less.compactMap { seat(wanted($0)) }.first ?? seat(wanted(height))
      berth.hangs = berth.box.map { $0.midY > target.midY } ?? true
    }
    berths[id] = berth
    return berth.box.map {
      CGRect(x: $0.minX, y: berth.hangs ? $0.minY : $0.maxY - height, width: $0.width, height: height)
    }
  }
}

import Foundation

// A remembered name can narrow a new request to open an app. It cannot
// grant any other action, replace a literal app or pick a window by title.
struct MemoryApplication {
  let name: String
  let heard: String
  let running: Bool

  static func candidate(_ text: String, hint: [String: String]) -> String? {
    guard hint["kind"] == "app", ["explicit", "corrected"].contains(hint["basis"]),
      let label = hint["matchedAlias"] ?? hint["topic"], let value = hint["value"],
      MemoryFact.label(label), MemoryFact.label(value),
      let request = AppRequest(text), request.opening,
      AppRequest.key(request.heard) == AppRequest.key(label),
      AppRequest.key(value) != AppRequest.key(label)
    else { return nil }
    return value
  }

  init?(text: String, value: String, match: Payload?) {
    guard let request = AppRequest(text), request.opening,
      let match, match["opening"] as? Bool == true,
      let name = match["name"] as? String, let running = match["running"] as? Bool,
      AppRequest.key(value) == AppRequest.key(name), MemoryFact.label(name)
    else { return nil }
    self.name = name
    self.heard = request.heard
    self.running = running
  }

  var wire: Payload {
    ["name": name, "heard": heard, "running": running, "opening": true, "viaMemory": true]
  }

  @MainActor static func lookup(_ name: String) -> Payload? {
    AppHint("Open " + name, voice: false)?.fact
  }

  @MainActor func recheck(_ target: String, request text: String) -> Bool {
    guard target == name, let fresh = AppHint(text, voice: false),
      fresh.fact == nil, !fresh.ambiguous, fresh.request.opening, fresh.request.heard == heard,
      let current = Self.lookup(name), current["name"] as? String == name
    else { return false }
    return true
  }
}

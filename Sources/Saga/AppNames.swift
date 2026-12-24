import AppKit

// The planner may see one exact name already spoken or typed by the user.
// The local inventory, possible corrections, paths and PIDs stay on the Mac.
struct AppRequest {
  let heard: String
  let opening: Bool
  private let verb: String

  // Keep the entire object of a separated verb. This supplies one name
  // constraint to the planner, never an instruction to operate on an app.
  static func windowWording(_ request: String) -> String {
    request.lowercased()
      .replacing(/\b(?:put|bring|get) ([\p{L}\p{M}\p{N} .+&’'()_-]{1,80}?) back\b/) {
        "restore " + String($0.1)
      }
      .replacing(/\b(?:put|bring) back\b/, with: "restore")
  }

  init?(_ request: String) {
    guard request.utf16.count <= 200, !Sharing.personal(request) else { return nil }
    var line = Self.windowWording(request)
    if line.firstMatch(of: /\b(?:restore|unminimi[sz]e|deminiaturi[sz]e)\b/) != nil {
      line = line.replacing(
        /[ ](?:in|into|to) (?:full[ -]?screen|windowed)(?: mode)?(?=(?:[, ]+(?:for me|please|now|again))*[?!., ]*$)/,
        with: "")
    }
    guard
      let match = line.wholeMatch(
        of:
          /(?:(?:um|uh|yes|okay|ok|hey|saga|please|now|then|can you|could you|would you|will you|i want you to|i need you to|i would like you to|i want to|i need to|i would like to)[, ]+)*(open|launch|start|focus|activate|switch to|bring up|minimi[sz]e|miniaturi[sz]e|restore|unminimi[sz]e|bring back|maximi[sz]e) (?:the |my )?([\p{L}\p{M}\p{N}][\p{L}\p{M}\p{N} .+&’'()_-]{0,62}?)(?: app| application| window)?(?:[, ]+(?:for me|please|now|again))*[?!., ]*/
      )
    else { return nil }
    let name = String(match.2)
    guard name == name.precomposedStringWithCompatibilityMapping,
      name.firstMatch(
        of:
          /\b(?:this|that|it|current|active|foreground|focused|frontmost|all|every|both|and|then|or|not|never|instead|except|without|in|on|website|site|browser|page|tab|url|file|document|backup|session|version|default|defaults)\b/
      ) == nil
    else { return nil }
    heard = name
    verb = String(match.1)
    opening = ["open", "launch", "start", "focus", "activate", "switch to", "bring up"].contains(
      verb)
  }

  static func key(_ name: String) -> String {
    name.lowercased().replacingOccurrences(of: " ", with: "")
  }

  static func eligible(_ name: String) -> Bool {
    !name.isEmpty && name.utf16.count <= 64 && !Sharing.personal(name)
      && name == name.precomposedStringWithCompatibilityMapping
      && name.wholeMatch(of: /[\p{L}\p{M}\p{N} .+&’'()_-]+/) != nil
  }

  // This is a constraint on the model's target, never an instruction
  // to launch an app. A short suffix of a split name cannot win.
  func fact(running: [String], installed: [String]) -> [String: Any]? {
    for (names, active) in [(running, true), (opening ? installed : [], false)] {
      let matches = names.filter { Self.eligible($0) && Self.key($0) == Self.key(heard) }
      if matches.count == 1, let exact = matches.first {
        return ["name": exact, "heard": heard, "running": active, "opening": opening]
      }
      if !matches.isEmpty { return nil }
    }
    return nil
  }

  // A sound-alike is only a local suggestion. Never send it to the model
  // or perform the action until the user expressly chooses the correction.
  func correction(running: [String], installed: [String]) -> String? {
    guard
      heard.firstMatch(
        of:
          /\b(?:send|post|execute|run|install|delete|grant|pay|buy|upload|permission|script|shell|terminal|private)\b/
      ) == nil
    else { return nil }
    let heardKey = Self.key(heard)
    let names = running + (opening ? installed : [])
    guard !names.contains(where: { Self.key($0) == heardKey }),
      (4...40).contains(heardKey.count),
      heardKey.wholeMatch(of: /[a-z]+/) != nil
    else { return nil }
    let candidates = Set(
      names.filter { name in
        let key = Self.key(name)
        guard Self.eligible(name), NavigationPolicy.safeName(name.lowercased()) else {
          return false
        }
        if name.lowercased().hasSuffix(" " + heard) { return true }
        guard key.wholeMatch(of: /[a-z]+/) != nil, key.count >= 4,
          key.prefix(2) == heardKey.prefix(2) || key.suffix(3) == heardKey.suffix(3)
        else { return false }
        let limit = min(heardKey.count, key.count) >= 5 ? 2 : 1
        guard abs(heardKey.count - key.count) <= limit else { return false }
        let b = Array(key.utf8)
        var row = Array(0...b.count)
        for (i, a) in heardKey.utf8.enumerated() {
          var before = i
          row[0] = i + 1
          for j in b.indices {
            let current = row[j + 1]
            row[j + 1] = min(current + 1, row[j] + 1, before + (a == b[j] ? 0 : 1))
            before = current
          }
        }
        return row[b.count] <= limit
      })
    guard candidates.count == 1, let name = candidates.first else { return nil }
    return verb.prefix(1).uppercased() + verb.dropFirst() + " " + name
  }
}

struct InstalledApplication {
  let url: URL
  let id: String
  var name: String { url.deletingPathExtension().lastPathComponent }

  // Only inspect bundle metadata for the exact requested name. A similarly
  // named window, helper, symlink or script is never a launch target.
  static func files() -> [URL] {
    var candidates = [URL]()
    for folder in [
      "/Applications", "/System/Applications", "/System/Applications/Utilities",
      "/Applications/Utilities", NSHomeDirectory() + "/Applications",
    ] {
      let dir = URL(fileURLWithPath: folder)
      let entries =
        (try? FileManager.default.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
      candidates += entries.filter { $0.pathExtension == "app" }
    }
    return candidates
  }
  static func matching(_ name: String, in files: [URL]) throws -> InstalledApplication? {
    guard AppRequest.eligible(name) else { return nil }
    let key = AppRequest.key(name)
    let matches = files.filter {
      AppRequest.key($0.deletingPathExtension().lastPathComponent) == key
    }
    guard matches.count <= 1 else { throw Stop.appAmbiguous }
    guard let file = matches.first else { return nil }
    guard file.pathExtension == "app", file.resolvingSymlinksInPath().path == file.path,
      let bundle = Bundle(url: file), let id = bundle.bundleIdentifier,
      id != Bundle.main.bundleIdentifier, !Sharing.protectedApp(id),
      bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool != true,
      bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true
    else { throw Stop.appUnavailable }
    return InstalledApplication(url: file, id: id)
  }
}

@MainActor struct AppHint {
  let request: AppRequest
  let fact: [String: Any]?
  let correction: String?
  let ambiguous: Bool

  init?(_ text: String, voice: Bool) {
    guard let request = AppRequest(text) else { return nil }
    self.request = request
    let running = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
      guard app.activationPolicy == .regular, app != .current, !app.isTerminated else { return nil }
      return NavigationPolicy.appName(app)
    }
    let installed =
      request.opening
      ? InstalledApplication.files().map {
        $0.deletingPathExtension().lastPathComponent
      } : []
    fact = request.fact(running: running, installed: installed)
    ambiguous =
      fact == nil
      && (running + installed).contains {
        AppRequest.key($0) == AppRequest.key(request.heard)
      }
    correction =
      voice && fact == nil && !ambiguous
      ? request.correction(running: running, installed: installed) : nil
  }
}

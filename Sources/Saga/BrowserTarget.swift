import AppKit

// Resolve the user's browser from installed HTTP(S) handlers. The planner
// can repeat a spoken display name, never a path, bundle identifier or URL.
struct BrowserTarget {
  let url: URL
  let id: String
  let name: String

  private static func words(_ name: String) -> [Substring] {
    normalized(name).split { !$0.isLetter && !$0.isNumber }
  }
  static func choose(
    _ requested: String?, request: String, among apps: [BrowserTarget],
    defaultURL: URL?
  ) throws -> BrowserTarget {
    guard let requested else {
      guard let target = apps.first(where: { $0.url == defaultURL }) else { throw Stop.browser }
      return target
    }
    let tokens = words(requested)
    let match = " " + tokens.joined(separator: " ") + " "
    guard requested.count <= 64, requested.wholeMatch(of: /[\p{L}\p{M}\p{N} -]+/) != nil,
      tokens.joined().count >= 3, tokens != ["browser"],
      (" " + words(request).joined(separator: " ") + " ").contains(match)
    else { throw Stop.browser }
    let matching = apps.filter { app in
      (" " + words(app.name).joined(separator: " ") + " ").contains(match)
    }
    let exact = matching.filter { words($0.name) == tokens }
    // A vendor prefix is common. A separately installed developer edition
    // may share the same stem, but has an additional qualifier at the end.
    let suffix = matching.filter { Array(words($0.name).suffix(tokens.count)) == tokens }
    let finalists = !exact.isEmpty ? exact : (!suffix.isEmpty ? suffix : matching)
    guard finalists.count == 1, let winner = finalists.first else { throw Stop.browser }
    return winner
  }

  // This is a local Launch Services query. No web request is made.
  static let probe = URL(string: "https://example.org/")!
  static var installed: [BrowserTarget] {
    let workspace = NSWorkspace.shared
    let standard = FileManager.default.urls(
      for: .applicationDirectory, in: [.systemDomainMask, .localDomainMask, .userDomainMask])
    let systemDefault = workspace.urlForApplication(toOpen: probe)?.resolvingSymlinksInPath()
    let http = Set(
      workspace.urlsForApplications(toOpen: URL(string: "http://example.org/")!)
        .map { $0.resolvingSymlinksInPath() })
    let both = Set(
      workspace.urlsForApplications(toOpen: probe).filter { path in
        path.resolvingSymlinksInPath() == systemDefault
          || standard.contains(where: { directory in
            // Some system apps are reached through a link in Applications.
            path.path.hasPrefix(directory.path + "/")
              || directory.appendingPathComponent(path.lastPathComponent, isDirectory: true)
                .resolvingSymlinksInPath().path == path.resolvingSymlinksInPath().path
          })
      }
      .map { $0.resolvingSymlinksInPath() }
    ).intersection(http)
    return both.compactMap { candidate in
      guard candidate.isFileURL, candidate.pathExtension == "app",
        let bundle = Bundle(url: candidate), let id = bundle.bundleIdentifier,
        bundle.executableURL != nil
      else { return nil }
      return BrowserTarget(
        url: candidate, id: id,
        name: candidate.deletingPathExtension().lastPathComponent)
    }
  }
  /// Every app on this Mac that opens websites, wherever it is kept. Only for telling private windows
  /// apart, never for choosing one to open something in.
  @MainActor static var everyID: Set<String> {
    if let known, .now - known.at < .seconds(60) { return known.ids }
    let ids = Set(
      NSWorkspace.shared.urlsForApplications(toOpen: probe)
        .compactMap { Bundle(url: $0)?.bundleIdentifier?.lowercased() })
    known = (ids, .now)
    return ids
  }
  @MainActor private static var known: (ids: Set<String>, at: ContinuousClock.Instant)?

  static func resolve(_ requested: String?, request: String) throws -> BrowserTarget {
    try choose(
      requested, request: request, among: installed,
      defaultURL: NSWorkspace.shared.urlForApplication(toOpen: probe)?.resolvingSymlinksInPath())
  }
  func matches(_ app: NSRunningApplication) -> Bool {
    app.bundleIdentifier == id && app.bundleURL?.resolvingSymlinksInPath() == url
  }

  // A separate data directory is a Chromium feature. Never reuse a
  // signed-in profile if the chosen browser cannot isolate new work.
  var separateProfile: Bool {
    [
      "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser",
      "org.chromium.Chromium", "com.vivaldi.Vivaldi",
    ].contains(id)
  }
  @MainActor func open(
    _ destination: URL, newDraft: Bool,
    from original: NSRunningApplication
  ) async throws -> NSRunningApplication {
    try Task.checkCancellation()
    guard matches(original), destination.scheme == "https" else { throw Stop.focus }
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    let workspace = NSWorkspace.shared
    if !newDraft || !separateProfile {
      let app = try await workspace.open(
        [destination], withApplicationAt: url, configuration: config)
      guard matches(app), app.processIdentifier == original.processIdentifier else {
        throw Stop.focus
      }
      return app
    }
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("Saga-Draft-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    let previous = Set(workspace.runningApplications.map(\.processIdentifier))
    config.createsNewApplicationInstance = true
    config.arguments = [
      "--user-data-dir=" + folder.path, "--no-first-run",
      "--no-default-browser-check", "--force-renderer-accessibility",
      "--new-window", destination.absoluteString,
    ]
    try Task.checkCancellation()
    let fresh = try await workspace.openApplication(at: url, configuration: config)
    guard matches(fresh), !previous.contains(fresh.processIdentifier),
      fresh.processIdentifier != original.processIdentifier
    else { throw Stop.focus }
    return fresh
  }
}

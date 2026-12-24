import Darwin
import Foundation

enum MemoryError: Error { case unavailable, invalid, conflict }

struct MemoryFiles: Sendable {
  let root: URL
  var database: URL {
    RealData.opening(root)
    return root.appendingPathComponent("notes.sqlite")
  }
  var wiki: URL { root.appendingPathComponent("Wiki", isDirectory: true) }

  static let local = MemoryFiles(root: home(app: Bundle.main.bundleIdentifier != nil))
  /// A program without a bundle is a test or a tool. It gets a folder of its own, so it can never
  /// open the notes of whoever runs it.
  static func home(app: Bool) -> URL {
    let place =
      app
      ? URL.applicationSupportDirectory.appendingPathComponent("Saga", isDirectory: true)
      : scratch.appendingPathComponent("Saga-" + UUID().uuidString, isDirectory: true)
    return place.appendingPathComponent("Memory.noindex", isDirectory: true)
  }

  /// SQLite refuses a path with a link in it, and /var is one.
  private static var scratch: URL {
    guard let path = realpath(URL.temporaryDirectory.path, nil) else { return .temporaryDirectory }
    defer { free(path) }
    return URL(fileURLWithPath: String(cString: path), isDirectory: true)
  }

  private func checked(_ url: URL, directory: Bool, privateMode: Bool = true) throws {
    var info = stat()
    guard lstat(url.path, &info) == 0, info.st_uid == geteuid(),
      (info.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG),
      directory || info.st_nlink == 1, !privateMode || info.st_mode & 0o077 == 0
    else { throw MemoryError.unavailable }
  }

  private func directory(_ url: URL, privateMode: Bool = true) throws {
    RealData.opening(root)
    guard mkdir(url.path, 0o700) == 0 || errno == EEXIST else { throw MemoryError.unavailable }
    try checked(url, directory: true, privateMode: privateMode)
  }

  func prepare() throws {
    try directory(root.deletingLastPathComponent(), privateMode: false)
    try directory(root)
    try directory(wiki)
    let fd = open(database.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0o600)
    guard fd >= 0 else { throw MemoryError.unavailable }
    close(fd)
    try checked(database, directory: false)
    for suffix in ["-journal", "-wal", "-shm"] {
      let sidecar = URL(fileURLWithPath: database.path + suffix)
      var info = stat()
      if lstat(sidecar.path, &info) == 0 { try checked(sidecar, directory: false) }
    }
  }

  // The Markdown is a replaceable view, never a source of instructions.
  // Temporary files and final pages remain owner-only even under umask 022.
  private func write(_ body: String, _ name: String) throws {
    let output = wiki.appendingPathComponent(name)
    let temporary = wiki.appendingPathComponent(".\(UUID().uuidString).tmp")
    let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw MemoryError.unavailable }
    defer { unlink(temporary.path) }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    try file.write(contentsOf: Data(body.utf8))
    try file.close()
    guard rename(temporary.path, output.path) == 0 else { throw MemoryError.unavailable }
  }

  private func remove(_ name: String) throws {
    guard unlink(wiki.appendingPathComponent(name).path) == 0 || errno == ENOENT else {
      throw MemoryError.unavailable
    }
  }

  func render(
    _ changed: Set<Int64>, pages: [MemoryPage], links: [(Int64, String)]?, rebuild: Bool,
    history: [TaskRecord]? = nil, hasTasks: Bool = false
  )
    throws
  {
    try checked(root, directory: true)
    try directory(wiki)
    let current = Set(pages.map(\.id))
    if rebuild {
      for name in try FileManager.default.contentsOfDirectory(atPath: wiki.path) {
        if let match = name.wholeMatch(of: /note-([0-9]+)\.md/),
          let id = Int64(match.1), !current.contains(id)
        {
          try remove(name)
        }
        if name.wholeMatch(of: /\.[0-9A-F-]{36}\.tmp/) != nil { try remove(name) }
      }
    }
    for id in changed.subtracting(current) { try remove("note-\(id).md") }
    for page in pages {
      let fact = page.fact
      let filename = "note-\(page.id).md"
      var lines = [
        "# " + fact.topic, "", fact.value, "", "- " + fact.kind.title, "- " + page.basis.title,
      ]
      if let alias = fact.alias { lines.append("- Also called " + alias) }
      if page.basis == .repeated { lines.append("- \(page.count) verified choices") }
      let date = Date(timeIntervalSince1970: TimeInterval(page.updated))
      lines += [
        "- Updated " + String(date.ISO8601Format().prefix(10)), "", "[All memories](index.md)", "",
      ]
      try write(lines.joined(separator: "\n"), filename)
    }
    if let history {
      if history.isEmpty {
        try remove("tasks.md")
      } else {
        var lines = ["# Recent tasks", "", "[All memories](index.md)", ""]
        for task in history {
          let date = Date(timeIntervalSince1970: TimeInterval(task.updated))
          lines += [
            "## " + task.title, "", date.ISO8601Format(), "",
            task.verified ? "Verified on this Mac" : task.outcome.description, "",
          ]
          if task.reusable { lines += ["### Reusable method", ""] }
          if task.earlier > 0 { lines += ["\(task.earlier) earlier steps omitted.", ""] }
          for (index, step) in task.steps.enumerated() {
            lines.append("\(task.earlier + index + 1). " + step.label)
          }
          if task.steps.isEmpty { lines.append("No step verified.") }
          lines.append("")
        }
        try write(lines.joined(separator: "\n"), "tasks.md")
      }
    }
    guard let links else { return }
    guard !links.isEmpty || hasTasks else {
      try remove("index.md")
      return
    }
    var index = ["# Saga memory", "", "Managed by Saga. Make changes in Settings → Memory.", ""]
    if hasTasks { index += ["[Recent tasks and methods](tasks.md)", ""] }
    for (id, topic) in links { index.append("- [\(topic)](note-\(id).md)") }
    try write(index.joined(separator: "\n") + "\n", "index.md")
  }
}

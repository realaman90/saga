import CoreGraphics
import Foundation

#if !SAGA_TESTS
  #error("Build saga-tests with -D SAGA_TESTS, or a test could open the real notes and keys.")
#endif

/// The lock screen takes secret typing, and then Saga reads nothing. In the tests this is a switch, so
/// they give the same answer on a locked Mac. It stands in for the one of macOS in this program only.
nonisolated(unsafe) var secretTyping = false
func IsSecureEventInputEnabled() -> Bool { secretTyping }

/// macOS answers nothing about the desktop from behind the lock screen, so a few checks need an open
/// Mac. They say so when they are left out.
func leftOut(_ what: String) -> Bool {
  let session = CGSessionCopyCurrentDictionary() as? [String: Any]
  guard session?["CGSSessionScreenIsLocked"] as? Bool == true else { return false }
  print("LEFT OUT, because this Mac is locked: \(what).")
  return true
}

extension UserDefaults {
  /// Throwaway settings, kept in the folder of this run. With a name instead of a path they would
  /// leave a file in ~/Library/Preferences: removePersistentDomain empties it, but it stays.
  /// Tests start like somebody who turned the screen off, so a picture only goes where a test asks
  /// for it. `asNew` starts the way a new person does.
  static func forTest(asNew: Bool = false) -> UserDefaults {
    let defaults = UserDefaults(
      suiteName: NativeChecks.ownPlace().appendingPathComponent("settings").path)!
    if !asNew { defaults.set(false, forKey: "seesScreen") }
    return defaults
  }
}

extension Preferences {
  /// Settings for a test, with a memory of their own. The default one stops the run.
  static func forTest(
    defaults: UserDefaults, vault: CredentialStore, claudePlans: Bool = ClaudePlan.allowed
  ) -> Preferences {
    Preferences(
      defaults: defaults, vault: vault, memory: MemoryStore(files: NativeChecks.ownMemory()),
      claudePlans: claudePlans)
  }
}

extension NativeChecks {
  /// Holds the settings and memories of this run, which removes it when it ends.
  static let ownFolder: URL = {
    // SQLITE_OPEN_NOFOLLOW needs the actual folder, /private/var and not /var.
    let real = realpath(FileManager.default.temporaryDirectory.path, nil)!
    defer { free(real) }
    return URL(fileURLWithPath: String(cString: real), isDirectory: true)
      .appendingPathComponent("saga-own-" + UUID().uuidString, isDirectory: true)
  }()

  static func ownPlace() -> URL {
    let place = ownFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try! FileManager.default.createDirectory(
      at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return place
  }

  static func ownMemory() -> MemoryFiles {
    MemoryFiles(root: ownPlace().appendingPathComponent("Memory.noindex", isDirectory: true))
  }

  /// Throwaway settings are really saved, in the folder of this run and nowhere else.
  static func ownSettingsChecks() throws {
    let settings = UserDefaults.forTest()
    settings.set("Harborleaf", forKey: "sketchpad")
    try require(settings.synchronize())
    let saved = try FileManager.default.subpathsOfDirectory(atPath: ownFolder.path)
      .filter { $0.hasSuffix("/settings.plist") }
      .compactMap { NSDictionary(contentsOf: ownFolder.appendingPathComponent($0)) }
    try require(saved.contains { $0["sketchpad"] as? String == "Harborleaf" })
    try require(UserDefaults.forTest().object(forKey: "sketchpad") == nil)

    let tests = URL(fileURLWithPath: "Tests")
    let files = try FileManager.default.contentsOfDirectory(atPath: tests.path)
      .filter { $0.hasSuffix(".swift") }
    try require(files.count > 40 && files.contains("RealDataChecks.swift"))
    for name in files where name != "RealDataChecks.swift" {
      let code = try String(contentsOf: tests.appendingPathComponent(name), encoding: .utf8)
      if code.contains(/suiteName\s*:|UserDefaults\s*\(/) {
        fatalError("\(name) must make its settings with UserDefaults.forTest(), or they leave a file")
      }
    }
    print("Throwaway settings stay in the folder of the run.")
  }

  /// Both stores must stop the run when a test gives them no folder, and so must the folder the app
  /// uses. The child that tries it has a made-up home folder, so there is nothing real to open even
  /// when the guard is broken.
  static func realDataChecks() throws {
    let home = try memoryFiles().root.deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: home) }
    try FileManager.default.createDirectory(
      at: home.appendingPathComponent("Library/Application Support"),
      withIntermediateDirectories: true)
    for store in ["notes", "windows", "app"] {
      let child = Process()
      let said = Pipe()
      child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
      child.arguments = ["--open-real", store]
      child.environment = ProcessInfo.processInfo.environment.merging(
        ["CFFIXED_USER_HOME": home.path]) { $1 }
      child.standardError = said
      try child.run()
      let words = String(decoding: said.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      child.waitUntilExit()
      try require(child.terminationStatus == RealData.stopped)
      try require(words.contains("STOPPED: a test was about to open a memory that isn’t its own"))
    }
    try require(
      !FileManager.default.fileExists(
        atPath: home.appendingPathComponent("Library/Application Support/Saga").path))
    print("A memory that isn’t the test’s own stops the run.")
  }

  static func openReal(_ store: String) async throws {
    let app = MemoryFiles.home(app: true)
    try require(app.path.contains("/saga-memory-fixture-"))
    if store == "notes" { _ = try await MemoryStore().snapshot() }
    if store == "windows" { _ = try await ContextStore().hasData() }
    if store == "app" { _ = try await MemoryStore(files: MemoryFiles(root: app)).snapshot() }
  }
}

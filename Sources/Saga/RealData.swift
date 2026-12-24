import Foundation

/// What the person really keeps on this Mac. Only `saga-tests` is built with SAGA_TESTS: it stops
/// here before it opens any of it, or the empty folder that stands in for it when a test forgets
/// its own memory. In the app these calls are empty and compile to nothing.
enum RealData {
  @inline(__always) static func opening(_ folder: URL) {
    #if SAGA_TESTS
      let path = folder.resolvingSymlinksInPath().path
      for root in [MemoryFiles.home(app: true), MemoryFiles.local.root] {
        let saga = root.deletingLastPathComponent().resolvingSymlinksInPath().path
        if path == saga || path.hasPrefix(saga + "/") { stop("a memory that isn’t its own, \(saga)") }
      }
    #endif
  }

  @inline(__always) static func openingKeys() {
    #if SAGA_TESTS
      stop("the real keys in the keychain")
    #endif
  }

  #if SAGA_TESTS
    static let stopped: Int32 = 70

    private static func stop(_ what: String) -> Never {
      let words = """

        STOPPED: a test was about to open \(what).
        It is the check that comes after the last line above. Make its settings with
        Preferences.forTest(defaults:vault:), or give it memory: MemoryStore(files: memoryFiles()).

        """
      fflush(stdout)
      FileHandle.standardError.write(Data(words.utf8))
      _exit(stopped)
    }
  #endif
}

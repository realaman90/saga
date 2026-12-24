import AppKit

@main struct Runner {
  static func main() {
    // Read-only preflight for the actual app bundle. No permission prompts,
    // captures, app windows, saved preferences, or provider initialization.
    if CommandLine.arguments.dropFirst().elementsEqual(["--check-access"]) {
      let access = MacAccess.current
      print(
        "accessibility=\(access.control) screenRecording=\(access.screen) input=\(CGPreflightPostEventAccess())"
      )
      return
    }
    ReaderProbe.handleStartup()
    let app = NSApplication.shared
    let writer = Writer()
    app.setActivationPolicy(.regular)
    app.delegate = writer
    withExtendedLifetime(writer) { app.run() }
  }
}

import AppKit

extension NativeChecks {
  /// Notes stop the moment they are switched off, and a newly skipped app is skipped at once.
  @MainActor static func settingChecks() throws {
    let defaults = UserDefaults.forTest()
    let prefs = Preferences.forTest(defaults: defaults, vault: TestVault())
    let writer = Writer()
    writer.bindPreferences(prefs, observeSystem: false)
    try require(!writer.contextObserver.isEnabled)

    prefs.setPassiveContextOptIn(true)
    try require(writer.contextObserver.isEnabled)
    prefs.setPassiveContextOptIn(false)
    try require(!writer.contextObserver.isEnabled)

    let app = "com.example.diary"
    prefs.setCustomExcludedBundleIDs([app])
    try require(writer.contextObserver.excludedBundleIDs.contains(app))
    try require(!writer.contextObserver.isEnabled)
    prefs.setPassiveContextOptIn(true)
    try require(writer.contextObserver.excludedBundleIDs.contains(app))
    prefs.setCustomExcludedBundleIDs([])
    try require(!writer.contextObserver.excludedBundleIDs.contains(app))
    try require(writer.contextObserver.isEnabled)
    prefs.setPassiveContextOptIn(false)
    print("Notes and skipped apps follow their switches at once.")
  }
}

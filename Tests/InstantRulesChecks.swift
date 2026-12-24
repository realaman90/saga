import CoreGraphics
import Foundation

extension NativeChecks {
  static func instantRulesChecks() throws {
    // 1. All 19 unambiguous single-step shortcuts + polite wrappers
    let shortcutCases: [(String, InstantShortcut)] = [
      ("scroll down", .scrollDown),
      ("Scroll Up.", .scrollUp),
      ("scroll left", .scrollLeft),
      ("scroll right", .scrollRight),
      ("page down", .pageDown),
      ("page up", .pageUp),
      ("undo", .undo),
      ("please undo", .undo),
      ("Hey Saga redo!", .redo),
      ("copy", .copy),
      ("paste", .paste),
      ("select all", .selectAll),
      ("save", .save),
      ("find", .find),
      ("new tab", .newTab),
      ("close tab", .closeTab),
      ("reload", .reload),
      ("refresh page", .reload),
      ("zoom in", .zoomIn),
      ("zoom out", .zoomOut),
      ("reset zoom", .resetZoom),
    ]
    for (phrase, expected) in shortcutCases {
      let matched = InstantRules.match(request: phrase)
      try require(matched == .shortcut(expected))
    }

    // Verify shortcut metadata completeness
    try require(InstantShortcut.undo.chord == "command+z")
    try require(InstantShortcut.redo.chord == "command+shift+z")
    try require(InstantShortcut.scrollDown.chord == nil)
    try require(InstantShortcut.scrollDown.scrollDirection == .down)
    try require(InstantShortcut.pageDown.isPageScroll && InstantShortcut.pageDown.nonPrintingKeyCode == 121)
    try require(InstantShortcut.pageUp.isPageScroll && InstantShortcut.pageUp.nonPrintingKeyCode == 116)
    try require(InstantShortcut.resetZoom.chord == "command+0")

    // 2. Exact app open / switch — running vs installed, ambiguity & protected app rejection
    let running = ["Safari", "Notes", "Visual Studio Code"]
    let installed = [
      "Safari", "Notes", "Calendar", "Keychain Access", "1Password", "Passwords",
      "System Settings", "Slack", "Slack",
    ]
    try require(
      InstantRules.match(request: "open safari", runningApps: running, installedApps: installed)
        == .openApp(name: "Safari", isRunning: true))
    try require(
      InstantRules.match(request: "switch to Notes", runningApps: running, installedApps: installed)
        == .openApp(name: "Notes", isRunning: true))
    try require(
      InstantRules.match(
        request: "Open Visual Studio Code app", runningApps: running, installedApps: installed)
        == .openApp(name: "Visual Studio Code", isRunning: true))
    try require(
      InstantRules.match(request: "open Calendar", runningApps: running, installedApps: installed)
        == .openApp(name: "Calendar", isRunning: false))
    // Prefix or partial name must NOT match
    try require(
      InstantRules.match(request: "open Saf", runningApps: running, installedApps: installed) == nil)
    // Ambiguous duplicate app entries must return nil
    try require(
      InstantRules.match(request: "open Slack", runningApps: running, installedApps: installed)
        == nil)
    // Protected security / password apps must NEVER fast-open
    for protectedApp in [
      "open Keychain Access", "open 1Password", "switch to Passwords", "open System Settings",
    ] {
      try require(
        InstantRules.match(request: protectedApp, runningApps: running, installedApps: installed)
          == nil)
    }

    // 3. Exact unique visible non-risky AX button clicks
    let exportBtn = InstantControl(
      id: "btn-1", label: "Export", role: "button", box: CGRect(x: 800, y: 80, width: 88, height: 30))
    let prefsBtn = InstantControl(
      id: "btn-2", label: "Preferences", role: "button",
      box: CGRect(x: 900, y: 80, width: 110, height: 30))
    let dupA = InstantControl(id: "btn-3", label: "Details", role: "button")
    let dupB = InstantControl(id: "btn-4", label: "Details", role: "button")
    let riskyButtons: [InstantControl] = [
      InstantControl(id: "r1", label: "Delete"),
      InstantControl(id: "r2", label: "Send"),
      InstantControl(id: "r3", label: "Pay"),
      InstantControl(id: "r4", label: "Submit"),
      InstantControl(id: "r5", label: "Buy"),
      InstantControl(id: "r6", label: "Confirm"),
      InstantControl(id: "r7", label: "Confirm Order"),
      InstantControl(id: "r8", label: "Sign Out"),
      InstantControl(id: "r9", label: "Clear Canvas"),
      InstantControl(id: "r10", label: "Reset"),
      InstantControl(id: "r11", label: "Quit"),
      InstantControl(id: "r12", label: "Grant Access"),
      InstantControl(id: "r13", label: "Password"),
    ]
    let controls = [exportBtn, prefsBtn, dupA, dupB] + riskyButtons

    try require(
      InstantRules.match(request: "click Export", visibleControls: controls)
        == .clickControl(exportBtn))
    try require(
      InstantRules.match(request: "press the Preferences button", visibleControls: controls)
        == .clickControl(prefsBtn))
    // Ambiguous duplicate visible controls must return nil
    try require(InstantRules.match(request: "click Details", visibleControls: controls) == nil)
    // Non-existent label must return nil
    try require(InstantRules.match(request: "click Missing", visibleControls: controls) == nil)
    // Every single risky button must be strictly rejected
    for risky in riskyButtons {
      try require(InstantRules.isRiskyControl(risky.label))
      try require(
        InstantRules.match(request: "click \(risky.label)", visibleControls: controls) == nil)
      try require(
        InstantRules.match(request: "press \(risky.label)", visibleControls: controls) == nil)
    }

    // 4. Multi-step, question, negation, quoted, complex, and sensitive utterances MUST return nil
    let rejected = [
      "scroll down and copy",
      "open Safari then copy",
      "scroll down, undo",
      "copy; paste",
      "save after zoom out",
      "undo twice",
      "what is undo?",
      "why zoom out",
      "how do I copy",
      "who is talking",
      "where is Export",
      "explain this diagram",
      "summarize this document",
      "undo?",
      "don't close tab",
      "do not save",
      "never delete",
      "save this diagram as a png",
      "zoom out of this screenshot",
      "find quarterly report",
      "click \"Export\"",
      "open Safari\nundo",
      "click sk-proj1234567890abcdef",
    ]
    for phrase in rejected {
      try require(
        InstantRules.match(
          request: phrase, runningApps: running, installedApps: installed,
          visibleControls: controls) == nil)
    }

    // 5. Sub-millisecond performance sanity check
    // The best of a few rounds, so another busy program doesn't count against it. A Mac that saves
    // power runs at about half its speed.
    let limit: Duration =
      ProcessInfo.processInfo.isLowPowerModeEnabled ? .milliseconds(150) : .milliseconds(50)
    var best = Duration.seconds(1)
    for _ in 0..<8 where best >= limit {
      let t0 = ContinuousClock.now
      for _ in 0..<100 {
        _ = InstantRules.match(
          request: "click Export", runningApps: running, installedApps: installed,
          visibleControls: controls)
      }
      best = min(best, t0.duration(to: .now))
    }
    precondition(best < limit, "100 quick rules took \(best)")

    print("InstantRules deterministic fast-path and safety checks passed.")
  }
}

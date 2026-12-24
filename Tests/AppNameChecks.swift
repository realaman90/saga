import AppKit

extension NativeChecks {
  @MainActor static func applicationNames() async throws {
    precondition(FocusReceipt.requiresReopen([]))
    precondition(FocusReceipt.requiresReopen([true]))
    for states: [Bool?]? in [nil, [false], [nil], [true, false], [true, true]] {
      precondition(!FocusReceipt.requiresReopen(states))
    }
    let split = try requireAppRequest("Hey Saga, open X Code please.")
    precondition(split.heard == "x code" && split.opening)
    let known = split.fact(running: ["Code", "Other"], installed: ["Xcode", "Reader"])!
    precondition(known["name"] as? String == "Xcode" && known["running"] as? Bool == false)
    precondition(split.fact(running: ["Code"], installed: []) == nil)
    precondition(split.fact(running: [], installed: ["X Code", "Xcode"]) == nil)
    let full = try requireAppRequest("Could you minimize the Claude app for me?")
    precondition(full.heard == "claude" && !full.opening)
    precondition(full.fact(running: ["Claude"], installed: [])?["name"] as? String == "Claude")
    let heard = try requireAppRequest("Um, minimize the cloud app.")
    precondition(heard.heard == "cloud" && !heard.opening)
    precondition(
      heard.correction(running: ["Claude", "Notes"], installed: []) == "Minimize Claude")
    precondition(heard.correction(running: [], installed: ["Claude"]) == nil)
    precondition(heard.correction(running: ["Claude", "Cloud"], installed: []) == nil)
    precondition(heard.correction(running: ["Claude", "Clout"], installed: []) == nil)
    let other = try requireAppRequest("I want you to open the Meadow app")
    precondition(other.correction(running: ["Studio"], installed: ["Meadows"]) == "Open Meadows")
    precondition(other.correction(running: [], installed: ["Meadows", "Meadow"]) == nil)
    precondition(other.correction(running: ["North Meadow"], installed: []) == "Open North Meadow")
    precondition(other.correction(running: ["North Meadow", "East Meadow"], installed: []) == nil)
    for text in [
      "Open a website", "Never open Meadow", "Minimize all windows", "Open Ｍeadow",
      "Open Meadow or Studio", "Open Meadow and Notes", "Open Meadow in a browser",
      "Minimize it", "Open Passwords", "Open this tab", "I want to know how to open a file",
    ] {
      precondition(AppRequest(text) == nil, "Invalid app hint for \(text)")
    }
    precondition(WindowAction.minimize.permits(request: "Minimize Blue Bird", target: "BlueBird"))
    precondition(!WindowAction.minimize.permits(request: "Minimize cloud", target: "Claude"))

    for (request, app) in [
      ("Put Claude back", "Claude"), ("Please bring the Blue Bird app back.", "BlueBird"),
      ("Could you put the Canvas window back for me?", "Canvas"), ("Get Studio back", "Studio"),
      ("Bring back Studio", "Studio"), ("Put back the Studio app", "Studio"),
      ("Can you put Studio back into full screen?", "Studio"),
      ("Put Studio back in windowed mode", "Studio"), ("Put Studio back in full-screen mode.", "Studio"),
    ] {
      let intent = try requireAppRequest(request)
      precondition(!intent.opening && AppRequest.key(intent.heard) == AppRequest.key(app), request)
      precondition(intent.fact(running: [app], installed: [])?["name"] as? String == app)
      precondition(intent.fact(running: [], installed: [app]) == nil)
      precondition(WindowAction.restore.permits(request: request, target: app))
      precondition(!WindowAction.restore.permits(request: request, target: "Unrelated"))
    }
    for request in ["Put it back", "Bring that window back", "Put it back in full screen"] {
      precondition(AppRequest(request) == nil)
      precondition(WindowAction.restore.permits(request: request, target: ""))
    }
    for request in [
      "Do not put Studio back", "Put both windows back", "Bring Studio and Notes back",
      "Put Studio back in the trash", "How do I put Studio back?", "Put Studio back in a tab",
    ] {
      precondition(AppRequest(request) == nil, request)
    }
    let misheard = try requireAppRequest("Put Cloud back")
    precondition(misheard.correction(running: ["Claude"], installed: []) == "Restore Claude")

    // macOS resolves /private/tmp to /tmp. Canonicalize only the fixture
    // parent so the actual bundle and the symlink test remain distinct.
    let root = self.root.resolvingSymlinksInPath().appendingPathComponent("apps-" + UUID().uuidString)
    let sample = root.appendingPathComponent("BlueBird.app")
    let contents = sample.appendingPathComponent("Contents")
    try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let id = "test.saga.bluebird"
    try (["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"] as NSDictionary)
      .write(to: contents.appendingPathComponent("Info.plist"))
    let installed = try InstalledApplication.matching("Blue Bird", in: [sample])
    precondition(installed?.name == "BlueBird" && installed?.id == id)
    try require(try InstalledApplication.matching("Bird", in: [sample]) == nil)
    do {
      _ = try InstalledApplication.matching("BlueBird", in: [sample, sample])
      preconditionFailure("Accepted two matching installed apps")
    } catch Stop.appAmbiguous {}
    let link = root.appendingPathComponent("Alias.app")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: sample)
    do {
      _ = try InstalledApplication.matching("Alias", in: [link])
      preconditionFailure("Accepted a symlink")
    } catch Stop.appUnavailable {}

    for (text, name) in [
      ("Open Xcalidraw. I want to draw something.", "excalidraw"),
      ("Open X cali draw", "excalidraw"), ("Open Maginary", "imaginary"),
      ("Open Paper Cloud", "papercloud"),
    ] {
      let site = try SiteLookup(name: name, request: text)
      precondition(site.homepage(URL(string: "https://\(name).com/")!) == name + ".com")
      precondition(site.homepage(URL(string: "https://\(name).com.invalid/")!) == nil)
      precondition(site.homepage(URL(string: "https://\(name).com/editor")!) == nil)
    }
    for (text, name) in [
      ("Open unrelated", "excalidraw"), ("Open Thing", "athing"),
      ("Open Paper Cloud", "cloud"), ("Open Xcode draw", "xcode"),
      ("Open Papercloud", "paper"), ("Open private email user@example.com", "example"),
    ] {
      do {
        _ = try SiteLookup(name: name, request: text)
        preconditionFailure("Accepted an unbound discovery name")
      } catch Stop.unsupported {}
    }

    precondition(SiteLookup.status(count: 0, opened: false) == "waiting")
    precondition(SiteLookup.status(count: 1, opened: false) == "ready")
    precondition(SiteLookup.status(count: 2, opened: false) == "ambiguous")
    precondition(SiteLookup.status(count: 0, opened: true) == "opened")
    let panel = ReplyPanel()
    var taps = 0
    panel.offer(title: "Review request") { taps += 1 }
    panel.layout(
      "Review a correction", surface: .notice,
      visible: CGRect(x: 0, y: 0, width: 950, height: 750),
      map: nil, hud: .zero, avoid: [], previous: nil, solid: true)
    precondition(taps == 0 && !panel.sampled && !panel.pane.isVisible)
    precondition(panel.accessButton?.title == "Review request")
    panel.accessButton?.performClick(nil)
    panel.accessButton?.performClick(nil)
    precondition(taps == 1)

    let vault = TestVault()
    let defaults = UserDefaults.forTest()
    let settings = Preferences.forTest(defaults: defaults, vault: vault)
    try settings.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try settings.use(.openAI, model: "gpt-6.2-sol")
    for (reply, stop): (String, Stop?) in [
      (#"{"op":"focus","target":"Xcode"}"#, nil),
      (#"{"op":"focus","target":"X Code"}"#, nil),
      (#"{"op":"focus","target":"Code"}"#, .appTarget),
      (#"{"op":"search","target":"xcode","other":"site"}"#, .appRoute),
      (#"{"op":"observe"}"#, .appRoute),
    ] {
      let net = FixtureTransport()
      net.replies = [message(reply)]
      let brain = try Brain(preferences: settings, transport: net, bundle: policy)
      let event = try await brain.ask([
        "mode": "live", "text": "Open X Code", "input": "voice",
        "sharing": "map", "macApp": known, "quick": false,
      ])
      if let stop {
        precondition(event["type"] == "result" && Stop.policy(event["status"]) == stop)
        brain.close()
        precondition(settings.latest?.failure == stop)
      } else {
        precondition(event["op"] == "focus" && event["target"] == "Xcode")
        precondition(event["deferScreen"] == "true")
        let finished = try await brain.ask([
          "turn": 1, "result": "opened", "foreground": "Xcode", "controls": [String](),
        ])
        precondition(finished["type"] == "complete")
        brain.close()
      }
      precondition(net.calls.count == 1 && settings.latest?.frames == 0)
      let body = try wire(net.calls[0])
      let inputs = body["input"] as! [Payload]
      let parts = inputs[0]["content"] as! [Payload]
      let payload = parts[0]["text"] as! String
      precondition(payload.contains("Xcode") && !payload.contains("Reader"))
      precondition(!payload.contains("Other") && !payload.contains("Claude"))
    }
    print(
      "Spoken names, exact installed apps, local corrections, policy routing and public discovery passed."
    )
  }

  private static func requireAppRequest(_ text: String) throws -> AppRequest {
    guard let request = AppRequest(text) else { throw Stop.appTarget }
    return request
  }
}

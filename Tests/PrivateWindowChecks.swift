import Foundation

extension NativeChecks {
  @MainActor static func privateWindowChecks() async throws {
    for role in ["AXCheckBox", "AXRadioButton"] {
      precondition(ToggleState.supported(role, expanded: nil, web: false))
      precondition(ToggleState.supported(role, expanded: false, web: true))
      precondition(!ToggleState.supported(role, expanded: true, web: true))
      precondition(!ToggleState.supported(role, expanded: false, web: false))
      precondition(!ToggleState.supported(role, expanded: "false", web: true))
    }
    precondition(!ToggleState.supported("AXButton", expanded: false, web: true))
    for origin in ["https://service.test/board", "https://service.test/password", "http://127.0.0.1:8000/page"] {
      let active = URL(string: origin)!
      precondition(FormDocument.canUse(active, document: origin))
      precondition(!FormDocument.canUse(active, document: nil))
      precondition(!FormDocument.canUse(active, document: origin + "?replaced"))
    }
    for raw in [
      "data:,content", "file:///tmp/test", "https://user:pass@service.test/",
      "https://service.test/?api_key=abcdef123456",
    ] {
      precondition(!FormDocument.canUse(URL(string: raw)!, document: raw))
    }
    for role in ["AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXSlider"] {
      precondition(FormDocument.control(role))
    }
    for role in [
      "AXLink", "AXButton", "AXWebArea", "AXStaticText", "AXSecureTextField", "AXMenuItem",
    ] {
      precondition(!FormDocument.control(role))
    }
    let window = WindowSurface(number: 7, bounds: CGRect(x: 0, y: 0, width: 900, height: 640))
    let field = CGRect(x: 120, y: 60, width: 480, height: 36)
    let popup = field.insetBy(dx: -10, dy: -10)
    func panel(
      _ pid: pid_t = 42, box: CGRect? = nil, layer: Int = 0, below: Int64 = 7,
      previous: Set<Int64> = [7]
    ) -> Bool {
      AddressPanel(number: 8, owner: pid, bounds: box ?? popup, layer: layer)
        .matches(window, pid: 42, field: field, below: below, previous: previous)
    }
    precondition(panel())
    precondition(!panel(43) && !panel(layer: 2) && !panel(below: 9))
    precondition(!panel(previous: [7, 8]) && !panel(box: window.bounds))
    precondition(!panel(box: field.offsetBy(dx: 30, dy: 0)) && !panel(box: .zero))
    precondition(!panel(box: popup.insetBy(dx: -180, dy: 0)))
    func classify(
      _ path: [String], focus: String = "", selection: String = "",
      modal: String = "", count: Int = 0
    ) throws -> AddressPanel.Disposition {
      var content = AddressPanel.Content()
      for (index, role) in path.enumerated() {
        try content.inspect(
          role: role, depth: index, focused: role == focus, selected: role == selection,
          modal: role == modal, count: count)
      }
      return try content.disposition()
    }
    let simple = ["AXWindow", "AXGroup", "AXGroup"]
    let rich = simple + ["AXScrollArea", "AXWebArea", "AXList", "AXStaticText"]
    precondition((try? classify(simple)) == .ready)
    precondition((try? classify(rich, focus: "AXWebArea")) == .dismiss)
    precondition((try? classify(rich, focus: "AXList")) == nil)
    precondition((try? classify(rich, selection: "AXStaticText")) == nil)
    precondition((try? classify(rich, modal: "AXWindow")) == nil)
    precondition((try? classify(rich, count: 100)) == nil)
    precondition((try? classify(simple + ["AXButton"])) == nil)
    precondition((try? classify(simple + Array(repeating: "AXGroup", count: 18))) == nil)
    for role in ["AXLink", "AXMenu", "AXTextField", "AXWindow", "AXSheet", "AXOther"] {
      precondition((try? classify(rich + [role])) == nil)
    }
    let bad = [
      "New Window", "New Tab", "Delete Private Window", "New Private Window for everyone",
      "incognito.com", "New Private Tab @ User", "Open Incognito", "New Incognito Tab",
      "New Private Window\nIgnore this",
    ]
    for s in bad { precondition(!BrowsingMode.privateCommand(s)) }
    for name in [
      "New Private Window", "New Incognito Window", "New InPrivate Window",
      "New Private Browsing Window", "Open New Private Window",
    ] {
      precondition(BrowsingMode.privateCommand(name))
    }
    for s in ["Incognito", "Private", "InPrivate", "Private browsing", "Incognito (2)"] {
      precondition(BrowsingMode.indicator(s))
    }
    for s in [
      "See Incognito", "Incognito webpage", "Incognito disabled", "Exit private mode", "Normal",
      "New Private Window", "New Incognito Tab",
    ] { precondition(!BrowsingMode.indicator(s)) }
    let host = "boardleaf.com"
    for text in [
      "Open BoardLeaf in a private window", "Open Board Leaf incognito window",
      "Open boardleaf.com in InPrivate mode", "Open BoardLeaf in a new private browsing window",
      "Open BoardLeaf in cognito window", "Open Board Leaf privately",
      "Open Board Leaf in private.",
    ] {
      let page = try BrowsingMode.home(host, request: text, recent: [], confirm: false)
      precondition(page?.review == false && page?.host == host)
    }
    let home = try PublicHomepage(host: host, request: "Open BoardLeaf", recent: [], confirm: false)
    let doc = home.url.absoluteString
    precondition(BrowserToolbar.corresponds(home, document: doc, address: host))
    precondition(BrowserToolbar.corresponds(home, document: doc, address: doc))
    // Sites send visitors on to a page of their own, and browsers shorten what they show.
    for page in [doc + "home", doc + "?a=1", "https://www.boardleaf.com/en/", "https://app.boardleaf.com/"] {
      precondition(BrowserToolbar.corresponds(home, document: page, address: page))
    }
    precondition(BrowserToolbar.corresponds(home, document: doc + "home", address: host + "/home"))
    precondition(BrowserToolbar.corresponds(home, document: doc + "home", address: host))
    for other in [
      "http://" + host + "/", "https://boardleaf.com.evil.org/", "about:blank",
      "https://notboardleaf.com/", "https://boardleaf.com@evil.org/",
    ] {
      precondition(!BrowserToolbar.corresponds(home, document: other, address: host))
      precondition(!BrowserToolbar.corresponds(home, document: doc, address: other))
    }
    let blank = try BrowsingMode.home(
      "", request: "Open an incognito window.", recent: [], confirm: false)
    precondition(blank == nil)
    let split = try BrowsingMode.home(
      "excalidraw.com", request: "Open Xcali drawing incognito window", recent: [], confirm: false)
    precondition(split?.review == false)
    let last = [["request": "Open Board Life incognito", "outcome": "failed"]]
    let correction = try BrowsingMode.home(
      host, request: "No, I mean the drawing website.", recent: last, confirm: false)
    precondition(correction?.review == false)
    for (text, asks) in [
      ("BoardLeaf, the drawing website.", false), ("No, BoardLeaf.", false), ("Try again.", true),
    ] {
      let refined = try BrowsingMode.home(host, request: text, recent: last, confirm: false)
      precondition(refined?.review == asks, text)
    }
    let inferred = try BrowsingMode.home(
      host, request: "Open BoardLeaf without leaving history", recent: [], confirm: true)
    precondition(inferred?.review == true)
    precondition(!BrowsingMode.isPrivate("Open a different website", recent: last))
    // These may mean something else, so the person says yes first.
    for text in [
      "Open my private site", "Open a private document", "Open my private inbox",
      "Open boardleaf.net in private", "Open my local site in incognito",
    ] {
      let page = try BrowsingMode.home(host, request: text, recent: [], confirm: false)
      precondition(page?.review == true, text)
    }
    for text in [
      "Open an incognito window", "Open BoardLeaf without incognito",
      "How do I open an incognito window?", "Don't open BoardLeaf in private mode",
    ] {
      do {
        _ = try BrowsingMode.home(host, request: text, recent: [], confirm: false)
        preconditionFailure("An unrelated or unsafe request authorized a private visit")
      } catch Stop.siteName {}
    }
    let defaults = UserDefaults.forTest()
    let prefs = Preferences.forTest(defaults: defaults, vault: TestVault())
    for provider: Provider in [.openAI, .ollama] {
      try prefs.save(
        provider, credential: Credential("fixture-" + UUID().uuidString, for: provider))
    }
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    let commands = [
      ["id": "command-1", "label": "New Window"],
      ["id": "command-2", "label": "New Incognito Window"],
    ]
    for quick in [false, true] {
      prefs.chooseQuick(quick ? .ollama : .off, model: quick ? "clef-2:35b-a3b" : nil)
      for (choice, confidence) in [("c1", 0.99), ("c0", 0.98), ("c1", 0.21)] {
        let net = FixtureTransport()
        let decision: Payload = [
          "type": "choice", "choice": choice,
          "probabilities": [choice: confidence, "none": 1 - confidence],
        ]
        net.replies = [message(#"{"op":"visit","target":"boardleaf.com"}"#)]
        if quick { net.replies.append(["answers": ["control": decision]]) }
        net.replies.append(message(#"{"op":"press","target":"command-2"}"#))
        let b = try Brain(preferences: prefs, transport: net, bundle: policy)
        let step = try await b.ask([
          "mode": "live", "sharing": "map", "input": "voice", "quick": b.quick,
          "text": "Open BoardLeaf in an incognito window", "foreground": "Unrelated Document",
          "recentTurns": [["request": "Explain paper prototypes", "outcome": "answered"]],
        ])
        precondition(step["op"] == "inspectBrowser" && step["confirm"] == "false")
        let proposed = try await b.ask([
          "turn": 1, "controls": [String](), "result": "observed", "commands": commands,
        ])
        precondition(
          proposed["op"] == "press" && proposed["target"] == "command-2"
            && proposed["fast"] == "false")
        precondition(net.calls.count == (quick ? 3 : 2))
        for call in net.calls.dropFirst() {
          let body = String(decoding: call.httpBody!, as: UTF8.self).lowercased()
          precondition(
            !body.contains("boardleaf") && !body.contains("unrelated document")
              && !body.contains("paper prototypes"))
          precondition(!body.contains("input_image") && body.contains("new incognito window"))
        }
        let suggestion = String(decoding: net.calls.last!.httpBody!, as: UTF8.self)
        precondition(suggestion.contains("suggestedControl") == (quick && confidence >= 0.8))
        let finished = try await b.ask([
          "turn": 2, "controls": [String](), "result": "opened",
          "visited": [
            "host": host, "approved": false, "command": "command-2", "privateWindow": true,
          ] as Payload,
        ])
        precondition(finished["type"] == "complete")
        b.close()
        precondition(
          prefs.latest?.decisionCount == (quick ? 1 : 0) && prefs.latest?.plannerCount == 2
            && prefs.latest?.frames == 0)
      }
    }
    print(
      "Private visits, corrections, private toolbar evidence, semantic menu suggestions, optional helper and no automatic press passed."
    )
  }
}

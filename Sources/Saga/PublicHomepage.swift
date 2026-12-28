import AppKit
import ApplicationServices

// One public website. The model can name a host, never supply a scheme,
// credentials, path, port, fragment, query string or arbitrary URL.
struct PublicHomepage {
  let host: String
  let url: URL
  let review: Bool
  /// Where the site itself sent the browser, such as x.com for twitter.com.
  var sentTo: String?
  /// It went on to a site in a private window or a skipped browser. The name stays on this Mac.
  var keepsQuiet = false

  private static let visitNegative =
    /\b(?:no need|never|not|don['’]?t|avoid|except|unless|instead of|how (?:to|can i|do i)|tell me|what did|did i|did you|why|explain|private|internal|local|account|inbox|password|send|post|delete|pay|buy|download|install|execute|terminal|permissions?)\b|["“”@:\/\\]/
  private static let editorNegative =
    /\b(?:no need to open|never open|(?:do not|don['’]?t|avoid) (?:open|opening|go|going|visit|visiting|use|using)|how (?:to|can i|do i) (?:open|use|draw)|what did|did i|did you|terminal)\b|(?:file|javascript|data):\S/

  // "chess.com", "bbc.co.uk", or a longer name such as "en.wikipedia.org".
  private static let home =
    /(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)\.(?:(?:co|com|org|net|ac|gov|edu)\.[a-z]{2}|[a-z]{2,24})/
  private static let longer = /(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){1,4}[a-z]{2,24}/
  private static let hidden =
    /(?:^(?:www|local|localhost)\.|--|\.(?:localhost|local|test|invalid|example|internal|lan|arpa|home|onion)$)/

  /// A link is the name of its site. What follows ? or # can hold a key to an account.
  static func plainLinks(_ text: String) -> String {
    text.replacing(
      /(?:https?:\/\/)?(?:www\.)?((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,24})(?:\/[^\s"“”‘’<>()]*)?(?:[?#][^\s"“”‘’<>()]*)?/
        .ignoresCase()
    ) { String($0.output.1) }
  }

  /// An address without what can hold a key to an account. The engine does the same.
  static func withoutKeys(_ text: String) -> String { Sharing.withoutKeys(text) }
  static func plainPath(_ path: String) -> String {
    var kept = ""
    for part in path.split(separator: "/", omittingEmptySubsequences: false).dropFirst() {
      if looksLikeKey(part) { break }
      kept += "/" + part
      if opens(String(part)) { break }
    }
    return String(Sharing.withoutEnd(kept[...], "/.,!"))
  }
  private static let opensAccount =
    /(?:(?:password-?)?reset(?:-?password)?|verify|verification|confirm|confirmation|invite|invitation|magic(?:-?link)?|token|activate|activation|unsubscribe|log-?in|sign-?in|auth|oauth2?|callback|recover|recovery|unlock)/
  static func opens(_ part: String) -> Bool { part.lowercased().wholeMatch(of: opensAccount) != nil }
  static func looksLikeKey(_ part: Substring) -> Bool {
    let bytes = Array(part.utf8)
    let letter = { (byte: UInt8) in 97...122 ~= byte | 32 }, digit = { (byte: UInt8) in 48...57 ~= byte }
    let changes = zip(bytes, bytes.dropFirst()).count { digit($0) && letter($1) || letter($0) && digit($1) }
    return part.utf16.count >= 16 && changes >= 4
  }

  /// Both are pages of one site: "play.chess.com" and "chess.com".
  static func sameSite(_ one: String, _ other: String) -> Bool {
    let (one, other) = (bare(one), bare(other))
    return one == other || one.hasSuffix("." + other) || other.hasSuffix("." + one)
  }

  static func bare(_ host: String) -> String {
    let host = host.lowercased()
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }

  /// A public site name as an address shows it, without "www.".
  static func publicHost(_ raw: String) -> String? {
    let host = bare(raw)
    guard host.utf16.count <= 100, host.wholeMatch(of: longer) != nil,
      host.firstMatch(of: hidden) == nil, !Sharing.sensitive(host)
    else { return nil }
    return host
  }

  private static func words(_ text: Substring) -> String {
    normalized(String(text)).replacing(/(\w)\.(?=\w)/, with: { $0.output.1 })
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
  }
  private static func addresses(in text: String) -> [String] {
    text.lowercased().replacing(/[\w.+-]+@[\w.-]+/, with: " ")
      .matches(of: /\b[a-z0-9-]+(?:\.[a-z0-9-]+)+\b/).map { String($0.output) }
  }
  private static func saysAddress(_ text: Substring, _ host: String) -> Bool {
    let spoken = host.split(separator: ".").map { words($0) }.joined(separator: " dot ")
    return addresses(in: String(text)).contains { sameSite($0, host) }
      || (" " + words(text) + " ").contains(" " + spoken + " ")
  }
  private static func saysName(_ text: Substring, _ host: String) -> Bool {
    saysAddress(text, host)
      || !saysAnother(text, host)
        && NavigationPolicy.names(String(site(of: host).prefix { $0 != "." }), in: String(text))
  }
  /// What somebody owns: google.com for docs.google.com, and bbc.co.uk.
  private static func site(of host: String) -> String {
    let two = host.firstMatch(of: /\.(?:co|com|org|net|ac|gov|edu)\.[a-z]{2}$/) != nil
    return host.split(separator: ".").suffix(two ? 3 : 2).joined(separator: ".")
  }
  /// "Chess dot com" is never chess.net.
  private static func saysAnother(_ text: Substring, _ host: String) -> Bool {
    let said = words(text).split(separator: " ")
    let parts = site(of: host).split(separator: ".")
    let brand = parts[0].replacing("-", with: "")
    return !saysAddress(text, host)
      && said.indices.contains { at in
        said[at] == "dot" && at + 1 < said.count && said[at + 1] != parts[1]
          && said[at + 1].wholeMatch(of: /[a-z]{2,24}/) != nil
          && (1...4).contains { at >= $0 && said[(at - $0)..<at].joined() == brand }
      }
  }

  /// "Open chase dot com" is no chess.com, just like "open chase.com". In "open Google to search for
  /// chase dot com" it is what to look for.
  private static func saysElsewhere(_ text: String, _ host: String) -> Bool {
    guard !saysAddress(text[...], host), let first = clauses(subject(text) ?? "").first,
      let said = words(first).prefixMatch(
        of: /((?:(?!(?:to|for|on|in|at|with|from|about) )[\p{L}\p{N}]+ ){1,5})dot [a-z]{2,24}(?![\p{L}\p{N}])/)
    else { return false }
    let name = said.output.1.split(separator: " ")
    let brand = site(of: host).prefix { $0 != "." }.replacing("-", with: "")
    return name.contains("dot") || !name.indices.contains { name[$0...].joined() == brand }
  }

  private static func clauses(_ text: String) -> [Substring] {
    text.split(
      separator: /[;!?।]+\s*|[.,](?:\s+|$)|\b(?:and|then|but|so|aur|phir|lekin)\b|(?:^|\s)(?:और|फिर|लेकिन)(?=\s|$)/
        .ignoresCase())
  }
  private static let agrees =
    /(?:(?:yes|yeah|yep|yup|sure|ok|okay|alright|please|do (?:it|that)|go ahead|go for it|open it|sounds good|haan?|हाँ|हां|ठीक है|theek hai|the (?:first|second|last)(?: one)?|that one)[ ,.!]*)+/

  // Hindi says no after the name: "YouTube mat kholo". Its vowels join the letter before them, so
  // these compare the smaller parts.
  private static let hindiNo =
    /(?:^| )(?:(?:मत|mat|नहीं|nahi|nahin|na) (?:खोल|कर|जा|चल|दिख|भेज|लिख|khol|kar|ja|chal|dikh|bhej|likh|open)|(?:बंद|band) (?:कर|kar))/
    .matchingSemantics(.unicodeScalar)
  private static let hindiOpens = /(?:^| )(?:खोल|khol)/.matchingSemantics(.unicodeScalar)

  /// They said not to go there, or only want to know something.
  private static func staysAway(from host: String, in text: String) -> Bool {
    let parts = clauses(text)
    let asks =
      /\b(?:how (?:to|do i|can i|would i|should i)|what did|did (?:i|you)|why (?:did|does|is|won['’]?t))\b/
    if parts.count == 1, normalized(text).firstMatch(of: asks) != nil { return true }
    let about = parts.filter { saysName($0, host) }
    guard !about.isEmpty else {
      return words(text[...]).firstMatch(of: hindiNo) != nil || words(text[...]).firstMatch(
        of:
          /(?:^| )(?:don t|dont|do not|never|no need to|without|avoid)(?: \w+){0,2} (?:open|visit|launch|brows|leav|go|navigat|switch)[a-z]*(?= |$)/
      ) != nil
    }
    let away =
      /(?:^| )(?:don t|dont|do not|never|not|without|except|close|quit|exit|hide|minimi[sz]e|uninstall)(?= |$)/
    return about.contains { clause in
      let line = clause.lowercased()
      let brand = String(site(of: host).prefix { $0 != "." })
      let name = [host, brand].lazy.compactMap { line.range(of: $0) }.first
      return words(name.map { line[..<$0.lowerBound] } ?? line[...]).firstMatch(of: away) != nil
        || words(clause).firstMatch(of: hindiNo) != nil
    }
  }

  /// The person named this site, and not to stay away from it.
  static func named(_ host: String, in text: String) -> Bool {
    let goes =
      /\b(?:open|launch|visit|go|head|jump|navigate|bring up|pull up|take me|show me|start|play|use|try|find|search|look|check|watch|read|load|get|type)\b/
    return !staysAway(from: host, in: text)
      && clauses(text).contains {
        saysAddress($0, host) || saysName($0, host) && normalized(String($0)).firstMatch(of: goes) != nil
      }
  }

  private static func subject(_ raw: String) -> String? {
    let line = normalized(raw)
    if let open = line.wholeMatch(
      of:
        /(?:(?:um|uh|yes|yeah|yep|okay|ok|alright|all right|so|well|hey|hi|hello|there|saga|please|now|then|first|just|actually|wait|let['’]?s|let us|let me|can you|can we|could you|could we|would you|would we|will you|go ahead(?: and)?|try(?: to)?|help me(?: to)?|i want you to|i need you to|i want to|i need to|i would like(?: you)? to|i['’]?d like(?: you)? to|i['’]?m trying to|and)[, ]+)*(?:open|launch|visit|go to|bring up|take me to|take us to|navigate to|pull up|show me|head to|jump to) (.+)/
    ) {
      return String(open.1)
    }
    if let clause = line.firstMatch(
      of:
        /(?:^|[,.;]\s*|\band\s+)(?:(?:please|just|now|then|first|let['’]?s|can you|can we|could you|could we|go ahead and)\s+)*(?:open|launch|visit|go to|bring up|take me to|take us to|navigate to|pull up|show me|head to|jump to) (.+)/
    ) {
      return String(clause.1)
    }
    return nil
  }

  // Bounded speech-typo tolerance for named web editors (e.g. "excali draw" or
  // "excalidro" -> "excalidraw"), requiring >= 6 letters and edit distance <= 2.
  private static func nearbyHost(_ name: String, in request: String) -> Bool {
    guard name.count >= 6 else { return false }
    let target = Array(name)
    let words = normalized(request)
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
      .map(String.init)
    let limit = min(2, target.count / 4)
    for start in words.indices {
      var joined = ""
      for word in words[start..<min(words.count, start + 3)] {
        joined += word
        if joined == name { return true }
        let candidate = Array(joined)
        if abs(candidate.count - target.count) > limit {
          if candidate.count > target.count + limit { break }
          continue
        }
        var row = Array(0...target.count)
        for i in 1...candidate.count {
          var previous = row[0]
          row[0] = i
          for j in 1...target.count {
            let saved = row[j]
            row[j] =
              candidate[i - 1] == target[j - 1]
              ? previous : min(previous, row[j], row[j - 1]) + 1
            previous = saved
          }
        }
        if row[target.count] <= limit { return true }
      }
    }
    return false
  }

  init(
    host: String, request: String, recent: [[String: String]], confirm: Bool,
    namedEditor: Bool = false, currentHost: String? = nil, later: Bool = false
  ) throws {
    let request = Self.plainLinks(request)
    let addresses = Self.addresses(in: request)
    guard Conversation.allowed(request), Self.publicHost(host) == host,
      let url = URL(string: "https://" + host + "/"), url.host == host
    else { throw Stop.siteName }
    self.host = host
    self.url = url
    let recent = Conversation.requests(recent)
    guard namedEditor else {
      let literal = addresses.contains { Self.sameSite($0, host) }
      let long = host != Self.site(of: host)
      // What is on a page can suggest a site, never open one, and never put anything into its name.
      // "boardleaf.com.evil.com" only looks like another site.
      let front = host.dropLast(Self.site(of: host).count)
      guard !Self.staysAway(from: host, in: request),
        literal || front.firstMatch(of: /(?:^|\.)(?:com|net|org|edu|gov|co|io|app|dev)\.$/) == nil,
        !later || literal || NavigationPolicy.safeName(host)
          && !(long && host.split(separator: ".").contains(where: Self.looksLikeKey))
      else { throw Stop.siteName }
      review =
        confirm || Self.mustAsk(host, request, recent, literal: literal, later: later)
      return
    }
    // A name can be spoken in many ways. The model resolves it.
    guard addresses.isEmpty || addresses.contains(host), !Self.saysAnother(request[...], host),
      addresses.contains(host) || currentHost == host || host.wholeMatch(of: Self.home) != nil,
      !later, normalized(request).firstMatch(of: Self.editorNegative) == nil,
      NavigationPolicy.safeName(host)
    else { throw Stop.siteName }
    let name = String(host.prefix { $0 != "." })
    let inRecent = recent.contains { turn in
      NavigationPolicy.names(name, in: turn["request"] ?? "")
        || Self.nearbyHost(name, in: turn["request"] ?? "")
        // A name Saga read on the screen is not one the person asked for.
        || turn["source"] != "screen" && NavigationPolicy.names(name, in: turn["reply"] ?? "")
    }
    guard currentHost == host || NavigationPolicy.names(name, in: request)
      || Self.nearbyHost(name, in: request) || inRecent
    else { throw Stop.siteName }
    review = confirm
  }

  /// One from Saga's own list, or one it learned after it opened before. Engine/instant.ts only gives
  /// it when nothing else was said, so there is nothing to ask.
  init(known host: String) throws {
    guard Self.publicHost(host) == host, NavigationPolicy.safeName(host),
      let url = URL(string: "https://" + host + "/"), url.host == host
    else { throw Stop.siteName }
    self.host = host
    self.url = url
    review = false
  }

  /// The person sees the address and says yes before it opens. The engine decides with the same rule.
  private static func mustAsk(
    _ host: String, _ request: String, _ recent: [[String: String]], literal: Bool, later: Bool
  ) -> Bool {
    // "Open chest.com" may be a slip of the ear. The person decides, never the model.
    if !addresses(in: request).isEmpty && !literal || saysAnother(request[...], host)
      || saysElsewhere(request, host)
    { return true }
    if named(host, in: request) { return later && host != site(of: host) && !literal }
    if later { return true }
    // From here on nothing but their own words has led to this site.
    let line = normalized(request)
    let before = recent.last?["request"] ?? ""
    let outcome = recent.last?["outcome"] ?? ""
    let opened = subject(before) != nil && normalized(before).firstMatch(of: visitNegative) == nil
    let missing =
      ["clarified", "interrupted"].contains(outcome)
      && subject(before.replacing(/[.,!? ]+$/, with: "") + " item") == "item"
    // "BoardLeaf" alone answers a question, and that may have been about something else.
    if clauses(request).contains(where: { saysName($0, host) }) {
      return outcome == "clarified" && !missing && !opened
    }
    if line.firstMatch(of: visitNegative) == nil && subject(request) != nil
      || words(request[...]).firstMatch(of: hindiOpens) != nil
    { return host.split(separator: ".").count > 3 }
    guard let last = recent.last else { return true }
    if let reply = last["reply"], last["source"] != "screen", saysAddress(reply[...], host),
      line.trimmingCharacters(in: .whitespaces).wholeMatch(of: agrees) != nil || Answers.isYes(line)
    { return false }
    // "Try again" after a visit that didn't work.
    if missing || ["failed", "interrupted", "clarified"].contains(outcome) && named(host, in: before) {
      return false
    }
    let correction = line.firstMatch(of: /^(?:no[ ,]+)?(?:i mean|i meant|actually|sorry)\b/) != nil
    return !(["failed", "interrupted", "clarified", "completed"].contains(outcome) && correction && opened)
  }

  /// Any page of the site counts. Many send a visitor on at once: chess.com opens /home, and others
  /// open a page of their own such as app.example.org.
  func matches(_ address: URL) -> Bool {
    guard Self.ordinary(address), let place = address.host?.lowercased() else { return false }
    return [host, sentTo].compactMap { $0 }.contains { place == $0 || place.hasSuffix("." + $0) }
  }

  static func ordinary(_ address: URL) -> Bool {
    address.scheme == "https" && address.port == nil && address.user == nil
      && address.password == nil && publicHost(address.host ?? "") != nil
  }

  // Keep the open document, including its path, on the user's chosen
  // editor. Only the bare homepage can be opened when it isn't in front.
  func containsEditor(_ address: URL) -> Bool {
    address.scheme == "https" && address.port == nil && address.user == nil
      && address.password == nil && (address.host == host || address.host == "www." + host)
  }
}

// Keep the exact browser document until the planner has consumed the proof.
@MainActor struct HomepageReceipt {
  let home: PublicHomepage
  let app: NSRunningApplication
  let window: AXUIElement
  let surface: WindowSurface
  private enum Proof {
    case page(WebPage)
    case toolbar(BrowserToolbar)
    /// This browser doesn't tell its address. It took the website and came to the front.
    case front
  }
  private let proof: Proof

  static func observe(
    _ home: PublicHomepage, app: NSRunningApplication,
    view: Viewport, surface: WindowSurface, bound: BrowserToolbar? = nil
  ) throws -> Self? {
    let proof: Proof
    if let page = try WebPage.read(app, in: view) {
      guard home.matches(page.url) else { return nil }
      proof = .page(page)
    } else {
      let toolbar: BrowserToolbar
      if let bound {
        toolbar = bound
      } else {
        let tree = try AXDestinationTree(app: app, view: view)
        guard let fresh = try? BrowserToolbar(tree, requirePrivate: false) else { return nil }
        toolbar = fresh
      }
      guard toolbar.arrived(home, app: app, window: view.window) else { return nil }
      proof = .toolbar(toolbar)
    }
    return Self(home: home, app: app, window: view.window, surface: surface, proof: proof)
  }

  static func front(
    _ home: PublicHomepage, app: NSRunningApplication, view: Viewport, surface: WindowSurface
  ) -> Self {
    Self(home: home, app: app, window: view.window, surface: surface, proof: .front)
  }

  func validate() throws {
    try Task.checkCancellation()
    guard !app.isTerminated, app.isActive, NSWorkspace.shared.frontmostApplication == app
    else { throw Stop.focus }
    let fresh = try Viewport.read(app)
    guard CFEqual(fresh.window, window),
      WindowSurface.visible(
        pid: app.processIdentifier, bounds: fresh.box, window: fresh.window) == surface
    else { throw Stop.changed }
    switch proof {
    case .page:
      // The site may have moved on to another of its own pages since.
      guard let now = try WebPage.read(app, in: fresh), home.matches(now.url)
      else { throw Stop.changed }
    case .toolbar(let toolbar):
      let tree = try AXDestinationTree(app: app, view: fresh)
      guard let current = try? BrowserToolbar(tree, requirePrivate: toolbar.marker != nil),
        toolbar.matches(current), current.arrived(home, app: app, window: window)
      else { throw Stop.changed }
      if let page = try WebPage.read(app, in: fresh), !home.matches(page.url) { throw Stop.changed }
    case .front: break
    }
  }

  /// The address of this very site was there to see.
  var seen: Bool {
    if case .front = proof { return false }
    return home.sentTo == nil && !home.keepsQuiet
  }

  func payload(turn: Int = 1) -> Payload {
    var visited: Payload = ["host": home.host, "approved": home.review]
    if case .front = proof {
      visited["landed"] = NSNull()
    } else if let sentTo = home.sentTo {
      visited["landed"] = home.keepsQuiet ? NSNull() : sentTo
    }
    return ["turn": turn, "controls": [String](), "result": "opened", "visited": visited]
  }
}

extension Operator {
  func reviewHomepage(
    _ home: PublicHomepage, in area: CGRect, privately: Bool, validate: () throws -> Void
  ) async throws {
    if home.review {
      try tick("reviewWebsite")
      pointer.hide()
      let prompt = ActionReview(website: home.host, voice: voiceReview, privately: privately)
      review = prompt
      defer { review = nil }
      if let announce = onAskMessage {
        try await prompt.askConversational(
          targetApp: nil, targetWindow: nil,
          announce: announce, dismiss: { self.onAskCleared?() },
          validate: validate)
      } else {
        try await prompt.ask(in: area, validate: validate)
      }
    }
  }

  func visitHomepage(
    _ home: PublicHomepage, in area: CGRect, using browser: BrowserTarget,
    validate: () throws -> Void
  ) async throws -> HomepageReceipt {
    try validate()
    try await reviewHomepage(home, in: area, privately: false, validate: validate)
    try validate()
    try tick("opening")
    let prior = NSWorkspace.shared.frontmostApplication
    let running = NSWorkspace.shared.runningApplications.first { browser.matches($0) }
    let before = WebPage.address(in: running)
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    let app = try await NSWorkspace.shared.open(
      [home.url], withApplicationAt: browser.url, configuration: config)
    guard browser.matches(app) else { throw Stop.focus }
    try tick("verifying")
    var home = home
    var activated = false
    var readable = false
    var elsewhere: (host: String, seen: Int)?
    for round in 0..<55 {
      try await Task.sleep(for: .milliseconds(150))
      let front = NSWorkspace.shared.frontmostApplication
      // Another window can come forward for a moment while the browser starts or loads.
      guard front == app || front == .current || (!activated && front == prior) || round < 40
      else { throw Stop.focus }
      guard front == app, app.isActive else { continue }
      activated = true
      guard let view = try? Viewport.read(app),
        let surface = WindowSurface.visible(
          pid: app.processIdentifier, bounds: view.box, window: view.window)
      else { continue }
      let page = (try? WebPage.read(app, in: view)) ?? nil
      readable = readable || page != nil
      // The page from before stays in front for a moment, even one of the same site.
      if let page, page.url == before, round < 9 { continue }
      // Going back to the page from before is somebody changing tabs.
      if let page, page.url != before, running == nil || before != nil,
        !home.matches(page.url), PublicHomepage.ordinary(page.url),
        PublicHomepage.bare(page.url.host ?? "") != PublicHomepage.bare(before?.host ?? "")
      {
        // Some names send a visitor on to another site, such as twitter.com to x.com.
        let host = PublicHomepage.bare(page.url.host ?? "")
        elsewhere = (host, elsewhere?.host == host ? (elsewhere?.seen ?? 0) + 1 : 1)
        if let elsewhere, elsewhere.seen >= 10 {
          home.sentTo = elsewhere.host
          home.keepsQuiet = !VisionAnchors.mayLook(into: view.window, of: app)
        }
      }
      let receipt: HomepageReceipt
      if let found = try? HomepageReceipt.observe(home, app: app, view: view, surface: surface) {
        receipt = found
      } else if !readable, round >= 20 {
        receipt = .front(home, app: app, view: view, surface: surface)
      } else {
        continue
      }
      try await Task.sleep(for: .milliseconds(190))
      do { try receipt.validate() } catch is Stop { continue }
      try await pointer.arrive(in: app, window: view.window)
      steps += 1
      return receipt
    }
    throw Stop.siteUnverified
  }
}

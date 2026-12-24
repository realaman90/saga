import AppKit
import ApplicationServices

// Search destinations are fixed HTTPS endpoints. A model cannot supply a
// domain, URL, path, arbitrary parameters or an observed page value.
enum SearchSite: String {
  case web = ""
  case ollama
  case site

  func url(for query: String, request: String) throws -> URL {
    guard !query.isEmpty, query.count <= 240, query.wholeMatch(of: /^[\p{L}\p{M}\p{N} +]+$/) != nil
    else { throw Stop.unsupported }
    let endpoint: String
    switch self {
    case .web, .site:
      if self == .site { _ = try SiteLookup(name: query, request: request) }
      endpoint = "https://www.google.com/search"
    case .ollama:
      let words = Set(
        normalized(request).split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "+" }))
      guard words.contains("ollama"),
        normalized(query).split(separator: " ").allSatisfy(words.contains)
      else { throw Stop.unsupported }
      endpoint = "https://ollama.com/search"
    }
    guard var parts = URLComponents(string: endpoint) else { throw Stop.unsupported }
    parts.queryItems = [URLQueryItem(name: "q", value: query)]
    guard let url = parts.url else { throw Stop.unsupported }
    return url
  }
}

// Site discovery is local and scoped to one request. A model selects a
// visible homepage by label. The actual URL must come from the browser's live
// accessibility tree on the matching search, never from planner output.
struct SiteLookup {
  let name: String

  // Keep the Mac check independent from the model and in step with
  // nearbyName. Tolerance applies to discovery only, never to a clicked
  // domain, workspace, document or control.
  private static func nearby(_ heard: String, _ name: String) -> Bool {
    let length = min(heard.count, name.count)
    if length >= 7, name.wholeMatch(of: /[aeiou][a-z]+/) != nil, name.dropFirst() == heard {
      return true
    }
    guard length >= 7, abs(heard.count - name.count) <= 2,
      heard.wholeMatch(of: /^[a-z]+$/) != nil, name.wholeMatch(of: /^[a-z]+$/) != nil,
      !heard.contains(name), !name.contains(heard),
      heard.prefix(4) == name.prefix(4) || heard.suffix(4) == name.suffix(4)
    else { return false }
    let a = Array(heard.utf8)
    let b = Array(name.utf8)
    var costs = Array(0...b.count)
    for (i, letter) in a.enumerated() {
      var before = i
      costs[0] = i + 1
      for (j, other) in b.enumerated() {
        let current = costs[j + 1]
        costs[j + 1] = min(current + 1, costs[j] + 1, before + (letter == other ? 0 : 1))
        before = current
      }
    }
    return costs[b.count] <= min(3, length * 3 / 10)
  }

  static func status(count: Int, opened: Bool) -> String {
    if opened { return "opened" }
    return count == 0 ? "waiting" : count == 1 ? "ready" : "ambiguous"
  }

  init(name: String, request: String) throws {
    let words = request.precomposedStringWithCompatibilityMapping.lowercased()
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "." })
    guard name.wholeMatch(of: /^[a-z][a-z0-9]{2,39}$/) != nil,
      !Sharing.sensitive(request), !Sharing.sensitive(name),
      request.firstMatch(of: /[@:\/\\]|(?:\d[ -]?){8}/) == nil
    else { throw Stop.unsupported }
    if let request = AppRequest(String(request.prefix(while: { $0 != "." }))), request.opening {
      let subject = AppRequest.key(request.heard)
      guard subject == name || Self.nearby(subject, name) else { throw Stop.unsupported }
      self.name = name
      return
    }
    var possible = Set<String>()
    for start in words.indices {
      var joined = ""
      for word in words[start...].prefix(4) {
        joined += word.hasSuffix(".") ? String(word.dropLast()) : String(word)
        if joined == name {
          self.name = name
          return
        }
        if joined.count > name.count + 2 { break }
        if Self.nearby(joined, name) { possible.insert(joined) }
      }
    }
    guard possible.count == 1 else { throw Stop.unsupported }
    self.name = name
  }

  func matches(_ source: URL) -> Bool {
    guard let parts = URLComponents(url: source, resolvingAgainstBaseURL: false),
      parts.scheme == "https", parts.host == "www.google.com",
      parts.user == nil, parts.password == nil, parts.port == nil,
      parts.percentEncodedPath == "/search", parts.fragment == nil,
      let queries = parts.queryItems?.filter({ $0.name == "q" }),
      queries.count == 1, queries.first?.value == name
    else { return false }
    return true
  }

  func homepage(_ destination: URL) -> String? {
    guard let host = destination.host,
      destination.absoluteString == "https://\(host)/"
        || destination.absoluteString == "https://\(host)"
    else { return nil }
    let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    let fields = domain.split(separator: ".", omittingEmptySubsequences: false)
    guard fields.count == 2, fields[0] == name,
      fields[1].wholeMatch(of: /^[a-z]{2,24}$/) != nil,
      ![
        "local", "internal", "localhost", "test", "example", "invalid", "onion", "arpa", "lan",
        "home",
      ].contains(String(fields[1]))
    else { return nil }
    return domain
  }

  func confirms(_ label: String, on source: URL, observed: URL, current: URL) -> Bool {
    matches(source) && current == observed && homepage(current) == label
  }

  // Some browser engines expose a first-party redirect in AXURL and
  // the displayed result address in that very link's accessible label.
  // Never follow the redirect, look in its query, or use neighboring text.
  func destination(_ link: URL, on source: URL, display: () -> [String]) -> URL? {
    guard matches(source) else { return nil }
    if homepage(link) != nil { return link }
    guard link.scheme == "https", link.host == source.host, link.path == "/goto",
      link.port == nil, link.user == nil, link.password == nil, link.fragment == nil
    else { return nil }
    let words = Set(
      display().flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        .filter { $0.contains("://") })
    guard words.count == 1, let word = words.first, let url = URL(string: word),
      word == url.absoluteString, homepage(url) != nil
    else { return nil }
    return url
  }
}

// The planner sees short link labels only. URLs and live AX identities stay
// here. Never invoke a web control's onClick handler or submit a form.
struct ReadingLink {
  let item: AXUIElement, box: CGRect, url: URL

  static func permitted(_ url: URL, from source: URL, label: String) -> Bool {
    guard source.scheme == "https", url.scheme == "https", let host = url.host,
      source.host == host, source.port == nil, url.port == nil,
      source.user == nil, source.password == nil, url.user == nil, url.password == nil,
      host.wholeMatch(of: /^[a-z0-9.-]+\.[a-z]{2,24}$/) != nil,
      !host.hasSuffix(".local"), !host.hasSuffix(".internal"),
      url.query == nil, url.fragment == nil, url != source,
      !url.absoluteString.contains("%"), url.path.count < 180,
      url.path.wholeMatch(
        of:
          /^\/(?:news|blog|research|article|articles|posts|library|models|docs|guides|papers)(?:\/[a-zA-Z0-9][a-zA-Z0-9_-]{0,80})*\/?$/
      ) != nil,
      label.wholeMatch(of: /^[\p{L}\p{N}][\p{L}\p{N} ,.'’:+-]{0,78}$/) != nil
    else { return false }
    let text = normalized(label + " " + url.path).replacingOccurrences(of: "_", with: " ")
    return !Sharing.sensitive(text)
      && text.firstMatch(
        of:
          /\b(?:download|install|upload|execute|run|sign|log|logout|login|account|private|admin|edit|create|add|new|delete|remove|publish|submit|share|invite|tokens?|key|password|profile|settings|authorize|oauth|confirm|accept|join|subscribe|unsubscribe|buy|pay|billing|checkout|cart|redirect)\b/
      ) == nil
  }
}

struct WebPage {
  let root: AXUIElement, url: URL, box: CGRect

  /// The address a browser shows now, even while it is behind something else.
  static func address(in app: NSRunningApplication?) -> URL? {
    guard let app else { return nil }
    let root = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(root, 0.3)
    guard let window = child(root, kAXFocusedWindowAttribute) ?? child(root, kAXMainWindowAttribute),
      let box = rect(window)
    else { return nil }
    return (try? read(app, in: Viewport(window: window, box: box)))?.url
  }

  static func read(_ app: NSRunningApplication, in view: Viewport) throws -> WebPage? {
    guard BrowserTarget.installed.contains(where: { $0.matches(app) })
    else { return nil }
    try Sharing.check(app, view)
    var pages = [WebPage]()
    var count = 0
    func walk(_ item: AXUIElement, depth: Int) throws {
      guard depth < 22, count < 450 else { return }
      count += 1
      var pid: pid_t = 0
      guard AXUIElementGetPid(item, &pid) == .success, pid == app.processIdentifier else { return }
      let role = axValueOf(item, kAXRoleAttribute) as? String
      if role == kAXSheetRole || axValueOf(item, kAXSubroleAttribute) as? String == kAXDialogSubrole
      {
        throw Stop.focus
      }
      if role == "AXWebArea" {
        guard let url = axValueOf(item, kAXURLAttribute) as? URL, url.scheme == "https",
          let r = rect(item)?.intersection(view.box), r.width > view.box.width * 0.55,
          r.height > view.box.height * 0.45
        else { return }
        pages.append(WebPage(root: item, url: url, box: r))
        return
      }
      if role == kAXTextFieldRole || role == kAXButtonRole || role == kAXStaticTextRole { return }
      for child in axValueOf(item, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
        try walk(child, depth: depth + 1)
      }
    }
    try walk(view.window, depth: 0)
    return pages.count == 1 ? pages.first : nil
  }

  func links(in app: NSRunningApplication, lookup: SiteLookup? = nil) -> [String: ReadingLink] {
    if let lookup, !lookup.matches(url) { return [:] }
    var candidates = [String: [ReadingLink]]()
    var count = 0
    let deadline = ProcessInfo.processInfo.systemUptime + 0.65
    func walk(_ item: AXUIElement, _ depth: Int) {
      guard count < 550, depth < 18, ProcessInfo.processInfo.systemUptime < deadline else { return }
      count += 1
      guard let role = axValueOf(item, kAXRoleAttribute) as? String else { return }
      if role == "AXLink" {
        var pid: pid_t = 0
        guard AXUIElementGetPid(item, &pid) == .success, pid == app.processIdentifier,
          let r = rect(item), box.contains(r),
          axValueOf(item, kAXEnabledAttribute) as? Bool != false,
          let link = axValueOf(item, kAXURLAttribute) as? URL
        else { return }
        let label: String
        let destination: URL
        if let lookup {
          let resolved = lookup.destination(link, on: url) {
            [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap {
              axValueOf(item, $0) as? String
            }
          }
          guard let resolved, let homepage = lookup.homepage(resolved) else { return }
          destination = resolved
          label = homepage
        } else {
          destination = link
          guard
            let title = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap({
              axValueOf(item, $0) as? String
            }).first(where: { !$0.isEmpty }).map(normalized),
            ReadingLink.permitted(destination, from: url, label: title)
          else { return }
          label = title
        }
        candidates[label, default: []].append(.init(item: item, box: r, url: destination))
        return
      }
      if [
        kAXStaticTextRole, kAXTextFieldRole, kAXButtonRole, kAXTextAreaRole, "AXWebArea", "AXImage",
      ].contains(role) {
        return
      }
      for c in axValueOf(item, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(c, depth + 1) }
    }
    for c in axValueOf(root, kAXChildrenAttribute) as? [AXUIElement] ?? [] { walk(c, 0) }
    return candidates.compactMapValues { group in
      // Repeated entries for exactly the same homepage have the same effect.
      guard let first = group.first,
        group.count == 1 || (lookup != nil && group.allSatisfy({ $0.url == first.url }))
      else { return nil }
      return first
    }
  }

  func verify(_ app: NSRunningApplication, _ view: Viewport) throws {
    guard let page = try Self.read(app, in: view), CFEqual(page.root, root),
      page.url == url, page.box == box
    else { throw Stop.changed }
  }
}

extension Operator {
  func openArticle(
    _ label: String, link: ReadingLink, on page: WebPage,
    in app: NSRunningApplication, view: Viewport, lookup: SiteLookup? = nil,
    uniqueHomepage: Bool = false, newDraft: Bool = false
  ) async throws -> NSRunningApplication {
    try tick("pointing")
    try await pointer.move(to: link.box)
    try tick("checking")
    func currentLink() throws -> ReadingLink {
      try Task.checkCancellation()
      let fresh = try Viewport.read(app)
      guard CFEqual(fresh.window, view.window), fresh.box == view.box else { throw Stop.changed }
      try page.verify(app, fresh)
      let visible = page.links(in: app, lookup: lookup)
      guard !uniqueHomepage || (lookup != nil && visible.count == 1),
        let now = visible[label], now.url == link.url
      else { throw Stop.changed }
      return now
    }
    let now = try currentLink()
    if let lookup {
      // We are opening a public URL through Launch Services, never
      // delivering a mouse click to a page. A heading or inline text
      // can be several AX levels below the link and search results can
      // reflow. Re-bind only to the same visible URL in the same document.
      if now.box != link.box {
        try await pointer.move(to: now.box)
        guard try currentLink().box == now.box else { throw Stop.changed }
      }
      guard lookup.confirms(label, on: page.url, observed: link.url, current: now.url)
      else { throw Stop.changed }
    } else {
      var hit: AXUIElement?
      guard CFEqual(link.item, now.item), now.box == link.box,
        AXUIElementCopyElementAtPosition(
          AXUIElementCreateSystemWide(), Float(now.box.midX),
          Float(now.box.midY), &hit) == .success, let hit,
        CFEqual(hit, now.item)
          || child(hit, kAXParentAttribute).map({ CFEqual($0, now.item) }) == true
      else { throw Stop.changed }
    }
    try Task.checkCancellation()
    guard let browser = BrowserTarget.installed.first(where: { $0.matches(app) }),
      !newDraft || lookup != nil
    else { throw Stop.focus }
    try page.verify(app, Viewport.read(app))
    let opened = try await browser.open(link.url, newDraft: newDraft, from: app)
    try await pointer.clicked()
    try tick("verifying")
    var windowSeen = false
    var pageSeen = false
    for _ in 0..<(newDraft ? 48 : 25) {
      try await Task.sleep(nanoseconds: 160_000_000)
      guard let front = NSWorkspace.shared.frontmostApplication, front == opened || front == app
      else { throw Stop.focus }
      guard let current = try? Viewport.read(opened) else { continue }
      windowSeen = true
      guard let loaded = try WebPage.read(opened, in: current) else { continue }
      pageSeen = true
      // Many links go through another address first. The page is a new one, and that is what counts.
      if loaded.url == link.url
        || (lookup != nil && lookup?.homepage(loaded.url) == label)
        || (lookup == nil && !newDraft && loaded.url != page.url)
      {
        steps += 1
        return opened
      }
    }
    try tick(pageSeen ? "otherPage" : windowSeen ? "noWebArea" : "noBrowserWindow")
    throw Stop.uncertain
  }
}

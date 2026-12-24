import Foundation

// An AX label is evidence for one enclosing item. It is never a press target
// itself. The model still has to choose the exact observed control.
struct DestinationKind: Equatable {
  let role: String
  let subrole: String
  init(_ role: String, _ subrole: String) {
    self.role = role
    self.subrole = subrole
  }
  var collection: Bool {
    ["AXList", "AXListBox", "AXOutline", "AXTable"].contains(role)
      || ["AXSourceList", "AXSidebar", "AXLandmarkNavigation"].contains(subrole)
  }
  var action: Bool { ["AXButton", "AXRow", "AXListItem", "AXLink"].contains(role) }
  var caption: Bool { action || ["AXStaticText", "AXCell", "AXGroup"].contains(role) }
  var skip: Bool {
    ["AXTextArea", "AXTextField", "AXComboBox", "AXMenu", "AXImage", "AXScrollBar", "AXToolbar"]
      .contains(role)
      || ["AXLandmarkMain", "AXDocumentArticle", "AXSecureTextField", "AXLog"].contains(subrole)
  }
}

struct DestinationState {
  let box: CGRect?
  let enabled: Bool?
  let hidden: Bool
  let press: Bool
  let selected: Bool?
}

struct DestinationMatch<Item> {
  let label: String
  let path: [Item]
  let kinds: [DestinationKind]
  let action: Int
  let box: CGRect
  let labelBox: CGRect
  let page: URL?
  let link: URL?
  let selected: Bool
  var element: Item { path[action] }

  func receipt(turn: Int, foreground: String?) -> Payload {
    let metadata: Payload = [
      "role": NavigationRole.destination.rawValue, "label": label, "name": label,
      "selected": selected,
    ]
    var value: Payload = [
      "turn": turn, "result": selected ? "changed" : "observed",
      "controls": [label], "navigation": [metadata],
    ]
    value["foreground"] = foreground
    return value
  }
}

@MainActor protocol DestinationTree {
  associatedtype Item
  var window: Item { get }
  var bounds: CGRect { get }
  var appURL: URL { get }
  func validate() throws
  func same(_ a: Item, _ b: Item) -> Bool
  func kind(_ node: Item) throws -> DestinationKind
  func children(_ node: Item, remaining: Int) throws -> [Item]
  func names(_ node: Item) throws -> [String]
  func url(_ node: Item) throws -> URL?
  func state(_ node: Item, parent: Item) throws -> DestinationState
  func hitTest(_ box: CGRect) throws -> Item
  func press(_ node: Item) throws
}

extension NavigationPolicy {
  // Do not collapse accents, punctuation, word boundaries or full-width
  // characters for authorization. Looser matching is used only to veto ties.
  static func exactDestination(_ label: String, in request: String) -> String? {
    let name = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let text = request.lowercased()
    guard name.count >= 2, name == name.precomposedStringWithCompatibilityMapping,
      safeName(name), safeName(normalized(name)),
      !Sharing.sensitive(text),
      text.firstMatch(of: /\b(?:not|never|avoid|don['’]t)\b/) == nil,
      let range = text.range(of: name)
    else { return nil }
    let before = text[..<range.lowerBound]
    let after = text[range.upperBound...]
    if let c = before.last, !c.isWhitespace && !"\"'‘“(".contains(c) { return nil }
    if let c = after.first, !c.isWhitespace && !"\"'’”).,!?".contains(c) { return nil }
    if let c = before.last, "\"'‘“".contains(c) {
      guard let end = after.first, "\"'’”".contains(end) else { return nil }
    } else if let next = after.split(whereSeparator: \.isWhitespace).first,
      after.first?.isWhitespace == true
    {
      // Do not shorten an unquoted title to a shared prefix.
      guard ["in", "on", "from", "under", "within", "and", "please"].contains(String(next)) else {
        return nil
      }
    }
    return name
  }

  // Local app shells may use a fragment to select a section. A remote
  // page, file outside the bundle, script, query or command is not a row.
  static func internalDestination(_ url: URL, page: URL?, bundle: URL) -> Bool {
    guard let page, bundledDocument(page, in: bundle), bundledDocument(url, in: bundle),
      url.query == nil, page.query == nil, page.path == url.path,
      let anchor = url.fragment, anchor.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_-]{0,80}/) != nil,
      !url.absoluteString.contains("%23"),
      safeName(normalized(anchor.replacingOccurrences(of: "_", with: " ")))
    else { return false }
    return true
  }
}

private struct DestinationPath<Item> {
  let nodes: [Item]
  let kinds: [DestinationKind]
  let page: URL?
  let name: String
}

extension DestinationTree {
  // Honor the entire relevant collection, including disabled, offscreen and
  // hidden duplicates. Never use a partial traversal to prove uniqueness.
  func destinations(request: String) throws -> [String: DestinationMatch<Item>] {
    guard !request.isEmpty, request.utf16.count <= 1500 else { return [:] }
    try validate()
    var remaining = 2400
    let deadline = ContinuousClock.now.advanced(by: .seconds(3))
    var matches = [String: [DestinationPath<Item>]]()
    let folded = normalized(request)
    func walk(_ item: Item, _ path: [Item], _ chain: [DestinationKind], _ page: URL?) throws {
      try Task.checkCancellation()
      guard path.count < 48, remaining > 0, ContinuousClock.now < deadline else {
        throw Stop.noTarget
      }
      remaining -= 1
      let info = try kind(item)
      if info.role == "AXSheet" || ["AXDialog", "AXSystemDialog"].contains(info.subrole) {
        throw Stop.focus
      }
      if info.skip { return }
      var document = page
      if info.role == "AXWebArea" {
        guard page == nil, let source = try url(item),
          NavigationPolicy.bundledDocument(source, in: appURL)
        else { return }
        document = source
      }
      let nodes = path + [item]
      let kinds = chain + [info]
      if info.caption && chain.contains(where: \.collection) {
        for label in Set(try names(item)) where label.utf16.count <= 100 {
          let key = normalized(label)
          guard key.count >= 2, folded.contains(key) else { continue }
          let entry = DestinationPath(nodes: nodes, kinds: kinds, page: document, name: label)
          matches[key, default: []].append(entry)
        }
      }
      guard info.role != "AXStaticText" else { return }
      for child in try children(item, remaining: remaining) {
        try walk(child, nodes, kinds, document)
      }
    }
    try walk(window, [], [], nil)
    var output = [String: DestinationMatch<Item>]()
    for group in matches.values {
      try Task.checkCancellation()
      guard ContinuousClock.now < deadline else { throw Stop.noTarget }
      // A labelled button can also expose its own label as a child. Only
      // coalesce a single direct ancestry chain, never siblings or rows.
      guard let deepest = group.max(by: { $0.nodes.count < $1.nodes.count }),
        group.allSatisfy({ entry in
          zip(entry.nodes, deepest.nodes).allSatisfy { same($0, $1) }
            && entry.name.lowercased() == deepest.name.lowercased()
        }),
        let label = NavigationPolicy.exactDestination(deepest.name, in: request),
        let candidate = try checked(deepest, label: label),
        let hit = try? hitTest(candidate.labelBox),
        candidate.path[candidate.action...].contains(where: { same($0, hit) })
      else { continue }
      output[label] = candidate
    }
    guard ContinuousClock.now < deadline else { throw Stop.noTarget }
    try validate()
    return output
  }

  private func checked(_ path: DestinationPath<Item>, label: String) throws -> DestinationMatch<
    Item
  >? {
    let nodes = path.nodes
    let kinds = path.kinds
    guard let scope = kinds.lastIndex(where: \.collection), scope < nodes.count - 1 else {
      return nil
    }
    var visible = bounds
    var actions = [Int]()
    var states = [DestinationState]()
    var link: URL?
    for i in 1..<nodes.count {
      let node = nodes[i]
      let info = kinds[i]
      let flags = try state(node, parent: nodes[i - 1])
      states.append(flags)
      guard !flags.hidden, flags.enabled != false else { return nil }
      if info.collection || ["AXScrollArea", "AXWebArea"].contains(info.role) {
        guard let box = flags.box else { return nil }
        if info.role == "AXWebArea" {
          let area = box.intersection(bounds)
          guard area.width > bounds.width * 0.5, area.height > bounds.height * 0.45 else {
            return nil
          }
        }
        visible = visible.intersection(box)
      }
      if i <= scope { continue }
      if flags.press && info.action { actions.append(i) }
      if flags.press && !info.action { return nil }
      if info.role == "AXLink" {
        guard link == nil, let local = try url(node),
          NavigationPolicy.internalDestination(local, page: path.page, bundle: appURL)
        else { return nil }
        link = local
      } else if try url(node) != nil {
        return nil
      }
      if info.caption {
        let names = try names(node).map { $0.lowercased() }
        // A button may append an Open hint to the exact caption on its
        // own child. Never let a tooltip or nearby text rename a command.
        let suffix = info.action && i < nodes.count - 1
        guard names.allSatisfy({ $0 == label || (suffix && $0 == label + " open") }) else {
          return nil
        }
      }
    }
    guard actions.count == 1, let action = actions.first,
      kinds[(action + 1)...].allSatisfy({ ["AXStaticText", "AXCell", "AXGroup"].contains($0.role) }
      ),
      link == nil || kinds[action].role == "AXLink",
      states[action - 1].enabled == true, let box = states[action - 1].box,
      let caption = states.last?.box, visible.contains(box), box.contains(caption)
    else { return nil }
    // An ordinary command button cannot become a destination merely by
    // enclosing some text. Require a local selection signal on its own row.
    let values = (scope + 1...action).compactMap { i -> Bool? in
      guard i == action || ["AXRow", "AXListItem"].contains(kinds[i].role) else { return nil }
      return states[i - 1].selected
    }
    let active = values.first ?? link.map { $0 == path.page }
    guard let selected = active, values.allSatisfy({ $0 == selected }) else { return nil }
    return DestinationMatch(
      label: label, path: nodes, kinds: kinds, action: action, box: box, labelBox: caption,
      page: path.page, link: link, selected: selected)
  }

  // After a press only revisit the original references. Never inspect a
  // different row or the newly opened document to infer selection.
  func selection(of observed: DestinationMatch<Item>) throws -> DestinationMatch<Item> {
    try validate()
    let kinds = try observed.path.map { try kind($0) }
    guard kinds == observed.kinds,
      let leaf = observed.path.last,
      try names(leaf).contains(where: { $0.lowercased() == observed.label })
    else { throw Stop.changed }
    let page = try kinds.firstIndex(where: { $0.role == "AXWebArea" }).flatMap {
      try url(observed.path[$0])
    }
    let path = DestinationPath(nodes: observed.path, kinds: kinds, page: page, name: observed.label)
    guard page == observed.page || (observed.link != nil && page == observed.link),
      let current = try checked(path, label: observed.label), current.action == observed.action,
      current.link == observed.link, current.box == observed.box,
      current.labelBox == observed.labelBox
    else { throw Stop.changed }
    try validate()
    return current
  }

  func activate(_ observed: DestinationMatch<Item>, request: String, attempts: Int = 12)
    async throws
    -> DestinationMatch<Item>
  {
    guard !observed.selected else { throw Stop.blocked }
    guard let fresh = try destinations(request: request)[observed.label],
      !fresh.selected, fresh.action == observed.action, fresh.kinds == observed.kinds,
      fresh.box == observed.box, fresh.labelBox == observed.labelBox,
      fresh.page == observed.page, fresh.link == observed.link,
      zip(fresh.path, observed.path).allSatisfy({ same($0, $1) })
    else { throw Stop.changed }
    try validate()
    let hit = try hitTest(fresh.labelBox)
    guard fresh.path[fresh.action...].contains(where: { same($0, hit) }) else {
      throw Stop.coveredTarget
    }
    try Task.checkCancellation()
    try press(fresh.element)
    var stable = false
    for _ in 0..<attempts {
      try await Task.sleep(for: .milliseconds(90))
      let next = try selection(of: fresh)
      if next.selected && stable { return next }
      stable = next.selected
    }
    throw Stop.uncertain
  }
}

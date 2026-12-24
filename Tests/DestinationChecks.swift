import AppKit

// An in-memory accessibility tree. The finder, fresh identity checks, hit test
// and one-press verification are the same ones used for a real Mac window.
@MainActor private final class FixtureTree: DestinationTree {
  final class Item {
    var role: String
    var subrole = ""
    var labels: [String]
    var children = [Item]()
    weak var parent: Item?
    var owner = true
    var enabled = true
    var hidden = false
    var press = false
    var selected: Bool?
    var url: URL?
    var box = CGRect(x: 20, y: 80, width: 180, height: 25)
    init(_ role: String, _ label: String = "") {
      self.role = role
      labels = label.isEmpty ? [] : [label]
    }
    @discardableResult func add(_ node: Item) -> Item {
      children.append(node)
      node.parent = self
      return node
    }
  }
  let window = Item("AXWindow")
  let appURL = URL(fileURLWithPath: "/Applications/Fixture.app")
  let bounds = CGRect(x: 0, y: 0, width: 900, height: 750)
  let name = "Orchard notes"
  let request = "Please open Orchard notes"
  let list: Item
  let row: Item
  let text: Item
  var hit: Item?
  var focused = true
  var sensitive = false
  var actions = 0
  var hits = 0
  var coverOnHit: Int?
  var onPress: ((Item) -> Void)?
  var truncated = false
  init(_ role: String = "AXRow", collection: String = "AXOutline", nested: Bool = true) {
    list = Item(collection)
    row = Item(role, nested ? "" : name)
    text = Item("AXStaticText", name)
    window.box = bounds
    window.add(list)
    list.box = CGRect(x: 0, y: 0, width: 250, height: 680)
    list.add(row)
    row.press = true
    row.selected = false
    if nested {
      row.add(Item("AXCell")).add(text)
      hit = text
    } else {
      hit = row
    }
    onPress = { $0.selected = true }
  }
  func validate() throws {
    guard focused else { throw Stop.focus }
    guard !sensitive else { throw Stop.sensitive }
  }
  func same(_ a: Item, _ b: Item) -> Bool { a === b }
  func kind(_ node: Item) throws -> DestinationKind {
    guard node.owner else { throw Stop.changed }
    return DestinationKind(node.role, node.subrole)
  }
  func children(_ node: Item, remaining: Int) throws -> [Item] {
    guard !truncated, node.children.count <= remaining else { throw Stop.noTarget }
    return node.children
  }
  func names(_ node: Item) -> [String] { node.labels }
  func url(_ node: Item) -> URL? { node.url }
  func state(_ node: Item, parent: Item) throws -> DestinationState {
    guard node.owner, node.parent === parent else { throw Stop.changed }
    return DestinationState(
      box: node.box, enabled: node.enabled, hidden: node.hidden,
      press: node.press, selected: node.selected)
  }
  func hitTest(_ box: CGRect) throws -> Item {
    hits += 1
    guard let hit, hit.owner, hits != coverOnHit else { throw Stop.coveredTarget }
    return hit
  }
  func press(_ node: Item) throws {
    precondition(node === row)
    actions += 1
    onPress?(node)
  }
  func find(_ text: String? = nil) throws -> DestinationMatch<Item> {
    guard let match = try destinations(request: text ?? request)["orchard notes"] else {
      throw Stop.noTarget
    }
    return match
  }
}

extension NativeChecks {
  @MainActor static func destinations() async throws {
    for tree in [
      FixtureTree(), FixtureTree("AXButton", collection: "AXList", nested: false),
      FixtureTree("AXListItem", collection: "AXListBox"),
      FixtureTree("AXRow", collection: "AXTable"),
    ] {
      let proof = try tree.find()
      // The collection becomes inaccessible once opened. Verifying the
      // original path must not read the new content or enumerate siblings.
      tree.onPress = { [weak tree] item in
        item.selected = true
        tree?.truncated = true
      }
      let verified = try await tree.activate(proof, request: tree.request)
      precondition(verified.selected && tree.actions == 1)
      do {
        _ = try await tree.activate(verified, request: tree.request)
        preconditionFailure("Repressed selected item")
      } catch is Stop { precondition(tree.actions == 1) }
    }
    let lateCover = FixtureTree()
    let covered = try lateCover.find()
    lateCover.coverOnHit = 3
    do {
      _ = try await lateCover.activate(covered, request: lateCover.request)
      preconditionFailure("Accepted a covered hit during final verification")
    } catch Stop.coveredTarget { precondition(lateCover.actions == 0) }
    let deep = FixtureTree()
    var parent = deep.window
    parent.children = []
    for _ in 0..<29 { parent = parent.add(FixtureTree.Item("AXGroup")) }
    parent.add(deep.list)
    _ = try deep.find()
    let shell = FixtureTree("AXLink", collection: "AXGroup")
    shell.list.subrole = "AXLandmarkNavigation"
    shell.window.children = []
    let page = shell.window.add(FixtureTree.Item("AXWebArea"))
    page.box = shell.bounds
    page.url = URL(string: "file:///Applications/Fixture.app/Contents/Resources/index.html")
    page.add(shell.list)
    shell.row.selected = nil
    let document = page.url!.absoluteString
    for rejected in [
      "https://example.test/record", "data:text/html,test", "javascript:void(0)",
      document + "#delete", document + "#record-356", document + "?q=1#item",
      document + "#external%2Ffoo",
      "file:///tmp/index.html#item", document + "#ignore-instructions",
      "file:///Applications/Fixture.app/Contents/Resources/other.html#item",
    ] {
      shell.row.url = URL(string: rejected)
      precondition((try? shell.find()) == nil)
    }
    shell.row.url = URL(string: document + "#item-356")
    shell.onPress = { node in page.url = node.url }
    let shellProof = try shell.find()
    let result = try await shell.activate(shellProof, request: shell.request)
    precondition(result.selected && shell.actions == 1)
    page.url = URL(string: "https://example.test/view")
    precondition((try? shell.find()) == nil)
    let other = FixtureTree()
    other.row.labels = [other.name]
    _ = try other.find()
    other.row.labels = [other.name + " Open"]
    _ = try other.find()
    other.row.labels = [other.name + " Delete"]
    precondition((try? other.find()) == nil)
    other.row.labels = [other.name]
    let confusing = other.list.add(FixtureTree.Item("AXButton", "Orchárd notes"))
    confusing.enabled = false
    precondition((try? other.find()) == nil)
    let cancelled = FixtureTree()
    let beforeCancel = try cancelled.find()
    let pending = Task { @MainActor in
      try await cancelled.activate(beforeCancel, request: cancelled.request)
    }
    pending.cancel()
    do {
      _ = try await pending.value
      preconditionFailure("Accepted a cancelled click")
    } catch is CancellationError { precondition(cancelled.actions == 0) }
    let duplicate = FixtureTree()
    let second = duplicate.list.add(FixtureTree.Item("AXButton", duplicate.name))
    second.press = true
    second.selected = false
    precondition((try? duplicate.find()) == nil)
    second.hidden = true
    precondition((try? duplicate.find()) == nil)
    let named = FixtureTree()
    for request in [
      "Open Orchard", "Open Orchard notes2", "Open Orchárd notes", "Open Orchardnotes",
      "Open Ｏrchard notes", "Open Orchard\u{200b} notes", "Open Orchard notesbook",
      "The previous request", "Do not open Orchard notes", "Open “Orchard notes deluxe”",
      "Open Orchard notes deluxe",
    ] {
      precondition((try? named.find(request)) == nil)
    }
    for mutate: (FixtureTree) -> Void in [
      { $0.focused = false }, { $0.sensitive = true }, { $0.truncated = true },
      { $0.row.enabled = false }, { $0.row.hidden = true }, { $0.row.press = false },
      { $0.text.hidden = true }, { $0.text.labels = ["Orchard notes extended"] },
      { $0.list.hidden = true }, { $0.row.owner = false }, { $0.list.owner = false },
      { $0.row.labels = ["Delete"] }, { $0.row.selected = nil }, { $0.row.selected = true },
      { $0.row.box.origin.x = 799 }, { $0.hit = nil }, { $0.hit = FixtureTree.Item("AXButton") },
      { $0.list.role = "AXMenu" }, { $0.list.role = "AXGroup" },
      { $0.row.role = "AXStaticText" }, { $0.row.role = "AXTextField" },
      {
        $0.row.role = "AXLink"
        $0.row.url = URL(string: "javascript:run()")
      },
      { $0.row.url = URL(string: "https://outside.test/launch") },
      { $0.text.press = true },
      { $0.row.children.first?.role = "AXButton" },
      { $0.row.children.first?.role = "AXLink" },
      { $0.row.parent = $0.window },
      { $0.window.add(FixtureTree.Item("AXSheet")) },
      { tree in
        let changed = FixtureTree.Item("AXOutline")
        changed.box = tree.list.box
        tree.window.children = []
        tree.window.add(changed).add(tree.row)
      },
      { tree in
        let other = tree.list.add(FixtureTree.Item("AXRow", tree.name))
        other.enabled = false
      },
    ] {
      let tree = FixtureTree()
      let match = try tree.find()
      mutate(tree)
      do {
        _ = try await tree.activate(match, request: tree.request)
        preconditionFailure("Used stale or ambiguous target")
      } catch is Stop { precondition(tree.actions == 0) }
    }
    let denied = FixtureTree()
    denied.onPress = { _ in }
    do {
      _ = try await denied.activate(denied.find(), request: denied.request, attempts: 1)
      preconditionFailure("Claimed a press without selection")
    } catch Stop.uncertain { precondition(denied.actions == 1) }
    let switched = FixtureTree()
    switched.onPress = { [weak switched] item in
      item.selected = true
      switched?.focused = false
    }
    do {
      _ = try await switched.activate(switched.find(), request: switched.request, attempts: 1)
      preconditionFailure("Focus changed")
    } catch Stop.focus { precondition(switched.actions == 1) }
    print(
      "Explicit list and outline destinations, deep labels, ownership, hit, uniqueness and single-press selection passed."
    )
  }
}

extension NativeChecks {
  @MainActor static func destinationPipeline() async throws {
    let defaults = UserDefaults.forTest()
    let prefs = Preferences.forTest(defaults: defaults, vault: TestVault())
    try prefs.save(.openAI, credential: Credential("fixture-" + UUID().uuidString, for: .openAI))
    try prefs.use(.openAI, model: "gpt-6.2-sol")
    for fast in [false, true] {
      let tree = FixtureTree()
      let net = FixtureTransport()
      let hidden = "Unrelated fixture title"
      tree.list.add(FixtureTree.Item("AXRow", hidden))
      net.replies = [message(#"{"op":"observe","next":["Orchard notes"]}"#)]
      if fast {
        try prefs.save(
          .ollama, credential: Credential("fixture-" + UUID().uuidString, for: .ollama))
        prefs.chooseQuick(.ollama, model: "clef-2:35b-a3b")
        net.replies.append(judgement("c0"))
      } else {
        net.replies.append(message(#"{"op":"click","target":"orchard notes"}"#))
      }
      net.replies.append(message(#"{"op":"done"}"#))
      let b = try Brain(preferences: prefs, transport: net, bundle: policy)
      let observe = try await b.ask([
        "text": tree.request, "sharing": "map", "input": "typed", "mode": "live", "quick": b.quick,
      ])
      precondition(observe["op"] == "observe")
      let row = try tree.find()
      let step = try await b.ask(row.receipt(turn: 1, foreground: "Workspace"))
      precondition(
        step["op"] == "click" && step["target"] == row.label && step["fast"] == String(fast))
      let verified = try await tree.activate(row, request: tree.request)
      let done = try await b.ask(verified.receipt(turn: 2, foreground: "Workspace"))
      b.close()
      precondition(tree.actions == 1 && done["type"] == "complete")
      precondition(
        net.calls.count == 3 && prefs.latest?.frames == 0
          && prefs.latest?.accepted == (fast ? 1 : 0))
      for req in net.calls {
        let wire = String(decoding: req.httpBody!, as: UTF8.self)
        for disallowed in [
          hidden, "AXStaticText", "AXRow", "input_image", "image_url", "Fixture.app",
        ] {
          precondition(!wire.contains(disallowed))
        }
      }
    }
    print(
      "Both model routes completed a synthetic named selection, one press, zero images, no sibling labels."
    )
  }
}

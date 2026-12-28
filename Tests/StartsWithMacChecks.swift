import AppKit

/// The list macOS keeps, as far as Saga needs it.
@MainActor private final class LoginList {
  var state = StartsWithMac.State.off
  var broken = false
  var said = [String]()
  var list: StartsWithMac.List {
    .init(
      state: { self.state },
      add: {
        self.said.append("add")
        if self.broken { throw Stop.unconfirmed }
        self.state = .on
      },
      remove: {
        self.said.append("remove")
        self.state = .off
      },
      open: { self.said.append("open") })
  }
}

extension NativeChecks {
  /// Saga puts itself among what starts with the Mac once, and never against somebody's no.
  @MainActor static func startsWithMacChecks() async throws {
    let place = URL(fileURLWithPath: "/Applications/Saga.app")
    func make(_ mac: LoginList, _ kept: UserDefaults, at app: URL? = nil) -> StartsWithMac {
      StartsWithMac(app: app ?? place, list: mac.list, defaults: kept)
    }
    // A copy in Downloads, one that macOS runs from a hidden place, and one that was just built.
    for path in ["/Users/x/Downloads/Saga.app", "/private/var/folders/a/AppTranslocation/b/d/Saga.app", "/x/dist/Saga.app"] {
      let (mac, kept) = (LoginList(), UserDefaults.forTest())
      let start = make(mac, kept, at: URL(fileURLWithPath: path))
      start.begin()
      start.set(true)
      try require(!start.offered && mac.said.isEmpty && kept.object(forKey: StartsWithMac.chosen) == nil)
    }
    let home = URL(fileURLWithPath: NSHomeDirectory() + "/Applications/Saga.app")
    try require(make(LoginList(), .forTest(), at: home).offered && !StartsWithMac.shared.offered)

    // Once, and only when everything is set up.
    let (mac, kept) = (LoginList(), UserDefaults.forTest())
    var start = make(mac, kept)
    start.begin(when: false)
    try require(start.offered && start.state == .off && mac.said.isEmpty)
    start.begin()
    try require(start.state == .on && mac.said == ["add"])
    start = make(mac, kept)
    start.begin()
    try require(start.state == .on && mac.said == ["add"])
    // Somebody takes it out in System Settings, or switches it off there.
    for no in [StartsWithMac.State.off, .refused] {
      mac.state = no
      start = make(mac, kept)
      start.begin()
      try require(start.state == no && mac.said == ["add"])
    }
    // Switching it on again is macOS' own question then, so its page opens.
    start.set(true)
    try require(start.state == .refused && mac.said == ["add", "open"])
    mac.state = .on
    start.refresh()
    try require(start.state == .on)
    start.set(false)
    try require(start.state == .off && mac.said == ["add", "open", "remove"])
    make(mac, kept).begin()
    start.set(true)
    try require(start.state == .on && mac.said == ["add", "open", "remove", "add"])

    // A no from before Saga ever asked counts too.
    let (refused, new) = (LoginList(), UserDefaults.forTest())
    refused.state = .refused
    make(refused, new).begin()
    refused.state = .off
    make(refused, new).begin()
    try require(refused.said.isEmpty)
    // Somebody put it there themselves, and takes it out again later.
    let (theirs, first) = (LoginList(), UserDefaults.forTest())
    theirs.state = .on
    _ = make(theirs, first)
    theirs.state = .off
    make(theirs, first).begin()
    try require(theirs.said.isEmpty)
    // A Mac that couldn't do it is asked again at the next start, not over and over in this one.
    let (broken, later) = (LoginList(), UserDefaults.forTest())
    broken.broken = true
    start = make(broken, later)
    start.begin()
    start.begin()
    try require(start.state == .off && broken.said == ["add"])
    broken.broken = false
    make(broken, later).begin()
    try require(broken.state == .on && broken.said == ["add", "add"])

    // What macOS says when it opens Saga by itself.
    func opened(_ kind: AEEventID, _ why: OSType?) -> NSAppleEventDescriptor {
      let event = NSAppleEventDescriptor(
        eventClass: kCoreEventClass, eventID: kind, targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
      if let why { event.setParam(.init(enumCode: why), forKeyword: keyAEPropData) }
      return event
    }
    try require(StartsWithMac.isLogin(opened(kAEOpenApplication, keyAELaunchedAsLogInItem)))
    try require(!StartsWithMac.isLogin(opened(kAEOpenApplication, nil)))
    try require(!StartsWithMac.isLogin(opened(kAEOpenApplication, keyAELaunchedAsServiceItem)))
    try require(!StartsWithMac.isLogin(opened(kAEReopenApplication, keyAELaunchedAsLogInItem)))
    print("Saga starts with the Mac once it is set up, and stays away when somebody says so.")
  }
}

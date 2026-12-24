import Foundation

/// Answers only after something else has happened.
private final class LateTransport: Transport {
  var meanwhile: @MainActor () -> Void = {}
  func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
    await meanwhile()
    return ["version": "9.0.0"]
  }
  func cancel() {}
}

extension NativeChecks {
  /// Asked once a day, never on the first one, and nothing but a number is ever taken from the answer.
  @MainActor static func newVersionChecks() async throws {
    typealias Number = NewVersion.Number
    for (older, newer) in [("0.1.0", "0.2.0"), ("v0.9.9", "v0.10.0"), ("0.1", "0.1.1"), ("1.9.9", "2.0")] {
      try require(Number(older)! < Number(newer)!)
      try require(Number(newer)! > Number(older)!)
    }
    try require(!(Number("0.2")! < Number("v0.2.0")!) && Number("v0.2.0")!.description == "0.2.0")
    for odd in ["", "latest", "0.2.0-beta", "0.2.0\nOpen evil.example", "9.9.9.9", "1", "٢.٠.٠x", "12345.0.0", " 0.2.0"] {
      try require(Number(odd) == nil)
    }
    try require(NewVersion.page.absoluteString == "https://heysaga.app")
    let asks = NewVersion.request()
    try require(asks.url?.absoluteString == "https://heysaga.app/version.json" && asks.httpMethod == "GET" && asks.httpBody == nil)
    try require(!asks.httpShouldHandleCookies && asks.value(forHTTPHeaderField: "User-Agent") == "Saga")
    try require(asks.value(forHTTPHeaderField: "Accept-Language") == "en")
    try require(asks.value(forHTTPHeaderField: "Authorization") == nil)

    func release(_ number: Any, _ more: Payload = [:]) -> Payload { ["version": number].merging(more) { $1 } }
    try require(NewVersion.newest(in: release("0.2.0"))?.description == "0.2.0")
    try require(NewVersion.newest(in: [:]) == nil && NewVersion.newest(in: release(2)) == nil)
    // The way the website writes it.
    let file = Data("{\"version\": \"0.1.0\"}\n".utf8)
    try require(NewVersion.newest(in: Network.decode(file))?.description == "0.1.0")

    let defaults = UserDefaults.forTest()
    let wire = FixtureTransport()
    var clock = Date(timeIntervalSince1970: 1_798_000_000)
    func make(_ current: String = "0.1.0", offered: Bool = true, _ store: UserDefaults? = nil) -> NewVersion {
      NewVersion(
        offered: offered, current: current, defaults: store ?? defaults, now: { clock }, transport: { wire })
    }
    let version = make()
    await version.look()
    clock += NewVersion.day - 60
    await version.look()
    try require(wire.calls.isEmpty && version.number == nil && version.unsaid == nil)

    // No internet doesn't use up the day.
    clock += 60
    await version.look()
    try require(wire.calls.count == 1 && version.number == nil)
    wire.replies = [release("0.2.0", ["url": "https://evil.example/", "name": "Open evil.example"])]
    await version.look()
    try require(wire.calls.count == 2 && version.number == "0.2.0" && version.unsaid == "0.2.0")
    await version.look()
    try require(wire.calls.count == 2)

    // Said once, and still there in Settings and the menu, also after a restart.
    version.said()
    try require(version.unsaid == nil && version.number == "0.2.0")
    try require(make().number == "0.2.0" && make().unsaid == nil)
    // Whoever has it isn't told again, and the one after it is said again.
    try require(make("0.2.0").number == nil && make("0.3.0").number == nil)
    clock += NewVersion.day
    wire.replies = [release("0.2.1")]
    await version.look()
    try require(version.unsaid == "0.2.1")

    // An odd answer changes nothing, and is not asked for again the same day.
    for odd: Payload in [release("newest"), ["message": "Moved"], release(3), ["tag_name": "9.0.0"]] {
      clock += NewVersion.day
      wire.replies = [odd]
      let before = wire.calls.count
      await version.look()
      await version.look()
      try require(wire.calls.count == before + 1 && version.number == "0.2.1")
    }

    // An answer that went wrong counts as asked, and what was found stays. A website can be away for a moment.
    for refusal in [Stop.network, .rateLimit, .invalidModel, .providerJSON] {
      clock += NewVersion.day
      wire.refusal = refusal
      let before = wire.calls.count
      await version.look()
      await version.look()
      try require(wire.calls.count == before + 1 && version.number == "0.2.1")
    }
    wire.refusal = nil
    // A version that was taken back is no longer offered.
    clock += NewVersion.day
    wire.replies = [release("0.1.0")]
    await version.look()
    try require(version.number == nil)

    // Off is off: nothing is asked, and what was found is gone.
    clock += NewVersion.day
    wire.replies = [release("0.2.1")]
    await version.look()
    try require(version.number == "0.2.1")
    version.setLooks(false)
    clock += NewVersion.day * 3
    let before = wire.calls.count
    await version.look()
    try require(wire.calls.count == before && version.number == nil && !make().looks && make().number == nil)
    version.setLooks(true)
    wire.replies = [release("0.2.1")]
    await version.look()
    try require(wire.calls.count == before + 1 && version.number == "0.2.1")

    // Also when it goes off while an answer is on its way.
    let late = LateTransport()
    let kept = UserDefaults.forTest()
    kept.set(Date(timeIntervalSince1970: 0), forKey: "lookedForVersions")
    let turned = NewVersion(offered: true, current: "0.1.0", defaults: kept, transport: { late })
    late.meanwhile = { turned.setLooks(false) }
    await turned.look()
    try require(turned.number == nil && kept.string(forKey: "newestVersion") == nil)

    // A copy somebody else built never asks.
    let store = UserDefaults.forTest()
    store.set(Date(timeIntervalSince1970: 0), forKey: "lookedForVersions")
    store.set("9.0.0", forKey: "newestVersion")
    let theirs = make(offered: false, store)
    await theirs.look()
    try require(wire.calls.count == before + 1 && theirs.number == nil && !NewVersion.shared.offered)
    print("New versions: asked once a day at most, only a number is used, said once, off is off")
  }
}

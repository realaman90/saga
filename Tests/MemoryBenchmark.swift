import Foundation

// Optional synthetic workload. Includes label validation and the actor hop,
// excludes the provider and all desktop input. Numbers are diagnostic only.
extension NativeChecks {
  static func memoryBenchmark() async throws {
    let files = try memoryFiles()
    defer { try? FileManager.default.removeItem(at: files.root.deletingLastPathComponent()) }
    let database = try MemoryDatabase(files)
    let stamp = Int64(Date().timeIntervalSince1970)
    func tag(_ number: Int) -> String {
      var index = number
      var label = "Maple"
      for _ in 0..<4 {
        label.append(Character(Unicode.Scalar(97 + index % 26)!))
        index /= 26
      }
      return label
    }
    let clock = ContinuousClock()
    func elapsed(_ start: ContinuousClock.Instant) -> Double {
      let duration = (clock.now - start).components
      return Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15
    }
    let start = clock.now
    try database.transaction {
      for n in 0..<10000 {
        guard
          let fact = MemoryFact(
            topic: tag(n) + " storyboards", value: "Paperleaf",
            alias: tag(n) + " drafts")
        else { throw MemoryError.invalid }
        try database.save(fact, basis: .explicit, at: stamp)
      }
    }
    print("Memory benchmark · synthetic entries 10000 · seed ms \(elapsed(start))")
    let render = clock.now
    try database.transaction { try database.render(files) }
    print("Memory benchmark · first wiki build ms \(elapsed(render))")
    let store = MemoryStore(files: files)
    for (name, question) in [
      ("alias", { (i: Int) in "What do I use for " + tag(i) + " drafts?" }),
      ("reordered", { (i: Int) in "What do I use for storyboards on " + tag(i) + "?" }),
      ("unrelated", { (_: Int) in "Which tool do I usually use for new sketches?" }),
    ] {
      var times = [Double]()
      for i in 0...100 {
        let n = (i * 977 + 42) % 10000
        let text = question(n)
        let began = clock.now
        let result = try await store.hint(for: text)
        let ms = elapsed(began)
        let valid =
          name == "unrelated" ? result == nil : result?["topic"] == tag(n) + " storyboards"
        guard valid else { throw MemoryError.invalid }
        if i == 0 {
          print("Memory benchmark · \(name) first query ms \(ms)")
        } else {
          times.append(ms)
        }
      }
      times.sort()
      print("Memory benchmark · \(name) 100 queries ms median \(times[49]) p95 \(times[94])")
    }
    let fact = MemoryFact(topic: tag(42) + " storyboards", value: "Newleaf")!
    let wrote = clock.now
    try await store.save(fact)
    let saved = elapsed(wrote)
    let refresh = clock.now
    try await store.flush()
    let fresh = elapsed(refresh)
    print("Memory benchmark · correction commit ms \(saved) · one wiki update ms \(fresh)")
    let corrected = try await store.hint(for: "What do I use for " + tag(42) + " storyboards?")
    guard corrected?["value"] == "Newleaf" else { throw MemoryError.invalid }
  }
}

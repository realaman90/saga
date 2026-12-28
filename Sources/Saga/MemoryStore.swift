import Foundation

// Serialize all database work away from AppKit. A small durable update to the
// index is visible on the next request, even if the app quits before idle time.
actor MemoryStore {
  struct Snapshot: Sendable {
    let pages: [MemoryPage]
    let tasks: [TaskRecord]
    var asks = [AskedLine]()
    var wordings = [LearnedWording]()
    let pending: Int
    let wikiReady: Bool
  }

  private let files: MemoryFiles
  private let clock: @Sendable () -> Int64
  private var database: MemoryDatabase?
  private var lastCleanup: Int64?
  private var writing: Task<Void, Never>?

  init(
    files: MemoryFiles = .local,
    clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) }
  ) {
    self.files = files
    self.clock = clock
  }

  private func open() throws -> MemoryDatabase {
    try Task.checkCancellation()
    let db = try database ?? MemoryDatabase(files)
    database = db
    let now = clock()
    if lastCleanup == nil || now - (lastCleanup ?? now) >= 3600 || now < (lastCleanup ?? now) {
      try db.transaction { try db.expire(at: now) }
      lastCleanup = now
      schedule()
    }
    return db
  }

  private func schedule() {
    writing?.cancel()
    writing = Task(priority: .utility) { [weak self] in
      try? await Task.sleep(for: .milliseconds(850))
      guard !Task.isCancelled else { return }
      try? await self?.flush()
    }
  }

  /// Takes out what is past its time. It never makes a memory that isn't there yet.
  func expire() throws {
    guard database != nil || FileManager.default.fileExists(atPath: files.database.path) else { return }
    lastCleanup = nil
    _ = try open()
  }

  func flush(rebuild: Bool = false) throws {
    let db = try open()
    try db.transaction { try db.render(files, rebuild: rebuild) }
  }

  func snapshot() throws -> Snapshot {
    if database == nil && !FileManager.default.fileExists(atPath: files.database.path) {
      return Snapshot(pages: [], tasks: [], pending: 0, wikiReady: true)
    }
    let db = try open()
    let synced = (try? flush()) != nil
    return try Snapshot(
      pages: db.all(), tasks: db.tasks(), asks: db.asks(at: clock()),
      wordings: db.wordings(), pending: db.pending(), wikiReady: synced)
  }

  func wiki() throws -> URL {
    try flush(rebuild: true)
    return files.wiki
  }

  func hint(for text: String, recent: [[String: String]] = []) throws -> [String: String]? {
    guard MemoryFact.eligibleQuery(text, recent: recent) else { return nil }
    return try open().lookup(text)
  }

  func save(_ fact: MemoryFact, replacing: MemoryPage? = nil, adding: Bool = false) throws {
    let db = try open()
    try db.transaction {
      try Task.checkCancellation()
      try db.save(fact, basis: .explicit, at: clock(), replacing: replacing, adding: adding)
    }
    schedule()
  }

  func remember(_ fact: MemoryFact) throws {
    let db = try open()
    try db.transaction {
      try Task.checkCancellation()
      try db.remember(fact, at: clock())
    }
    schedule()
  }

  @discardableResult
  func learn(_ event: MemoryEvidence) throws -> Bool {
    let db = try open()
    let saved = try db.transaction {
      try Task.checkCancellation()
      return try db.record(event, at: clock())
    }
    schedule()
    return saved
  }

  func method(for key: String) throws -> [String]? {
    try open().method(for: key, at: clock())
  }

  @discardableResult
  func recordTask(_ trace: TaskTrace, outcome: TaskRecord.Outcome, methodKey: String?) throws
    -> Bool
  {
    let db = try open()
    let saved = try db.transaction {
      try Task.checkCancellation()
      return try db.record(trace, outcome: outcome, methodKey: methodKey, at: clock())
    }
    if saved { schedule() }
    return saved
  }

  func forgetTask(_ id: UUID) throws {
    let db = try open()
    try db.transaction { try db.forgetTask(id) }
    try flush()
  }

  // MARK: Words that worked before

  func wordings() throws -> [LearnedWording] {
    guard database != nil || FileManager.default.fileExists(atPath: files.database.path) else {
      return []
    }
    return try open().wordings()
  }

  func keepWordings(_ wordings: [LearnedWording], without old: [LearnedWording.ID] = []) throws {
    let db = try open()
    try db.transaction {
      try Task.checkCancellation()
      try db.forget(old)
      try db.keep(wordings, at: clock())
    }
  }

  func usedWordings(_ ids: [LearnedWording.ID]) throws {
    let db = try open()
    try db.transaction { try db.used(ids, at: clock()) }
  }

  func forgetWordings(_ ids: [LearnedWording.ID]) throws {
    let db = try open()
    try db.transaction { try db.forget(ids) }
  }

  // MARK: What the person asked

  func recordAsk(_ line: (Int64) -> AskedLine?) throws {
    guard let line = line(clock()) else { return }
    let db = try open()
    try db.transaction {
      try Task.checkCancellation()
      try db.record(line)
    }
  }

  /// The earlier requests someone means by "like yesterday". Nil when they don't mean any.
  func lookBack(
    _ text: String, recent: [[String: String]] = [], skipping: [String] = [],
    calendar: Calendar = .current
  ) throws -> LookBack? {
    let now = Date(timeIntervalSince1970: TimeInterval(clock()))
    guard let wish = LookBack.Wish(text, recent: recent, now: now, calendar: calendar) else {
      return nil
    }
    // An app that was skipped later stays out of requests too.
    let asks = try open().asks(at: clock()).filter { line in
      !line.apps.contains { PrivacyFilter.isExcludedBundle($0, customExcluded: skipping) }
    }
    return LookBack.find(wish, in: asks, now: now, calendar: calendar)
  }

  /// Forgets the line, and the task that was saved with it.
  func forgetAsks(_ ids: [UUID]) throws {
    guard !ids.isEmpty else { return }
    let db = try open()
    try db.transaction {
      for id in ids {
        try db.forgetAsk(id)
        do { try db.forgetTask(id) } catch MemoryError.conflict {}
      }
    }
    try flush()
  }

  func forgetAsks(app bundle: String) throws -> Int {
    let key = bundle.lowercased()
    guard !key.isEmpty, FileManager.default.fileExists(atPath: files.database.path) else { return 0 }
    let ids = try open().asks(at: clock()).filter { $0.apps.contains(key) }.map(\.id)
    try forgetAsks(ids)
    return ids.count
  }

  // A whole day at once. One that is already gone is fine.
  func forgetTasks(_ ids: [UUID]) throws {
    guard !ids.isEmpty else { return }
    let db = try open()
    try db.transaction {
      for id in ids { do { try db.forgetTask(id) } catch MemoryError.conflict {} }
    }
    try flush()
  }

  func clearTasks() throws {
    let db = try open()
    try db.transaction { try db.clearTasks() }
    try flush()
  }

  func forget(_ page: MemoryPage) throws {
    let db = try open()
    try db.transaction { try db.forget(page) }
    try flush()
  }

  // Undo for `forget`: the fact comes back as it was, a habit still a habit.
  func restore(_ page: MemoryPage) throws {
    let db = try open()
    try db.transaction {
      try db.save(
        page.fact, basis: page.basis, at: page.updated, count: page.count, adding: true)
    }
    schedule()
  }

  func clear() throws {
    let db = try open()
    try db.transaction { try db.clear() }
    try flush(rebuild: true)
  }
}

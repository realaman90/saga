import CryptoKit
import Foundation
import SQLite3

// Accessed only by the MemoryStore actor. The exact index is persistent.
// Full-text terms live in a temporary in-memory database so superseded terms
// don't survive a correction in a separate full-text file.
final class MemoryDatabase {
  private let db: OpaquePointer
  private var indexed = false
  private var salt = ""

  init(_ files: MemoryFiles) throws {
    try files.prepare()
    var handle: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW
    guard sqlite3_open_v2(files.database.path, &handle, flags, nil) == SQLITE_OK, let handle else {
      sqlite3_close(handle)
      throw MemoryError.unavailable
    }
    db = handle
    sqlite3_busy_timeout(db, 100)
    guard let version = try rows("PRAGMA user_version").first?.first,
      version == "0" || version == "1"
    else { throw MemoryError.unavailable }
    try script(
      """
      PRAGMA trusted_schema = OFF;
      PRAGMA foreign_keys = ON;
      PRAGMA secure_delete = ON;
      PRAGMA temp_store = MEMORY;
      PRAGMA journal_mode = DELETE;
      PRAGMA synchronous = FULL;
      BEGIN IMMEDIATE;
      CREATE TABLE IF NOT EXISTS pages (
        id INTEGER PRIMARY KEY AUTOINCREMENT, slot TEXT UNIQUE NOT NULL, topic TEXT NOT NULL,
        value TEXT NOT NULL, alias TEXT NOT NULL, kind TEXT NOT NULL, basis TEXT NOT NULL,
        updated INTEGER NOT NULL, count INTEGER NOT NULL);
      CREATE INDEX IF NOT EXISTS byAge ON pages(basis,updated);
      CREATE TABLE IF NOT EXISTS labels (
        term TEXT NOT NULL, page INTEGER NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
        label TEXT NOT NULL, PRIMARY KEY(term,page));
      CREATE INDEX IF NOT EXISTS byPage ON labels(page);
      CREATE TABLE IF NOT EXISTS metadata (id INTEGER PRIMARY KEY, salt TEXT NOT NULL);
      INSERT OR IGNORE INTO metadata VALUES (1,hex(randomblob(16)));
      CREATE TABLE IF NOT EXISTS candidates (
        slot TEXT PRIMARY KEY, choice TEXT NOT NULL, count INTEGER NOT NULL, updated INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS received (task TEXT PRIMARY KEY, updated INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS dirty (id INTEGER PRIMARY KEY);
      CREATE TABLE IF NOT EXISTS task_records (
        task TEXT PRIMARY KEY, updated INTEGER NOT NULL, outcome TEXT NOT NULL,
        steps TEXT NOT NULL, method TEXT NOT NULL, earlier INTEGER NOT NULL DEFAULT 0);
      CREATE INDEX IF NOT EXISTS byMethod ON task_records(method,updated);
      CREATE TABLE IF NOT EXISTS asks (
        id TEXT PRIMARY KEY, at INTEGER NOT NULL, words TEXT NOT NULL, app TEXT NOT NULL,
        apps TEXT NOT NULL, steps TEXT NOT NULL, ending TEXT NOT NULL, echo TEXT NOT NULL);
      CREATE INDEX IF NOT EXISTS byAsked ON asks(at);
      CREATE TABLE IF NOT EXISTS wordings (
        id TEXT PRIMARY KEY, entry TEXT NOT NULL, used INTEGER NOT NULL);
      PRAGMA user_version = 1;
      COMMIT;
      """)
    guard let value = try rows("SELECT salt FROM metadata WHERE id=1").first?.first,
      value.count == 32
    else { throw MemoryError.invalid }
    salt = value
    // An odd line must not keep the notebook shut. What is left is tried again the next time.
    try? forgetCodes()
    try? shortenAsks()
  }

  /// Before 0.1.1 a code said in words could be kept as a fact. No page can be made of it any more, so
  /// it would keep the others from showing. An older Saga can add one again, so this looks every time.
  private func forgetCodes() throws {
    let codes = try rows("SELECT id,topic,value,alias FROM pages")
      .filter { MemoryFact.holdsCode(Array($0.dropFirst())) }.compactMap { Int64($0[0]) }
    guard !codes.isEmpty else { return }
    try transaction { for id in codes { try remove(id) } }
  }

  /// The same for what was asked, and for whole addresses in it. Once is enough here.
  private func shortenAsks() throws {
    let done = "SELECT 1 FROM sqlite_master WHERE type='table' AND name='asks_shorter'"
    guard try rows(done).isEmpty else { return }
    try transaction {
      for id in try rows("SELECT id FROM asks").map({ $0[0] }) {
        // One that can't be read would keep the others from showing, too.
        let old = (try? rows("SELECT words FROM asks WHERE id=?", [id]))?.first?.first
        let words = old.flatMap { AskedLine.keepable($0) }
        if words == nil { try rows("DELETE FROM asks WHERE id=?", [id]) }
        if let words, words != old { try rows("UPDATE asks SET words=? WHERE id=?", [words, id]) }
      }
      try script("CREATE TABLE asks_shorter (done INTEGER)")
    }
  }

  // Pending choices need equality counts, not a readable history of the
  // first and second launch. The salt is local to this library.
  private func token(_ value: String) -> String {
    Data(SHA256.hash(data: Data((salt + value).utf8))).base64EncodedString()
  }

  deinit { sqlite3_close(db) }

  private func script(_ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw MemoryError.unavailable }
  }

  func transaction<T>(_ block: () throws -> T) throws -> T {
    try script("BEGIN IMMEDIATE")
    do {
      let result = try block()
      try script("COMMIT")
      return result
    } catch {
      try? script("ROLLBACK")
      throw error
    }
  }

  @discardableResult
  private func rows(_ sql: String, _ arguments: [String] = []) throws -> [[String]] {
    var raw: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &raw, nil) == SQLITE_OK, let statement = raw else {
      throw MemoryError.unavailable
    }
    defer { sqlite3_finalize(statement) }
    guard sqlite3_bind_parameter_count(statement) == Int32(arguments.count) else {
      throw MemoryError.invalid
    }
    let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (i, argument) in arguments.enumerated() {
      guard sqlite3_bind_text(statement, Int32(i + 1), argument, -1, copy) == SQLITE_OK else {
        throw MemoryError.unavailable
      }
    }
    var table = [[String]]()
    while true {
      switch sqlite3_step(statement) {
      case SQLITE_ROW:
        var row = [String]()
        for column in 0..<sqlite3_column_count(statement) {
          guard let text = sqlite3_column_text(statement, column),
            sqlite3_column_bytes(statement, column) <= 1024,
            let value = String(
              validatingUTF8: UnsafeRawPointer(text).assumingMemoryBound(to: CChar.self)),
            value.utf8.count == sqlite3_column_bytes(statement, column)
          else { throw MemoryError.invalid }
          row.append(value)
        }
        table.append(row)
      case SQLITE_DONE: return table
      default: throw MemoryError.unavailable
      }
    }
  }

  private let columns = "p.id,p.topic,p.value,p.alias,p.kind,p.basis,p.updated,p.count"

  private func page(_ row: [String]) throws -> MemoryPage {
    guard row.count >= 8, let id = Int64(row[0]), id > 0,
      let kind = MemoryFact.Kind(rawValue: row[4]), let basis = MemoryPage.Basis(rawValue: row[5]),
      let time = Int64(row[6]), time >= 0, let count = Int(row[7]), count > 0,
      basis != .repeated || count >= 3,
      let fact = MemoryFact(
        topic: row[1], value: row[2],
        alias: row[3].isEmpty ? nil : row[3], kind: kind)
    else { throw MemoryError.invalid }
    return MemoryPage(id: id, fact: fact, basis: basis, updated: time, count: count)
  }

  func all() throws -> [MemoryPage] {
    try rows("SELECT \(columns) FROM pages p ORDER BY updated DESC,id DESC").map(page)
  }

  func pending() throws -> Int {
    try Int(rows("SELECT count(*) FROM candidates").first?.first ?? "") ?? 0
  }

  private func existing(_ slot: String) throws -> MemoryPage? {
    try rows("SELECT \(columns) FROM pages p WHERE slot=?", [slot]).first.map(page)
  }

  private func remove(_ id: Int64) throws {
    let ids = [String(id)]
    if indexed { try rows("DELETE FROM temp.ranked WHERE rowid=?", ids) }
    try rows("DELETE FROM pages WHERE id=?", ids)
    try rows("INSERT OR IGNORE INTO dirty VALUES (0),(?)", ids)
  }

  func forget(_ old: MemoryPage) throws {
    guard try existing(old.fact.key) == old else { throw MemoryError.conflict }
    try remove(old.id)
    try rows("DELETE FROM candidates WHERE slot=?", [token(old.fact.key)])
  }

  func clear() throws {
    try script(
      """
      INSERT OR IGNORE INTO dirty SELECT id FROM pages;
      DELETE FROM pages;
      DELETE FROM candidates;
      DELETE FROM received;
      DELETE FROM task_records;
      DELETE FROM asks;
      DELETE FROM wordings;
      INSERT OR IGNORE INTO dirty VALUES (0),(-1);
      """)
    if indexed { try rows("DELETE FROM temp.ranked") }
  }

  func expire(at time: Int64) throws {
    let cutoff = String(time - 90 * 86400)
    for row in try rows("SELECT id FROM pages WHERE basis='repeated' AND updated <= ?", [cutoff]) {
      guard let id = Int64(row[0]) else { throw MemoryError.invalid }
      try remove(id)
    }
    try rows("DELETE FROM candidates WHERE updated <= ?", [String(time - 30 * 86400)])
    try rows("DELETE FROM received WHERE updated <= ?", [cutoff])
    try rows("DELETE FROM task_records WHERE updated <= ?", [cutoff])
    if sqlite3_changes(db) != 0 { try taskChanges() }
    try rows("DELETE FROM asks WHERE at <= ?", [String(time - AskedLine.lifetime)])
    try rows("DELETE FROM wordings WHERE used <= ?", [cutoff])
  }

  func save(
    _ fact: MemoryFact, basis: MemoryPage.Basis, at time: Int64, count: Int = 1,
    replacing old: MemoryPage? = nil, adding: Bool = false
  ) throws {
    if adding, try existing(fact.key) != nil { throw MemoryError.conflict }
    if let old {
      guard try existing(old.fact.key) == old else { throw MemoryError.conflict }
      if fact.key != old.fact.key {
        guard try existing(fact.key) == nil else { throw MemoryError.conflict }
        try forget(old)
      }
    }
    try rows("DELETE FROM candidates WHERE slot=?", [token(fact.key)])
    let previous = try existing(fact.key)
    if previous?.fact.topic != fact.topic { try rows("INSERT OR IGNORE INTO dirty VALUES (0)") }
    if let previous {
      try rows("DELETE FROM labels WHERE page=?", [String(previous.id)])
      if indexed { try rows("DELETE FROM temp.ranked WHERE rowid=?", [String(previous.id)]) }
    }
    try rows(
      """
      INSERT INTO pages(slot,topic,value,alias,kind,basis,updated,count) VALUES (?,?,?,?,?,?,?,?)
      ON CONFLICT(slot) DO UPDATE SET topic=excluded.topic,value=excluded.value,alias=excluded.alias,
      kind=excluded.kind,basis=excluded.basis,updated=excluded.updated,count=excluded.count
      """,
      [
        fact.key, fact.topic, fact.value, fact.alias ?? "", fact.kind.rawValue, basis.rawValue,
        String(time), String(count),
      ])
    let id = String(previous?.id ?? sqlite3_last_insert_rowid(db))
    for label in fact.labels {
      try rows(
        "INSERT INTO labels(term,page,label) VALUES (?,?,?)", [MemoryFact.key(label), id, label])
    }
    if indexed {
      try rows(
        "INSERT INTO temp.ranked(rowid,topic,alias) VALUES (?,?,?)",
        [id, fact.key, MemoryFact.key(fact.alias ?? "")])
    }
    try rows("INSERT OR IGNORE INTO dirty VALUES (?)", [id])
  }

  // A correction spoken using a nickname should update the canonical
  // preference. An ambiguous nickname can only be resolved in the editor.
  func remember(_ fact: MemoryFact, at time: Int64) throws {
    let matches = try rows(
      """
      SELECT \(columns) FROM labels l JOIN pages p ON p.id=l.page WHERE l.term=? LIMIT 2
      """, [fact.key])
    guard matches.count < 2 else { throw MemoryError.conflict }
    var replacement = fact
    if let row = matches.first {
      let prior = try page(row)
      guard prior.fact.labels.contains(where: { MemoryFact.key($0) == fact.key }),
        let revised = MemoryFact(
          topic: prior.fact.topic, value: fact.value,
          alias: prior.fact.alias, kind: fact.kind)
      else { throw MemoryError.invalid }
      replacement = revised
    }
    try save(replacement, basis: .explicit, at: time)
  }

  func record(_ item: MemoryEvidence, at time: Int64) throws -> Bool {
    guard item.basis != .explicit, item.fact.kind != .preference else { throw MemoryError.invalid }
    let stamp = String(time)
    try rows("INSERT OR IGNORE INTO received VALUES (?,?)", [item.task.uuidString, stamp])
    guard sqlite3_changes(db) == 1 else { return false }
    let fact = item.fact
    let current = try existing(fact.key)
    if item.basis == .corrected {
      // A verified naming correction supersedes a habit. A preference the
      // user deliberately pinned is editable by an explicit request only.
      guard current?.basis != .explicit else { return false }
      try save(fact, basis: .corrected, at: time)
      return true
    }
    if let current {
      guard current.basis == .repeated else { return false }
      if current.fact.kind == fact.kind
        && MemoryFact.key(current.fact.value) == MemoryFact.key(fact.value)
      {
        try save(current.fact, basis: .repeated, at: time, count: min(current.count, 9999) + 1)
        return true
      }
      // Conflicting evidence immediately withdraws the previous suggestion.
      try remove(current.id)
    }
    let slot = token(fact.key)
    let choice = token(fact.kind.rawValue + " " + MemoryFact.key(fact.value))
    let prior = try rows("SELECT choice,count FROM candidates WHERE slot=?", [slot]).first
    let count = (prior?[0] == choice ? Int(prior?[1] ?? "") ?? 0 : 0) + 1
    if count >= 3 {
      try save(fact, basis: .repeated, at: time, count: count)
      return true
    }
    try rows(
      "INSERT OR REPLACE INTO candidates VALUES (?,?,?,?)", [slot, choice, String(count), stamp])
    try rows(
      "DELETE FROM candidates WHERE rowid IN (SELECT rowid FROM candidates ORDER BY updated DESC,rowid DESC LIMIT -1 OFFSET 256)"
    )
    return false
  }

  // A method lives with the verified task. Deletion or expiry removes
  // both at once. No tokens or search indexes for task text exist on disk.
  private func taskChanges() throws {
    try rows("INSERT OR IGNORE INTO dirty VALUES (-1)")
    if try rows("SELECT 1 FROM task_records LIMIT 1").isEmpty {
      try rows("INSERT OR IGNORE INTO dirty VALUES (0)")
    }
  }

  private func trail(_ text: String) throws -> [TaskEffect] {
    if text.isEmpty { return [] }
    let parts = text.split(separator: ",", omittingEmptySubsequences: false)
    let values = parts.compactMap { TaskEffect(rawValue: String($0)) }
    guard parts.count == values.count, values.count <= 36 else { throw MemoryError.invalid }
    return values
  }

  func tasks() throws -> [TaskRecord] {
    try rows(
      """
      SELECT task,updated,outcome,steps,method,earlier FROM task_records
      ORDER BY updated DESC,rowid DESC LIMIT 200
      """
    ).map { row in
      let steps = try trail(row[3])
      let reusable = !row[4].isEmpty
      guard let id = UUID(uuidString: row[0]), let updated = Int64(row[1]), updated >= 0,
        let outcome = TaskRecord.Outcome(rawValue: row[2]), let earlier = Int(row[5]),
        earlier >= 0, earlier <= Int.max - steps.count,
        outcome != .verified || steps.contains(where: { !$0.inspection }),
        !reusable || (earlier == 0 && outcome == .verified && TaskRecord.canReuse(steps))
      else { throw MemoryError.invalid }
      return TaskRecord(
        id: id, updated: updated, outcome: outcome, steps: steps, reusable: reusable,
        earlier: earlier)
    }
  }

  func record(_ trace: TaskTrace, outcome: TaskRecord.Outcome, methodKey: String?, at time: Int64)
    throws -> Bool
  {
    guard !trace.excluded,
      outcome != .verified || trace.steps.contains(where: { !$0.inspection })
    else { return false }
    let method =
      outcome == .verified && trace.earlier == 0 && !trace.reviewed
        && TaskRecord.canReuse(trace.steps)
      ? methodKey.map { token("task:" + $0) } ?? "" : ""
    let first = try rows("SELECT 1 FROM task_records LIMIT 1").isEmpty
    try rows(
      "INSERT OR IGNORE INTO task_records(task,updated,outcome,steps,method,earlier) VALUES (?,?,?,?,?,?)",
      [
        trace.id.uuidString, String(time), outcome.rawValue,
        trace.steps.map(\.rawValue).joined(separator: ","), method, String(trace.earlier),
      ])
    guard sqlite3_changes(db) == 1 else { return false }
    if first { try rows("INSERT OR IGNORE INTO dirty VALUES (0)") }
    try rows(
      """
      DELETE FROM task_records WHERE rowid IN
      (SELECT rowid FROM task_records ORDER BY updated DESC,rowid DESC LIMIT -1 OFFSET 200)
      """)
    try taskChanges()
    return true
  }

  func method(for key: String, at time: Int64) throws -> [String]? {
    let rows = try rows(
      """
      SELECT DISTINCT steps FROM task_records
      WHERE method=? AND outcome='verified' AND earlier=0 AND updated>? LIMIT 2
      """, [token("task:" + key), String(time - 90 * 86400)])
    // Conflicting ways of doing it are not a clear precedent.
    guard rows.count == 1 else { return nil }
    let steps = try trail(rows[0][0])
    guard TaskRecord.canReuse(steps) else { return nil }
    return steps.map(\.rawValue)
  }

  func forgetTask(_ id: UUID) throws {
    try rows("DELETE FROM task_records WHERE task=?", [id.uuidString])
    guard sqlite3_changes(db) == 1 else { throw MemoryError.conflict }
    try taskChanges()
  }

  func clearTasks() throws {
    try rows("DELETE FROM task_records")
    try taskChanges()
  }

  // What the person asked, for the day pages and "like yesterday". It is searched by reading the
  // lines, so there is no index that could keep a forgotten word, and no copy in the files.
  // Clean-up runs once an hour, so lines past their time are left out here too. One odd line
  // doesn't close the whole notebook.
  func asks(at time: Int64) throws -> [AskedLine] {
    try rows(
      "SELECT id,at,words,app,apps,steps,ending,echo FROM asks WHERE at > ? ORDER BY at DESC,rowid DESC",
      [String(time - AskedLine.lifetime)]
    )
      .compactMap { row in
        guard let id = UUID(uuidString: row[0]), let at = Int64(row[1]), at >= 0, !row[2].isEmpty,
          let ending = AskedLine.Ending(stored: row[6])
        else { return nil }
        return AskedLine(
          id: id, at: at, words: row[2], app: row[3],
          apps: row[4].split(separator: ",").map(String.init), steps: AskStep.steps(stored: row[5]),
          ending: ending, echo: AskedLine.Echo(stored: row[7]))
      }
  }

  func record(_ line: AskedLine) throws {
    // Makes room first, so a line that is taken back again didn't push out another.
    try rows(
      "DELETE FROM asks WHERE rowid IN (SELECT rowid FROM asks ORDER BY at DESC,rowid DESC LIMIT -1 OFFSET ?)",
      [String(AskedLine.most)])
    try rows(
      "INSERT OR IGNORE INTO asks(id,at,words,app,apps,steps,ending,echo) VALUES (?,?,?,?,?,?,?,?)",
      [
        line.id.uuidString, String(line.at), line.words, line.app,
        line.apps.joined(separator: ","),
        AskStep.stored(line.steps), line.ending.stored, line.echo.stored,
      ])
  }

  func forgetAsk(_ id: UUID) throws { try rows("DELETE FROM asks WHERE id=?", [id.uuidString]) }

  // Words that worked before. They are only for doing the same again on this Mac, so they aren't in
  // the files and never in a request.
  func wordings() throws -> [LearnedWording] {
    try rows("SELECT entry FROM wordings ORDER BY used DESC,rowid DESC").compactMap {
      LearnedWording(json: $0[0])
    }
  }

  func keep(_ wordings: [LearnedWording], at time: Int64) throws {
    for one in wordings {
      try rows(
        "INSERT OR REPLACE INTO wordings VALUES (?,?,?)", [one.id, one.json, String(time)])
    }
    try rows(
      "DELETE FROM wordings WHERE rowid IN (SELECT rowid FROM wordings ORDER BY used DESC,rowid DESC LIMIT -1 OFFSET 300)"
    )
  }

  func used(_ wordings: [LearnedWording.ID], at time: Int64) throws {
    for id in wordings { try rows("UPDATE wordings SET used=? WHERE id=?", [String(time), id]) }
  }

  func forget(_ wordings: [LearnedWording.ID]) throws {
    for id in wordings { try rows("DELETE FROM wordings WHERE id=?", [id]) }
  }

  func render(_ files: MemoryFiles, rebuild: Bool = false) throws {
    let changes = try rows("SELECT id FROM dirty").compactMap { Int64($0[0]) }
    if changes.isEmpty && !rebuild { return }
    // Dirty id zero denotes a changed table of contents. A value or
    // counter update rewrites just its page, regardless of library size.
    let pages =
      try rebuild
      ? all()
      : rows(
        """
        SELECT \(columns) FROM dirty d JOIN pages p ON p.id=d.id WHERE d.id>0
        """
      ).map(page)
    var links: [(Int64, String)]?
    if rebuild || changes.contains(0) {
      links = try rows("SELECT id,topic FROM pages ORDER BY slot").map { row in
        guard let id = Int64(row[0]), id > 0, MemoryFact.plainLabel(row[1]) else {
          throw MemoryError.invalid
        }
        return (id, row[1])
      }
    }
    let history = try rebuild || changes.contains(-1) ? tasks() : nil
    let hasTasks = try links != nil && !rows("SELECT 1 FROM task_records LIMIT 1").isEmpty
    try files.render(
      Set(changes.filter { $0 > 0 }), pages: pages, links: links,
      rebuild: rebuild, history: history, hasTasks: hasTasks)
    try rows("DELETE FROM dirty")
  }

  // Match a whole label, including aliases, inside the question. BM25 is
  // reserved for reordered terms and must still cover every word of a label.
  func lookup(_ text: String) throws -> [String: String]? {
    let words = MemoryFact.key(text).split(separator: " ").map(String.init)
    guard (1...40).contains(words.count) else { return nil }
    var phrases = Set<String>()
    for i in words.indices {
      for end in (i + 1)...min(words.count, i + 6) {
        phrases.insert(words[i..<end].joined(separator: " "))
      }
    }
    let marks = Array(repeating: "?", count: phrases.count).joined(separator: ",")
    let matches = try rows(
      """
      SELECT \(columns),l.label FROM labels l JOIN pages p ON p.id=l.page
      WHERE l.term IN (\(marks)) LIMIT 16
      """, Array(phrases))
    if !matches.isEmpty {
      guard Set(matches.map { $0[0] }).count == 1 else { return nil }
      let hit = try page(matches[0])
      let matched = matches.map { $0[8] }.filter {
        hit.fact.labels.contains($0) && phrases.contains(MemoryFact.key($0))
      }
      return matched.max(by: { $0.count < $1.count }).map { hit.hint(matching: $0) }
    }
    let query = Set(words)
    let terms = query.filter { MemoryFact.useful($0) && $0.contains(where: \.isLetter) }
    guard (2...16).contains(terms.count) else { return nil }
    if !indexed {
      try script(
        """
        CREATE VIRTUAL TABLE temp.ranked USING fts5(topic,alias,tokenize='unicode61 remove_diacritics 2');
        INSERT INTO temp.ranked(rowid,topic,alias) SELECT id,slot,alias FROM pages;
        """)
      indexed = true
    }
    // Require two distinct terms before ranking. One common word could
    // otherwise hide an equally valid match beyond the result limit.
    let quoted = terms.sorted().map { "\"" + $0 + "\"" }
    var pairs = [String]()
    for i in quoted.indices {
      for j in quoted.indices where j > i {
        pairs.append("(" + quoted[i] + " AND " + quoted[j] + ")")
      }
    }
    let filter = pairs.joined(separator: " OR ")
    let rows = try rows(
      """
      SELECT \(columns) FROM temp.ranked JOIN pages p ON p.id=ranked.rowid
      WHERE ranked MATCH ? ORDER BY bm25(ranked) LIMIT 17
      """, [filter])
    guard rows.count < 17 else { return nil }
    var candidate: [String: String]?
    for row in rows {
      let item = try page(row)
      if let label = item.fact.labels.first(where: { label in
        let parts = Set(MemoryFact.key(label).split(separator: " ").map(String.init))
        return parts.filter { MemoryFact.useful($0) }.count >= 2 && parts.isSubset(of: query)
      }) {
        guard candidate == nil else { return nil }
        candidate = item.hint(matching: label)
      }
    }
    return candidate
  }
}

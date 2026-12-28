import CryptoKit
import Darwin
import Foundation
import SQLite3

enum ContextStoreError: Error, Equatable {
  case unavailable
  case invalid
  case invalidSlug
  case blockedByPrivacy
}

struct ContextSnapshot: Equatable, Identifiable, Sendable, Codable {
  let id: String
  let appBundle: String
  let appName: String
  let windowTitle: String
  let focusedName: String
  let focusedRole: String
  let focusedPath: String
  let contentHash: String
  let body: String
  let capturedAt: Int64
  let lastSeenAt: Int64

  init(
    id: String = UUID().uuidString,
    appBundle: String,
    appName: String,
    windowTitle: String,
    focusedName: String = "",
    focusedRole: String = "",
    focusedPath: String = "",
    contentHash: String? = nil,
    body: String,
    capturedAt: Int64 = Int64(Date().timeIntervalSince1970),
    lastSeenAt: Int64? = nil
  ) {
    self.id = id
    self.appBundle = appBundle
    self.appName = appName
    self.windowTitle = windowTitle
    self.focusedName = focusedName
    self.focusedRole = focusedRole
    self.focusedPath = focusedPath
    self.body = body
    self.capturedAt = capturedAt
    self.lastSeenAt = max(capturedAt, lastSeenAt ?? capturedAt)
    if let explicitHash = contentHash, !explicitHash.isEmpty {
      self.contentHash = explicitHash
    } else {
      self.contentHash = Self.computeHash(
        appBundle: appBundle, windowTitle: windowTitle, body: body
      )
    }
  }

  static func computeHash(appBundle: String, windowTitle: String, body: String) -> String {
    let canonical =
      appBundle.lowercased() + "\u{0}" + windowTitle + "\u{0}" + body
    let digest = SHA256.hash(data: Data(canonical.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
  }
}

// One window for the notebook's day page. The words on screen stay in the store.
struct ContextActivity: Equatable, Sendable {
  let id: String
  let appBundle: String
  let appName: String
  let windowTitle: String
  let capturedAt: Int64
  let lastSeenAt: Int64
}

// One of the two times kept for a window: when it was first seen and when it was last seen.
struct ContextMoment: Hashable, Sendable {
  let id: String
  let at: Int64
}

struct ContextSnapshotHit: Equatable, Identifiable, Sendable, Codable {
  let id: String
  let appBundle: String
  let appName: String
  let windowTitle: String
  let focusedName: String
  let focusedRole: String
  let focusedPath: String
  let snippet: String
  let capturedAt: Int64
  let lastSeenAt: Int64
  let score: Double
}

struct WikiPageRecord: Equatable, Identifiable, Sendable, Codable {
  var id: String { slug }
  let slug: String
  let kind: String
  let title: String
  let summaryMD: String
  let aliases: [String]
  let citedSnapshotIDs: [String]
  let updatedAt: Int64

  init(
    slug: String,
    kind: String = "entity",
    title: String,
    summaryMD: String,
    aliases: [String] = [],
    citedSnapshotIDs: [String] = [],
    updatedAt: Int64 = Int64(Date().timeIntervalSince1970)
  ) {
    self.slug = slug
    self.kind = kind
    self.title = title
    self.summaryMD = summaryMD
    self.aliases = aliases
    self.citedSnapshotIDs = citedSnapshotIDs
    self.updatedAt = updatedAt
  }
}

struct ChronicleRecord: Equatable, Identifiable, Sendable, Codable {
  var id: String { "\(level):\(periodKey)" }
  let level: String
  let periodKey: String
  let summary: String
  let citedSnapshotIDs: [String]
  let updatedAt: Int64

  init(
    level: String,
    periodKey: String,
    summary: String,
    citedSnapshotIDs: [String] = [],
    updatedAt: Int64 = Int64(Date().timeIntervalSince1970)
  ) {
    self.level = level
    self.periodKey = periodKey
    self.summary = summary
    self.citedSnapshotIDs = citedSnapshotIDs
    self.updatedAt = updatedAt
  }
}

struct PromiseRecord: Equatable, Identifiable, Sendable, Codable {
  let id: String
  let subject: String
  let summary: String
  let status: String
  let citedSnapshotID: String
  let updatedAt: Int64

  init(
    id: String = UUID().uuidString,
    subject: String,
    summary: String,
    status: String = "open",
    citedSnapshotID: String = "",
    updatedAt: Int64 = Int64(Date().timeIntervalSince1970)
  ) {
    self.id = id
    self.subject = subject
    self.summary = summary
    self.status = status
    self.citedSnapshotID = citedSnapshotID
    self.updatedAt = updatedAt
  }
}

struct ContextPrefetchLookupResult: Sendable {
  let snapshots: [ContextSnapshotHit]
  let wikiPages: [WikiPageRecord]
}

// Standalone, owner-only SQLite + Markdown store for Saga's hybrid local context.
// Keeps `MemoryStore` / `notes.sqlite` completely untouched while sharing
// `MemoryFiles.local.root` and identical POSIX permission / O_NOFOLLOW hardening.
actor ContextStore {
  static let schemaVersion: Int32 = 1
  static let shared = ContextStore()

  private let folder: URL
  // Every file of the store is found through here.
  var root: URL {
    RealData.opening(folder)
    return folder
  }
  var databaseURL: URL { root.appendingPathComponent("context.sqlite") }
  var wikiRoot: URL { root.appendingPathComponent("Wiki", isDirectory: true) }
  var entitiesRoot: URL { wikiRoot.appendingPathComponent("Entities", isDirectory: true) }

  private var database: ContextDatabase?

  init(root: URL = MemoryFiles.local.root) {
    folder = root
  }

  // Strict slug validator rejecting path traversal ("../x", "/", "\\", leading ".", etc.).
  static func sanitizeSlug(_ raw: String) -> String? {
    guard !raw.isEmpty, raw.utf8.count <= 80 else { return nil }
    guard !raw.contains(".."), !raw.contains("/"), !raw.contains("\\"), !raw.contains("\0") else {
      return nil
    }
    guard !raw.hasPrefix(".") else { return nil }
    let lowered = raw.lowercased()
    guard lowered.wholeMatch(of: /[a-z0-9](?:[a-z0-9_-]{0,78}[a-z0-9])?/) != nil else {
      return nil
    }
    return lowered
  }

  static func validateSlug(_ raw: String) throws -> String {
    guard let slug = sanitizeSlug(raw) else { throw ContextStoreError.invalidSlug }
    return slug
  }

  // Escapes arbitrary user input into a safe FTS5 MATCH expression with prefix
  // matching on quoted literal tokens so FTS5 operators/punctuation never throw.
  static func safeFTSQuery(_ raw: String) -> String? {
    let tokens = raw
      .precomposedStringWithCanonicalMapping
      .lowercased()
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
      .map(String.init)
      .filter { !$0.isEmpty }
    guard !tokens.isEmpty else { return nil }

    var seen = Set<String>()
    var filtered = [String]()
    for token in tokens where token.count >= 2 {
      if seen.insert(token).inserted {
        filtered.append(token)
        if filtered.count == 12 { break }
      }
    }
    if filtered.isEmpty {
      for token in tokens {
        if seen.insert(token).inserted {
          filtered.append(token)
          if filtered.count == 6 { break }
        }
      }
    }
    guard !filtered.isEmpty else { return nil }
    return filtered.map { "\"\($0)\"*" }.joined(separator: " OR ")
  }

  func wikiFileURL(forSlug rawSlug: String) throws -> URL {
    let slug = try Self.validateSlug(rawSlug)
    let url = entitiesRoot.appendingPathComponent("\(slug).md")
    guard url.deletingLastPathComponent().standardizedFileURL == entitiesRoot.standardizedFileURL
    else {
      throw ContextStoreError.invalidSlug
    }
    return url
  }

  // MARK: - Snapshots

  @discardableResult
  func recordSnapshot(_ input: ContextSnapshot) throws -> (id: String, deduplicated: Bool) {
    try Task.checkCancellation()
    guard
      PrivacyFilter.shouldCapture(
        bundleID: input.appBundle,
        windowTitle: input.windowTitle,
        isPrivate: false,
        secureInput: false
      ),
      let cleanBody = PrivacyFilter.noteText(input.body)
    else {
      throw ContextStoreError.blockedByPrivacy
    }
    let cleanFocusedName = input.focusedName.isEmpty
      ? "" : (PrivacyFilter.noteText(input.focusedName, maxLength: 240) ?? "")
    let cleanFocusedRole = input.focusedRole.isEmpty
      ? "" : (PrivacyFilter.sanitizeText(input.focusedRole, maxLength: 120) ?? "")
    let cleanFocusedPath = input.focusedPath.isEmpty
      ? "" : (PrivacyFilter.noteText(input.focusedPath, maxLength: 400) ?? "")
    let cleanAppName = PrivacyFilter.sanitizeText(input.appName, maxLength: 160) ?? input.appBundle
    let cleanTitle = input.windowTitle.isEmpty
      ? "" : (PrivacyFilter.noteText(input.windowTitle, maxLength: 320) ?? "")
    let isWhole = cleanTitle == input.windowTitle && cleanBody == input.body
    let hash = input.contentHash.isEmpty || !isWhole
      ? ContextSnapshot.computeHash(
        appBundle: input.appBundle, windowTitle: cleanTitle, body: cleanBody)
      : input.contentHash
    let sanitized = ContextSnapshot(
      id: input.id.isEmpty ? UUID().uuidString : input.id,
      appBundle: input.appBundle.trimmingCharacters(in: .whitespacesAndNewlines),
      appName: cleanAppName,
      windowTitle: cleanTitle,
      focusedName: cleanFocusedName,
      focusedRole: cleanFocusedRole,
      focusedPath: cleanFocusedPath,
      contentHash: hash,
      body: cleanBody,
      capturedAt: input.capturedAt,
      lastSeenAt: input.lastSeenAt
    )
    let db = try openWritable()
    return try db.transaction {
      try db.recordSnapshot(sanitized)
    }
  }

  func snapshot(id: String) throws -> ContextSnapshot? {
    guard !id.isEmpty, let db = try openReadable() else { return nil }
    return try db.snapshot(id: id)
  }

  func recentSnapshots(limit: Int = 20) throws -> [ContextSnapshot] {
    guard limit > 0, let db = try openReadable() else { return [] }
    return try db.recentSnapshots(limit: min(limit, 200))
  }

  func searchSnapshots(query: String, limit: Int = 10) throws -> [ContextSnapshotHit] {
    guard limit > 0, let db = try openReadable() else { return [] }
    guard let fts = Self.safeFTSQuery(query) else { return [] }
    return try db.searchSnapshots(ftsQuery: fts, limit: min(limit, 100))
  }

  func forgetSnapshot(id: String) throws {
    guard !id.isEmpty, let db = try openReadable() else { return }
    try db.transaction {
      try db.forgetSnapshot(id: id)
      try db.dropForgottenWords()
    }
  }

  // Windows first or last seen from `start` up to `end`.
  func activity(from start: Int64, to end: Int64) throws -> [ContextActivity] {
    guard start < end, let db = try openReadable() else { return [] }
    return try db.activity(from: start, to: end)
  }

  // The nearest times with a note, before `start` and from `end` on.
  func activity(around start: Int64, _ end: Int64) throws -> (before: Int64?, after: Int64?) {
    guard let db = try openReadable() else { return (nil, nil) }
    return try db.activity(around: start, end)
  }

  // An unchanged window seen twice is one note with two times. Forgetting one visit keeps the other.
  func forgetActivity(_ moments: [ContextMoment]) throws {
    guard !moments.isEmpty, let db = try openReadable() else { return }
    try db.transaction {
      try db.forgetActivity(moments)
      try db.dropForgottenWords()
    }
  }

  func forgetActivity(from start: Int64, to end: Int64) throws {
    guard start < end, let db = try openReadable() else { return }
    try db.transaction {
      try db.forgetActivity(from: start, to: end)
      try db.dropForgottenWords()
    }
  }

  @discardableResult
  func forgetActivity(appBundle: String) throws -> Int {
    guard !appBundle.isEmpty, let db = try openReadable() else { return 0 }
    return try db.transaction {
      let count = try db.forgetActivity(appBundle: appBundle)
      try db.dropForgottenWords()
      return count
    }
  }

  // MARK: - Wiki Pages

  func upsertWikiPage(_ input: WikiPageRecord) throws {
    try Task.checkCancellation()
    let slug = try Self.validateSlug(input.slug)
    guard let cleanSummary = PrivacyFilter.sanitizeText(input.summaryMD) else {
      throw ContextStoreError.blockedByPrivacy
    }
    guard let cleanTitle = PrivacyFilter.sanitizeText(input.title, maxLength: 200) else {
      throw ContextStoreError.blockedByPrivacy
    }
    let cleanKind = input.kind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? "entity" : input.kind.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanAliases = input.aliases.compactMap { PrivacyFilter.sanitizeText($0, maxLength: 120) }
    let cleanCitations = input.citedSnapshotIDs
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    let normalizedPage = WikiPageRecord(
      slug: slug,
      kind: cleanKind,
      title: cleanTitle,
      summaryMD: cleanSummary,
      aliases: cleanAliases,
      citedSnapshotIDs: cleanCitations,
      updatedAt: input.updatedAt
    )
    let db = try openWritable()
    try db.transaction {
      try db.upsertWikiPage(normalizedPage)
    }
    try writeWikiMarkdown(normalizedPage)
  }

  func listWikiPages(kind: String? = nil, query: String? = nil) throws -> [WikiPageRecord] {
    guard let db = try openReadable() else { return [] }
    return try db.listWikiPages(kind: kind, query: query)
  }

  func wikiPage(slug rawSlug: String) throws -> WikiPageRecord? {
    let slug = try Self.validateSlug(rawSlug)
    guard let db = try openReadable() else { return nil }
    return try db.wikiPage(slug: slug)
  }

  func forgetWikiPage(slug rawSlug: String) throws {
    let slug = try Self.validateSlug(rawSlug)
    if let db = try openReadable() {
      try db.transaction {
        try db.forgetWikiPage(slug: slug)
      }
    }
    try removeWikiMarkdown(slug: slug)
  }

  // MARK: - Chronicles

  func upsertChronicle(_ chronicle: ChronicleRecord) throws {
    try Task.checkCancellation()
    let level = chronicle.level.trimmingCharacters(in: .whitespacesAndNewlines)
    let period = chronicle.periodKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !level.isEmpty, !period.isEmpty else { throw ContextStoreError.invalid }
    guard let cleanSummary = PrivacyFilter.sanitizeText(chronicle.summary) else {
      throw ContextStoreError.blockedByPrivacy
    }
    let cleaned = ChronicleRecord(
      level: level,
      periodKey: period,
      summary: cleanSummary,
      citedSnapshotIDs: chronicle.citedSnapshotIDs.filter { !$0.isEmpty },
      updatedAt: chronicle.updatedAt
    )
    let db = try openWritable()
    try db.transaction {
      try db.upsertChronicle(cleaned)
    }
  }

  func listChronicles(level: String? = nil, limit: Int = 20) throws -> [ChronicleRecord] {
    guard limit > 0, let db = try openReadable() else { return [] }
    return try db.listChronicles(level: level, limit: min(limit, 200))
  }

  // MARK: - Promises

  func recordPromise(_ promise: PromiseRecord) throws {
    try Task.checkCancellation()
    guard !promise.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw ContextStoreError.invalid
    }
    guard let cleanSubject = PrivacyFilter.sanitizeText(promise.subject, maxLength: 200),
      let cleanSummary = PrivacyFilter.sanitizeText(promise.summary, maxLength: 2000)
    else {
      throw ContextStoreError.blockedByPrivacy
    }
    let status = promise.status.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? "open" : promise.status.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleaned = PromiseRecord(
      id: promise.id.trimmingCharacters(in: .whitespacesAndNewlines),
      subject: cleanSubject,
      summary: cleanSummary,
      status: status,
      citedSnapshotID: promise.citedSnapshotID.trimmingCharacters(in: .whitespacesAndNewlines),
      updatedAt: promise.updatedAt
    )
    let db = try openWritable()
    try db.transaction {
      try db.recordPromise(cleaned)
    }
  }

  func listPromises(status: String? = nil) throws -> [PromiseRecord] {
    guard let db = try openReadable() else { return [] }
    return try db.listPromises(status: status)
  }

  // MARK: - Combined L1 Pre-Fetch Query (single actor hop)

  func prefetchLookup(
    query: String,
    appBundle: String? = nil,
    snapshotLimit: Int = 4,
    wikiLimit: Int = 3
  ) throws -> ContextPrefetchLookupResult {
    guard let db = try openReadable() else {
      return ContextPrefetchLookupResult(snapshots: [], wikiPages: [])
    }
    let fts = Self.safeFTSQuery(query)
    let snapshots: [ContextSnapshotHit]
    if let fts {
      snapshots = try db.searchSnapshots(ftsQuery: fts, limit: max(1, min(snapshotLimit, 12)))
    } else if let appBundle, !appBundle.isEmpty {
      snapshots = try db.recentSnapshotHits(appBundle: appBundle, limit: max(1, min(snapshotLimit, 6)))
    } else {
      snapshots = []
    }
    let wiki = try db.searchWikiPagesForPrefetch(
      query: query, limit: max(1, min(wikiLimit, 8))
    )
    return ContextPrefetchLookupResult(snapshots: snapshots, wikiPages: wiki)
  }

  func hasData() throws -> Bool {
    if let db = try openReadable() {
      if !(try db.recentSnapshots(limit: 1)).isEmpty { return true }
      if !(try db.listWikiPages(kind: nil, query: nil)).isEmpty { return true }
      if !(try db.listChronicles(level: nil, limit: 1)).isEmpty { return true }
      if !(try db.listPromises(status: nil)).isEmpty { return true }
    }
    var rootInfo = stat()
    guard lstat(root.path, &rootInfo) == 0 else { return false }
    try checked(root, directory: true, privateMode: true)
    var wikiInfo = stat()
    guard lstat(wikiRoot.path, &wikiInfo) == 0 else { return false }
    try checked(wikiRoot, directory: true, privateMode: true)
    var dirInfo = stat()
    guard lstat(entitiesRoot.path, &dirInfo) == 0 else { return false }
    try checked(entitiesRoot, directory: true, privateMode: true)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: entitiesRoot.path)) ?? []
    return names.contains { $0.hasSuffix(".md") }
  }

  func ensureEntitiesDirectory() throws -> URL {
    try ensureDirectory(root.deletingLastPathComponent(), privateMode: false)
    try ensureDirectory(root, privateMode: true)
    try ensureDirectory(wikiRoot, privateMode: true)
    try ensureDirectory(entitiesRoot, privateMode: true)
    return entitiesRoot
  }

  // MARK: - Clear All

  func clearAll() throws {
    if let db = try openReadable() {
      try db.transaction {
        try db.clearAll()
        try db.dropForgottenWords()
      }
    }
    try removeAllWikiMarkdown()
  }

  // MARK: - Filesystem & Hardening Helpers

  private func checked(_ url: URL, directory: Bool, privateMode: Bool = true) throws {
    var info = stat()
    guard lstat(url.path, &info) == 0,
      info.st_uid == geteuid(),
      (info.st_mode & S_IFMT) == (directory ? S_IFDIR : S_IFREG),
      directory || info.st_nlink == 1,
      !privateMode || (info.st_mode & 0o077) == 0
    else {
      throw ContextStoreError.unavailable
    }
  }

  private func ensureDirectory(_ url: URL, privateMode: Bool = true) throws {
    guard mkdir(url.path, 0o700) == 0 || errno == EEXIST else {
      throw ContextStoreError.unavailable
    }
    try checked(url, directory: true, privateMode: privateMode)
  }

  private func prepareStorage() throws {
    try ensureDirectory(root.deletingLastPathComponent(), privateMode: false)
    try ensureDirectory(root, privateMode: true)
    try ensureDirectory(wikiRoot, privateMode: true)
    try ensureDirectory(entitiesRoot, privateMode: true)
    let fd = open(databaseURL.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK, 0o600)
    guard fd >= 0 else { throw ContextStoreError.unavailable }
    close(fd)
    try checked(databaseURL, directory: false, privateMode: true)
    for suffix in ["-journal", "-wal", "-shm"] {
      let sidecar = URL(fileURLWithPath: databaseURL.path + suffix)
      var info = stat()
      if lstat(sidecar.path, &info) == 0 {
        try checked(sidecar, directory: false, privateMode: true)
      }
    }
  }

  private func openWritable() throws -> ContextDatabase {
    if let database { return database }
    try prepareStorage()
    let db = try ContextDatabase(path: databaseURL.path)
    database = db
    return db
  }

  private func openReadable() throws -> ContextDatabase? {
    if let database { return database }
    var info = stat()
    guard lstat(databaseURL.path, &info) == 0 else { return nil }
    try checked(root, directory: true, privateMode: true)
    try checked(databaseURL, directory: false, privateMode: true)
    for suffix in ["-journal", "-wal", "-shm"] {
      let sidecar = URL(fileURLWithPath: databaseURL.path + suffix)
      var sidecarInfo = stat()
      if lstat(sidecar.path, &sidecarInfo) == 0 {
        try checked(sidecar, directory: false, privateMode: true)
      }
    }
    let db = try ContextDatabase(path: databaseURL.path)
    database = db
    return db
  }

  // Markdown entity pages are replaceable local views under Wiki/Entities/<slug>.md,
  // written atomically with O_NOFOLLOW and strict 0600 permissions.
  private func writeWikiMarkdown(_ page: WikiPageRecord) throws {
    try checked(root, directory: true, privateMode: true)
    try ensureDirectory(wikiRoot, privateMode: true)
    try ensureDirectory(entitiesRoot, privateMode: true)
    let output = try wikiFileURL(forSlug: page.slug)
    let temporary = entitiesRoot.appendingPathComponent(".\(UUID().uuidString).tmp")
    let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw ContextStoreError.unavailable }
    defer { unlink(temporary.path) }

    let markdown = Self.renderMarkdown(for: page)
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do {
      try handle.write(contentsOf: Data(markdown.utf8))
      try handle.close()
    } catch {
      throw ContextStoreError.unavailable
    }
    guard rename(temporary.path, output.path) == 0 else {
      throw ContextStoreError.unavailable
    }
    try checked(output, directory: false, privateMode: true)
  }

  private func removeWikiMarkdown(slug: String) throws {
    var rootInfo = stat()
    guard lstat(root.path, &rootInfo) == 0 else { return }
    try checked(root, directory: true, privateMode: true)
    var wikiInfo = stat()
    guard lstat(wikiRoot.path, &wikiInfo) == 0 else { return }
    try checked(wikiRoot, directory: true, privateMode: true)
    var dirInfo = stat()
    guard lstat(entitiesRoot.path, &dirInfo) == 0 else { return }
    try checked(entitiesRoot, directory: true, privateMode: true)
    let output = try wikiFileURL(forSlug: slug)
    var fileInfo = stat()
    if lstat(output.path, &fileInfo) == 0 {
      try checked(output, directory: false, privateMode: true)
      guard unlink(output.path) == 0 || errno == ENOENT else {
        throw ContextStoreError.unavailable
      }
    }
  }

  private func removeAllWikiMarkdown() throws {
    var rootInfo = stat()
    guard lstat(root.path, &rootInfo) == 0 else { return }
    try checked(root, directory: true, privateMode: true)
    var wikiInfo = stat()
    guard lstat(wikiRoot.path, &wikiInfo) == 0 else { return }
    try checked(wikiRoot, directory: true, privateMode: true)
    var dirInfo = stat()
    guard lstat(entitiesRoot.path, &dirInfo) == 0 else { return }
    try checked(entitiesRoot, directory: true, privateMode: true)
    let names = try FileManager.default.contentsOfDirectory(atPath: entitiesRoot.path)
    for name in names {
      let target = entitiesRoot.appendingPathComponent(name)
      var info = stat()
      guard lstat(target.path, &info) == 0 else { continue }
      if (info.st_mode & S_IFMT) == S_IFREG {
        try checked(target, directory: false, privateMode: true)
        guard unlink(target.path) == 0 || errno == ENOENT else {
          throw ContextStoreError.unavailable
        }
      }
    }
  }

  static func renderMarkdown(for page: WikiPageRecord) -> String {
    let singleLineTitle = page.title
      .replacingOccurrences(of: "\n", with: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let date = Date(timeIntervalSince1970: TimeInterval(page.updatedAt))
    var lines = [
      "# " + singleLineTitle,
      "",
      "- Slug: `\(page.slug)`",
      "- Kind: \(page.kind)",
      "- Updated: \(date.ISO8601Format())",
    ]
    if !page.aliases.isEmpty {
      lines.append("- Aliases: " + page.aliases.joined(separator: ", "))
    }
    if !page.citedSnapshotIDs.isEmpty {
      lines.append("- Cited Snapshots: " + page.citedSnapshotIDs.map { "`\($0)`" }.joined(separator: ", "))
    }
    lines += [
      "",
      page.summaryMD,
      "",
    ]
    return lines.joined(separator: "\n")
  }
}

// MARK: - Internal SQLite Engine (owned exclusively by actor ContextStore)

private enum SQLParam {
  case text(String)
  case int(Int64)
}

private enum SQLCell {
  case text(String)
  case int(Int64)
  case double(Double)
  case null

  var stringValue: String {
    switch self {
    case .text(let s): return s
    case .int(let n): return String(n)
    case .double(let d): return String(d)
    case .null: return ""
    }
  }

  var int64Value: Int64? {
    switch self {
    case .int(let n): return n
    case .text(let s): return Int64(s)
    case .double(let d): return Int64(d)
    case .null: return nil
    }
  }

  var doubleValue: Double? {
    switch self {
    case .double(let d): return d
    case .int(let n): return Double(n)
    case .text(let s): return Double(s)
    case .null: return nil
    }
  }
}

private final class ContextDatabase {
  private let db: OpaquePointer
  private static let maxColumnBytes: Int32 = 256 * 1024

  init(path: String) throws {
    var handle: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW
    guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK, let handle else {
      sqlite3_close(handle)
      throw ContextStoreError.unavailable
    }
    db = handle
    sqlite3_busy_timeout(db, 200)

    guard let version = try query("PRAGMA user_version").first?.first?.int64Value,
      version == 0 || version == Int64(ContextStore.schemaVersion)
    else {
      throw ContextStoreError.unavailable
    }

    try exec(
      """
      PRAGMA trusted_schema = OFF;
      PRAGMA foreign_keys = ON;
      PRAGMA secure_delete = ON;
      PRAGMA temp_store = MEMORY;
      PRAGMA journal_mode = DELETE;
      PRAGMA synchronous = FULL;
      BEGIN IMMEDIATE;
      CREATE TABLE IF NOT EXISTS snapshots (
        id TEXT PRIMARY KEY,
        app_bundle TEXT NOT NULL,
        app_name TEXT NOT NULL,
        window_title TEXT NOT NULL,
        -- Always empty since 0.1.1. An address can open something for whoever has it.
        url_or_path TEXT NOT NULL DEFAULT '',
        focused_name TEXT NOT NULL DEFAULT '',
        focused_role TEXT NOT NULL DEFAULT '',
        focused_path TEXT NOT NULL DEFAULT '',
        content_hash TEXT UNIQUE NOT NULL,
        body TEXT NOT NULL,
        captured_at INTEGER NOT NULL,
        last_seen_at INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_snapshots_last_seen ON snapshots(last_seen_at DESC);
      CREATE INDEX IF NOT EXISTS idx_snapshots_captured ON snapshots(captured_at);
      CREATE INDEX IF NOT EXISTS idx_snapshots_app_bundle ON snapshots(app_bundle, last_seen_at DESC);
      CREATE VIRTUAL TABLE IF NOT EXISTS snapshots_fts USING fts5(
        window_title,
        body,
        focused_name,
        app_name,
        tokenize='unicode61 remove_diacritics 2'
      );
      CREATE TABLE IF NOT EXISTS wiki_pages (
        slug TEXT PRIMARY KEY,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        summary_md TEXT NOT NULL,
        aliases TEXT NOT NULL DEFAULT '[]',
        cited_snapshot_ids TEXT NOT NULL DEFAULT '[]',
        updated_at INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_wiki_pages_kind_updated ON wiki_pages(kind, updated_at DESC);
      CREATE TABLE IF NOT EXISTS chronicles (
        level TEXT NOT NULL,
        period_key TEXT NOT NULL,
        summary TEXT NOT NULL,
        cited_snapshot_ids TEXT NOT NULL DEFAULT '[]',
        updated_at INTEGER NOT NULL,
        PRIMARY KEY(level, period_key)
      );
      CREATE TABLE IF NOT EXISTS promises (
        id TEXT PRIMARY KEY,
        subject TEXT NOT NULL,
        summary TEXT NOT NULL,
        status TEXT NOT NULL,
        cited_snapshot_id TEXT NOT NULL DEFAULT '',
        updated_at INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS idx_promises_status_updated ON promises(status, updated_at DESC);
      PRAGMA user_version = \(ContextStore.schemaVersion);
      COMMIT;
      """
    )
    // An odd note must not keep the rest shut. What is left is tried again the next time.
    try? forgetAddresses()
  }

  /// Notes from before 0.1.1 can have whole addresses in them. This cuts them down, once.
  private func forgetAddresses() throws {
    let done = "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'sites_only'"
    guard try query(done).isEmpty else { return }
    try transaction {
      try exec("UPDATE snapshots SET url_or_path = '' WHERE url_or_path <> ''")
      let rows = try query("SELECT rowid FROM snapshots").compactMap { $0.first?.int64Value }
      for row in rows {
        let columns = "window_title, body, focused_name, focused_path, app_name, app_bundle"
        guard
          let old = (try? query("SELECT \(columns) FROM snapshots WHERE rowid = ?", [.int(row)]))?
            .first?.map(\.stringValue)
        else { continue }
        let new = old.prefix(4).map(PrivacyFilter.sitesOnly)
        guard new != Array(old.prefix(4)) else { continue }
        try query(
          "UPDATE snapshots SET window_title = ?, body = ?, focused_name = ?, focused_path = ? WHERE rowid = ?",
          new.map { .text($0) } + [.int(row)])
        // The next look at the same window finds this note again. Two notes that are alike now both stay.
        let hash = ContextSnapshot.computeHash(appBundle: old[5], windowTitle: new[0], body: new[1])
        try query("UPDATE OR IGNORE snapshots SET content_hash = ? WHERE rowid = ?", [.text(hash), .int(row)])
        try query("DELETE FROM snapshots_fts WHERE rowid = ?", [.int(row)])
        try query(
          "INSERT INTO snapshots_fts(rowid, window_title, body, focused_name, app_name) VALUES (?, ?, ?, ?, ?)",
          [.int(row)] + [new[0], new[1], new[2], old[4]].map { .text($0) })
      }
      // Otherwise the search still has the old words in it.
      try exec("INSERT INTO snapshots_fts(snapshots_fts) VALUES('optimize')")
      try exec("CREATE TABLE sites_only (done INTEGER)")
    }
  }

  deinit {
    sqlite3_close(db)
  }

  func exec(_ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
      throw ContextStoreError.unavailable
    }
  }

  func transaction<T>(_ block: () throws -> T) throws -> T {
    try exec("BEGIN IMMEDIATE")
    do {
      let value = try block()
      try exec("COMMIT")
      return value
    } catch {
      try? exec("ROLLBACK")
      throw error
    }
  }

  @discardableResult
  private func query(_ sql: String, _ params: [SQLParam] = []) throws -> [[SQLCell]] {
    var raw: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &raw, nil) == SQLITE_OK, let statement = raw else {
      throw ContextStoreError.unavailable
    }
    defer { sqlite3_finalize(statement) }
    guard sqlite3_bind_parameter_count(statement) == Int32(params.count) else {
      throw ContextStoreError.invalid
    }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for (index, param) in params.enumerated() {
      let pos = Int32(index + 1)
      let rc: Int32
      switch param {
      case .text(let s):
        rc = sqlite3_bind_text(statement, pos, s, -1, transient)
      case .int(let n):
        rc = sqlite3_bind_int64(statement, pos, n)
      }
      guard rc == SQLITE_OK else { throw ContextStoreError.unavailable }
    }
    var rows = [[SQLCell]]()
    while true {
      switch sqlite3_step(statement) {
      case SQLITE_ROW:
        let count = sqlite3_column_count(statement)
        var row = [SQLCell]()
        row.reserveCapacity(Int(count))
        for col in 0..<count {
          switch sqlite3_column_type(statement, col) {
          case SQLITE_INTEGER:
            row.append(.int(sqlite3_column_int64(statement, col)))
          case SQLITE_FLOAT:
            row.append(.double(sqlite3_column_double(statement, col)))
          case SQLITE_NULL:
            row.append(.null)
          default:
            let byteCount = sqlite3_column_bytes(statement, col)
            guard byteCount <= Self.maxColumnBytes else { throw ContextStoreError.invalid }
            if byteCount == 0 {
              row.append(.text(""))
            } else if let rawText = sqlite3_column_text(statement, col) {
              let data = Data(bytes: rawText, count: Int(byteCount))
              guard let text = String(data: data, encoding: .utf8) else {
                throw ContextStoreError.invalid
              }
              row.append(.text(text))
            } else {
              row.append(.text(""))
            }
          }
        }
        rows.append(row)
      case SQLITE_DONE:
        return rows
      default:
        throw ContextStoreError.unavailable
      }
    }
  }

  // MARK: - Snapshot Operations

  func recordSnapshot(_ snap: ContextSnapshot) throws -> (id: String, deduplicated: Bool) {
    let existingRows = try query(
      """
      SELECT rowid, id, window_title, body, app_name, focused_name, focused_role, focused_path, last_seen_at
      FROM snapshots
      WHERE content_hash = ?
      LIMIT 1
      """,
      [.text(snap.contentHash)]
    )
    if let existing = existingRows.first,
      let rowID = existing[0].int64Value,
      let existingLastSeen = existing[8].int64Value
    {
      let existingID = existing[1].stringValue
      let incomingIsNewer = snap.lastSeenAt >= existingLastSeen
      let nextLastSeen = max(existingLastSeen, snap.lastSeenAt)
      let hasIncomingFocus =
        !snap.focusedName.isEmpty || !snap.focusedRole.isEmpty || !snap.focusedPath.isEmpty
      let nextFocusedName =
        incomingIsNewer && hasIncomingFocus ? snap.focusedName : existing[5].stringValue
      let nextFocusedRole =
        incomingIsNewer && hasIncomingFocus ? snap.focusedRole : existing[6].stringValue
      let nextFocusedPath =
        incomingIsNewer && hasIncomingFocus ? snap.focusedPath : existing[7].stringValue

      try query(
        """
        UPDATE snapshots
        SET last_seen_at = ?, focused_name = ?, focused_role = ?, focused_path = ?
        WHERE rowid = ?
        """,
        [
          .int(nextLastSeen),
          .text(nextFocusedName),
          .text(nextFocusedRole),
          .text(nextFocusedPath),
          .int(rowID),
        ]
      )
      if nextFocusedName != existing[5].stringValue {
        try query("DELETE FROM snapshots_fts WHERE rowid = ?", [.int(rowID)])
        try query(
          """
          INSERT INTO snapshots_fts(rowid, window_title, body, focused_name, app_name)
          VALUES (?, ?, ?, ?, ?)
          """,
          [
            .int(rowID),
            .text(existing[2].stringValue),
            .text(existing[3].stringValue),
            .text(nextFocusedName),
            .text(existing[4].stringValue),
          ]
        )
      }
      return (id: existingID, deduplicated: true)
    }

    try query(
      """
      INSERT INTO snapshots(
        id, app_bundle, app_name, window_title,
        focused_name, focused_role, focused_path, content_hash, body,
        captured_at, last_seen_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      """,
      [
        .text(snap.id),
        .text(snap.appBundle),
        .text(snap.appName),
        .text(snap.windowTitle),
        .text(snap.focusedName),
        .text(snap.focusedRole),
        .text(snap.focusedPath),
        .text(snap.contentHash),
        .text(snap.body),
        .int(snap.capturedAt),
        .int(snap.lastSeenAt),
      ]
    )
    let insertedRowID = sqlite3_last_insert_rowid(db)
    try query(
      """
      INSERT INTO snapshots_fts(rowid, window_title, body, focused_name, app_name)
      VALUES (?, ?, ?, ?, ?)
      """,
      [
        .int(insertedRowID),
        .text(snap.windowTitle),
        .text(snap.body),
        .text(snap.focusedName),
        .text(snap.appName),
      ]
    )
    return (id: snap.id, deduplicated: false)
  }

  private func decodeSnapshot(_ row: [SQLCell]) throws -> ContextSnapshot {
    guard row.count >= 11,
      let capturedAt = row[9].int64Value,
      let lastSeenAt = row[10].int64Value
    else { throw ContextStoreError.invalid }
    return ContextSnapshot(
      id: row[0].stringValue,
      appBundle: row[1].stringValue,
      appName: row[2].stringValue,
      windowTitle: row[3].stringValue,
      focusedName: row[4].stringValue,
      focusedRole: row[5].stringValue,
      focusedPath: row[6].stringValue,
      contentHash: row[7].stringValue,
      body: row[8].stringValue,
      capturedAt: capturedAt,
      lastSeenAt: lastSeenAt
    )
  }

  func snapshot(id: String) throws -> ContextSnapshot? {
    let rows = try query(
      """
      SELECT id, app_bundle, app_name, window_title,
             focused_name, focused_role, focused_path, content_hash, body,
             captured_at, last_seen_at
      FROM snapshots
      WHERE id = ?
      LIMIT 1
      """,
      [.text(id)]
    )
    return try rows.first.map(decodeSnapshot)
  }

  func recentSnapshots(limit: Int) throws -> [ContextSnapshot] {
    let rows = try query(
      """
      SELECT id, app_bundle, app_name, window_title,
             focused_name, focused_role, focused_path, content_hash, body,
             captured_at, last_seen_at
      FROM snapshots
      ORDER BY last_seen_at DESC, rowid DESC
      LIMIT ?
      """,
      [.int(Int64(limit))]
    )
    return try rows.map(decodeSnapshot)
  }

  func recentSnapshotHits(appBundle: String, limit: Int) throws -> [ContextSnapshotHit] {
    let rows = try query(
      """
      SELECT id, app_bundle, app_name, window_title,
             focused_name, focused_role, focused_path, body,
             captured_at, last_seen_at
      FROM snapshots
      WHERE app_bundle = ?
      ORDER BY last_seen_at DESC, rowid DESC
      LIMIT ?
      """,
      [.text(appBundle), .int(Int64(limit))]
    )
    return try rows.map { row in
      guard row.count >= 10,
        let capturedAt = row[8].int64Value,
        let lastSeenAt = row[9].int64Value
      else { throw ContextStoreError.invalid }
      let body = row[7].stringValue
      let snippet = body.count <= 160 ? body : String(body.prefix(159)) + "…"
      return ContextSnapshotHit(
        id: row[0].stringValue,
        appBundle: row[1].stringValue,
        appName: row[2].stringValue,
        windowTitle: row[3].stringValue,
        focusedName: row[4].stringValue,
        focusedRole: row[5].stringValue,
        focusedPath: row[6].stringValue,
        snippet: snippet,
        capturedAt: capturedAt,
        lastSeenAt: lastSeenAt,
        score: 0
      )
    }
  }

  func searchSnapshots(ftsQuery: String, limit: Int) throws -> [ContextSnapshotHit] {
    let rows = try query(
      """
      SELECT s.id, s.app_bundle, s.app_name, s.window_title,
             s.focused_name, s.focused_role, s.focused_path,
             snippet(snapshots_fts, 1, '', '', '…', 20),
             s.body, s.captured_at, s.last_seen_at,
             bm25(snapshots_fts, 3.0, 1.0, 2.0, 1.5)
      FROM snapshots_fts
      JOIN snapshots s ON s.rowid = snapshots_fts.rowid
      WHERE snapshots_fts MATCH ?
      ORDER BY bm25(snapshots_fts, 3.0, 1.0, 2.0, 1.5) ASC, s.last_seen_at DESC
      LIMIT ?
      """,
      [.text(ftsQuery), .int(Int64(limit))]
    )
    return try rows.map { row in
      guard row.count >= 12,
        let capturedAt = row[9].int64Value,
        let lastSeenAt = row[10].int64Value
      else { throw ContextStoreError.invalid }
      let rawSnippet = row[7].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      let fallbackBody = row[8].stringValue
      let snippet: String
      if !rawSnippet.isEmpty {
        snippet = rawSnippet
      } else {
        snippet = fallbackBody.count <= 160 ? fallbackBody : String(fallbackBody.prefix(159)) + "…"
      }
      let bm25 = row[11].doubleValue ?? 0
      return ContextSnapshotHit(
        id: row[0].stringValue,
        appBundle: row[1].stringValue,
        appName: row[2].stringValue,
        windowTitle: row[3].stringValue,
        focusedName: row[4].stringValue,
        focusedRole: row[5].stringValue,
        focusedPath: row[6].stringValue,
        snippet: snippet,
        capturedAt: capturedAt,
        lastSeenAt: lastSeenAt,
        score: -bm25
      )
    }
  }

  func forgetSnapshot(id: String) throws {
    let existing = try query("SELECT rowid FROM snapshots WHERE id = ? LIMIT 1", [.text(id)])
    guard let rowID = existing.first?.first?.int64Value else { return }
    try query("DELETE FROM snapshots_fts WHERE rowid = ?", [.int(rowID)])
    try query("DELETE FROM snapshots WHERE id = ?", [.text(id)])
  }

  func activity(from start: Int64, to end: Int64) throws -> [ContextActivity] {
    try query(
      """
      SELECT id, app_bundle, app_name, window_title, captured_at, last_seen_at
      FROM snapshots
      WHERE last_seen_at >= ? AND captured_at < ? AND (captured_at >= ? OR last_seen_at < ?)
      """,
      [.int(start), .int(end), .int(start), .int(end)]
    ).map { row in
      guard row.count == 6, let capturedAt = row[4].int64Value, let lastSeenAt = row[5].int64Value
      else { throw ContextStoreError.invalid }
      return ContextActivity(
        id: row[0].stringValue, appBundle: row[1].stringValue, appName: row[2].stringValue,
        windowTitle: row[3].stringValue, capturedAt: capturedAt, lastSeenAt: lastSeenAt)
    }
  }

  func activity(around start: Int64, _ end: Int64) throws -> (before: Int64?, after: Int64?) {
    func nearest(_ pick: String, _ test: String, _ time: Int64) throws -> [Int64] {
      try ["captured_at", "last_seen_at"].compactMap { column in
        try query("SELECT \(pick)(\(column)) FROM snapshots WHERE \(column) \(test) ?", [.int(time)])
          .first?.first?.int64Value
      }
    }
    return (try nearest("MAX", "<", start).max(), try nearest("MIN", ">=", end).min())
  }

  func forgetActivity(_ moments: [ContextMoment]) throws {
    for (id, group) in Dictionary(grouping: moments, by: \.id) {
      let row = try query("SELECT captured_at, last_seen_at FROM snapshots WHERE id = ?", [.text(id)])
      guard let first = row.first?[0].int64Value, let last = row.first?[1].int64Value else { continue }
      let times = Set(group.map(\.at))
      switch (times.contains(first), times.contains(last)) {
      case (true, true): try forgetSnapshot(id: id)
      case (false, false): break
      case (true, false), (false, true):
        // The box that was in use may belong to the forgotten visit, so it goes too.
        let kept = times.contains(first) ? last : first
        try query(
          """
          UPDATE snapshots
          SET captured_at = ?, last_seen_at = ?, focused_name = '', focused_role = '', focused_path = ''
          WHERE id = ?
          """, [.int(kept), .int(kept), .text(id)])
        try query(
          "UPDATE snapshots_fts SET focused_name = '' WHERE rowid = (SELECT rowid FROM snapshots WHERE id = ?)",
          [.text(id)])
      }
    }
  }

  func forgetActivity(from start: Int64, to end: Int64) throws {
    try forgetActivity(
      activity(from: start, to: end).flatMap { note in
        [note.capturedAt, note.lastSeenAt].filter { $0 >= start && $0 < end }
          .map { ContextMoment(id: note.id, at: $0) }
      })
  }

  // The search index keeps the words of a deleted note until its parts are merged.
  func dropForgottenWords() throws {
    try exec("INSERT INTO snapshots_fts(snapshots_fts) VALUES('optimize')")
  }

  func forgetActivity(appBundle: String) throws -> Int {
    let ids = try query(
      "SELECT id FROM snapshots WHERE LOWER(app_bundle) = ?", [.text(appBundle.lowercased())])
    for row in ids { try forgetSnapshot(id: row[0].stringValue) }
    return ids.count
  }

  // MARK: - Wiki Page Operations

  private func encodeStringArray(_ values: [String]) throws -> String {
    let data = try JSONEncoder().encode(values)
    guard let json = String(data: data, encoding: .utf8) else { throw ContextStoreError.invalid }
    return json
  }

  private func decodeStringArray(_ raw: String) -> [String] {
    guard !raw.isEmpty, let data = raw.data(using: .utf8),
      let parsed = try? JSONDecoder().decode([String].self, from: data)
    else {
      return []
    }
    return parsed
  }

  private func decodeWikiPage(_ row: [SQLCell]) throws -> WikiPageRecord {
    guard row.count >= 7, let updatedAt = row[6].int64Value else {
      throw ContextStoreError.invalid
    }
    return WikiPageRecord(
      slug: row[0].stringValue,
      kind: row[1].stringValue,
      title: row[2].stringValue,
      summaryMD: row[3].stringValue,
      aliases: decodeStringArray(row[4].stringValue),
      citedSnapshotIDs: decodeStringArray(row[5].stringValue),
      updatedAt: updatedAt
    )
  }

  func upsertWikiPage(_ page: WikiPageRecord) throws {
    let aliasesJSON = try encodeStringArray(page.aliases)
    let citationsJSON = try encodeStringArray(page.citedSnapshotIDs)
    try query(
      """
      INSERT INTO wiki_pages(slug, kind, title, summary_md, aliases, cited_snapshot_ids, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(slug) DO UPDATE SET
        kind = excluded.kind,
        title = excluded.title,
        summary_md = excluded.summary_md,
        aliases = excluded.aliases,
        cited_snapshot_ids = excluded.cited_snapshot_ids,
        updated_at = excluded.updated_at
      """,
      [
        .text(page.slug),
        .text(page.kind),
        .text(page.title),
        .text(page.summaryMD),
        .text(aliasesJSON),
        .text(citationsJSON),
        .int(page.updatedAt),
      ]
    )
  }

  func wikiPage(slug: String) throws -> WikiPageRecord? {
    let rows = try query(
      """
      SELECT slug, kind, title, summary_md, aliases, cited_snapshot_ids, updated_at
      FROM wiki_pages
      WHERE slug = ?
      LIMIT 1
      """,
      [.text(slug)]
    )
    return try rows.first.map(decodeWikiPage)
  }

  func listWikiPages(kind: String?, query search: String?) throws -> [WikiPageRecord] {
    var clauses = [String]()
    var params = [SQLParam]()
    if let kind = kind?.trimmingCharacters(in: .whitespacesAndNewlines), !kind.isEmpty {
      clauses.append("kind = ?")
      params.append(.text(kind))
    }
    if let search = search?.trimmingCharacters(in: .whitespacesAndNewlines), !search.isEmpty {
      let escaped = Self.escapeLike(search.lowercased())
      let pattern = "%\(escaped)%"
      clauses.append(
        "(LOWER(slug) LIKE ? ESCAPE '\\' OR LOWER(title) LIKE ? ESCAPE '\\' OR LOWER(aliases) LIKE ? ESCAPE '\\' OR LOWER(summary_md) LIKE ? ESCAPE '\\')"
      )
      params.append(contentsOf: [.text(pattern), .text(pattern), .text(pattern), .text(pattern)])
    }
    let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
    let rows = try query(
      """
      SELECT slug, kind, title, summary_md, aliases, cited_snapshot_ids, updated_at
      FROM wiki_pages
      \(whereClause)
      ORDER BY updated_at DESC, slug ASC
      """,
      params
    )
    return try rows.map(decodeWikiPage)
  }

  func searchWikiPagesForPrefetch(query search: String, limit: Int) throws -> [WikiPageRecord] {
    let tokens = search
      .precomposedStringWithCanonicalMapping
      .lowercased()
      .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
      .map(String.init)
      .filter { $0.count >= 2 }
    guard !tokens.isEmpty else { return [] }

    let uniqueTokens = Array(NSOrderedSet(array: tokens)).compactMap { $0 as? String }.prefix(6)
    var tokenClauses = [String]()
    var params = [SQLParam]()
    for token in uniqueTokens {
      let pattern = "%\(Self.escapeLike(token))%"
      tokenClauses.append(
        "(LOWER(title) LIKE ? ESCAPE '\\' OR LOWER(aliases) LIKE ? ESCAPE '\\' OR LOWER(slug) LIKE ? ESCAPE '\\')"
      )
      params.append(contentsOf: [.text(pattern), .text(pattern), .text(pattern)])
    }
    params.append(.int(Int64(limit)))
    let rows = try query(
      """
      SELECT slug, kind, title, summary_md, aliases, cited_snapshot_ids, updated_at
      FROM wiki_pages
      WHERE \(tokenClauses.joined(separator: " OR "))
      ORDER BY updated_at DESC, slug ASC
      LIMIT ?
      """,
      params
    )
    return try rows.map(decodeWikiPage)
  }

  func forgetWikiPage(slug: String) throws {
    try query("DELETE FROM wiki_pages WHERE slug = ?", [.text(slug)])
  }

  // MARK: - Chronicles

  func upsertChronicle(_ chronicle: ChronicleRecord) throws {
    let citationsJSON = try encodeStringArray(chronicle.citedSnapshotIDs)
    try query(
      """
      INSERT INTO chronicles(level, period_key, summary, cited_snapshot_ids, updated_at)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(level, period_key) DO UPDATE SET
        summary = excluded.summary,
        cited_snapshot_ids = excluded.cited_snapshot_ids,
        updated_at = excluded.updated_at
      """,
      [
        .text(chronicle.level),
        .text(chronicle.periodKey),
        .text(chronicle.summary),
        .text(citationsJSON),
        .int(chronicle.updatedAt),
      ]
    )
  }

  func listChronicles(level: String?, limit: Int) throws -> [ChronicleRecord] {
    let rows: [[SQLCell]]
    if let level = level?.trimmingCharacters(in: .whitespacesAndNewlines), !level.isEmpty {
      rows = try query(
        """
        SELECT level, period_key, summary, cited_snapshot_ids, updated_at
        FROM chronicles
        WHERE level = ?
        ORDER BY updated_at DESC, period_key DESC
        LIMIT ?
        """,
        [.text(level), .int(Int64(limit))]
      )
    } else {
      rows = try query(
        """
        SELECT level, period_key, summary, cited_snapshot_ids, updated_at
        FROM chronicles
        ORDER BY updated_at DESC, period_key DESC
        LIMIT ?
        """,
        [.int(Int64(limit))]
      )
    }
    return try rows.map { row in
      guard row.count >= 5, let updatedAt = row[4].int64Value else {
        throw ContextStoreError.invalid
      }
      return ChronicleRecord(
        level: row[0].stringValue,
        periodKey: row[1].stringValue,
        summary: row[2].stringValue,
        citedSnapshotIDs: decodeStringArray(row[3].stringValue),
        updatedAt: updatedAt
      )
    }
  }

  // MARK: - Promises

  func recordPromise(_ promise: PromiseRecord) throws {
    try query(
      """
      INSERT INTO promises(id, subject, summary, status, cited_snapshot_id, updated_at)
      VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        subject = excluded.subject,
        summary = excluded.summary,
        status = excluded.status,
        cited_snapshot_id = excluded.cited_snapshot_id,
        updated_at = excluded.updated_at
      """,
      [
        .text(promise.id),
        .text(promise.subject),
        .text(promise.summary),
        .text(promise.status),
        .text(promise.citedSnapshotID),
        .int(promise.updatedAt),
      ]
    )
  }

  func listPromises(status: String?) throws -> [PromiseRecord] {
    let rows: [[SQLCell]]
    if let status = status?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty {
      rows = try query(
        """
        SELECT id, subject, summary, status, cited_snapshot_id, updated_at
        FROM promises
        WHERE status = ?
        ORDER BY updated_at DESC, id ASC
        """,
        [.text(status)]
      )
    } else {
      rows = try query(
        """
        SELECT id, subject, summary, status, cited_snapshot_id, updated_at
        FROM promises
        ORDER BY updated_at DESC, id ASC
        """
      )
    }
    return try rows.map { row in
      guard row.count >= 6, let updatedAt = row[5].int64Value else {
        throw ContextStoreError.invalid
      }
      return PromiseRecord(
        id: row[0].stringValue,
        subject: row[1].stringValue,
        summary: row[2].stringValue,
        status: row[3].stringValue,
        citedSnapshotID: row[4].stringValue,
        updatedAt: updatedAt
      )
    }
  }

  func clearAll() throws {
    try exec(
      """
      DELETE FROM snapshots_fts;
      DELETE FROM snapshots;
      DELETE FROM wiki_pages;
      DELETE FROM chronicles;
      DELETE FROM promises;
      """
    )
  }

  private static func escapeLike(_ raw: String) -> String {
    raw
      .replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "%", with: "\\%")
      .replacingOccurrences(of: "_", with: "\\_")
  }
}

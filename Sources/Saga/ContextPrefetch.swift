import Foundation

struct ActiveFocusBreadcrumb: Equatable, Sendable, Codable {
  let appBundle: String
  let appName: String
  let windowTitle: String
  let urlOrPath: String
  let focusedName: String
  let focusedRole: String
  let focusedPath: String
  let updatedAt: Int64
}

struct HotContextEntry: Equatable, Identifiable, Sendable {
  let id: String
  let snapshotID: String
  let appBundle: String
  let appName: String
  let windowTitle: String
  let focusedName: String
  let focusedRole: String
  let summary: String
  let capturedAt: Int64
  let lastSeenAt: Int64
}

struct PrefetchedContext: Equatable, Sendable {
  struct Card: Equatable, Sendable {
    let kind: String
    let title: String
    let summary: String
    let citedSnapshotIDs: [String]
  }

  let promptBlock: String
  let tokenEstimate: Int
  let citedSnapshotIDs: [String]
  let elapsedMs: Double
  let cards: [Card]

  static let empty = PrefetchedContext(
    promptBlock: "", tokenEstimate: 0, citedSnapshotIDs: [], elapsedMs: 0, cards: []
  )
}

// Three-tier local retrieval helper:
// - L0: In-memory hot working-memory ring (<1ms) with active focus breadcrumb.
// - L1: Speculative SQLite FTS5 + Wiki alias/title pre-fetch (4-12ms target),
//       producing <= 250-token KV-cache-safe prompt-tail cards citing snapshot IDs.
// - L2: On-demand verbatim `snapshot(id:)` lookup for exact quote/number verification.
final class ContextPrefetch: @unchecked Sendable {
  static let defaultMaxTokens = 250
  static let defaultRetentionSeconds: Int64 = 2 * 3600  // 2h (within 30m-3h window)
  static let defaultMaxRingEntries = 64

  let store: ContextStore
  let retentionSeconds: Int64
  let maxRingEntries: Int

  private let lock = NSLock()
  private var hotRing = [HotContextEntry]()
  private var activeFocus: ActiveFocusBreadcrumb?
  private var cachedPrefetch: PrefetchedContext = .empty
  private var excludedBundleIDs: [String] = []
  private var filterGeneration = 0
  private var speculativeTask: Task<Void, Never>?

  init(
    store: ContextStore = .shared,
    retentionSeconds: Int64 = ContextPrefetch.defaultRetentionSeconds,
    maxRingEntries: Int = ContextPrefetch.defaultMaxRingEntries
  ) {
    self.store = store
    self.retentionSeconds = max(30 * 60, min(retentionSeconds, 3 * 3600))
    self.maxRingEntries = max(8, min(maxRingEntries, 256))
  }

  // MARK: - L0 Hot RAM Working-Memory Ring (<1ms)

  func recordActiveContext(
    snapshotID: String,
    appBundle: String,
    appName: String,
    windowTitle: String,
    urlOrPath: String = "",
    focusedName: String = "",
    focusedRole: String = "",
    focusedPath: String = "",
    summary: String,
    now: Int64 = Int64(Date().timeIntervalSince1970)
  ) {
    let trimmedSummary = Self.compactLine(summary, maxChars: 240)
    let breadcrumb = ActiveFocusBreadcrumb(
      appBundle: appBundle,
      appName: appName,
      windowTitle: windowTitle,
      urlOrPath: urlOrPath,
      focusedName: focusedName,
      focusedRole: focusedRole,
      focusedPath: focusedPath,
      updatedAt: now
    )
    let entry = HotContextEntry(
      id: snapshotID,
      snapshotID: snapshotID,
      appBundle: appBundle,
      appName: appName,
      windowTitle: windowTitle,
      focusedName: focusedName,
      focusedRole: focusedRole,
      summary: trimmedSummary,
      capturedAt: now,
      lastSeenAt: now
    )

    lock.lock()
    defer { lock.unlock() }
    activeFocus = breadcrumb
    pruneLocked(now: now)
    if let existingIdx = hotRing.firstIndex(where: { $0.snapshotID == snapshotID }) {
      let old = hotRing.remove(at: existingIdx)
      hotRing.append(
        HotContextEntry(
          id: old.id,
          snapshotID: old.snapshotID,
          appBundle: entry.appBundle,
          appName: entry.appName,
          windowTitle: entry.windowTitle,
          focusedName: entry.focusedName.isEmpty ? old.focusedName : entry.focusedName,
          focusedRole: entry.focusedRole.isEmpty ? old.focusedRole : entry.focusedRole,
          summary: entry.summary.isEmpty ? old.summary : entry.summary,
          capturedAt: old.capturedAt,
          lastSeenAt: max(old.lastSeenAt, now)
        )
      )
    } else {
      hotRing.append(entry)
    }
    if hotRing.count > maxRingEntries {
      hotRing.removeFirst(hotRing.count - maxRingEntries)
    }
  }

  func updateActiveFocus(_ breadcrumb: ActiveFocusBreadcrumb?) {
    lock.lock()
    activeFocus = breadcrumb
    lock.unlock()
  }

  func currentBreadcrumb() -> ActiveFocusBreadcrumb? {
    lock.lock()
    defer { lock.unlock() }
    return activeFocus
  }

  func hotEntries(limit: Int = 12, now: Int64 = Int64(Date().timeIntervalSince1970))
    -> [HotContextEntry]
  {
    lock.lock()
    defer { lock.unlock() }
    pruneLocked(now: now)
    guard limit > 0 else { return [] }
    return Array(hotRing.suffix(limit).reversed())
  }

  func latestPrefetch() -> PrefetchedContext {
    lock.lock()
    defer { lock.unlock() }
    return cachedPrefetch
  }

  func setExcludedBundleIDs(_ bundleIDs: [String]) {
    let normalized = Self.normalizeBundles(bundleIDs)
    lock.lock()
    if normalized == excludedBundleIDs {
      lock.unlock()
      return
    }
    excludedBundleIDs = normalized
    filterGeneration &+= 1
    hotRing.removeAll { PrivacyFilter.isExcludedBundle($0.appBundle, customExcluded: normalized) }
    if let focus = activeFocus,
      PrivacyFilter.isExcludedBundle(focus.appBundle, customExcluded: normalized)
    {
      activeFocus = nil
    }
    cachedPrefetch = .empty
    let task = speculativeTask
    speculativeTask = nil
    lock.unlock()
    task?.cancel()
  }

  private static func normalizeBundles(_ raw: [String]) -> [String] {
    var seen = Set<String>()
    var out = [String]()
    for item in raw {
      let cleaned = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if !cleaned.isEmpty, seen.insert(cleaned).inserted {
        out.append(cleaned)
      }
    }
    return out
  }

  func clearHotRing() {
    lock.lock()
    hotRing.removeAll()
    activeFocus = nil
    cachedPrefetch = .empty
    filterGeneration &+= 1
    let task = speculativeTask
    speculativeTask = nil
    lock.unlock()
    task?.cancel()
  }

  private func pruneLocked(now: Int64) {
    let cutoff = now - retentionSeconds
    hotRing.removeAll { $0.lastSeenAt < cutoff }
  }

  private func storeCachedPrefetch(_ result: PrefetchedContext, generation: Int) {
    lock.lock()
    if filterGeneration == generation {
      cachedPrefetch = result
    }
    lock.unlock()
  }

  private func snapshotHotState(now: Int64, customExcluded: [String]?) -> (
    ActiveFocusBreadcrumb?, [HotContextEntry], [String], Int
  ) {
    lock.lock()
    defer { lock.unlock() }
    pruneLocked(now: now)
    let excluded = customExcluded.map(Self.normalizeBundles) ?? excludedBundleIDs
    let filteredFocus = activeFocus.flatMap { focus in
      PrivacyFilter.isExcludedBundle(focus.appBundle, customExcluded: excluded) ? nil : focus
    }
    let filteredHot = Array(
      hotRing.filter { !PrivacyFilter.isExcludedBundle($0.appBundle, customExcluded: excluded) }
        .suffix(6)
        .reversed()
    )
    return (filteredFocus, filteredHot, excluded, filterGeneration)
  }

  // MARK: - L1 Speculative Pre-Fetch (4-12ms target, <= 250 tokens)

  func triggerSpeculativePrefetch(
    query: String,
    activeAppBundle: String? = nil,
    activeWindowTitle: String? = nil,
    excludedBundleIDs: [String]? = nil,
    maxTokens: Int = ContextPrefetch.defaultMaxTokens
  ) {
    let work = Task(priority: .userInitiated) { [weak self] in
      guard let self else { return }
      _ = await self.prefetch(
        query: query,
        activeAppBundle: activeAppBundle,
        activeWindowTitle: activeWindowTitle,
        excludedBundleIDs: excludedBundleIDs,
        maxTokens: maxTokens
      )
    }
    lock.lock()
    let previous = speculativeTask
    speculativeTask = work
    lock.unlock()
    previous?.cancel()
  }

  func prefetch(
    query: String,
    activeAppBundle: String? = nil,
    activeWindowTitle: String? = nil,
    excludedBundleIDs: [String]? = nil,
    maxTokens: Int = ContextPrefetch.defaultMaxTokens
  ) async -> PrefetchedContext {
    let started = ContinuousClock.now
    let tokenCap = max(40, min(maxTokens, ContextPrefetch.defaultMaxTokens))

    // Snapshot L0 RAM state first (<0.1ms).
    let now = Int64(Date().timeIntervalSince1970)
    let (focus, recentHot, excluded, generation) = snapshotHotState(
      now: now, customExcluded: excludedBundleIDs
    )

    let effectiveQuery = Self.composeLookupQuery(
      query: query, activeWindowTitle: activeWindowTitle ?? focus?.windowTitle
    )
    let rawBundle = activeAppBundle ?? focus?.appBundle
    let bundle = rawBundle.flatMap { candidate in
      PrivacyFilter.isExcludedBundle(candidate, customExcluded: excluded) ? nil : candidate
    }

    let lookup: ContextPrefetchLookupResult
    if effectiveQuery.isEmpty && (bundle ?? "").isEmpty {
      lookup = ContextPrefetchLookupResult(snapshots: [], wikiPages: [])
    } else {
      lookup = (try? await store.prefetchLookup(
        query: effectiveQuery,
        appBundle: bundle,
        snapshotLimit: 4,
        wikiLimit: 3
      )) ?? ContextPrefetchLookupResult(snapshots: [], wikiPages: [])
    }

    let filteredSnapshots = lookup.snapshots.filter { hit in
      !PrivacyFilter.isExcludedBundle(hit.appBundle, customExcluded: excluded)
        && !PrivacyFilter.isPrivateWindowTitle(hit.windowTitle)
        && !Sharing.personal(hit.snippet)
        && !PrivacyFilter.containsCredentialPattern(hit.snippet)
    }

    let built = Self.buildPromptBlock(
      focus: focus,
      hotEntries: recentHot,
      wikiPages: lookup.wikiPages,
      snapshotHits: filteredSnapshots,
      tokenCap: tokenCap
    )
    let elapsed = started.duration(to: .now)
    let elapsedMs =
      Double(elapsed.components.seconds) * 1000.0
      + Double(elapsed.components.attoseconds) / 1e15

    let result = PrefetchedContext(
      promptBlock: built.promptBlock,
      tokenEstimate: built.tokenEstimate,
      citedSnapshotIDs: built.citedSnapshotIDs,
      elapsedMs: elapsedMs,
      cards: built.cards
    )
    storeCachedPrefetch(result, generation: generation)
    return result
  }

  // MARK: - L2 Verbatim Snapshot Reader

  func readSnapshot(id: String) async throws -> ContextSnapshot? {
    try await store.snapshot(id: id)
  }

  // MARK: - Token Budget & Prompt Formatting

  static func estimateTokens(_ text: String) -> Int {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return 0 }
    let words = trimmed.split(whereSeparator: \.isWhitespace).count
    let byChars = Int(ceil(Double(trimmed.count) / 3.6))
    return max(words, byChars)
  }

  private static func composeLookupQuery(query: String, activeWindowTitle: String?) -> String {
    let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedQuery.isEmpty { return trimmedQuery }
    return activeWindowTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  private static func compactLine(_ text: String, maxChars: Int) -> String {
    let flat = text
      .split(whereSeparator: \.isWhitespace)
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard flat.count > maxChars else { return flat }
    return String(flat.prefix(max(1, maxChars - 1))) + "…"
  }

  private struct BuiltPrompt {
    let promptBlock: String
    let tokenEstimate: Int
    let citedSnapshotIDs: [String]
    let cards: [PrefetchedContext.Card]
  }

  private static func buildPromptBlock(
    focus: ActiveFocusBreadcrumb?,
    hotEntries: [HotContextEntry],
    wikiPages: [WikiPageRecord],
    snapshotHits: [ContextSnapshotHit],
    tokenCap: Int
  ) -> BuiltPrompt {
    let header = "[Local Context (read-only; verify exact quotes via snapshot_id)]"
    var lines = [header]
    var cards = [PrefetchedContext.Card]()
    var citedOrdered = [String]()
    var citedSet = Set<String>()

    func appendIfFits(_ line: String, card: PrefetchedContext.Card) -> Bool {
      let candidate = (lines + [line]).joined(separator: "\n")
      if estimateTokens(candidate) <= tokenCap {
        lines.append(line)
        cards.append(card)
        for sid in card.citedSnapshotIDs where !sid.isEmpty && citedSet.insert(sid).inserted {
          citedOrdered.append(sid)
        }
        return true
      }
      // Attempt a tightly truncated version if budget still has room for a short card.
      let remainingTokens = tokenCap - estimateTokens(lines.joined(separator: "\n")) - 2
      guard remainingTokens >= 12 else { return false }
      let maxChars = max(36, Int(Double(remainingTokens) * 3.2))
      let trimmedLine = compactLine(line, maxChars: maxChars)
      let trimmedCandidate = (lines + [trimmedLine]).joined(separator: "\n")
      guard estimateTokens(trimmedCandidate) <= tokenCap else { return false }
      lines.append(trimmedLine)
      cards.append(card)
      for sid in card.citedSnapshotIDs where !sid.isEmpty && citedSet.insert(sid).inserted {
        citedOrdered.append(sid)
      }
      return true
    }

    if let focus {
      let appLabel = compactLine(focus.appName.isEmpty ? focus.appBundle : focus.appName, maxChars: 36)
      let titleLabel = compactLine(focus.windowTitle, maxChars: 64)
      var detail = "\(appLabel)"
      if !titleLabel.isEmpty { detail += " — \"\(titleLabel)\"" }
      if !focus.focusedName.isEmpty || !focus.focusedRole.isEmpty {
        let namePart = compactLine(focus.focusedName, maxChars: 36)
        let rolePart = compactLine(focus.focusedRole, maxChars: 24)
        let focusDesc = [namePart, rolePart.isEmpty ? "" : "[\(rolePart)]"]
          .filter { !$0.isEmpty }
          .joined(separator: " ")
        if !focusDesc.isEmpty { detail += " (focus: \(focusDesc))" }
      }
      let line = "- Active: \(detail)"
      _ = appendIfFits(
        line,
        card: PrefetchedContext.Card(
          kind: "focus", title: appLabel, summary: detail, citedSnapshotIDs: []
        )
      )
    }

    for page in wikiPages {
      let summary = compactLine(page.summaryMD, maxChars: 130)
      let citations = Array(page.citedSnapshotIDs.prefix(2))
      let citeTag = citations.isEmpty
        ? "" : " [snapshot:\(citations.joined(separator: ","))]"
      let title = compactLine(page.title, maxChars: 48)
      let line = "- Wiki [\(page.slug)]\(citeTag): \(title) — \(summary)"
      if !appendIfFits(
        line,
        card: PrefetchedContext.Card(
          kind: "wiki", title: title, summary: summary, citedSnapshotIDs: citations
        )
      ) {
        break
      }
    }

    var seenSnapIDs = Set<String>()
    for hit in snapshotHits {
      guard seenSnapIDs.insert(hit.id).inserted else { continue }
      let app = compactLine(hit.appName, maxChars: 28)
      let title = compactLine(hit.windowTitle, maxChars: 48)
      let snippet = compactLine(hit.snippet, maxChars: 130)
      let focusTag = hit.focusedName.isEmpty
        ? "" : " [focus:\(compactLine(hit.focusedName, maxChars: 28))]"
      let line = "- Snapshot [\(hit.id)] \(app) (\"\(title)\")\(focusTag): \(snippet)"
      if !appendIfFits(
        line,
        card: PrefetchedContext.Card(
          kind: "snapshot", title: title.isEmpty ? app : title, summary: snippet,
          citedSnapshotIDs: [hit.id]
        )
      ) {
        break
      }
    }

    for entry in hotEntries.prefix(2) {
      guard seenSnapIDs.insert(entry.snapshotID).inserted else { continue }
      let app = compactLine(entry.appName, maxChars: 28)
      let title = compactLine(entry.windowTitle, maxChars: 44)
      let summary = compactLine(entry.summary, maxChars: 110)
      let line = "- Recent [\(entry.snapshotID)] \(app) (\"\(title)\"): \(summary)"
      if !appendIfFits(
        line,
        card: PrefetchedContext.Card(
          kind: "hot", title: title.isEmpty ? app : title, summary: summary,
          citedSnapshotIDs: [entry.snapshotID]
        )
      ) {
        break
      }
    }

    guard lines.count > 1 else {
      return BuiltPrompt(promptBlock: "", tokenEstimate: 0, citedSnapshotIDs: [], cards: [])
    }

    let block = lines.joined(separator: "\n")
    return BuiltPrompt(
      promptBlock: block,
      tokenEstimate: estimateTokens(block),
      citedSnapshotIDs: citedOrdered,
      cards: cards
    )
  }
}

import AppKit
import Foundation

extension NativeChecks {
  @MainActor static func axTreeCacheChecks() throws {
    // MARK: 1. AXTreeCache hit/miss, TTL expiry, generation bump, and privacy guards.
    let cache = AXTreeCache(ttl: 3.0)
    let pidA: pid_t = 41_001
    let pidB: pid_t = 41_002
    let hash1 = AXTreeCache.windowHash(
      windowNumber: 101, bounds: CGRect(x: 0, y: 0, width: 1280, height: 800), title: "Notes"
    )
    let hash2 = AXTreeCache.windowHash(
      windowNumber: 102, bounds: CGRect(x: 0, y: 0, width: 1280, height: 800), title: "Other"
    )
    let t0 = Date(timeIntervalSince1970: 1_760_000_000)

    let sampleControls = [
      CachedAXControl(label: "Export", role: "button", box: CGRect(x: 10, y: 10, width: 80, height: 28)),
      CachedAXControl(label: "Cancel", role: "button", box: CGRect(x: 100, y: 10, width: 80, height: 28)),
      // Sensitive/blocked label must be stripped on store.
      CachedAXControl(label: "Show Password", role: "button", box: CGRect(x: 200, y: 10, width: 90, height: 28)),
    ]

    // Cold cache miss.
    precondition(
      cache.cachedControls(
        pid: pidA, windowHash: hash1, bundleID: "com.apple.Notes", secureInput: false, now: t0
      ) == nil
    )

    // Store & verify hit within TTL + blocked label filtered out.
    let stored = cache.store(
      controls: sampleControls,
      pid: pidA,
      windowHash: hash1,
      bundleID: "com.apple.Notes",
      windowTitle: "Q3 Notes",
      isPrivate: false,
      secureInput: false,
      now: t0
    )
    precondition(stored)

    let hit = cache.cachedControls(
      pid: pidA,
      windowHash: hash1,
      bundleID: "com.apple.Notes",
      secureInput: false,
      now: t0.addingTimeInterval(2.9)
    )
    precondition(hit?.count == 2)
    precondition(hit?.map(\.label) == ["Export", "Cancel"])

    // Different windowHash or different pid misses.
    precondition(
      cache.cachedControls(
        pid: pidA, windowHash: hash2, bundleID: "com.apple.Notes", secureInput: false, now: t0
      ) == nil
    )
    precondition(
      cache.cachedControls(
        pid: pidB, windowHash: hash1, bundleID: "com.apple.Notes", secureInput: false, now: t0
      ) == nil
    )

    // Clock-backward anomaly misses.
    precondition(
      cache.cachedControls(
        pid: pidA,
        windowHash: hash1,
        bundleID: "com.apple.Notes",
        secureInput: false,
        now: t0.addingTimeInterval(-0.1)
      ) == nil
    )

    // Re-store and verify TTL expiry after 3.0s.
    precondition(
      cache.store(
        controls: Array(sampleControls.prefix(2)),
        pid: pidA,
        windowHash: hash1,
        bundleID: "com.apple.Notes",
        secureInput: false,
        now: t0
      )
    )
    precondition(
      cache.cachedControls(
        pid: pidA,
        windowHash: hash1,
        bundleID: "com.apple.Notes",
        secureInput: false,
        now: t0.addingTimeInterval(3.01)
      ) == nil
    )

    // Generation bump on PID invalidation (and isolation of other PIDs).
    precondition(
      cache.store(
        controls: Array(sampleControls.prefix(2)),
        pid: pidA, windowHash: hash1, bundleID: "com.apple.Notes", secureInput: false, now: t0
      )
    )
    precondition(
      cache.store(
        controls: Array(sampleControls.prefix(2)),
        pid: pidB, windowHash: hash2, bundleID: "com.apple.TextEdit", secureInput: false, now: t0
      )
    )
    let genABefore = cache.generation(for: pidA, windowHash: hash1)
    let genBBefore = cache.generation(for: pidB, windowHash: hash2)
    cache.invalidate(pid: pidA)
    precondition(cache.generation(for: pidA, windowHash: hash1) > genABefore)
    precondition(cache.generation(for: pidA) > genABefore)
    precondition(cache.generation(for: pidB, windowHash: hash2) == genBBefore)
    precondition(
      cache.cachedControls(
        pid: pidA, windowHash: hash1, bundleID: "com.apple.Notes", secureInput: false, now: t0
      ) == nil
    )
    precondition(
      cache.cachedControls(
        pid: pidB, windowHash: hash2, bundleID: "com.apple.TextEdit", secureInput: false, now: t0
      )?.count == 2
    )

    // AX notification callback bumps generation and invalidates.
    let genBPreNotify = cache.generation(for: pidB, windowHash: hash2)
    cache.handleAXNotification(pid: pidB)
    precondition(cache.generation(for: pidB, windowHash: hash2) > genBPreNotify)
    precondition(
      cache.cachedControls(
        pid: pidB, windowHash: hash2, bundleID: "com.apple.TextEdit", secureInput: false, now: t0
      ) == nil
    )

    // invalidateAll bumps every tracked generation and clears entries.
    precondition(
      cache.store(
        controls: Array(sampleControls.prefix(2)),
        pid: pidA, windowHash: hash1, bundleID: "com.apple.Notes", secureInput: false, now: t0
      )
    )
    let genPreAll = cache.generation(for: pidA, windowHash: hash1)
    cache.invalidateAll()
    precondition(cache.generation(for: pidA, windowHash: hash1) > genPreAll)
    precondition(
      cache.cachedControls(
        pid: pidA, windowHash: hash1, bundleID: "com.apple.Notes", secureInput: false, now: t0
      ) == nil
    )

    // Protected apps, excluded bundles, private windows, and secure input strictly refused.
    for protectedBundle in [
      "com.1password.1password",
      "com.apple.keychainaccess",
      "com.bitwarden.desktop",
      "com.apple.systempreferences",
      "com.apple.Wallet",
      "com.apple.Health",
      "",
    ] {
      let protectedPID: pid_t = 42_000 + pid_t(protectedBundle.count)
      let ok = cache.store(
        controls: Array(sampleControls.prefix(2)),
        pid: protectedPID,
        windowHash: hash1,
        bundleID: protectedBundle,
        secureInput: false,
        now: t0
      )
      precondition(!ok)
      precondition(
        cache.cachedControls(
          pid: protectedPID, windowHash: hash1, bundleID: protectedBundle, secureInput: false, now: t0
        ) == nil
      )
    }
    precondition(
      !cache.store(
        controls: Array(sampleControls.prefix(2)),
        pid: pidA,
        windowHash: hash1,
        bundleID: "com.apple.Safari",
        windowTitle: "Private Browsing — Search",
        isPrivate: false,
        secureInput: false,
        now: t0
      )
    )
    precondition(
      !cache.store(
        controls: Array(sampleControls.prefix(2)),
        pid: pidA,
        windowHash: hash1,
        bundleID: "com.apple.Notes",
        isPrivate: true,
        secureInput: false,
        now: t0
      )
    )
    precondition(
      !cache.store(
        controls: Array(sampleControls.prefix(2)),
        pid: pidA,
        windowHash: hash1,
        bundleID: "com.apple.Notes",
        isPrivate: false,
        secureInput: true,
        now: t0
      )
    )
    // Even if stored while safe, cachedControls refuses to return when secureInput becomes true.
    precondition(
      cache.store(
        controls: Array(sampleControls.prefix(2)),
        pid: pidA, windowHash: hash1, bundleID: "com.apple.Notes", secureInput: false, now: t0
      )
    )
    precondition(
      cache.cachedControls(
        pid: pidA, windowHash: hash1, bundleID: "com.apple.Notes", secureInput: true, now: t0
      ) == nil
    )

    // Verify all 7 AXObserver notification constants are registered.
    precondition(AXTreeCache.observedNotifications.count == 7)
    precondition(AXTreeCache.observedNotifications.contains(kAXUIElementDestroyedNotification as String))
    precondition(AXTreeCache.observedNotifications.contains(kAXTitleChangedNotification as String))
    precondition(AXTreeCache.observedNotifications.contains(kAXValueChangedNotification as String))
    precondition(
      AXTreeCache.observedNotifications.contains(kAXFocusedUIElementChangedNotification as String)
    )
    precondition(AXTreeCache.observedNotifications.contains(kAXWindowMovedNotification as String))
    precondition(AXTreeCache.observedNotifications.contains(kAXWindowResizedNotification as String))
    precondition(AXTreeCache.observedNotifications.contains(kAXLayoutChangedNotification as String))

    // MARK: 2. CompactControlIndex deterministic IDs, prompt table, resolution, and safety filtering.
    precondition(CompactControlIndex.shortID(for: 0) == "A")
    precondition(CompactControlIndex.shortID(for: 25) == "Z")
    precondition(CompactControlIndex.shortID(for: 26) == "a")
    precondition(CompactControlIndex.shortID(for: 51) == "z")
    precondition(CompactControlIndex.shortID(for: 52) == "A1")
    precondition(CompactControlIndex.shortID(for: 77) == "Z1")
    precondition(CompactControlIndex.shortID(for: 78) == "A2")
    precondition(CompactControlIndex.shortID(for: 285) == "Z9")
    precondition(CompactControlIndex.shortID(for: 286) == nil)
    precondition(CompactControlIndex.shortID(for: -1) == nil)

    let mixedCandidates: [CompactControlIndex.ControlCandidate] = [
      .init(key: "c1", label: "Export", role: "button"),
      .init(key: "c2", label: "Delete Account", role: "button"),     // highImpact -> rejected
      .init(key: "c3", label: "Cancel", role: "button"),
      .init(key: "c4", label: "Send Payment", role: "button"),       // highImpact -> rejected
      .init(key: "c5", label: "Show Password", role: "button"),      // blocked -> rejected
      .init(key: "c6", label: "Hidden Button", role: "button", visible: false),  // hidden -> rejected
      .init(key: "c7", label: "Submit Order", role: "button"),       // highImpact -> rejected
      .init(key: "dup", label: "Option One", role: "button"),        // ambiguous key -> rejected
      .init(key: "dup", label: "Option Two", role: "button"),        // ambiguous key -> rejected
      .init(key: "c8", label: "Zoom In", role: "button"),
    ]
    let index = CompactControlIndex(candidates: mixedCandidates)
    precondition(index.count == 3)
    precondition(index.entries.map(\.shortID) == ["A", "B", "C"])
    precondition(index.entries.map(\.key) == ["c1", "c3", "c8"])
    precondition(index.promptTable() == "A: Export\nB: Cancel\nC: Zoom In")

    // Exact 1-token bare pick & JSON pick resolution.
    precondition(index.resolve("A")?.key == "c1")
    precondition(index.resolve("  B\n")?.key == "c3")
    precondition(index.resolve("\"C\"")?.key == "c8")
    precondition(index.resolve(#"{"pick":"A"}"#)?.key == "c1")
    precondition(index.resolve("```json\n{\"pick\":\"B\"}\n```")?.key == "c3")

    // Case-sensitivity & A-Z / a-z / A1-Z9 full-range resolution.
    let largeCandidates = (0..<60).map { i in
      CompactControlIndex.ControlCandidate(key: "ctrl-\(i)", label: "Layer \(i)", role: "button")
    }
    let largeIndex = CompactControlIndex(candidates: largeCandidates)
    precondition(largeIndex.count == 60)
    precondition(largeIndex.resolve("A")?.key == "ctrl-0")
    precondition(largeIndex.resolve("Z")?.key == "ctrl-25")
    precondition(largeIndex.resolve("a")?.key == "ctrl-26")
    precondition(largeIndex.resolve("z")?.key == "ctrl-51")
    precondition(largeIndex.resolve("A1")?.key == "ctrl-52")
    precondition(largeIndex.resolve(#"{"pick":"H1"}"#)?.key == "ctrl-59")
    precondition(largeIndex.resolve("I1") == nil)

    // Unknown, none, risky, and ambiguous picks are cleanly rejected.
    for rejected in [
      "",
      "none",
      "D",
      "a",             // lowercase 'a' does not exist in 3-entry `index`
      "A1",
      "A B",
      "A or B",
      "Delete Account",
      #"{"pick":"Z"}"#,
      #"{"pick":"none"}"#,
      #"{"pick":null}"#,
      #"{"pick":"A","choice":"B"}"#,
      #"{"pick":"A","op":"click"}"#,
    ] {
      precondition(index.resolvePick(rejected) == .none)
      precondition(index.resolve(rejected) == nil)
    }

    // Full JSON fallback passes through cleanly for the planner/decision parser.
    let fullJSON = #"{"op":"click","target":"Export"}"#
    precondition(index.resolvePick(fullJSON) == .jsonFallback(fullJSON))
    precondition(index.resolve(fullJSON) == nil)

    print(
      "AXTreeCache & CompactControlIndex checks passed: hit/miss, 3s TTL, generation invalidation, protected-app refusal, A-Z/a-z/A1-Z9 resolution & safety filtering."
    )
  }
}

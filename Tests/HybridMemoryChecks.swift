import Darwin
import Foundation
import SQLite3

extension NativeChecks {
  private static func hybridScratchRoot() throws -> URL {
    // Resolve /var -> /private/var so SQLITE_OPEN_NOFOLLOW and lstat checks
    // inspect canonical directories with zero symlink components.
    guard let canonical = realpath(FileManager.default.temporaryDirectory.path, nil) else {
      throw ContextStoreError.unavailable
    }
    defer { free(canonical) }
    let parent = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
      .appendingPathComponent("saga-hybrid-memory-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: parent, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700]
    )
    return parent.appendingPathComponent("Memory.noindex", isDirectory: true)
  }

  private static func posixMode(_ url: URL) throws -> Int {
    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attrs[.posixPermissions] as! NSNumber).intValue
  }

  static func hybridMemoryChecks() async throws {
    let fm = FileManager.default
    let root = try hybridScratchRoot()
    defer { try? fm.removeItem(at: root.deletingLastPathComponent()) }

    // 1. PrivacyFilter: secure input, protected apps, incognito, excluded bundles, sensitive strings.
    precondition(
      PrivacyFilter.shouldCapture(
        bundleID: "com.apple.Notes",
        windowTitle: "Q3 Product Roadmap",
        isPrivate: false,
        secureInput: false,
        excludedBundleIDs: []
      )
    )
    precondition(
      !PrivacyFilter.shouldCapture(
        bundleID: "com.apple.Notes",
        windowTitle: "Q3 Product Roadmap",
        isPrivate: false,
        secureInput: true
      )
    )
    precondition(
      !PrivacyFilter.shouldCapture(
        bundleID: "com.apple.Safari",
        windowTitle: "Research Article",
        isPrivate: true,
        secureInput: false
      )
    )
    for privateTitle in [
      "Private Browsing — Docs",
      "Dashboard - Incognito",
      "Search (Private)",
      "InPrivate Window",
      "New Private Tab - Brave",
    ] {
      precondition(
        !PrivacyFilter.shouldCapture(
          bundleID: "com.google.Chrome",
          windowTitle: privateTitle,
          isPrivate: false,
          secureInput: false
        )
      )
    }
    for protectedBundle in [
      "com.1password.1password",
      "com.bitwarden.desktop",
      "com.apple.keychainaccess",
      "com.apple.Passwords",
      "com.apple.systempreferences",
      "com.apple.Wallet",
      "com.apple.Health",
      "com.example.mybanking",
    ] {
      precondition(
        !PrivacyFilter.shouldCapture(
          bundleID: protectedBundle,
          windowTitle: "Main",
          isPrivate: false,
          secureInput: false
        )
      )
    }
    precondition(
      !PrivacyFilter.shouldCapture(
        bundleID: "com.acme.VaultApp",
        windowTitle: "Overview",
        isPrivate: false,
        secureInput: false,
        excludedBundleIDs: ["com.acme.VaultApp"]
      )
    )
    precondition(
      !PrivacyFilter.shouldCapture(
        bundleID: "com.apple.Notes",
        windowTitle: "Enter your password to continue",
        isPrivate: false,
        secureInput: false
      )
    )
    // A task may look at such a page. Only what Saga keeps for later is held to the word.
    precondition(
      PrivacyFilter.shouldCapture(
        bundleID: "com.apple.Safari", windowTitle: "Enter your password to continue",
        isPrivate: false, secureInput: false, forTask: true))
    precondition(
      !PrivacyFilter.shouldCapture(
        bundleID: "com.apple.Safari", windowTitle: "Private Browsing — Sign in",
        isPrivate: false, secureInput: false, forTask: true))
    precondition(PrivacyFilter.sanitizeText("Forgot your password?") == nil)
    precondition(
      PrivacyFilter.sanitizeText("Forgot your password?", forTask: true) == "Forgot your password?")
    for sensitiveText in [
      "My password is hunter2",
      "Token: sk-live-1234567890abcdef123456",
      "ghp_1234567890abcdefghijklmnop",
      "AKIAIOSFODNN7EXAMPLE",
      "AIzaSyD-1234567890abcdefghijklmno",
      "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA...",
      "Authorization: Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc123def456",
      "Card number 4111 1111 1111 1111",
      "https://alice:supersecret@example.com/admin",
    ] {
      precondition(PrivacyFilter.sanitizeText(sensitiveText) == nil)
    }
    precondition(
      PrivacyFilter.sanitizeText("  Ship hybrid\u{0000} memory  \n\n\n\nwith sub-12ms prefetch  ")
        == "Ship hybrid memory\n\nwith sub-12ms prefetch"
    )
    // Of an address only the site is kept. The rest can open something for whoever has it.
    for (text, kept) in [
      ("https://docs.example.com/spec?code=secret123#frag", "docs.example.com"),
      ("example.org/reset/8fK2mQ", "example.org"),
      ("Reset it here: https://example.org/reset/8fK2mQ. Then sign in.", "Reset it here: example.org Then sign in."),
      ("See (https://example.org/a/b) and www.example.net/invite?x=9f", "See (example.org and www.example.net"),
      ("http://localhost:3000/reset/8fK2 or localhost:5173/reset/8fK2", "localhost or localhost"),
      ("192.168.1.20/admin?key=8fK2", "192.168.1.20"),
      ("meet.example.com/abc-defg-hij\nSecond line", "meet.example.com\nSecond line"),
      ("https://räksmörgås.example/å/8fK2", "räksmörgås.example"),
      ("Open file:///Users/demo/Notes/apollo.md now", "Open now"),
      ("slack://channel?id=8fK2", ""), ("https%3A%2F%2Fexample.org%2Freset%2F8fK2", ""),
      ("Join example.org?token=8fK2", "Join example.org"), ("example.org#8fK2", "example.org"),
      ("mail:https://a.example/x,https://b.example/y", "mail:a.example"),
      // These are no addresses.
      ("Yes/no, 24/7 and 12/28. Ready?", "Yes/no, 24/7 and 12/28. Ready?"),
      ("Item #4 in TCP/IP, and/or C#", "Item #4 in TCP/IP, and/or C#"),
      ("Sources/Saga/App.swift", "Sources/Saga/App.swift"), ("48,250 EUR/month", "48,250 EUR/month"),
      ("Meeting 10:30/11:00", "Meeting 10:30/11:00"), ("README.md/CHANGELOG.md", "README.md/CHANGELOG.md"),
      ("Compare foo.ts/bar.ts, please", "Compare foo.ts/bar.ts, please"), ("a.cpp/b.cpp.", "a.cpp/b.cpp."),
      ("2026-12-28T10:30/11:00", "2026-12-28T10:30/11:00"), ("Read docs.rs/index.html", "Read docs.rs"),
      ("Compare Budget.xlsx/Forecast.csv", "Compare Budget.xlsx/Forecast.csv"), ("node.js/react", "node.js/react"),
      ("https://notes.js/reset/8fK2", "notes.js"),
      ("example.com/other.com", "example.com"), ("mymac:8080/reset/8fK2", "mymac"), ("transfer.sh/8fK2/notes.txt", "transfer.sh"), ("hub.py/8fK2", "hub.py"),
      ("example.org/", "example.org/"), ("50% off", "50% off"), ("Note 3.5/5", "Note 3.5/5"),
    ] {
      let got = PrivacyFilter.sitesOnly(text)
      precondition(got == kept, "\(text): \(got)")
      precondition(PrivacyFilter.sitesOnly(got) == got, text)
    }
    precondition(PrivacyFilter.noteText("https://alice:supersecret@example.com/admin") == nil)

    // 2. ContextStore: lazy open, 0700/0600 permissions, symlink refusal, in-place dedup & focus breadcrumbs.
    let store = ContextStore(root: root)
    let missingSnap = try await store.snapshot(id: "missing")
    precondition(missingSnap == nil)
    precondition(!fm.fileExists(atPath: root.path))

    let t1: Int64 = 1_760_000_100
    let t2: Int64 = 1_760_000_420
    let body1 =
      "Project Apollo launch checklist: confirm Q3 budget 48,250 EUR, finalize macOS glass notch build, and review latency budget of 12ms."
    let snap1 = ContextSnapshot(
      id: "snap-apollo-1",
      appBundle: "com.apple.Notes",
      appName: "Notes",
      windowTitle: "Project Apollo Launch Plan",
      focusedName: "Checklist Editor",
      focusedRole: "AXTextArea",
      focusedPath: "AXWindow > AXSplitGroup > AXScrollArea > AXTextArea",
      body: body1,
      capturedAt: t1,
      lastSeenAt: t1
    )
    let firstWrite = try await store.recordSnapshot(snap1)
    precondition(firstWrite.id == "snap-apollo-1" && !firstWrite.deduplicated)

    // Permissions check: 0700 dirs, 0600 database.
    let dbURL = await store.databaseURL
    let wikiURL = await store.wikiRoot
    let entitiesURL = await store.entitiesRoot
    let rootMode = try posixMode(root)
    let wikiMode = try posixMode(wikiURL)
    let entitiesMode = try posixMode(entitiesURL)
    let dbMode = try posixMode(dbURL)
    precondition(rootMode == 0o700)
    precondition(wikiMode == 0o700)
    precondition(entitiesMode == 0o700)
    precondition(dbMode == 0o600)

    // In-place dedup with identical contentHash: preserves id & capturedAt, advances lastSeenAt & focused_*.
    let snap1Again = ContextSnapshot(
      id: "snap-apollo-duplicate",
      appBundle: "com.apple.Notes",
      appName: "Notes",
      windowTitle: "Project Apollo Launch Plan",
      focusedName: "Budget Table",
      focusedRole: "AXTable",
      focusedPath: "AXWindow > AXSplitGroup > AXTable",
      contentHash: snap1.contentHash,
      body: body1,
      capturedAt: t2,
      lastSeenAt: t2
    )
    let dedupWrite = try await store.recordSnapshot(snap1Again)
    precondition(dedupWrite.id == "snap-apollo-1" && dedupWrite.deduplicated)
    let allRecent = try await store.recentSnapshots(limit: 20)
    precondition(allRecent.count == 1)
    let stored = try await store.snapshot(id: "snap-apollo-1")!
    precondition(stored.capturedAt == t1)
    precondition(stored.lastSeenAt == t2)
    precondition(stored.focusedName == "Budget Table")
    precondition(stored.focusedRole == "AXTable")
    precondition(stored.focusedPath == "AXWindow > AXSplitGroup > AXTable")

    // Verify FTS5 reflects updated focused_name and safely escapes hostile FTS queries.
    let focusSearch = try await store.searchSnapshots(query: "Budget Table", limit: 5)
    precondition(focusSearch.count == 1 && focusSearch[0].id == "snap-apollo-1")
    let hostileSearch = try await store.searchSnapshots(
      query: #"Apollo "unterminated OR NOT -- foo:bar (C++)"#, limit: 5
    )
    precondition(hostileSearch.contains(where: { $0.id == "snap-apollo-1" }))

    // Add extra snapshots to test ranking & <= 250-token cap under dense context.
    for i in 2...8 {
      let extraBody =
        "Project Apollo milestone \(i): coordinate design review, accessibility verification, and release sign-off for sprint \(i). "
        + String(repeating: "Detailed benchmark notes for Apollo release pipeline. ", count: 6)
      _ = try await store.recordSnapshot(
        ContextSnapshot(
          id: "snap-apollo-\(i)",
          appBundle: "com.example.Editor",
          appName: "Editor",
          windowTitle: "Apollo Sprint \(i)",
          focusedName: "Draft \(i)",
          focusedRole: "AXTextArea",
          focusedPath: "AXWindow > AXTextArea",
          body: extraBody,
          capturedAt: t2 + Int64(i * 10),
          lastSeenAt: t2 + Int64(i * 10)
        )
      )
    }

    // 3. Slug sanitization rejects traversal and invalid slugs.
    for badSlug in [
      "../x", "..\\x", "/etc/passwd", "foo/bar", ".", "..", ".hidden", "", "has space", "a..b",
    ] {
      precondition(ContextStore.sanitizeSlug(badSlug) == nil)
      do {
        _ = try await store.wikiPage(slug: badSlug)
        preconditionFailure("accepted traversal slug \(badSlug)")
      } catch ContextStoreError.invalidSlug {}
      do {
        try await store.upsertWikiPage(
          WikiPageRecord(slug: badSlug, title: "Bad", summaryMD: "Should fail")
        )
        preconditionFailure("upserted traversal slug \(badSlug)")
      } catch ContextStoreError.invalidSlug {}
      do {
        try await store.forgetWikiPage(slug: badSlug)
        preconditionFailure("forgot traversal slug \(badSlug)")
      } catch ContextStoreError.invalidSlug {}
    }

    // 4. Wiki page upsert, owner-only 0600 Markdown render, search, and 1-click forget.
    let wikiPage = WikiPageRecord(
      slug: "project-apollo",
      kind: "project",
      title: "Project Apollo",
      summaryMD: "Cross-platform glass notch and hybrid local context launch. Budget confirmed at 48,250 EUR.",
      aliases: ["Apollo Launch", "Glass Notch"],
      citedSnapshotIDs: ["snap-apollo-1", "snap-apollo-2"],
      updatedAt: t2
    )
    try await store.upsertWikiPage(wikiPage)
    let mdURL = try await store.wikiFileURL(forSlug: "project-apollo")
    precondition(fm.fileExists(atPath: mdURL.path))
    let mdMode = try posixMode(mdURL)
    precondition(mdMode == 0o600)
    let mdText = try String(contentsOf: mdURL, encoding: .utf8)
    precondition(mdText.contains("# Project Apollo") && mdText.contains("snap-apollo-1"))
    let fetchedWiki = try await store.wikiPage(slug: "project-apollo")
    precondition(fetchedWiki == wikiPage)
    let aliasMatches = try await store.listWikiPages(kind: "project", query: "Glass Notch")
    precondition(aliasMatches.count == 1 && aliasMatches[0].slug == "project-apollo")

    // Chronicles & Promises CRUD.
    try await store.upsertChronicle(
      ChronicleRecord(
        level: "daily",
        periodKey: "2026-12-21",
        summary: "Finalized Project Apollo checklist and hybrid memory store.",
        citedSnapshotIDs: ["snap-apollo-1"],
        updatedAt: t2
      )
    )
    let chronicles = try await store.listChronicles(level: "daily")
    precondition(chronicles.count == 1 && chronicles[0].periodKey == "2026-12-21")

    try await store.recordPromise(
      PromiseRecord(
        id: "prom-1",
        subject: "Release notes",
        summary: "Send Apollo launch summary before Friday.",
        status: "open",
        citedSnapshotID: "snap-apollo-1",
        updatedAt: t2
      )
    )
    let openPromises = try await store.listPromises(status: "open")
    precondition(openPromises.count == 1 && openPromises[0].id == "prom-1")

    // 5. L0 Hot RAM + L1 Speculative Pre-Fetch speed, <= 250-token cap, citations, and L2 verbatim read.
    let prefetch = ContextPrefetch(store: store)
    let l0Start = ContinuousClock.now
    prefetch.recordActiveContext(
      snapshotID: "snap-apollo-1",
      appBundle: "com.apple.Notes",
      appName: "Notes",
      windowTitle: "Project Apollo Launch Plan",
      focusedName: "Budget Table",
      focusedRole: "AXTable",
      focusedPath: "AXWindow > AXSplitGroup > AXTable",
      summary: body1
    )
    let crumb = prefetch.currentBreadcrumb()
    let l0Elapsed = l0Start.duration(to: .now)
    let l0Ms =
      Double(l0Elapsed.components.seconds) * 1000.0
      + Double(l0Elapsed.components.attoseconds) / 1e15
    precondition(crumb?.focusedName == "Budget Table" && l0Ms < 5.0)
    precondition(prefetch.hotEntries(limit: 5).first?.snapshotID == "snap-apollo-1")

    let prefetched = await prefetch.prefetch(
      query: "Apollo launch budget",
      activeAppBundle: "com.apple.Notes",
      activeWindowTitle: "Project Apollo Launch Plan"
    )
    print(
      String(
        format: "HybridMemory L0=%.3fms L1=%.2fms tokens=%d citations=%d",
        l0Ms, prefetched.elapsedMs, prefetched.tokenEstimate, prefetched.citedSnapshotIDs.count
      )
    )
    precondition(prefetched.elapsedMs < 50.0)
    precondition(!prefetched.promptBlock.isEmpty)
    precondition(prefetched.tokenEstimate > 0 && prefetched.tokenEstimate <= 250)
    precondition(!prefetched.citedSnapshotIDs.isEmpty)
    precondition(prefetched.citedSnapshotIDs.contains("snap-apollo-1"))
    precondition(prefetched.promptBlock.contains("snap-apollo-1"))
    precondition(prefetched.promptBlock.contains("project-apollo"))

    // L2 verbatim snapshot(id:) retrieval verifies exact quote/number.
    let verbatim = try await prefetch.readSnapshot(id: "snap-apollo-1")
    precondition(verbatim?.body == body1 && verbatim?.body.contains("48,250 EUR") == true)

    // 6. 1-click forgetWikiPage deletes BOTH DB row and Markdown file.
    try await store.forgetWikiPage(slug: "project-apollo")
    let forgottenWiki = try await store.wikiPage(slug: "project-apollo")
    precondition(forgottenWiki == nil)
    precondition(!fm.fileExists(atPath: mdURL.path))

    // forgetSnapshot removes row and FTS5 entry cleanly.
    try await store.forgetSnapshot(id: "snap-apollo-1")
    let forgottenSnap = try await store.snapshot(id: "snap-apollo-1")
    precondition(forgottenSnap == nil)
    let afterForget = try await store.searchSnapshots(query: "48,250", limit: 5)
    precondition(afterForget.isEmpty)

    // 7. ContextObserver opt-in gate (inert by default, captures only when opted in and allowed).
    let observerState = await MainActor.run { () -> ContextObserver in
      ContextObserver(store: store, prefetch: prefetch)
    }
    let blockedWhileOff = try await observerState.ingestObservedSnapshot(
      bundleID: "com.apple.Notes",
      appName: "Notes",
      windowTitle: "Opt-out Check",
      body: "Must not be stored when opted out.",
      isPrivate: false,
      secureInput: false
    )
    precondition(blockedWhileOff == nil)

    await MainActor.run {
      observerState.configure(
        optIn: true, excludedBundleIDs: ["com.acme.PrivateLedger"], observeSystem: false
      )
    }
    let blockedExcluded = try await observerState.ingestObservedSnapshot(
      bundleID: "com.acme.PrivateLedger",
      appName: "PrivateLedger",
      windowTitle: "Balance",
      body: "Account summary",
      isPrivate: false,
      secureInput: false
    )
    precondition(blockedExcluded == nil)

    let acceptedObserved = try await observerState.ingestObservedSnapshot(
      bundleID: "com.apple.Notes",
      appName: "Notes",
      windowTitle: "Sprint Retro",
      focusedName: "Action Items",
      focusedRole: "AXTextArea",
      focusedPath: "AXWindow > AXTextArea",
      body: "Action item: measure cold start time across Apple Silicon Macs.",
      isPrivate: false,
      secureInput: false
    )
    precondition(acceptedObserved != nil && acceptedObserved?.deduplicated == false)
    let observedStored = try await store.snapshot(id: acceptedObserved!.id)
    precondition(observedStored?.focusedName == "Action Items")

    await MainActor.run {
      observerState.configure(optIn: false)
    }
    precondition(prefetch.hotEntries().isEmpty && prefetch.currentBreadcrumb() == nil)

    // 8. Symlink directory refusal (O_NOFOLLOW / lstat) on writes, forgetWikiPage, and clearAll,
    //    even when context.sqlite is absent (ancestor symlink bypass check) + ensureEntitiesDirectory 0700.
    let freshEntitiesRoot = try hybridScratchRoot()
    defer { try? fm.removeItem(at: freshEntitiesRoot.deletingLastPathComponent()) }
    let freshEntitiesStore = ContextStore(root: freshEntitiesRoot)
    let ensuredDir = try await freshEntitiesStore.ensureEntitiesDirectory()
    let freshWikiDir = await freshEntitiesStore.wikiRoot
    let freshRootMode = try posixMode(freshEntitiesRoot)
    let freshWikiMode = try posixMode(freshWikiDir)
    let ensuredDirMode = try posixMode(ensuredDir)
    precondition(freshRootMode == 0o700)
    precondition(freshWikiMode == 0o700)
    precondition(ensuredDirMode == 0o700)

    // Create a markdown file inside a DB-less target directory, then point a symlinked root at it.
    let dbLessTarget = try hybridScratchRoot()
    defer { try? fm.removeItem(at: dbLessTarget.deletingLastPathComponent()) }
    let dbLessStore = ContextStore(root: dbLessTarget)
    let dbLessEntities = try await dbLessStore.ensureEntitiesDirectory()
    let victimFile = dbLessEntities.appendingPathComponent("victim-note.md")
    try Data("# Victim\n".utf8).write(to: victimFile)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: victimFile.path)

    let linkedRoot = try hybridScratchRoot()
    defer { try? fm.removeItem(at: linkedRoot.deletingLastPathComponent()) }
    try fm.createSymbolicLink(at: linkedRoot, withDestinationURL: dbLessTarget)
    let linkedStore = ContextStore(root: linkedRoot)
    do {
      _ = try await linkedStore.recordSnapshot(snap1)
      preconditionFailure("accepted symlinked root on write")
    } catch ContextStoreError.unavailable {}
    do {
      try await linkedStore.forgetWikiPage(slug: "victim-note")
      preconditionFailure("accepted symlinked root on forgetWikiPage")
    } catch ContextStoreError.unavailable {}
    do {
      try await linkedStore.clearAll()
      preconditionFailure("accepted symlinked root on clearAll")
    } catch ContextStoreError.unavailable {}
    precondition(fm.fileExists(atPath: victimFile.path))

    // Notes from before 0.1.1 lose their addresses the first time they are opened.
    let agedRoot = try hybridScratchRoot()
    defer { try? fm.removeItem(at: agedRoot.deletingLastPathComponent()) }
    let aged = ContextStore(root: agedRoot)
    _ = try await aged.recordSnapshot(
      ContextSnapshot(
        id: "aged", appBundle: "com.example.Leaf", appName: "Leaf", windowTitle: "Harbor",
        focusedName: "Box", body: "Mooring words"))
    let link = "example.org/reset/quasarfinch"
    var old: OpaquePointer?
    let agedURL = await aged.databaseURL
    precondition(sqlite3_open(agedURL.path, &old) == SQLITE_OK)
    let ageing = """
      UPDATE snapshots SET url_or_path='https://\(link)', body='Mooring words https://\(link)',
        window_title='\(link)', focused_name='\(link)' WHERE id='aged';
      DELETE FROM snapshots_fts;
      INSERT INTO snapshots_fts(rowid,window_title,body,focused_name,app_name)
        SELECT rowid,window_title,body,focused_name,app_name FROM snapshots;
      DROP TABLE sites_only;
      """
    precondition(sqlite3_exec(old, ageing, nil, nil, nil) == SQLITE_OK)
    sqlite3_close(old)
    let reopened = ContextStore(root: agedRoot)
    let shorter = try await reopened.snapshot(id: "aged")!
    precondition(shorter.body == "Mooring words example.org" && shorter.windowTitle == "example.org")
    precondition(shorter.focusedName == "example.org")
    let still = try await reopened.searchSnapshots(query: "Mooring")
    let gone = try await reopened.searchSnapshots(query: "quasarfinch")
    precondition(still.count == 1 && gone.isEmpty)
    // The same window again is the same note.
    let again = try await reopened.recordSnapshot(
      ContextSnapshot(
        appBundle: "com.example.Leaf", appName: "Leaf", windowTitle: "example.org", body: "Mooring words https://\(link)"))
    precondition(again.id == "aged" && again.deduplicated)
    let agedFiles = try fm.contentsOfDirectory(at: agedRoot, includingPropertiesForKeys: nil)
    for file in agedFiles where file.lastPathComponent.hasPrefix("context.sqlite") {
      let bytes = try Data(contentsOf: file)
      precondition(bytes.range(of: Data("quasarfinch".utf8)) == nil, file.lastPathComponent)
    }

    // Excluding a previously indexed bundle immediately purges L0/L1 prefetch results.
    let exclSnap = try await store.recordSnapshot(
      ContextSnapshot(
        appBundle: "com.acme.NewlyExcluded",
        appName: "NewlyExcluded",
        windowTitle: "Board Deck",
        body: "Confidential acquisition number 998877"
      )
    )
    prefetch.recordActiveContext(
      snapshotID: exclSnap.id,
      appBundle: "com.acme.NewlyExcluded",
      appName: "NewlyExcluded",
      windowTitle: "Board Deck",
      summary: "Confidential acquisition number 998877"
    )
    let beforeExclude = await prefetch.prefetch(
      query: "acquisition", activeAppBundle: "com.acme.NewlyExcluded")
    precondition(beforeExclude.promptBlock.contains("998877"))
    prefetch.setExcludedBundleIDs(["com.acme.NewlyExcluded"])
    precondition(prefetch.hotEntries().allSatisfy { $0.appBundle != "com.acme.NewlyExcluded" })
    precondition(prefetch.latestPrefetch().promptBlock.isEmpty)
    let afterExclude = await prefetch.prefetch(
      query: "acquisition", activeAppBundle: "com.acme.NewlyExcluded")
    precondition(!afterExclude.promptBlock.contains("998877"))
    prefetch.setExcludedBundleIDs([])

    // 9. clearAll wipes tables, zeroizes secure_delete pages, and removes Wiki/Entities Markdown files.
    try await store.upsertWikiPage(wikiPage)
    precondition(fm.fileExists(atPath: mdURL.path))
    try await store.clearAll()
    let clearedSnapshots = try await store.recentSnapshots()
    let clearedWiki = try await store.listWikiPages()
    let clearedChronicles = try await store.listChronicles()
    let clearedPromises = try await store.listPromises()
    precondition(clearedSnapshots.isEmpty)
    precondition(clearedWiki.isEmpty)
    precondition(clearedChronicles.isEmpty)
    precondition(clearedPromises.isEmpty)
    precondition(!fm.fileExists(atPath: mdURL.path))
    let rawDB = try Data(contentsOf: dbURL)
    precondition(rawDB.range(of: Data("48,250 EUR".utf8)) == nil)
    precondition(rawDB.range(of: Data("Project Apollo".utf8)) == nil)

    print(
      "Hybrid memory checks passed: 0700/0600 permissions, dedup, focus breadcrumbs, PrivacyFilter, L0/L1/L2 prefetch, wiki forget, slug traversal rejection."
    )
  }
}

import AppKit
import SwiftUI

// `saga-tests --notebook-pictures` draws every page with made-up data into .build/notebook, to look at.
extension NativeChecks {
  @MainActor static func notebookPictures() async throws {
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let folder = root.appendingPathComponent("notebook", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let window = NSWindow(
      contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false

    func draw<V: View>(_ name: String, _ view: V, size: NSSize? = nil, scrolled: Bool = false)
      async throws
    {
      for (mode, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        window.appearance = NSAppearance(named: look)
        let host = NSHostingView(
          rootView: view.padding(size == nil ? 0 : 18)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, mode == "dark" ? .dark : .light)
            .environment(\.locale, SagaLanguage.locale))
        if size != nil { host.sizingOptions = [] }
        let box = size.map { NSSize(width: $0.width + 36, height: $0.height + 36) } ?? host.fittingSize
        host.frame = NSRect(origin: .zero, size: box)
        window.contentView = host
        window.setContentSize(box)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(160))
        host.layoutSubtreeIfNeeded()
        // The page grows as its last lines come into view.
        for _ in 0..<(scrolled ? 3 : 0) {
          scrollToEnd(host)
          try await Task.sleep(for: .milliseconds(40))
        }
        try await Task.sleep(for: .milliseconds(60))
        guard
          let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(box.width * 2), pixelsHigh: Int(box.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw Stop.screen }
        bitmap.size = box
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(
          to: folder.appendingPathComponent("\(name)-\(mode).png"))
      }
    }
    func scrollToEnd(_ view: NSView) {
      if let scroll = view as? NSScrollView, let page = scroll.documentView {
        page.scroll(NSPoint(x: 0, y: page.isFlipped ? page.bounds.maxY : 0))
      }
      view.subviews.forEach(scrollToEnd)
    }
    let size = NSSize(width: 538, height: 450)
    func pages(_ shelf: Shelf, _ page: NotebookPage) -> some View {
      MemorySettings(book: shelf.book, page: page)
    }

    // Nothing in it yet.
    let empty = try Shelf()
    defer { empty.close() }
    try await draw("know-no-model", pages(empty, .know), size: size)
    try empty.connect()
    try await draw("know-off", pages(empty, .know), size: size)
    try await draw("today-off", pages(empty, .today), size: size)
    // Words that worked, for somebody who has the rest of the memory off.
    try await empty.prefs.memory.keepWordings(Self.wordings)
    await empty.book.reload()
    try await draw("know-words", pages(empty, .know), size: size)
    try await empty.prefs.memory.clear()
    await empty.book.reload()
    empty.prefs.useMemory(true)
    try await draw("know-empty", pages(empty, .know), size: size)
    empty.book.noteWindows(true)
    empty.trusted = false
    try await draw("today-empty", pages(empty, .today), size: size)
    try await draw("skip-empty", pages(empty, .skip), size: size)

    // An ordinary day, like the design.
    let shelf = try Shelf()
    defer { shelf.close() }
    try shelf.connect()
    try await fill(shelf)
    try await draw("know", pages(shelf, .know), size: size)
    try await draw("today", pages(shelf, .today), size: size)
    try await draw("skip", pages(shelf, .skip), size: size)
    await shelf.book.forget(shelf.book.facts[1].page)
    try await draw("know-forgotten", pages(shelf, .know), size: size)
    shelf.book.turnPage()
    await shelf.book.goEarlier()
    try await draw("today-earlier", pages(shelf, .today), size: size)
    shelf.book.showLately()
    try await draw("lately", pages(shelf, .today), size: size)
    let detail = shelf.book.entries.first { $0.title.contains("invitation") }!
    try await draw("asked-steps", TaskDetail(entry: detail, forget: {}))
    shelf.book.skip([.named("com.apple.TextEdit")])
    try await draw("skip-news", pages(shelf, .skip), size: size)
    shelf.book.turnPage()
    let fact = shelf.book.facts[0].page
    try await draw("editor-new", MemoryEditor(settings: shelf.prefs, page: nil, finished: {}))
    try await draw("editor-change", MemoryEditor(settings: shelf.prefs, page: fact, finished: {}))
    let tasks = try await shelf.prefs.memory.snapshot().tasks
    try await draw("steps", TaskDetail(item: tasks.first(where: \.reusable)!, forget: {}))
    try await draw(
      "choices", DayChoices(settings: shelf.prefs, book: shelf.book).padding(18).frame(width: 330))
    try await draw(
      "picker",
      AppPicker(
        apps: ["com.apple.iCal", "com.apple.mail", "com.apple.Notes", "com.apple.Safari"]
          .map(SkippedApp.named), choose: { _ in }, other: {}))

    // Where it lives.
    let setup = Setup()
    setup.section = .memory
    try await draw(
      "in-settings",
      SettingsView(setup: setup, settings: shelf.prefs, releaseEmails: true)
        .frame(width: SettingsView.size.width, height: SettingsView.size.height))

    // Far too much of everything.
    let long = try Shelf()
    defer { long.close() }
    try long.connect()
    try await overfill(long)
    for page in NotebookPage.allCases {
      try await draw("long-\(page.rawValue)", pages(long, page), size: size)
      try await draw("long-\(page.rawValue)-end", pages(long, page), size: size, scrolled: true)
    }
    long.book.showLately()
    try await draw("long-lately", pages(long, .today), size: size)
    try await draw(
      "long-asked-steps",
      TaskDetail(entry: long.book.entries.first { "“”«".contains($0.title.prefix(1)) }!, forget: {}))
    try await draw(
      "long-editor",
      MemoryEditor(settings: long.prefs, page: long.book.facts[0].page, finished: {}))
    try await notebookPresses()
    print("Notebook pictures are in \(folder.path)")
  }

  static let wordings = [
    #"{"kind":"way","say":"hop over to *"}"#,
    #"{"kind":"name","say":"the daily fern","action":{"do":"site","host":"dailyfern.com"}}"#,
    #"{"kind":"line","say":"glide a tad lower","action":{"do":"key","name":"scrollDown"},"times":2}"#,
  ].compactMap(LearnedWording.init)

  @MainActor private static func fill(_ shelf: Shelf) async throws {
    let prefs = shelf.prefs
    prefs.useMemory(true)
    prefs.useTaskMemory(true)
    prefs.useStoppedMemory(true)
    for (topic, value, alias, kind) in [
      ("the news", "The Daily Fern", nil, MemoryFact.Kind.website),
      ("Mum", "Harriet Vale", nil, .preference), ("sketches", "Paper", nil, .app),
    ] as [(String, String, String?, MemoryFact.Kind)] {
      try await prefs.memory.save(MemoryFact(topic: topic, value: value, alias: alias, kind: kind)!)
    }
    for text in ["Open Lanternfold", "Launch the Lanternfold app", "Please open Lanternfold."] {
      try await prefs.memory.learn(
        MemoryEvidence.verified(
          text, last: nil, name: "Lanternfold", kind: .app, privateWindow: false, task: UUID())!)
    }
    try await prefs.memory.keepWordings(wordings)
    shelf.book.noteWindows(true)
    let start = shelf.calendar.startOfDay(for: shelf.now)
    for (hours, title, app, bundle) in [
      (-9.0, "Birthday list", "Notes", "com.apple.Notes"),
      (8.2, "Inbox", "Mail", "com.apple.mail"),
      (9.1, "Cabins near the lake - Google Chrome", "Google Chrome", "com.google.Chrome"),
      (10.75, "Trip budget", "Numbers", "com.apple.iWork.Numbers"),
      (11.4, "", "Music", "com.apple.Music"),
    ] {
      try await shelf.see(title, in: app, bundle, at: start.addingTimeInterval(hours * 3600))
    }
    try await prefs.memory.recordTask(drawingTrace(), outcome: .verified, methodKey: "illustration")
    prefs.useAskMemory(true)
    func ask(
      _ words: String, _ day: Int, _ hour: Double, _ app: String, _ ending: AskedLine.Ending,
      _ steps: [AskStep] = [AskStep(.press)]
    ) async throws {
      try await prefs.memory.recordAsk { _ in
        AskedLine(
          id: UUID(), at: Int64(start.timeIntervalSince1970 + (Double(day) * 24 + hour) * 3600),
          words: words, app: app, apps: [], steps: steps, ending: ending)
      }
    }
    for day in [-9, -8, -6, -5, -4, -2, -1, 0] {
      try await ask("Open The Daily Fern", day, 8.1, "Safari", .done)
    }
    for day in [-12, -5] { try await ask("Make room for the sketch", day, 17, "Paper", .done) }
    try await ask("How tall is the lighthouse?", 0, 9.6, "Safari", .answered, [])
    try await ask("Find the cabin with the red door", 0, 11.6, "Google Chrome", .stopped(.target))
    try await ask(
      "Send the invitation to Harriet", -1, 16.4, "Mail", .done,
      [AskStep(.app, "Mail"), AskStep(.press), AskStep(.type), AskStep(.press)])
    shelf.book.skip([.named("com.apple.mail")])
    shelf.book.turnPage()
    await shelf.book.reload()
  }

  @MainActor private static func overfill(_ shelf: Shelf) async throws {
    let prefs = shelf.prefs
    prefs.useMemory(true)
    prefs.useTaskMemory(true)
    prefs.useStoppedMemory(true)
    for index in 1...9 {
      try await prefs.memory.save(
        MemoryFact(
          topic: "Watercolour wireframes for northern lighthouses \(index)",
          value: "Harborleaf Illustration Studio Professional Edition",
          alias: "Llanfairpwllgwyngyllgogerychwyrndrobwll number \(index)",
          kind: index % 3 == 0 ? .website : index % 3 == 1 ? .app : .preference)!)
    }
    shelf.book.noteWindows(true)
    let start = shelf.calendar.startOfDay(for: shelf.now)
    for index in 0..<30 {
      try await shelf.see(
        index % 4 == 0
          ? String(repeating: "Unbrokenwindowtitle", count: 9) + "\(index)"
          : "Chapter \(index): how the northern lighthouse keepers painted every single window twice a year, with notes from the third volume and a list of everyone who helped",
        in: "Harborleaf Illustration Studio Professional Edition", "com.example.harborleaf",
        at: start.addingTimeInterval(Double(index) * 1200))
    }
    var stopped = TaskTrace()
    stopped.record(.inspectControls)
    try await prefs.memory.recordTask(stopped, outcome: .stalled, methodKey: nil)
    prefs.useAskMemory(true)
    let words = AskedLine.keepable(
      String(repeating: "Paint every window of the northern lighthouse and ", count: 9))!
    let unbroken = AskedLine.keepable(String(repeating: "llanfairpwllgwyngyll", count: 8))!
    for day in -9...0 {
      for (index, text) in [words, unbroken].enumerated() {
        try await prefs.memory.recordAsk { _ in
          AskedLine(
            id: UUID(), at: Int64(start.timeIntervalSince1970) + Int64(day * 86400 + 43000 + index),
            words: text, app: "Harborleaf Illustration Studio Professional Edition", apps: [],
            steps: AskStep.Kind.allCases.map { AskStep($0) }, ending: .stopped(.stalled))
        }
      }
    }
    shelf.book.skip(
      ["com.apple.mail", "com.apple.Notes", "com.example.harborleafillustrationstudioprofessional",
        "com.apple.iCal", "com.apple.Safari", "com.apple.Photos"].map(SkippedApp.named))
    await shelf.book.reload()
  }

  /// Clicks the real buttons, in a see-through window that never takes the mouse or the keyboard.
  @MainActor private static func notebookPresses() async throws {
    let shelf = try Shelf()
    defer { shelf.close() }
    try shelf.connect()
    try await fill(shelf)
    NSApplication.shared.setActivationPolicy(.accessory)
    defer { NSApplication.shared.setActivationPolicy(.prohibited) }
    let size = NSSize(width: 538, height: 450)
    let host = NSHostingView(rootView: MemorySettings(book: shelf.book, page: .know))
    host.sizingOptions = []
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
      defer: false)
    window.isReleasedWhenClosed = false
    window.alphaValue = 0
    window.ignoresMouseEvents = true
    window.contentView = host
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    func press(_ x: CGFloat, _ top: CGFloat) async throws {
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        window.sendEvent(
          NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: size.height - top), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!)
        try await Task.sleep(for: .milliseconds(50))
      }
      try await Task.sleep(for: .milliseconds(250))
    }
    try await Task.sleep(for: .milliseconds(250))
    func known() async throws -> Int { try await shelf.prefs.memory.snapshot().pages.count }
    let before = try await known()
    try await press(482, 131)  // Forget, on the first line
    let after = try await known()
    precondition(before == 4 && after == 3 && shelf.book.facts[0].gone)
    try await press(482, 131)  // Keep it
    let kept = try await known()
    precondition(kept == 4 && !shelf.book.facts[0].gone)
    try await press(152, 19)  // Today
    let lines = shelf.book.entries.count
    try await press(503, 182)  // Forget, on the first line
    precondition(lines == 8 && shelf.book.entries.count == 7)
    try await press(195, 130)  // Yesterday
    precondition(shelf.book.leaves.firstIndex(of: shelf.book.day) == 1 && shelf.book.entries.count == 3)
    try await press(53, 130)  // Lately
    precondition(shelf.book.showsLately)
    try await press(124, 130)  // Today, the leaf
    precondition(shelf.book.isToday && !shelf.book.showsLately)
    try await press(241, 19)  // What I skip
    precondition(shelf.prefs.customExcludedBundleIDs == ["com.apple.mail"])
    try await press(458, 280)  // Stop skipping
    precondition(shelf.prefs.customExcludedBundleIDs.isEmpty)
    print("Clicked Forget, Keep it, both other pages, Lately, two days and Stop skipping.")
  }
}

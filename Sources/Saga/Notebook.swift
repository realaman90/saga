import AppKit
import SwiftUI

/// What the notebook needs from the running app. Tests hand in their own, with made-up data.
@MainActor struct MemoryPrivacyHooks {
  /// The window notes. Nil when there are none to show.
  var activity: ContextStore?
  /// Called after note-taking is switched or the skip list changes, so it counts straight away.
  var recordingChanged: () -> Void = {}
  /// Called after window notes are forgotten, to drop the ones still held in memory too.
  var activityForgotten: () -> Void = {}
  var canReadWindows: () -> Bool = { true }
}

/// An app on the skip list, or one that could be.
struct SkippedApp: Identifiable, Equatable {
  let id: String
  let name: String
  let icon: NSImage?

  static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.name == b.name }

  /// An app that is no longer installed still gets a readable name.
  @MainActor static func named(_ bundleID: String) -> SkippedApp {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
      return SkippedApp(
        id: bundleID, name: title(at: url), icon: NSWorkspace.shared.icon(forFile: url.path))
    }
    let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    return SkippedApp(id: bundleID, name: last.prefix(1).uppercased() + last.dropFirst(), icon: nil)
  }

  @MainActor static func at(_ url: URL) -> SkippedApp {
    SkippedApp(
      id: Bundle(url: url)?.bundleIdentifier ?? "", name: title(at: url),
      icon: NSWorkspace.shared.icon(forFile: url.path))
  }

  /// Apps open right now that aren't skipped yet, by name.
  @MainActor static func open(skipping custom: [String]) -> [SkippedApp] {
    var seen = Set<String>()
    return NSWorkspace.shared.runningApplications.compactMap { app -> SkippedApp? in
      guard app.activationPolicy == .regular, app != .current, let id = app.bundleIdentifier,
        !PrivacyFilter.isExcludedBundle(id, customExcluded: custom),
        seen.insert(id.lowercased()).inserted
      else { return nil }
      return SkippedApp(id: id, name: app.localizedName ?? id, icon: app.icon)
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }

  private static func title(at url: URL) -> String {
    let name = FileManager.default.displayName(atPath: url.path)
    return name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
  }
}

/// The three pages and everything you can do to them.
@MainActor final class Notebook: ObservableObject {
  struct Fact: Identifiable, Equatable {
    let page: MemoryPage
    /// Forgotten a moment ago. It stays on the page, crossed out, until you turn it.
    var gone = false
    var id: Int64 { page.id }
  }

  struct SkipNews: Equatable {
    let text: String
    /// The apps that may have notes from before they were skipped.
    var earlier = [SkippedApp]()
  }

  @Published private(set) var facts = [Fact]()
  @Published private(set) var learning = 0
  /// The ways of saying things that work without a model now.
  @Published private(set) var wordings = [LearnedWording]()
  @Published private(set) var today: Date
  @Published private(set) var day: Date
  @Published private(set) var entries = [DayEntry]()
  /// The nearest earlier day with something on it.
  @Published private(set) var earlier: Date?
  /// The next one after it, or today.
  @Published private(set) var later: Date?
  /// Today and the last few days with something on them, newest first. The open day is always one.
  @Published private(set) var leaves = [Date]()
  /// There are more days than leaves.
  @Published private(set) var goesFurther = false
  /// What the person keeps asking for, and whether that page is open.
  @Published private(set) var habits = [Habit]()
  @Published private(set) var showsLately = false
  @Published private(set) var loaded = false
  @Published private(set) var canReadWindows = true
  @Published private(set) var problem = ""
  @Published private(set) var skipNews: SkipNews?

  let settings: Preferences
  let hooks: MemoryPrivacyHooks
  private let now: () -> Date
  private let calendar: Calendar
  private var ticket = 0
  private var keepsLines = false
  /// Goes up when the page is turned. Forgetting that finishes after that is final.
  private var turn = 0

  init(
    settings: Preferences, hooks: MemoryPrivacyHooks, now: @escaping () -> Date = Date.init,
    calendar: Calendar = .autoupdatingCurrent
  ) {
    self.settings = settings
    self.hooks = hooks
    self.now = now
    self.calendar = calendar
    let start = calendar.startOfDay(for: now())
    today = start
    day = start
  }

  var isToday: Bool { day == today }

  func leafName(_ day: Date) -> String {
    NotebookWords.leaf(day, today: today, calendar: calendar)
  }
  func leafNumber(_ day: Date) -> Int { calendar.component(.day, from: day) }

  /// Nothing is switched on, so the page offers the choices instead of an empty day.
  var choosesFirst: Bool {
    entries.isEmpty && isToday && !settings.passiveContextOptIn && !settings.rememberTasks
      && !settings.rememberAsks
  }

  /// What a page says when there is nothing on it. What I skip always has its first two doors.
  func empty(_ page: NotebookPage) -> (title: String, text: String)? {
    switch page {
    case .know:
      facts.isEmpty && wordings.isEmpty ? NotebookWords.knowEmpty(settings) : nil
    case .today:
      !entries.isEmpty
        ? nil
        : choosesFirst
          ? NotebookWords.todayOff
          : NotebookWords.todayEmpty(
            today: isToday, windows: settings.passiveContextOptIn, asks: settings.rememberAsks)
    case .skip: nil
    }
  }

  // MARK: Reading

  func reload() async { await open(isToday ? nil : day) }

  /// The day and its lines change together, so the lines never sit under another day's name.
  private func open(_ wanted: Date?) async {
    ticket += 1
    let mine = ticket
    let start = calendar.startOfDay(for: now())
    let target = min(wanted.map(calendar.startOfDay(for:)) ?? start, start)
    canReadWindows = hooks.canReadWindows()
    let (from, to) = span(target)
    do {
      let saved = try await settings.memory.snapshot()
      let windows = try await hooks.activity?.activity(from: from, to: to) ?? []
      let near = try await hooks.activity?.activity(around: from, to)
      let times = saved.tasks.map(\.updated) + saved.asks.map(\.at)
      let (days, more) = try await recent(times, from: start, showing: target)
      guard mine == ticket else { return }
      leaves = days
      goesFurther = more
      keepsLines = !saved.asks.isEmpty
      habits = Habit.all(saved.asks, now: now(), calendar: calendar)
      if habits.isEmpty { showsLately = false }
      show(saved.pages)
      learning = saved.pending
      wordings = saved.wordings
      today = start
      day = target
      entries = DayEntry.day(
        windows: windows, tasks: saved.tasks, asks: saved.asks, from: from, to: to)
      earlier = [near?.before, times.filter { $0 < from }.max()].compactMap { $0 }.max().map(dayStart)
      // Today is always the last stop, even with nothing on it yet.
      let next = [near?.after, times.filter { $0 >= to }.min()].compactMap { $0 }.min().map(dayStart)
      later = target == start ? nil : min(next ?? start, start)
      if !saved.wikiReady {
        problem = NotebookWords.filesLeft
      } else if problem == NotebookWords.filesLeft || problem == NotebookWords.cantRead {
        problem = ""
      }
    } catch {
      guard mine == ticket else { return }
      problem = NotebookWords.cantRead
    }
    loaded = true
  }

  private static let room = 6

  private func recent(_ times: [Int64], from start: Date, showing day: Date) async throws -> (
    [Date], Bool
  ) {
    var days = [start]
    while days.count <= Self.room {
      let edge = Int64(days[days.count - 1].timeIntervalSince1970)
      let window = try await hooks.activity?.activity(around: edge, edge).before
      guard let last = [window, times.filter { $0 < edge }.max()].compactMap({ $0 }).max() else {
        break
      }
      days.append(dayStart(last))
    }
    var more = days.count > Self.room
    if more { days.removeLast() }
    if !days.contains(day) {
      if days.count == Self.room {
        days.removeLast()
        more = true
      }
      days = (days + [day]).sorted(by: >)
    }
    return (days, more)
  }

  private func span(_ day: Date) -> (from: Int64, to: Int64) {
    let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
    return (Int64(day.timeIntervalSince1970), Int64(next.timeIntervalSince1970))
  }

  private func dayStart(_ time: Int64) -> Date {
    calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(time)))
  }

  /// New facts take their place. Crossed-out ones keep theirs.
  private func show(_ pages: [MemoryPage]) {
    let keys = Set(pages.map(\.fact.key))
    var list = pages.map { Fact(page: $0) }
    for (index, old) in facts.enumerated() where old.gone && !keys.contains(old.page.fact.key) {
      list.insert(old, at: min(index, list.count))
    }
    facts = list
  }

  func turnPage() {
    turn += 1
    showsLately = false
    facts.removeAll(where: \.gone)
    problem = ""
    skipNews = nil
  }

  func go(to day: Date) async {
    showsLately = false
    await open(day)
  }

  func showLately() { showsLately = !habits.isEmpty }

  func goEarlier() async { if let earlier { await open(earlier) } }

  func goLater() async { if let later { await open(later) } }

  // MARK: Forgetting

  func forget(_ page: MemoryPage) async {
    settings.memoryChanged()
    problem = ""
    let opened = turn
    var last = page
    do {
      do {
        try await settings.memory.forget(page)
      } catch MemoryError.conflict {
        // A habit counts up each time it is used. It is still the same fact, so forget it anyway.
        guard let same = try await settings.memory.snapshot().pages.first(where: { $0.id == page.id })
        else {
          await reload()
          return
        }
        guard same.fact == page.fact else { throw MemoryError.conflict }
        last = same
        try await settings.memory.forget(same)
      }
      cross(out: last, opened)
    } catch {
      // The fact can be gone while an old file copy is not. Look before saying it failed.
      let left = try? await settings.memory.snapshot()
      if let left, !left.pages.contains(where: { $0.id == page.id }) {
        cross(out: last, opened)
      } else {
        problem = NotebookWords.cantForget
      }
    }
    await reload()
  }

  /// Keeps the fact as it was when it went, so "Keep it" brings back exactly that.
  private func cross(out page: MemoryPage, _ opened: Int) {
    guard let index = facts.firstIndex(where: { $0.id == page.id }) else { return }
    if opened == turn { facts[index] = Fact(page: page, gone: true) } else { facts.remove(at: index) }
  }

  func keep(_ page: MemoryPage) async {
    settings.memoryChanged()
    problem = ""
    do {
      try await settings.memory.restore(page)
      if let index = facts.firstIndex(where: { $0.id == page.id }) { facts[index].gone = false }
    } catch { problem = NotebookWords.cantKeep }
    await reload()
  }

  func forget(_ entry: DayEntry) async {
    switch entry.source {
    case .window(let moments):
      await forget { try await self.hooks.activity?.forgetActivity(moments) } then: {
        self.entries.removeAll { $0.id == entry.id }
      }
    case .task(let task): await forget(task)
    case .ask(let line, _):
      await forget { try await self.settings.memory.forgetAsks([line.id]) } then: {
        self.entries.removeAll { $0.id == entry.id }
      }
    }
  }

  func forget(_ habit: Habit) async {
    await forget { try await self.settings.memory.forgetAsks(habit.lines.map(\.id)) } then: {
      let gone = Set(habit.lines.map(\.id.uuidString))
      self.habits.removeAll { $0.id == habit.id }
      self.entries.removeAll { gone.contains($0.id) }
    }
  }

  func forget(_ wording: LearnedWording) async {
    await forget { try await self.settings.memory.forgetWordings([wording.id]) } then: {
      self.wordings.removeAll { $0.id == wording.id }
    }
  }

  func forget(_ task: TaskRecord) async {
    await forget { try await self.settings.memory.forgetTasks([task.id]) } then: {
      self.entries.removeAll { $0.id == task.id.uuidString }
    }
  }

  /// Goes by the clock and not by the lines, so nothing noted a moment ago is left behind.
  /// Takes the day that was asked about, in case midnight passes before the answer.
  func forgetDay(_ day: Date) async {
    let (from, to) = span(day)
    await forget {
      try await self.hooks.activity?.forgetActivity(from: from, to: to)
      let saved = try await self.settings.memory.snapshot()
      try await self.settings.memory.forgetAsks(
        saved.asks.filter { $0.at >= from && $0.at < to }.map(\.id))
      try await self.settings.memory.forgetTasks(
        saved.tasks.filter { $0.updated >= from && $0.updated < to }.map(\.id))
    } then: {
      if self.day == day { self.entries = [] }
    }
  }

  /// What is gone leaves the page at once, even if the page can't be read again just now.
  private func forget(_ work: () async throws -> Void, then drop: () -> Void) async {
    settings.memoryChanged()
    problem = ""
    do {
      try await work()
      drop()
    } catch { problem = NotebookWords.cantForget }
    // Again, for a request that started in between and may have read what just went.
    settings.memoryChanged()
    hooks.activityForgotten()
    await reload()
  }

  func forgetEverything() async {
    settings.memoryChanged()
    problem = ""
    turnPage()
    var failed = false
    do {
      try await settings.memory.clear()
      facts = []
      wordings = []
      habits = []
      entries.removeAll { if case .window = $0.source { false } else { true } }
    } catch { failed = true }
    do {
      try await hooks.activity?.clearAll()
      entries.removeAll { if case .window = $0.source { true } else { false } }
    } catch { failed = true }
    settings.memoryChanged()
    hooks.activityForgotten()
    if failed { problem = NotebookWords.cantForget }
    await open(nil)
  }

  // MARK: What goes on the page

  func noteWindows(_ on: Bool) {
    settings.setPassiveContextOptIn(on)
    hooks.recordingChanged()
    canReadWindows = hooks.canReadWindows()
  }

  // MARK: Skipping

  func skip(_ apps: [SkippedApp]) {
    func skips(_ app: SkippedApp) -> Bool {
      PrivacyFilter.isExcludedBundle(app.id, customExcluded: settings.customExcludedBundleIDs)
    }
    let mine = Bundle.main.bundleIdentifier?.lowercased()
    let others = apps.filter { $0.id.lowercased() != mine }
    // An app without an identifier is never noted either, so "already" is true for it as well.
    let new = others.filter { !skips($0) }
    if !new.isEmpty {
      settings.setCustomExcludedBundleIDs(settings.customExcludedBundleIDs + new.map(\.id))
      hooks.recordingChanged()
    }
    let added = new.filter(skips)
    let earlier = hooks.activity == nil && !keepsLines ? [] : added
    if added.count < new.count {
      skipNews = SkipNews(text: NotebookWords.skipFull(added.map(\.name)), earlier: earlier)
    } else if !added.isEmpty {
      skipNews = SkipNews(text: NotebookWords.skipped(added.map(\.name)), earlier: earlier)
    } else if others.isEmpty {
      skipNews = apps.isEmpty ? nil : SkipNews(text: NotebookWords.ownWindows)
    } else {
      skipNews = SkipNews(text: NotebookWords.already(others.map(\.name)))
    }
  }

  func stopSkipping(_ app: SkippedApp) {
    settings.setCustomExcludedBundleIDs(
      settings.customExcludedBundleIDs.filter { $0.caseInsensitiveCompare(app.id) != .orderedSame })
    hooks.recordingChanged()
    skipNews = SkipNews(
      text: NotebookWords.looking(app.name, notes: settings.passiveContextOptIn))
  }

  func forgetEarlier(from apps: [SkippedApp]) async {
    settings.memoryChanged()
    var count = 0
    do {
      for app in apps {
        count += try await hooks.activity?.forgetActivity(appBundle: app.id) ?? 0
        count += try await settings.memory.forgetAsks(app: app.id)
      }
      skipNews = SkipNews(text: NotebookWords.forgotEarlier(count, apps.map(\.name)))
    } catch { problem = NotebookWords.cantForget }
    settings.memoryChanged()
    hooks.activityForgotten()
    await reload()
  }
}

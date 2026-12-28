import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Saga's memory as a notebook with three pages: what I know, today and what I skip.
/// The words are in NotebookWords, the drawings in NotebookArt and the actions in Notebook.
struct MemorySettings: View {
  @ObservedObject var settings: Preferences
  @StateObject private var book: Notebook
  @State private var page: NotebookPage
  @State private var editor: Draft?
  @State private var steps: DayEntry?
  @State private var choosing = false
  @State private var picking = false
  @State private var confirmDay: Date?
  @State private var confirmHabit: Habit?
  @State private var confirmAll = false
  @State private var cantShow = false
  @Environment(\.accessibilityReduceMotion) private var still

  struct Draft: Identifiable {
    let page: MemoryPage?
    let id = UUID()
  }

  /// The real window notes belong to the real settings. Anything else has none.
  static func defaultPrivacyHooks(for settings: Preferences) -> MemoryPrivacyHooks {
    guard settings === Preferences.shared else { return MemoryPrivacyHooks() }
    return MemoryPrivacyHooks(
      activity: .shared,
      // Published values are sent just before they change, so a listener that reads the setting
      // back gets the old one. Asking again afterwards makes a switch or a skipped app count now.
      recordingChanged: { (NSApp?.delegate as? Writer)?.syncContextObserver() },
      activityForgotten: { (NSApp?.delegate as? Writer)?.contextObserver.prefetch.clearHotRing() },
      canReadWindows: { AXIsProcessTrusted() })
  }

  init(
    settings: Preferences, showingTasks: Bool = false, privacyHooks: MemoryPrivacyHooks? = nil
  ) {
    self.settings = settings
    _book = StateObject(
      wrappedValue: Notebook(
        settings: settings, hooks: privacyHooks ?? Self.defaultPrivacyHooks(for: settings)))
    _page = State(initialValue: showingTasks ? .today : .know)
  }

  init(book: Notebook, page: NotebookPage) {
    settings = book.settings
    _book = StateObject(wrappedValue: book)
    _page = State(initialValue: page)
  }

  private func run(_ work: @escaping () async -> Void) { Task { @MainActor in await work() } }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      tabs
      VStack(alignment: .leading, spacing: 0) {
        if !book.problem.isEmpty || cantShow {
          NotebookNotice(text: cantShow ? NotebookWords.cantShow : book.problem)
            .padding(.bottom, 12)
        }
        switch page {
        case .know: knowPage
        case .today: todayPage
        case .skip: skipPage
        }
      }
      .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(
        NotebookColor.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(NotebookColor.edge))
    }
    .foregroundStyle(NotebookColor.ink)
    .task { await book.reload() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
      run { await book.reload() }
    }
    .onReceive(
      NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)
    ) { _ in run { await book.reload() } }
    .onReceive(
      NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange).receive(on: DispatchQueue.main)
    ) { _ in run { await book.reload() } }
    .sheet(item: $editor) { draft in
      MemoryEditor(settings: settings, page: draft.page) {
        editor = nil
        run { await book.reload() }
      }
    }
    .sheet(item: $steps) { entry in
      TaskDetail(entry: entry) {
        steps = nil
        run { await book.forget(entry) }
      }
    }
    .alert(
      NotebookWords.forgetHabit.title,
      isPresented: Binding(get: { confirmHabit != nil }, set: { if !$0 { confirmHabit = nil } }),
      presenting: confirmHabit
    ) { habit in
      Button("Cancel", role: .cancel) {}
      Button(NotebookWords.forgetHabit.button, role: .destructive) {
        run { await book.forget(habit) }
      }
    } message: { _ in
      Text(NotebookWords.forgetHabit.text)
    }
    .alert(
      NotebookWords.forgetDay.title,
      isPresented: Binding(get: { confirmDay != nil }, set: { if !$0 { confirmDay = nil } }),
      presenting: confirmDay
    ) { day in
      Button("Cancel", role: .cancel) {}
      Button(NotebookWords.forgetDay.button, role: .destructive) {
        run { await book.forgetDay(day) }
      }
    } message: { _ in
      Text(NotebookWords.forgetDay.text)
    }
    .alert(NotebookWords.forgetAll.title, isPresented: $confirmAll) {
      Button("Cancel", role: .cancel) {}
      Button(NotebookWords.forgetAll.button, role: .destructive) {
        run { await book.forgetEverything() }
      }
    } message: {
      Text(NotebookWords.forgetAll.text)
    }
  }

  // MARK: Tabs

  private var tabs: some View {
    HStack(spacing: 4) {
      ForEach(NotebookPage.allCases) { item in
        let open = page == item
        Button {
          cantShow = false
          book.turnPage()
          page = item
          run { await book.reload() }
        } label: {
          Text(item.title)
            .font(.system(size: 13.5, weight: .bold))
            .foregroundStyle(open ? .white : NotebookColor.ink)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(
              open ? NotebookColor.blue : .clear,
              in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(open ? .isSelected : [])
      }
      Spacer(minLength: 4)
      Menu {
        Button("Show the files") { showFiles() }
        Divider()
        if page == .today && !book.entries.isEmpty && !book.showsLately {
          Button(NotebookWords.forgetDay.button + "…", role: .destructive) { confirmDay = book.day }
        }
        Button(NotebookWords.forgetAll.button + "…", role: .destructive) { confirmAll = true }
      } label: {
        Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold))
      }
      .menuStyle(.borderlessButton).menuIndicator(.hidden)
      .frame(width: 28, height: 28)
      .accessibilityLabel("More")
    }
    .padding(4)
    .background(NotebookColor.ice, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
  }

  private func showFiles() {
    run {
      do {
        cantShow = false
        NSWorkspace.shared.open(try await settings.memory.wiki())
      } catch { cantShow = true }
    }
  }

  private func heading(_ text: String) -> some View {
    Text(text)
      .font(.system(size: 24, weight: .black)).tracking(-0.5)
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityAddTraits(.isHeader)
  }

  private func foot<Control: View>(
    _ text: String, @ViewBuilder control: () -> Control = { EmptyView() }
  ) -> some View {
    HStack(spacing: 14) {
      Text(text)
        .font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      control()
    }
    .padding(.top, 12)
  }

  // MARK: What I know

  private var knowPage: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .center, spacing: 12) {
        heading(NotebookWords.knowTitle)
        Spacer(minLength: 0)
        if settings.memoryEnabled && book.empty(.know) == nil {
          Button(NotebookWords.add) { editor = Draft(page: nil) }.buttonStyle(PillStyle())
        }
      }
      if let words = book.empty(.know) {
        NotebookEmpty(doodle: .book, title: words.title, text: words.text) {
          if settings.memoryEnabled {
            Button(NotebookWords.add) { editor = Draft(page: nil) }
              .buttonStyle(PillStyle(strong: true))
          }
        }
        .opacity(book.loaded ? 1 : 0)
      } else {
        FadingScroll {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(book.facts) { fact in
              FactRow(
                fact: fact, canEdit: settings.memoryEnabled,
                edit: { editor = Draft(page: fact.page) },
                forget: { run { await book.forget(fact.page) } },
                keep: { run { await book.keep(fact.page) } })
            }
            if !book.wordings.isEmpty {
              Text(NotebookWords.wordsTitle)
                .font(.system(size: 14, weight: .heavy))
                .padding(.top, book.facts.isEmpty ? 6 : 18).padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)
              ForEach(book.wordings) { wording in
                WordingRow(wording: wording) { run { await book.forget(wording) } }
              }
            }
          }
          .animation(still ? nil : .easeOut(duration: 0.16), value: book.facts)
          .animation(still ? nil : .easeOut(duration: 0.16), value: book.wordings)
        }
      }
      if book.learning > 0 && settings.memoryEnabled && !settings.nativePreset {
        Text(NotebookWords.learning(book.learning))
          .font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
          .padding(.top, 10)
      }
      foot(book.facts.isEmpty && (!settings.memoryEnabled || settings.nativePreset) ? "" : NotebookWords.knowFoot(settings)) {
        Toggle(
          NotebookWords.remember,
          isOn: Binding(get: { settings.memoryEnabled }, set: { settings.useMemory($0) })
        )
        .toggleStyle(.switch).controlSize(.small).tint(NotebookColor.blue)
        .font(.system(size: 12.5, weight: .bold))
        .fixedSize()
        .disabled(!settings.isReady)
      }
      foot(NotebookWords.wordsFoot) {
        Toggle(
          NotebookWords.learnWords,
          isOn: Binding(get: { settings.learnsWords }, set: { settings.learnWords($0) })
        )
        .toggleStyle(.switch).controlSize(.small).tint(NotebookColor.blue)
        .font(.system(size: 12.5, weight: .bold))
        .fixedSize()
      }
    }
  }

  // MARK: Today

  private var todayPage: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .center, spacing: 2) {
        heading(
          book.showsLately
            ? NotebookWords.latelyTitle : NotebookWords.dayTitle(book.day, today: book.today))
        Spacer(minLength: 8)
        // The leaves cover the last few days. The arrows are for going further back.
        if book.goesFurther && !book.showsLately {
          Button { run { await book.goEarlier() } } label: { Image(systemName: "chevron.left") }
            .disabled(book.earlier == nil)
            .help("Earlier").accessibilityLabel("Earlier")
          Button { run { await book.goLater() } } label: { Image(systemName: "chevron.right") }
            .disabled(book.later == nil)
            .help("Later").accessibilityLabel("Later")
        }
      }
      .buttonStyle(DotStyle())
      if book.leaves.count > 1 || !book.habits.isEmpty {
        leaves.padding(.top, 10).padding(.bottom, 4)
      }
      if book.showsLately {
        FadingScroll {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(book.habits) { habit in
              HabitRow(habit: habit) { confirmHabit = habit }
            }
          }
        }
        foot(NotebookWords.latelyFoot)
      } else {
        dayLines
      }
    }
  }

  private var leaves: some View {
    HStack(spacing: 6) {
      if !book.habits.isEmpty {
        Button { book.showLately() } label: {
          DayLeaf(name: NotebookWords.lately, number: nil, open: book.showsLately)
        }
        .accessibilityLabel(NotebookWords.latelyTitle)
        .accessibilityAddTraits(book.showsLately ? .isSelected : [])
      }
      ForEach(book.leaves, id: \.self) { day in
        let open = !book.showsLately && day == book.day
        Button { run { await book.go(to: day) } } label: {
          DayLeaf(name: book.leafName(day), number: book.leafNumber(day), open: open)
        }
        .accessibilityLabel(NotebookWords.dayTitle(day, today: book.today))
        .accessibilityAddTraits(open ? .isSelected : [])
      }
    }
    .buttonStyle(.plain)
  }

  private var dayLines: some View {
    VStack(alignment: .leading, spacing: 0) {
      if !book.entries.isEmpty {
        FadingScroll {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(book.entries.enumerated()), id: \.element.id) { index, entry in
              DayRow(
                entry: entry, index: index, count: book.entries.count,
                steps: { steps = $0 }, forget: { run { await book.forget(entry) } })
            }
          }
        }
      } else if let words = book.empty(.today), book.choosesFirst {
        FadingScroll {
          VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
              Sketch(kind: .day, size: 40)
              VStack(alignment: .leading, spacing: 3) {
                Text(words.title).font(.system(size: 16, weight: .bold))
                Text(words.text)
                  .font(.system(size: 13.5)).foregroundStyle(NotebookColor.quiet)
              }
              .fixedSize(horizontal: false, vertical: true)
            }
            DayChoices(settings: settings, book: book)
          }
        }
        .opacity(book.loaded ? 1 : 0)
      } else if let words = book.empty(.today) {
        NotebookEmpty(doodle: .day, title: words.title, text: words.text)
          .opacity(book.loaded ? 1 : 0)
      }
      if settings.passiveContextOptIn && !book.canReadWindows {
        NotebookNotice(text: NotebookWords.needsAccess).padding(.top, 10)
      }
      if !book.choosesFirst {
        foot(NotebookWords.todayFoot(settings)) {
          Button(NotebookWords.choose) { choosing = true }
            .buttonStyle(PillStyle())
            .popover(isPresented: $choosing, arrowEdge: .top) {
              DayChoices(settings: settings, book: book).padding(18).frame(width: 330)
                .foregroundStyle(NotebookColor.ink)
            }
        }
      }
    }
  }

  // MARK: What I skip

  private var skipPage: some View {
    VStack(alignment: .leading, spacing: 0) {
      heading(NotebookWords.skipTitle)
      Text(NotebookWords.skipLine)
        .font(.system(size: 14.5)).foregroundStyle(NotebookColor.quiet)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 4)
      FadingScroll {
        LazyVGrid(
          columns: [GridItem(.adaptive(minimum: 112, maximum: 160), spacing: 10, alignment: .top)],
          alignment: .leading, spacing: 18
        ) {
          DoorTile(title: NotebookWords.passwords.title, text: NotebookWords.passwords.text) {
            Door(color: NotebookColor.blue) { DoorSign.Kind.lock.drawn }
          }
          DoorTile(
            title: NotebookWords.privateWindows.title, text: NotebookWords.privateWindows.text
          ) {
            Door(color: NotebookColor.coral) { DoorSign.Kind.noEye.drawn }
          }
          Button { picking = true } label: {
            DoorTile(title: NotebookWords.addApp.title, text: NotebookWords.addApp.text) {
              Door(color: NotebookColor.sun) { DoorSign.Kind.plus.drawn }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .popover(isPresented: $picking, arrowEdge: .bottom) {
            AppPicker(
              apps: SkippedApp.open(skipping: settings.customExcludedBundleIDs),
              choose: { app in
                picking = false
                book.skip([app])
              },
              other: {
                picking = false
                chooseFromDisk()
              })
          }
          // The newest first, so an app you just added is in view.
          ForEach(settings.customExcludedBundleIDs.reversed(), id: \.self) { id in
            let app = SkippedApp.named(id)
            DoorTile(title: app.name) {
              Door(color: NotebookColor.ice, knob: NotebookColor.coral) { AppIcon(app: app, size: 40) }
            } control: {
              Button(NotebookWords.stopSkipping) { book.stopSkipping(app) }
                .buttonStyle(PillStyle())
                .accessibilityLabel(translated("Stop skipping \(app.name)"))
            }
          }
        }
      }
      .padding(.top, 4)
      if let news = book.skipNews {
        HStack(spacing: 12) {
          Text(news.text).font(.system(size: 14, weight: .bold))
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
          if !news.earlier.isEmpty {
            Button(NotebookWords.forgetEarlier(news.earlier.map(\.name))) {
              run { await book.forgetEarlier(from: news.earlier) }
            }
            .buttonStyle(PillStyle())
            .fixedSize(horizontal: false, vertical: true)
          }
        }
        .padding(.top, 10)
      }
      foot(
        settings.passiveContextOptIn
          ? NotebookWords.skipAlso : NotebookWords.skipAlso + " " + NotebookWords.notesOff)
    }
  }

  private func chooseFromDisk() {
    let panel = NSOpenPanel()
    panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    panel.allowedContentTypes = [.application]
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.message = AppPicker.question
    panel.prompt = translated("Skip")
    GlassNotch.setInvisibleOnShare(settings.invisibleOnShare, on: panel)
    panel.begin { answer in
      guard answer == .OK else { return }
      MainActor.assumeIsolated { book.skip(panel.urls.map(SkippedApp.at)) }
    }
  }
}

// MARK: - Rows and tiles

extension FactSentence {
  fileprivate func drawn(size: CGFloat = 16, marked: Bool = true) -> AttributedString {
    parts.reduce(into: AttributedString()) { line, part in
      var run = AttributedString(part.text)
      if part.strong {
        run.font = .system(size: size, weight: .heavy)
        if marked { run.backgroundColor = NotebookColor.marker }
      }
      line += run
    }
  }
}

private struct WordingRow: View {
  let wording: LearnedWording
  let forget: () -> Void

  var body: some View {
    let sentence = FactSentence(wording)
    HStack(spacing: 14) {
      Sketch(kind: .talk)
      Text(sentence.drawn())
        .font(.system(size: 16))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button(NotebookWords.forget, action: forget).buttonStyle(PillStyle()).fixedSize()
        .accessibilityLabel(translated("Forget: \(sentence.text)"))
    }
    .padding(.vertical, 9)
    .overlay(alignment: .bottom) { NotebookColor.ice.frame(height: 1.5) }
  }
}

private struct FactRow: View {
  let fact: Notebook.Fact
  let canEdit: Bool
  let edit: () -> Void
  let forget: () -> Void
  let keep: () -> Void

  var body: some View {
    HStack(spacing: 14) {
      Sketch(kind: fact.page.doodle).opacity(fact.gone ? 0.35 : 1)
      Text(fact.page.sentence.drawn(marked: !fact.gone))
        .font(.system(size: 16))
        .strikethrough(fact.gone, color: NotebookColor.coral)
        .opacity(fact.gone ? 0.5 : 1)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
      if fact.gone {
        Button(NotebookWords.keep, action: keep).buttonStyle(PillStyle()).fixedSize()
          .accessibilityLabel(translated("Keep it: \(fact.page.sentence.text)"))
      } else {
        HStack(spacing: 4) {
          Button(action: edit) { Image(systemName: "pencil") }
            .buttonStyle(DotStyle()).disabled(!canEdit)
            .help("Change").accessibilityLabel(translated("Change: \(fact.page.sentence.text)"))
          Button(NotebookWords.forget, action: forget).buttonStyle(PillStyle()).fixedSize()
            .accessibilityLabel(translated("Forget: \(fact.page.sentence.text)"))
        }
      }
    }
    .padding(.vertical, 9)
    .overlay(alignment: .bottom) { NotebookColor.ice.frame(height: 1.5) }
  }
}

private struct DayRow: View {
  let entry: DayEntry
  let index: Int
  let count: Int
  let steps: (DayEntry) -> Void
  let forget: () -> Void

  private var mark: Doodle.Kind? {
    if case .ask(let line, _) = entry.source { line.ending.doodle } else { nil }
  }

  /// Two lines can share a name, so the time is read out too.
  private var spoken: String {
    entry.title + ", "
      + entry.at.formatted(
        Date.FormatStyle(date: .omitted, time: .shortened, locale: SagaLanguage.locale))
  }

  var body: some View {
    HStack(alignment: .top, spacing: 0) {
      Text(entry.at, format: .dateTime.hour().minute())
        .font(.system(size: 13, weight: .bold).monospacedDigit())
        .foregroundStyle(NotebookColor.quiet)
        .lineLimit(1).fixedSize()
        .frame(width: 66, alignment: .leading)
        .padding(.top, 2)
      Ribbon(index: index, count: count).padding(.trailing, 16)
      VStack(alignment: .leading, spacing: 1) {
        Text(entry.title).font(.system(size: 15.5, weight: .heavy))
        if let detail = entry.detail {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let mark { Sketch(kind: mark, size: 12).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 } }
            Text(detail).font(.system(size: 13.5)).foregroundStyle(NotebookColor.quiet)
          }
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
      .padding(.bottom, 14)
      HStack(spacing: 2) {
        if !entry.steps.isEmpty {
          Button { steps(entry) } label: { Image(systemName: "list.bullet") }
            .help("See the steps").accessibilityLabel(translated("See the steps: \(spoken)"))
        }
        Button(action: forget) { Image(systemName: "xmark") }
          .help(NotebookWords.forget).accessibilityLabel(translated("Forget: \(spoken)"))
      }
      .buttonStyle(DotStyle())
      .padding(.leading, 8).padding(.top, -3)
    }
    .fixedSize(horizontal: false, vertical: true)
  }
}

private struct HabitRow: View {
  let habit: Habit
  let forget: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      VStack(alignment: .leading, spacing: 3) {
        Text(habit.line.quoted).font(.system(size: 15.5, weight: .heavy))
        Text(NotebookWords.often(habit)).font(.system(size: 13.5)).foregroundStyle(NotebookColor.quiet)
        DayDots(days: habit.days).padding(.top, 5)
      }
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      Button(action: forget) { Image(systemName: "xmark") }
        .buttonStyle(DotStyle())
        .help(NotebookWords.forget).accessibilityLabel(translated("Forget: \(habit.line.words)"))
        .padding(.top, -3)
    }
    .padding(.vertical, 10)
    .overlay(alignment: .bottom) { NotebookColor.ice.frame(height: 1.5) }
  }
}

private struct DoorTile<Picture: View, Control: View>: View {
  let title: String
  var text = ""
  @ViewBuilder let picture: () -> Picture
  @ViewBuilder var control: () -> Control

  init(
    title: String, text: String = "", @ViewBuilder picture: @escaping () -> Picture,
    @ViewBuilder control: @escaping () -> Control = { EmptyView() }
  ) {
    self.title = title
    self.text = text
    self.picture = picture
    self.control = control
  }

  var body: some View {
    VStack(spacing: 5) {
      picture().padding(.bottom, 3)
      Text(title).font(.system(size: 13.5, weight: .bold))
      if !text.isEmpty {
        Text(text).font(.system(size: 12)).foregroundStyle(NotebookColor.quiet)
      }
      control()
    }
    .multilineTextAlignment(.center)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity)
  }
}

private struct AppIcon: View {
  let app: SkippedApp
  let size: CGFloat

  var body: some View {
    if let icon = app.icon {
      Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size)
        .accessibilityHidden(true)
    } else {
      Sketch(kind: .window, size: size * 0.85)
    }
  }
}

struct AppPicker: View {
  static let question = translated("Which app should I skip?")
  let apps: [SkippedApp]
  let choose: (SkippedApp) -> Void
  let other: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(Self.question).font(.system(size: 15, weight: .heavy))
      if !apps.isEmpty {
        ScrollView {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(apps) { app in
              Button { choose(app) } label: {
                HStack(spacing: 10) {
                  AppIcon(app: app, size: 26)
                  Text(app.name).font(.system(size: 13.5, weight: .medium))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                  Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
        }
        .frame(height: min(238, CGFloat(apps.count) * 36))
        .scrollBounceBehavior(.basedOnSize)
      }
      Button("Find another app…", action: other).buttonStyle(PillStyle())
    }
    .padding(16)
    .frame(width: 250, alignment: .leading)
    .foregroundStyle(NotebookColor.ink)
  }
}

/// The four things that can go on the Today page. Each one is off until it is switched on.
struct DayChoices: View {
  @ObservedObject var settings: Preferences
  let book: Notebook

  private func choice(
    _ words: (title: String, text: String), _ on: Bool, enabled: Bool = true,
    set: @escaping (Bool) -> Void
  ) -> some View {
    HStack(alignment: .top, spacing: 14) {
      VStack(alignment: .leading, spacing: 2) {
        Text(words.title).font(.system(size: 14, weight: .bold))
        Text(words.text).font(.system(size: 12.5)).foregroundStyle(NotebookColor.quiet)
      }
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      Toggle(words.title, isOn: Binding(get: { on }, set: set))
        .labelsHidden().toggleStyle(.switch).controlSize(.small).tint(NotebookColor.blue)
        .disabled(!enabled)
    }
    .opacity(enabled ? 1 : 0.5)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      choice(NotebookWords.windows(settings), settings.passiveContextOptIn) { book.noteWindows($0) }
      choice(NotebookWords.asks(settings), settings.rememberAsks, enabled: settings.memoryEnabled) {
        settings.useAskMemory($0)
      }
      choice(NotebookWords.done, settings.rememberTasks, enabled: settings.memoryEnabled) {
        settings.useTaskMemory($0)
      }
      choice(NotebookWords.stopped, settings.rememberStops, enabled: settings.rememberTasks) {
        settings.useStoppedMemory($0)
      }
      if !settings.memoryEnabled {
        Text(settings.isReady ? NotebookWords.needsRemember : NotebookWords.needsModelToo)
          .font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

private struct NotebookEmpty<Control: View>: View {
  let doodle: Doodle.Kind
  let title: String
  let text: String
  @ViewBuilder var control: () -> Control

  init(
    doodle: Doodle.Kind, title: String, text: String,
    @ViewBuilder control: @escaping () -> Control = { EmptyView() }
  ) {
    self.doodle = doodle
    self.title = title
    self.text = text
    self.control = control
  }

  var body: some View {
    VStack(spacing: 8) {
      Sketch(kind: doodle, size: 56).padding(.bottom, 4)
      Text(title).font(.system(size: 18, weight: .heavy))
      Text(text)
        .font(.system(size: 14)).foregroundStyle(NotebookColor.quiet)
        .frame(maxWidth: 330)
      control().padding(.top, 6)
    }
    .multilineTextAlignment(.center)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

private struct NotebookNotice: View {
  let text: String

  var body: some View {
    Text(text)
      .font(.system(size: 13, weight: .semibold))
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 12).padding(.vertical, 8)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(NotebookColor.marker, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }
}

// MARK: - The steps of one task

struct TaskDetail: View {
  private let title: String
  private let result: String
  private let steps: [String]
  private let earlier: Int
  private let reusable: Bool
  let forget: () -> Void
  @Environment(\.dismiss) private var dismiss

  init(item: TaskRecord, forget: @escaping () -> Void) {
    title = item.plainTitle
    result = item.outcome.plain
    steps = item.steps.map(\.plain)
    earlier = item.earlier
    reusable = item.reusable
    self.forget = forget
  }

  init(entry: DayEntry, forget: @escaping () -> Void) {
    title = entry.title
    result = entry.detail ?? ""
    steps = entry.steps
    self.forget = forget
    let task: TaskRecord? =
      switch entry.source {
      case .task(let task), .ask(_, let task?): task
      default: nil
      }
    if case .task = entry.source { earlier = task?.earlier ?? 0 } else { earlier = 0 }
    reusable = task?.reusable ?? false
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.system(size: title.count > 90 ? 15 : title.count > 40 ? 18 : 22, weight: .black))
          .tracking(-0.4)
        Text(result).font(.system(size: 14)).foregroundStyle(NotebookColor.quiet)
      }
      .fixedSize(horizontal: false, vertical: true)
      if !steps.isEmpty {
        FadingScroll {
          VStack(alignment: .leading, spacing: 8) {
            if earlier > 0 {
              // For one it says "1 steps". It is a key of its own, so others can say it well.
              Text(
                earlier == 1
                  ? "The first step is too long ago to show."
                  : "The first \(earlier) steps are too long ago to show."
              )
                .font(.system(size: 13)).foregroundStyle(NotebookColor.quiet)
            }
            ForEach(steps.indices, id: \.self) { index in
              HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(earlier + index + 1)")
                  .font(.system(size: 13, weight: .heavy).monospacedDigit())
                  .foregroundStyle(NotebookColor.coral)
                  .frame(minWidth: 20, alignment: .trailing)
                Text(steps[index]).font(.system(size: 14.5))
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: min(238, CGFloat(steps.count + (earlier > 0 ? 1 : 0)) * 27 + 16))
        .padding(.top, -12).padding(.bottom, -4)
      }
      if reusable {
        // MemoryDatabase.method needs the same request in the same app, and offers the steps once.
        Text("Ask for the same thing in the same app, and I can follow these steps again.")
          .font(.system(size: 13)).foregroundStyle(NotebookColor.quiet)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack {
        Button(NotebookWords.forget, action: forget).buttonStyle(PillStyle())
        Spacer()
        Button("Done") { dismiss() }
          .buttonStyle(PillStyle(strong: true)).keyboardShortcut(.defaultAction)
      }
    }
    .foregroundStyle(NotebookColor.ink)
    .padding(24).frame(width: 420)
    .background(NotebookColor.sheet)
  }
}

// MARK: - Adding or changing a fact

struct MemoryEditor: View {
  @ObservedObject var settings: Preferences
  let page: MemoryPage?
  let finished: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var topic: String
  @State private var value: String
  @State private var alias: String
  @State private var kind: MemoryFact.Kind
  @State private var busy = false
  @State private var issue = ""

  init(settings: Preferences, page: MemoryPage?, finished: @escaping () -> Void) {
    self.settings = settings
    self.page = page
    self.finished = finished
    _topic = State(initialValue: page?.fact.topic ?? "")
    _value = State(initialValue: page?.fact.value ?? "")
    _alias = State(initialValue: page?.fact.alias ?? "")
    _kind = State(initialValue: page?.fact.kind ?? .preference)
  }

  private var fact: MemoryFact? {
    let other = alias.trimmingCharacters(in: .whitespaces)
    return MemoryFact(
      topic: topic.trimmingCharacters(in: .whitespaces),
      value: value.trimmingCharacters(in: .whitespaces),
      alias: other.isEmpty ? nil : other, kind: kind)
  }

  private var verb: String {
    switch kind {
    case .preference: translated("it’s")
    case .app: translated("you use")
    case .website: translated("you visit")
    }
  }

  private var help: String {
    if fact == nil && !topic.isEmpty && !value.isEmpty {
      return translated("Try other words: short and plain, without links or long numbers.")
    }
    switch kind {
    // MemoryApplication looks here only when no app has the name you said.
    case .app:
      return fact == nil
        ? translated("Use the app’s full name. Then “Open sketches” opens Paper.")
        : translated("Use the app’s full name.")
    case .website: return translated("Just the name of the site, not its address.")
    case .preference: return translated("A few words are enough.")
    }
  }

  private func row(_ label: String, _ hint: String, _ text: Binding<String>) -> some View {
    GridRow {
      Text(label).font(.system(size: 15)).gridColumnAlignment(.trailing)
      TextField(hint, text: text).font(.system(size: 15)).textFieldStyle(.roundedBorder)
        .accessibilityLabel(label)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(page == nil ? "What should I remember?" : "Change this")
        .font(.system(size: 22, weight: .black)).tracking(-0.4)
      Picker("What it is", selection: $kind) {
        Text("Anything").tag(MemoryFact.Kind.preference)
        Text("An app").tag(MemoryFact.Kind.app)
        Text("A website").tag(MemoryFact.Kind.website)
      }
      .labelsHidden().pickerStyle(.segmented)
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
        row(translated("For"), translated("sketches"), $topic)
        row(translated("or"), translated("another word for it, if there is one"), $alias)
        row(verb, "Paper", $value)
      }
      Text(issue.isEmpty ? help : issue)
        .font(.system(size: 13, weight: issue.isEmpty ? .regular : .semibold))
        .foregroundStyle(issue.isEmpty ? NotebookColor.quiet : NotebookColor.ink)
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }
          .buttonStyle(PillStyle()).keyboardShortcut(.cancelAction).disabled(busy)
        Button("Save", action: save)
          .buttonStyle(PillStyle(strong: true)).keyboardShortcut(.defaultAction)
          .disabled(busy || fact == nil || !settings.memoryEnabled)
      }
    }
    .foregroundStyle(NotebookColor.ink)
    .padding(24).frame(width: 420)
    .background(NotebookColor.sheet)
  }

  private func save() {
    guard !busy, settings.memoryEnabled, let fact else { return }
    busy = true
    settings.memoryChanged()
    Task { @MainActor in
      defer { busy = false }
      do {
        try await settings.memory.save(fact, replacing: page, adding: page == nil)
        finished()
      } catch MemoryError.conflict {
        issue = translated(
          "I already know something about that, or it just changed. Close this and take a look.")
      } catch { issue = translated("I couldn’t save that. Try again.") }
    }
  }
}

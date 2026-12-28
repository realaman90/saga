import Foundation

// Everything the notebook says, in one place, so each promise can be checked against the code
// that keeps it. Saga speaks as "I". Change the words when the behaviour changes.

enum NotebookPage: String, CaseIterable, Identifiable {
  case know, today, skip
  var id: String { rawValue }
  var title: String {
    switch self {
    case .know: translated("What I know")
    case .today: translated("Today")
    case .skip: translated("What I skip")
    }
  }
}

// MARK: - One sentence per fact

struct FactSentence: Equatable {
  struct Part: Equatable {
    let text: String
    let strong: Bool
  }
  let parts: [Part]
  var text: String { parts.map(\.text).joined() }

  /// Stands in for the strong words while the sentence is looked up. Another language can put them
  /// anywhere in it.
  private static let place = "\u{FFFC}"

  private init(_ sentence: String, _ value: String) {
    let around = sentence.components(separatedBy: Self.place)
    parts = [
      Part(text: around[0], strong: false), Part(text: value, strong: true),
      Part(text: around.dropFirst().joined(), strong: false),
    ].filter { !$0.text.isEmpty }
  }

  init(_ fact: MemoryFact, basis: MemoryPage.Basis) {
    // "Open Paper" three times is stored as Paper for Paper. Don't say it twice.
    let names = fact.labels.filter { MemoryFact.key($0) != MemoryFact.key(fact.value) }
      .formatted(.list(type: .or).locale(NotebookWords.locale))
    // A habit only counts after three finished requests to open it, so it can say "often".
    let habit = basis == .repeated
    let place = Self.place
    if basis == .corrected, !names.isEmpty {
      self.init(translated("When you say \(names), you mean \(place)."), fact.value)
      return
    }
    let sentence =
      switch (fact.kind, names.isEmpty) {
      case (.app, true):
        habit ? translated("You often open \(place).") : translated("You use \(place).")
      case (.app, false):
        habit
          ? translated("For \(names), you often open \(place).")
          : translated("For \(names), you use \(place).")
      case (.website, true):
        habit ? translated("You often visit \(place).") : translated("You visit \(place).")
      case (.website, false):
        habit
          ? translated("For \(names), you often visit \(place).")
          : translated("For \(names), you visit \(place).")
      // This can be anything: a favourite colour, or who "Mum" is.
      case (.preference, true): translated("\(place) is your pick.")
      case (.preference, false): translated("For \(names), it’s \(place).")
      }
    self.init(sentence, fact.value)
  }

  /// "hop over to *" reads as “hop over to …”.
  init(_ wording: LearnedWording) {
    let said = wording.say.replacing("*~", with: "…").replacing("*", with: "…")
    let place = Self.place
    switch (wording.kind, wording.action) {
    case (.way, _): self.init(translated("“\(place)” opens what you name."), said)
    case (.name, .site(let host)?): self.init(translated("“\(said)” is \(place)."), host)
    case (_, .site(let name)?), (_, .app(let name)?):
      self.init(translated("“\(said)” opens \(place)."), name)
    case (_, .key(.scrollDown)?): self.init(translated("“\(place)” scrolls down."), said)
    case (_, .key(.scrollUp)?): self.init(translated("“\(place)” scrolls up."), said)
    default: self.init(translated("“\(place)” works right away."), said)
    }
  }
}

extension MemoryPage {
  var sentence: FactSentence { FactSentence(fact, basis: basis) }
}

// MARK: - The pages

enum NotebookWords {
  /// English here is always British: no comma before "and" or "or".
  static let locale =
    SagaLanguage.locale.language.languageCode == .english
    ? Locale(identifier: "en_GB") : SagaLanguage.locale

  // What I know

  static let knowTitle = translated("Things I remember")
  static let remember = translated("Remember things")
  static let add = translated("Add something")
  static let needsModel = translated("Choose a model first. Then I can remember things.")

  @MainActor static func knowEmpty(_ settings: Preferences) -> (title: String, text: String) {
    if !settings.isReady { return (translated("I’m not remembering anything"), needsModel) }
    if !settings.memoryEnabled {
      return (
        translated("I’m not remembering anything"),
        translated("Switch this on, and small things like the app you sketch in get a line here.")
      )
    }
    if settings.nativePreset {
      return (
        translated("Paused"),
        translated(
          "While you talk straight to \(settings.liveModel.provider.rawValue), I don’t remember things.")
      )
    }
    // MemoryFact.fromRequest does the first. MemoryDatabase.record does the second after three
    // times, but not when Saga opens the app at once without asking the AI, so it only says "may".
    return (
      translated("Nothing yet"),
      translated(
        "Say “Remember I use Paper for sketches” and it shows up here. I may also pick up an app or site you keep asking for.")
    )
  }

  // MemoryDatabase.pending: choices seen once or twice. They become a fact the third time.
  static func learning(_ count: Int) -> String {
    count == 1
      ? translated("I’m still learning 1 thing from what you open.")
      : translated("I’m still learning \(count) things from what you open.")
  }

  // Brain.learnWords keeps them after the Mac saw that one step was all it took. They are never sent.
  static let wordsTitle = translated("How you say things")
  static let learnWords = translated("Learn my words")
  static let wordsFoot = translated(
    "When your words have worked once or twice, I do it right away. They stay on this Mac.")

  /// "Claude" for "Your Claude plan". That label is kept and compared, so it stays English.
  static func plan(_ label: String) -> String? {
    label.wholeMatch(of: /Your (.+) plan/).map { String($0.1) }
  }

  /// Preferences.taskMemoryAllowed decides both learning and use. Brain sends at most one matching
  /// fact with a request, to the task model.
  @MainActor static func knowFoot(_ settings: Preferences) -> String {
    guard settings.isReady else { return needsModel }
    guard settings.memoryEnabled else { return translated("Paused. I’m not learning or using these.") }
    if settings.nativePreset {
      return translated("Paused while you talk straight to \(settings.liveModel.provider.rawValue).")
    }
    if settings.isLocalTask { return translated("Kept on this Mac, and so is the AI that uses them.") }
    let name = settings.taskSourceLabel
    return plan(name).map {
      translated("Kept on this Mac. When one helps with a request, your \($0) plan gets it too.")
    } ?? translated("Kept on this Mac. When one helps with a request, \(name) gets it too.")
  }

  // Today

  static func dayTitle(_ day: Date, today: Date, calendar: Calendar = .current) -> String {
    let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
    if days <= 0 { return translated("What you did today") }
    if days == 1 { return translated("What you did yesterday") }
    // The date is in the language of the words around it. The clock still follows the Mac.
    var style = Date.FormatStyle(
      locale: SagaLanguage.locale, calendar: calendar, timeZone: calendar.timeZone
    ).weekday(.wide)
    if days > 6 { style = style.day().month(.wide) }
    if !calendar.isDate(day, equalTo: today, toGranularity: .year) { style = style.year() }
    return translated("What you did on \(day.formatted(style))")
  }

  // The small calendar leaves: "Today", "Yesterday", then "Fri", and "Dec" once it's over a week.
  static func leaf(_ day: Date, today: Date, calendar: Calendar = .current) -> String {
    let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
    if days <= 0 { return translated("Today") }
    if days == 1 { return translated("Yesterday") }
    let style = Date.FormatStyle(
      locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    return day.formatted(days > 6 ? style.month(.abbreviated) : style.weekday(.abbreviated))
  }

  // Habit.all: the same thing on two or more days out of the last fourteen.
  static let lately = translated("Lately")
  static let latelyTitle = translated("What keeps coming back")
  static let latelyFoot = translated("Each dot is a day. The last one is today.")
  static func often(_ habit: Habit) -> String {
    let app = habit.lines[0].app
    return app.isEmpty
      ? translated("\(habit.count) times in two weeks")
      : translated("\(habit.count) times in two weeks, last in \(app)")
  }

  static let choose = translated("Choose what goes here")
  // Both are off until someone turns them on: Preferences.passiveContextOptIn and rememberTasks.
  static let todayOff = (
    title: translated("I’m not noting anything"),
    text: translated("Pick what goes on this page. It’s all off until you do.")
  )

  static func todayEmpty(today: Bool, windows: Bool, asks: Bool = false) -> (
    title: String, text: String
  ) {
    guard today else { return (translated("Nothing here"), translated("There are no notes from this day.")) }
    return (
      translated("Nothing yet today"),
      windows
        ? translated("The windows you use show up here, with the time.")
        : asks
          ? translated("What you ask me shows up here, with the time.")
          : translated("What I do for you shows up here, with the time.")
    )
  }

  // ContextObserver keeps the title, the box in use and up to 4,000 characters. Of a link it keeps
  // the website and nothing else. It never takes a picture. Nothing removes these notes except forgetting them.
  @MainActor static func windows(_ settings: Preferences) -> (title: String, text: String) {
    (
      translated("The windows you use"),
      translated(
        "Their names, the words in them and the time. Never a picture, and of a link only the website. Kept until you press Forget.")
        + " " + gets(settings)
    )
  }
  // ContextPrefetch adds the window in front, matching notes and the latest two to a request, and
  // Brain.readVerbatimSnapshot lets the task model read a whole note.
  @MainActor static func gets(_ settings: Preferences) -> String {
    if settings.nativePreset || !settings.isReady {
      return translated("The AI you choose gets parts of them with your requests.")
    }
    if settings.isLocalTask {
      return translated("The AI on this Mac gets parts of them with your requests.")
    }
    let name = settings.taskSourceLabel
    return plan(name).map { translated("Your \($0) plan gets parts of them with your requests.") }
      ?? translated("\(name) gets parts of them with your requests.")
  }
  @MainActor private static func getsLines(_ settings: Preferences) -> String {
    if settings.nativePreset || !settings.isReady {
      return translated("Say “like yesterday” and the AI you choose gets the lines that fit.")
    }
    if settings.isLocalTask {
      return translated("Say “like yesterday” and the AI on this Mac gets the lines that fit.")
    }
    let name = settings.taskSourceLabel
    return plan(name).map {
      translated("Say “like yesterday” and your \($0) plan gets the lines that fit.")
    } ?? translated("Say “like yesterday” and \(name) gets the lines that fit.")
  }
  // AskedLine has no field for an answer or for what was typed. MemoryDatabase drops a line after
  // 90 days, and LookBack only sends lines when the words point at an earlier day.
  @MainActor static func asks(_ settings: Preferences) -> (title: String, text: String) {
    (
      translated("What you ask me"),
      translated("Your words, the app, what I did and if it worked. Kept for up to 90 days.") + " "
        + getsLines(settings)
    )
  }
  // TaskRecord holds fixed phrases only. MemoryDatabase keeps 200 of them, up to 90 days.
  static let done = (
    title: translated("What I do for you"),
    text: translated("Short lines like “Made a spreadsheet”, for up to 90 days.")
  )
  static let stopped = (
    title: translated("What I couldn’t finish"), text: translated("The same, with the reason.")
  )
  static let needsRemember = translated("These three need “Remember things”. It’s under What I know.")
  static let needsModelToo = translated("These three need a model. Choose one first.")
  // Without this permission ContextObserver sees nothing.
  static let needsAccess = translated(
    "I can’t see your windows yet. Allow “\(translated("Press buttons and type"))” under Talk and see.")

  @MainActor static func todayFoot(_ settings: Preferences) -> String {
    let windows = settings.passiveContextOptIn
    guard windows || settings.rememberTasks || settings.rememberAsks else {
      return translated("Paused. I’m not adding to this or using it.")
    }
    if settings.nativePreset && !windows {
      return translated("Paused while you talk straight to \(settings.liveModel.provider.rawValue).")
    }
    let start = windows ? translated("Words only, never pictures.") + " " : ""
    // Brain uses neither with a preset voice, and nothing leaves the Mac for a model that runs on it.
    if settings.nativePreset || !settings.isReady { return start + translated("Kept on this Mac.") }
    if settings.isLocalTask {
      return start + translated("Kept on this Mac, and so is the AI that uses it.")
    }
    if windows { return start + translated("Kept on this Mac.") + " " + gets(settings) }
    let name = settings.taskSourceLabel
    if settings.rememberAsks {
      return plan(name).map {
        translated("Kept on this Mac. When a line helps with a request, your \($0) plan gets it too.")
      } ?? translated("Kept on this Mac. When a line helps with a request, \(name) gets it too.")
    }
    return plan(name).map {
      translated("Kept on this Mac. When steps help with a request, your \($0) plan gets them too.")
    } ?? translated("Kept on this Mac. When steps help with a request, \(name) gets them too.")
  }

  static let byMe = translated("I did this for you")

  // What I skip

  // Saga can still work in an app you add here when you ask it to, so this is about the notes.
  static let skipTitle = translated("What I leave out")
  // PrivacyFilter.shouldCapture stops these before ContextObserver reads a word.
  static let skipLine = translated("Nothing you see or type in these goes in my notes.")
  static let passwords = (
    title: translated("Password managers"),
    text: translated("Like 1Password, Bitwarden and Apple’s Passwords")
  )
  // isPrivateWindowTitle and the toolbar marker both need the browser to say so.
  static let privateWindows = (
    title: translated("Private windows"),
    text: translated("When the browser labels them, like Incognito")
  )
  static let addApp = (
    title: translated("Add your own"), text: translated("Any app on this Mac")
  )
  static let skipAlso = translated("Password boxes and System Settings are off limits too.")
  static let notesOff = translated("I’m not noting any windows right now. You can change that on the Today page.")
  static let stopSkipping = translated("Stop skipping")

  static func skipped(_ names: [String]) -> String {
    if names.count > most {
      return translated("From now on, those \(names.count) apps stay out of my notes.")
    }
    return names.count == 1
      ? translated("From now on, \(names[0]) stays out of my notes.")
      : translated("From now on, \(list(names)) stay out of my notes.")
  }
  static func already(_ names: [String]) -> String {
    if names.count > most {
      return translated("Those \(names.count) apps already stay out of my notes.")
    }
    return names.count == 1
      ? translated("\(names[0]) already stays out of my notes.")
      : translated("\(list(names)) already stay out of my notes.")
  }
  /// With more than this many, it is "those 5 apps" and not their names.
  private static let most = 3
  private static func list(_ names: [String]) -> String {
    names.formatted(.list(type: .and).locale(locale))
  }
  static func looking(_ name: String, notes: Bool) -> String {
    notes ? translated("I can note \(name) again.") : translated("\(name) is off the list.")
  }
  static let ownWindows = translated("I never note my own windows.")
  static func skipFull(_ fit: [String]) -> String {
    if fit.isEmpty { return translated("I can’t skip any more apps. Remove one first.") }
    return fit.count > most
      ? translated("Only the first \(fit.count) fit. Remove one to add more.")
      : translated("Only \(list(fit)) fit. Remove one to add more.")
  }
  static func forgetEarlier(_ names: [String]) -> String {
    names.count == 1
      ? translated("Forget earlier notes from \(names[0])") : translated("Forget their earlier notes")
  }
  static func forgotEarlier(_ count: Int, _ names: [String]) -> String {
    // There can be thousands of notes. As text, the number stays without a space or comma in it.
    let notes = String(count)
    if names.count > most {
      return switch count {
      case 0: translated("There were no notes from those \(names.count) apps.")
      case 1: translated("Forgot 1 note from those \(names.count) apps.")
      default: translated("Forgot \(notes) notes from those \(names.count) apps.")
      }
    }
    return switch count {
    case 0: translated("There were no notes from \(list(names)).")
    case 1: translated("Forgot 1 note from \(list(names)).")
    default: translated("Forgot \(notes) notes from \(list(names)).")
    }
  }

  // Forgetting

  static let forget = translated("Forget")
  static let keep = translated("Keep it")
  static let forgetDay = (
    title: translated("Forget this day?"),
    text: translated("Everything on this page goes. You can’t undo this."),
    button: translated("Forget this day")
  )
  static let forgetHabit = (
    title: translated("Forget all of these?"),
    text: translated("This goes from every day it’s on. You can’t undo this."),
    button: translated("Forget them")
  )
  static let forgetAll = (
    title: translated("Forget everything?"),
    text: translated(
      "Every fact and every day’s notes go from this Mac. You can’t undo this. The apps I skip stay skipped."),
    button: translated("Forget everything")
  )

  // When something goes wrong

  static let cantRead = translated("I couldn’t open the notebook. Try again in a moment.")
  static let cantForget = translated("I couldn’t forget that. Try again.")
  static let cantKeep = translated("I couldn’t bring that back. You can add it again.")
  // MemoryStore.snapshot tries the leftover files again every time the notebook opens.
  static let filesLeft = translated("Some old copies are still on this Mac. I’ll try again next time.")
  static let cantShow = translated("I couldn’t open the files.")
}

// MARK: - Finished and stopped tasks

extension TaskEffect {
  /// The step in everyday words. `label` stays as it is for the files and the tests.
  var plain: String {
    switch self {
    case .inspectControls: translated("Looked for the right button")
    case .inspectInputs: translated("Looked for where to type")
    case .observe: translated("Looked at the window")
    case .openApp: translated("Brought up an app")
    case .openPage: translated("Opened a website")
    case .makeWorkbook: translated("Made a spreadsheet")
    case .openWorkbook: translated("Opened the new spreadsheet")
    case .expandOptions: translated("Showed more options")
    case .chooseControl: translated("Picked an option")
    case .chooseTab: translated("Switched tabs")
    case .openClearDialog: translated("Asked to clear the drawing")
    case .clearDrawing: translated("Cleared the drawing")
    case .removeSelection: translated("Removed what was selected")
    case .scrollDown: translated("Scrolled down")
    case .scrollUp: translated("Scrolled up")
    case .movePointer: translated("Moved the pointer")
    case .focusField: translated("Clicked into a box")
    case .select: translated("Changed what was selected")
    case .adjustValue: translated("Changed a value")
    case .check: translated("Ticked a box")
    case .uncheck: translated("Unticked a box")
    case .shortcut: translated("Used a keyboard shortcut")
    case .minimize: translated("Tucked a window away")
    case .restore: translated("Brought a window back")
    case .enterFullScreen: translated("Went full screen")
    case .leaveFullScreen: translated("Left full screen")
    case .maximize: translated("Made a window bigger")
    case .arrange: translated("Moved a window")
    case .volume: translated("Changed the volume")
    case .brightness: translated("Changed the brightness")
    case .revealMenu: translated("Opened a menu")
    case .collapse: translated("Closed a section")
    case .navigate: translated("Picked something from a list")
    case .editDrawing: translated("Changed a drawing")
    }
  }
}

extension AskStep {
  /// In English, because LookBack writes it for the model. `shown` is for the person.
  var plain: String {
    switch kind {
    case .app: name.isEmpty ? "Brought up an app" : "Brought up " + name
    case .site: name.isEmpty ? "Opened a website" : "Opened " + name
    case .search: "Searched"
    case .page: "Opened a page"
    case .press: "Clicked something"
    case .type: "Typed something"
    case .key: "Used the keyboard"
    case .scroll: "Scrolled"
    case .pointer: "Moved the pointer"
    case .drag: "Dragged something"
    case .draw: "Worked on the drawing"
    case .sheet: "Made a spreadsheet"
    case .window: "Moved a window"
    case .volume: "Changed the volume"
    case .brightness: "Changed the brightness"
    case .zoom: "Zoomed"
    case .picture: "Took a picture of the screen"
    case .mark: "Pointed something out"
    case .more: "Kept going for a while"
    }
  }
  var shown: String {
    switch kind {
    case .app where !name.isEmpty: translated("Brought up \(name)")
    case .site where !name.isEmpty: translated("Opened \(name)")
    default: translated(kept: plain)
    }
  }
  static let kept: [String.LocalizationValue] = [
    "Brought up an app", "Opened a website", "Searched", "Opened a page", "Clicked something",
    "Typed something", "Used the keyboard", "Scrolled", "Moved the pointer", "Dragged something",
    "Worked on the drawing", "Made a spreadsheet", "Moved a window", "Zoomed", "Changed the volume", "Changed the brightness",
    "Took a picture of the screen", "Pointed something out", "Kept going for a while",
  ]
}

extension AskedLine {
  var quoted: String { translated("“\(words)”") }

  /// What came of it, under the words.
  var result: String {
    switch ending {
    case .done: app.isEmpty ? NotebookWords.byMe : translated("I did this in \(app)")
    case .answered: app.isEmpty ? translated("I answered") : translated("I answered, in \(app)")
    case .stopped(let why): (app.isEmpty ? "" : translated("In \(app).") + " ") + why.plain
    }
  }
}

extension TaskRecord.Outcome {
  var plain: String {
    switch self {
    case .verified: NotebookWords.byMe
    case .changed: translated("The window changed while I was working.")
    case .target: translated("I couldn’t find the right thing to use.")
    case .focus: translated("Another window came to the front.")
    case .scroll: translated("I couldn’t tell if the page had moved.")
    case .model: translated("The AI gave me an answer I couldn’t use.")
    case .connection: translated("The AI didn’t answer.")
    case .permission: translated("I was missing a permission.")
    case .limited: translated("I stopped before I could be sure it was done.")
    case .unverified: translated("I couldn’t tell if it worked.")
    case .stalled: translated("I kept trying the same thing without getting further.")
    }
  }
}

extension TaskRecord {
  var plainTitle: String {
    guard verified else { return translated("Something I couldn’t finish") }
    if steps.suffix(2) == [.makeWorkbook, .openWorkbook] { return translated("Made a spreadsheet and opened it") }
    if steps.suffix(2) == [.leaveFullScreen, .minimize] {
      return translated("Left full screen and tucked the window away")
    }
    if steps.suffix(2) == [.restore, .enterFullScreen] { return translated("Brought a full-screen window back") }
    return steps.last(where: { !$0.inspection })?.plain ?? translated("Finished a task")
  }
}

// MARK: - A day, in order

struct DayEntry: Identifiable, Equatable {
  enum Source: Equatable {
    /// Every visit behind this line, so forgetting the line forgets them all and no other.
    case window([ContextMoment])
    case task(TaskRecord)
    /// What was asked, and what was saved about doing it, if anything. One line, forgotten together.
    case ask(AskedLine, TaskRecord?)
  }
  let id: String
  let at: Date
  let title: String
  let detail: String?
  let source: Source

  /// What Saga did, in everyday words. The line's own steps name the app, so they come first.
  var steps: [String] {
    switch source {
    case .window: []
    case .task(let task): task.steps.map(\.plain)
    case .ask(let line, let task):
      line.steps.isEmpty ? task?.steps.map(\.plain) ?? [] : line.steps.map(\.shown)
    }
  }

  /// Newest first. Coming back to the same window within half an hour stays one line, so a busy
  /// day can be read. Its time is when you first got there.
  static func day(
    windows: [ContextActivity], tasks: [TaskRecord], asks: [AskedLine] = [], from start: Int64,
    to end: Int64, gap: Int64 = 30 * 60
  ) -> [DayEntry] {
    var moments = [(time: Int64, window: ContextActivity)]()
    for window in windows {
      let times = Set([window.capturedAt, window.lastSeenAt]).filter { $0 >= start && $0 < end }
      moments += times.map { ($0, window) }
    }
    moments.sort { ($0.time, $0.window.id) < ($1.time, $1.window.id) }

    var visits = [(id: String, at: Int64, title: String, app: String, moments: [ContextMoment])]()
    var open = [String: (line: Int, last: Int64)]()
    for (time, window) in moments {
      let title = Self.title(window.windowTitle, app: window.appName)
      let key = window.appBundle.lowercased() + "\u{0}" + title
      let moment = ContextMoment(id: window.id, at: time)
      if let visit = open[key], time - visit.last <= gap {
        visits[visit.line].moments.append(moment)
        open[key] = (visit.line, time)
      } else {
        open[key] = (visits.count, time)
        visits.append(("\(time)-\(window.id)", time, title, window.appName, [moment]))
      }
    }
    var lines = visits.map { visit in
      let bare = visit.title.isEmpty || visit.title == visit.app
      return DayEntry(
        id: visit.id, at: Date(timeIntervalSince1970: TimeInterval(visit.at)),
        title: bare ? visit.app : visit.title, detail: bare ? nil : translated("in \(visit.app)"),
        source: .window(visit.moments))
    }
    let done = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    lines += asks.filter { $0.at >= start && $0.at < end }.map { ask in
      DayEntry(
        id: ask.id.uuidString, at: Date(timeIntervalSince1970: TimeInterval(ask.at)),
        title: ask.quoted, detail: ask.result, source: .ask(ask, done[ask.id]))
    }
    let asked = Set(asks.map(\.id))
    lines += tasks.filter { $0.updated >= start && $0.updated < end && !asked.contains($0.id) }.map { task in
      DayEntry(
        id: task.id.uuidString, at: Date(timeIntervalSince1970: TimeInterval(task.updated)),
        title: task.plainTitle, detail: task.outcome.plain, source: .task(task))
    }
    return lines.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
  }

  /// "Trip ideas - Google Chrome" is "Trip ideas", because the app has its own line.
  static func title(_ raw: String, app: String) -> String {
    let line = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !app.isEmpty else { return line }
    for dash in [" - ", " – ", " — "] {
      guard let found = line.range(of: dash + app, options: [.backwards, .caseInsensitive]),
        found.lowerBound > line.startIndex
      else { continue }
      let rest = line[found.upperBound...]
      if rest.isEmpty || [" - ", " – ", " — ", " ("].contains(where: rest.hasPrefix) {
        return String(line[..<found.lowerBound])
      }
    }
    return line
  }
}

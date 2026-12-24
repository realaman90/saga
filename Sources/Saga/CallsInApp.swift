import AppKit
import Combine

// Captions for a call, connected to the bar. What is said on a call stays inside `CallCaptions`.
// This file only starts it, stops it and shows what Saga itself has to say.

extension Writer {
  /// Made when it is first needed, so nothing about calls exists for someone who never uses them.
  var calls: CallCaptions {
    if let callsMade { return callsMade }
    let made = CallCaptions(liveVoice: { [weak self] in self?.native != nil })
    connect(made)
    return made
  }

  func connect(_ made: CallCaptions) {
    made.onChange = { [weak self] _ in self?.callsChanged() }
    made.onNotice = { [weak self] notice in if let text = notice.text { self?.tellAboutCall(text) } }
    made.card.bar = { [weak self] in self?.win.frame }
    made.stayOff(overlayController, questions: [callCard.seat, wasThatYou.seat]) { [weak self] in
      self?.ownPlaces ?? []
    }
    callConsent = NotificationCenter.default.publisher(for: CallConsent.withdrawn).sink { [weak made] _ in
      MainActor.assumeIsolated { made?.stopIfNotAllowed() }
    }
    callsMade = made
  }

  var captionsOn: Bool { callsMade.map { $0.state != .off } ?? false }
  /// "Listening to Zoom".
  var callLabel: String? { callsMade?.state.label }

  private func callsChanged() {
    if run == nil { caption.stringValue = idleVoiceCaption }
    morePopover?.showListening()
    showBar()
  }

  /// A question that waits for a yes or no is never covered by news about a call.
  func tellAboutCall(_ text: String) {
    callNews.append(text)
    guard callTelling == nil else { return }
    callTelling = Task { @MainActor [weak self] in
      while self?.lastOperator?.review?.isWaiting == true {
        try? await Task.sleep(for: .milliseconds(300))
        if Task.isCancelled { return }
      }
      guard let self else { return }
      self.callTelling = nil
      let news = self.callNews.joined(separator: "\n")
      self.callNews.removeAll()
      self.display(news)
    }
  }

  func stopCalls() {
    callStarting?.cancel()
    callStarting = nil
    callTelling?.cancel()
    callTelling = nil
    callNews.removeAll()
    callHushed = false
    callCard.close()
    wasThatYou.close()
    callsMade?.stop()
  }

  func hideCalls(_ hidden: Bool) {
    callsMade?.setInvisibleOnShare(hidden)
    for panel in [callCard.panel, wasThatYou.panel].compactMap({ $0 }) {
      GlassNotch.setInvisibleOnShare(hidden, on: panel)
    }
  }

  // MARK: The microphone

  /// Everything the microphone hears comes through here first. During a call it can be somebody
  /// else, and their words never reach stop words, approvals or requests.
  func hearMicrophone(_ said: SpokenWords, from v: Dictation) {
    if spokenPlace.wasPrivate(during: said.span) { spokePrivately = true }
    let review = lastOperator?.review
    // While the key is down, every sentence keeps its place until it is known whose it is.
    let place = held?.reserve()
    let checked: () -> Void = { [weak self, weak v] in
      if let self, let v, self.voice === v, let place { self.held?.open.remove(place) }
    }
    calls.microphone.check(
      said,
      approving: { [weak self] in self?.run != nil && self?.lastOperator?.review != nil }
    ) { [weak self, weak v] verdict in
      // With the key down, which question it can answer is decided when it is let go.
      guard let self, let v, self.voice === v,
        place != nil || self.lastOperator?.review === review
      else { return }
      if verdict != .unsure { checked() }
      switch verdict {
      case .yours(let words): self.hearSpoken(words, place: place)
      case .echo: break
      // The question stays open. The text field says how to answer it.
      case .needsClick: self.showBar()
      case .unsure:
        self.wasThatYou.ask(said, self.calls.microphone, under: self.win.frame) {
          [weak self, weak v] words in
          checked()
          guard let self, let v, let words, self.voice === v,
            place != nil || self.lastOperator?.review === review
          else { return }
          self.hearSpoken(words, place: place)
        }
      }
    }
  }

  /// A microphone that uses a speech service would send the other people's voices along. Without
  /// the person's yes to that, it only sends what was said on headphones or while the call was quiet.
  func microphoneMayLeave(_ span: SpokenSpan?) async -> Bool {
    guard let calls = callsMade else { return true }
    if let provider = Preferences.shared.speech?.provider, calls.consent.allows(provider) {
      return true
    }
    let may = await calls.microphone.mayLeave(span)
    if !may, captionsOn, !callHushed {
      callHushed = true
      tellAboutCall(translated("On speakers I only hear you while they’re quiet. Headphones fix that."))
    }
    return may
  }

  // MARK: What the person asks for

  /// True when the request was about the call. It is dealt with then.
  func handledAsCall(_ words: OwnWords) -> Bool {
    guard let request = CallRequest(words, listening: captionsOn) else { return false }
    switch request {
    case .stop: stopCalls()
    case .question(let question):
      let calls = calls
      Task { await calls.answer(question) }
    case .captions(let from): startCaptions(from: from, translate: false)
    case .translate(let from, let into): startCaptions(from: from, translate: true, into: into)
    }
    return true
  }

  /// The switch in the notch menu. It always asks for the language, because a switch can't say it.
  func chooseCaptions() { startCaptions(from: nil, translate: true, choose: true) }

  private func startCaptions(
    from: String?, translate: Bool, into: String? = nil, choose: Bool = false
  ) {
    callStarting?.cancel()
    callCard.close()
    guard native == nil else { return display(CallEnding.liveVoice.text ?? "") }
    // Looked up now, while the call is still in front.
    guard let app = CallApp.meant() else { return display(CallEnding.noApp.text ?? "") }
    let target = into.map { CallLanguage($0) } ?? .mine
    callStarting = Task { @MainActor [weak self] in
      let all = await CallLanguage.onThisMac()
      guard !Task.isCancelled, let self else { return }
      let last = self.calls.consent.language.map { CallLanguage($0) }
      if !choose, let spoken = from.map({ CallLanguage.best($0, in: all) ?? CallLanguage($0) }) ?? last {
        return await self.begin(app, spoken, into: translate ? target : nil)
      }
      let choices = Dictionary(grouping: all, by: \.code).keys
        .compactMap { CallLanguage.best($0, in: all) }
        .sorted { $0.shown.localizedStandardCompare($1.shown) == .orderedAscending }
      guard !choices.isEmpty else { return self.display(translated("This Mac can’t caption calls.")) }
      let pick = choices.first { $0.code == last?.code } ?? choices.first { $0.code == "en" }
      var buttons = [
        CallCard.Button(
          title: translate ? translated("Translate to \(target.shown)") : translated("Start"), main: true
        ) { [weak self] spoken in
          guard let self, let spoken else { return }
          self.callStarting = Task { await self.begin(app, spoken, into: translate ? target : nil) }
        }
      ]
      if translate {
        buttons.append(
          CallCard.Button(title: translated("Captions only")) { [weak self] spoken in
            guard let self, let spoken else { return }
            self.callStarting = Task { await self.begin(app, spoken, into: nil) }
          })
      }
      self.callCard.show(
        translated("What do they speak in \(app.name)?"), languages: choices, picked: pick,
        buttons: buttons, under: self.win.frame)
    }
  }

  private func begin(
    _ app: CallApp, _ spoken: CallLanguage, into: CallLanguage?, hearing: CallHearing = .thisMac
  ) async {
    let into = into?.code == spoken.code ? nil : into
    let why = await calls.start(.init(app: app, spoken: spoken, into: into, hearing: hearing))
    guard let why, !Task.isCancelled else { return }
    func again(_ hearing: CallHearing) {
      callStarting = Task { @MainActor [weak self] in
        await self?.begin(app, spoken, into: into, hearing: hearing)
      }
    }
    switch why {
    case .needsLanguage:
      callCard.show(
        why.text ?? "",
        buttons: [
          CallCard.Button(title: translated("Download"), main: true) { [weak self] _ in
            self?.callStarting = Task { @MainActor [weak self] in
              self?.display(
                translated("Downloading \(spoken.shown). Captions start when it’s ready."))
              do { try await spoken.download() } catch {
                if !Task.isCancelled {
                  self?.display(translated("The download didn’t finish. Try again."))
                }
                return
              }
              guard !Task.isCancelled else { return }
              await self?.begin(app, spoken, into: into, hearing: hearing)
            }
          },
          CallCard.Button(title: translated("Not now")) { _ in },
        ], under: win.frame)
    case .needsYes:
      guard let provider = Preferences.shared.speech?.provider else { return }
      callCard.show(
        why.text ?? "",
        buttons: [
          CallCard.Button(title: translated("Allow"), main: true) { [weak self] _ in
            self?.calls.consent.allow(provider)
            again(.provider)
          },
          CallCard.Button(title: translated("Not now")) { _ in },
        ], under: win.frame)
    // The speech service the person already picked may know the language.
    case .noLanguage where hearing == .thisMac && Preferences.shared.speech != nil: again(.provider)
    default: if let text = why.text { display(text) }
    }
  }
}

/// A click counts from the moment the button goes down, so holding it doesn't help.
private final class QuestionPanel: NSPanel {
  var takesClicks: (TimeInterval) -> Bool = { _ in true }
  override func sendEvent(_ event: NSEvent) {
    // When the button went down, not when this Mac got around to it. A tool that clicks for somebody may
    // leave the time out.
    let down = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
    if event.type == .leftMouseDown, !takesClicks(down) { return }
    super.sendEvent(event)
  }
}

/// The window of a question under the bar. It has buttons, so it keeps still: it takes the closest free
/// place when it opens, and only goes to another one when something that stays comes over it.
@MainActor final class QuestionSeat {
  private(set) var panel: NSPanel?
  /// Where the question is, from the top left of the screen. Nil without one, or while the whole screen
  /// is full and it waits out of sight.
  private(set) var place: CGRect?
  /// Characters, the other question, and Saga's own bar and answers. The question goes around them.
  var inTheWay: () -> OverlaySeats.Taken = { [] }
  /// It goes around notes, captions and answers of a call too, as long as another place is free.
  var notes: () -> OverlaySeats.Taken = { [] }
  /// Takes away the notes under it.
  var makeRoom: (CGRect) -> Void = { _ in }
  /// It came or moved.
  var onTaken: (() -> Void)?
  private let show: Bool
  private let settle: TimeInterval
  private var bar: NSRect?
  private var ready: TimeInterval = 0
  private var staying: Task<Void, Never>?
  private var isLooking = false

  init(show: Bool, settle: TimeInterval) {
    self.show = show
    self.settle = settle
  }

  /// A click right after it came or moved was on its way to something else.
  var takesClicks: Bool { takesClick(at: ProcessInfo.processInfo.systemUptime) }
  func takesClick(at time: TimeInterval) -> Bool { place != nil && time >= ready }

  func open(_ paper: NSView, title: String = "", under bar: NSRect?, invisibleOnShare: Bool) {
    close()
    let panel = QuestionPanel(
      contentRect: NSRect(origin: .zero, size: paper.frame.size),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.takesClicks = { [weak self] in self?.takesClick(at: $0) ?? false }
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    // Above the notes, so a spotlight never darkens words that somebody says yes to.
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.title = title
    GlassNotch.setInvisibleOnShare(invisibleOnShare, on: panel)
    panel.contentView = paper
    self.panel = panel
    self.bar = bar
    look()
    staying = Task { [weak self] in
      while true {
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled, let self else { return }
        self.makeWay()
      }
    }
  }

  func close() {
    staying?.cancel()
    staying = nil
    panel?.orderOut(nil)
    panel = nil
    place = nil
  }

  /// Whether it can stay: that place is still on a screen, and nothing came over it.
  func rests(on screens: [CGRect]) -> Bool {
    guard let place, screens.contains(where: { $0.contains(place) }) else { return false }
    return OverlaySeats.fits(place, among: inTheWay() + notes(), room: 0)
  }

  func makeWay() {
    guard panel != nil, !rests(on: VisionAnchors.screens.map(\.usable)) else { return }
    look()
  }

  private func look() {
    // Others go around it while it makes room, and ask it to do the same.
    guard let panel, !isLooking else { return }
    isLooking = true
    defer { isLooking = false }
    let (wanted, area) = spot(for: panel.frame.size)
    func free(_ taken: OverlaySeats.Taken) -> CGRect? {
      OverlaySeats.seat(wanted, taken: taken.cards, tails: taken.tails, within: area)
    }
    let beside = free(inTheWay() + notes())
    place = beside ?? free(inTheWay())
    guard let place else { return panel.orderOut(nil) }
    ready = ProcessInfo.processInfo.systemUptime + settle
    panel.setFrame(flip(place), display: true)
    if show { panel.orderFrontRegardless() }
    // On a full screen the notes under it go, like under every answer of Saga.
    if beside == nil { makeRoom(place) }
    onTaken?()
  }

  /// Right under the bar, or above it when the bar is at the bottom, and the part of the screen that
  /// notes may use. When that screen is gone, at the top of another one.
  private func spot(for size: CGSize) -> (wanted: CGRect, area: CGRect) {
    let own = NSScreen.screens.first { screen in bar.map { screen.frame.intersects($0) } ?? false }
    let area = (own ?? NSScreen.main)?.visibleFrame ?? .zero
    let top = NSRect(x: area.midX, y: area.maxY, width: 0, height: 0)
    let bar = own == nil ? top : bar ?? top
    let x = min(max(bar.midX - size.width / 2, area.minX + 8), area.maxX - size.width - 8)
    let below = min(bar.minY, area.maxY) - 10 - size.height
    let wanted = NSRect(
      x: x, y: below > area.minY ? below : bar.maxY + 10, width: size.width, height: size.height)
    return (flip(wanted), flip(area))
  }
}

/// One short question about captions, with buttons and sometimes a language to pick.
@MainActor final class CallCard {
  struct Button {
    let title: String
    var main = false
    let press: @MainActor (CallLanguage?) -> Void
    init(title: String, main: Bool = false, press: @escaping @MainActor (CallLanguage?) -> Void) {
      self.title = title
      self.main = main
      self.press = press
    }
  }

  let seat: QuestionSeat
  var panel: NSPanel? { seat.panel }
  private var leaving: Task<Void, Never>?
  private var asked = 0

  init(show: Bool = true, settle: TimeInterval = 0.7) { seat = QuestionSeat(show: show, settle: settle) }

  func show(
    _ question: String, languages: [CallLanguage] = [], picked: CallLanguage? = nil,
    buttons: [Button], under bar: NSRect
  ) {
    close()
    asked += 1
    let mine = asked
    let paper = CallCardPaper(question, languages: languages, picked: picked, buttons: buttons) {
      [weak self] button, language in
      // A click on an old card does not answer a new question.
      guard let self, self.asked == mine, self.seat.takesClicks else { return }
      self.close()
      button.press(language)
    }
    seat.open(
      paper, title: translated("Saga captions"), under: bar,
      invisibleOnShare: Preferences.shared.invisibleOnShare)
    leaving = Task { [weak self] in
      try? await Task.sleep(for: .seconds(60))
      if !Task.isCancelled { self?.close() }
    }
  }

  func close() {
    leaving?.cancel()
    leaving = nil
    seat.close()
  }
}

final class CallCardPaper: PaperView {
  private let languages: [CallLanguage]
  private let list: [CallCard.Button]
  private let choose: (CallCard.Button, CallLanguage?) -> Void
  let picker = NSPopUpButton(frame: .zero, pullsDown: false)
  private(set) var buttons = [NSButton]()

  init(
    _ question: String, languages: [CallLanguage], picked: CallLanguage?,
    buttons list: [CallCard.Button], choose: @escaping (CallCard.Button, CallLanguage?) -> Void
  ) {
    self.languages = languages
    self.list = list
    self.choose = choose
    super.init(frame: .zero)
    radius = 18
    let title = NSTextField(wrappingLabelWithString: question)
    Paper.style(title, Pen.font(15, .bold))
    let widths = list.map { button in
      ceil((button.title as NSString).size(withAttributes: [.font: Pen.font(12.5, .bold)]).width) + 32
    }
    let inner = max(268, widths.reduce(0, +) + CGFloat(8 * (list.count - 1)))
    let size = Paper.fit(title, maxWidth: inner)
    addSubview(title)
    title.frame = CGRect(origin: CGPoint(x: 18, y: 16), size: size)
    var y = title.frame.maxY + 12
    if !languages.isEmpty {
      // Many languages write these small inside a sentence. In a menu they start with a capital.
      picker.addItems(
        withTitles: languages.map { $0.shown.prefix(1).uppercased() + $0.shown.dropFirst() })
      if let picked, let at = languages.firstIndex(of: picked) { picker.selectItem(at: at) }
      picker.appearance = NSAppearance(named: .aqua)
      picker.setAccessibilityLabel(translated("Language"))
      picker.frame = CGRect(x: 16, y: y, width: inner + 4, height: 26)
      addSubview(picker)
      y += 38
    }
    var x: CGFloat = 18
    for (index, (item, width)) in zip(list, widths).enumerated() {
      let button = NSButton(title: item.title, target: self, action: #selector(press))
      button.isBordered = false
      button.focusRingType = .none
      button.wantsLayer = true
      button.layer?.cornerRadius = 15
      button.layer?.backgroundColor =
        (item.main ? Pen.coral : Pen.navy.withAlphaComponent(0.08)).cgColor
      button.attributedTitle = NSAttributedString(
        string: item.title,
        attributes: [
          .font: Pen.font(12.5, .bold), .foregroundColor: item.main ? NSColor.white : Pen.navy,
        ])
      button.tag = index
      button.frame = CGRect(x: x, y: y, width: width, height: 30)
      x += width + 8
      buttons.append(button)
      addSubview(button)
    }
    frame.size = CGSize(width: inner + 36, height: y + 46)
  }

  required init?(coder: NSCoder) { nil }

  @objc private func press(_ sender: NSButton) {
    let at = picker.indexOfSelectedItem
    choose(list[sender.tag], languages.indices.contains(at) ? languages[at] : nil)
  }
}

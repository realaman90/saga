import AppKit
import Carbon

// One visible request tied to one still-pending action. Neither the model
// bridge nor the document supplies an answer. Silence and expiry cancel.
struct ReviewChoice {
  /// What to say, in the language on the screen.
  let phrase: String
  private let english: String
  private let language: String
  private(set) var site = false
  private(set) var clear = false
  /// "Open it" is an answer here: something opens, and nothing is deleted, sent, paid or run.
  private var opens = false
  private(set) var accepted: Bool?

  init(_ offer: ButtonOffer, language: String = SagaLanguage.code) {
    self.language = language
    switch offer.effect {
    case .clear, .confirmClear:
      clear = true
      english = "Yes, clear this drawing"
      phrase = translated("Yes, clear this drawing")
    case .remove:
      english = "Yes, remove the selection"
      phrase = translated("Yes, remove the selection")
    case .act:
      english = "Yes, confirm this action"
      phrase = translated("Yes, confirm this action")
    case .select, .reveal:
      english = "Yes, press this button"
      phrase = translated("Yes, press this button")
    }
    opens =
      (offer.effect == .reveal || offer.effect == .act && Answers.opens(offer.label))
      && offer.risks.isDisjoint(with: [.highImpact, .blocked])
  }

  init(website: Bool, language: String = SagaLanguage.code) {
    precondition(website)
    self.language = language
    site = true
    opens = true
    english = "Yes, open it"
    phrase = translated("Yes, open it")
  }

  mutating func choose(_ answer: Bool) {
    if accepted == nil { accepted = answer }
  }

  mutating func hear(_ transcript: String) {
    func words(_ text: String) -> [Substring] {
      normalized(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    }
    let input = words(transcript)
    let clearMatch =
      clear
      && [
        ["yes", "clear", "the", "drawing"],
        ["yes", "clear", "drawing"],
        ["yes", "clear", "the", "canvas"],
        ["yes", "clear", "this", "canvas"],
        ["yes", "clear", "it"],
        ["clear", "the", "drawing"],
        ["clear", "drawing"],
      ].contains(input)
    if input == words(phrase) || input == words(english)
      || clearMatch
      || (site
        && ([["yes"], ["open", "it"], ["yes", "please"], ["open", "the", "website"]].contains(input)
          || Answers.isYes(transcript, in: language) && !Answers.isUnfinished(transcript, in: language)))
    {
      choose(true)
    } else if input == ["no"] || input == ["cancel"] || input == ["never", "mind"]
      || Answers.isNo(transcript, in: language)
    {
      choose(false)
    }
  }

  // Conversational confirmation for Tier 2 actions delivered as a SAGA message bubble:
  // accepts natural spoken or typed approvals/declines, and returns false on unrelated
  // steering/new instructions so the caller can cancel the pending step and act on them.
  @discardableResult
  mutating func hearConversational(_ transcript: String, typed: Bool = false) -> Bool {
    func words(_ text: String) -> [Substring] {
      normalized(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber })
    }
    let input = words(transcript)
    guard !input.isEmpty else { return false }
    let approvals: [[Substring]] = [
      ["yes"], ["yeah"], ["yep"], ["ok"], ["okay"], ["sure"], ["confirm"], ["proceed"],
      ["go", "ahead"], ["do", "it"], ["yes", "please"], ["yes", "go", "ahead"],
      ["yes", "do", "it"], ["yes", "confirm"], ["yes", "proceed"], ["yeah", "go", "ahead"], ["allow"], ["approve"],
    ]
    let declines: [[Substring]] = [
      ["no"], ["nope"], ["cancel"], ["stop"], ["never", "mind"], ["nevermind"],
      ["don", "t"], ["dont"], ["no", "thanks"], ["abort"], ["skip"],
    ]
    if !typed, Answers.isUnfinished(transcript, in: language) { return true }
    let opening: [[Substring]] = [["open", "it"], ["open", "the", "website"]]
    if input == words(phrase) || input == words(english) || approvals.contains(input)
      || opens && opening.contains(input)
      || Answers.isYes(transcript, in: language) && (opens || !Answers.opens(transcript))
    {
      choose(true)
      return true
    }
    if declines.contains(input) || Answers.isNo(transcript, in: language) {
      choose(false)
      return true
    }
    if clear {
      hear(transcript)
      if accepted != nil { return true }
    }
    return false
  }
}

@MainActor final class ActionReview: NSObject {
  let panel = NSPanel(
    contentRect: .init(x: 0, y: 0, width: 398, height: 180),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private var choice: ReviewChoice
  private var voice: Bool
  private weak var voiceHint: NSTextField?
  private var shown: ContinuousClock.Instant?
  private(set) var isConversational = false
  /// Asked, and not answered yet.
  var isWaiting: Bool { isConversational && choice.accepted == nil }
  /// Since when the question can be read. A yes before that answers something else.
  private var readable: ContinuousClock.Instant?
  let conversationalMessage: String

  convenience init(offer: ButtonOffer, appName: String?, voice: Bool) {
    let question: String
    let verb: String
    let app = appName ?? translated("Front window")
    let label = offer.shown ?? offer.label
    let bubble: String
    switch offer.effect {
    case .clear, .confirmClear:
      question =
        offer.effect == .confirmClear && offer.review
        ? translated("The editor warns of lasting or shared changes. Clear this drawing?")
        : translated("Clear the entire drawing in this window?")
      verb = translated("Clear drawing")
      bubble =
        offer.effect == .confirmClear && offer.review
        ? translated("The editor warns of lasting or shared changes before clearing in **\(app)**.")
        : translated("Ready to clear the drawing in **\(app)**.")
    case .remove:
      question = translated("Remove the selected object from this drawing?")
      verb = translated("Remove object")
      bubble = translated("Ready to remove the selected object in **\(app)**.")
    case .act:
      question = translated("Perform “\(label)” in this window?")
      verb = label.prefix(1).uppercased() + label.dropFirst()
      bubble = translated("Ready to perform **“\(label)”** in **\(app)**.")
    case .select, .reveal:
      question = translated("Press “\(label)” in this window?")
      verb = translated("Press button")
      bubble = translated("Ready to press **“\(label)”** in **\(app)**.")
    }
    self.init(
      choice: ReviewChoice(offer), title: app, question: question,
      verb: verb,
      destructive: [.clear, .confirmClear, .remove].contains(offer.effect)
        || offer.risks.contains(.highImpact),
      voice: voice,
      conversationalMessage: bubble + "\n"
        + translated("Say or type **yes** to go ahead, or **no** to cancel.")
    )
  }

  convenience init(website: String, voice: Bool, privately: Bool = false) {
    let bubble =
      (privately
        ? translated("Ready to open **\(website)** in a private window.")
        : translated("Ready to open **\(website)**."))
      + "\n" + translated("Say or type **yes** to open, or **no** to cancel.")
    self.init(
      choice: ReviewChoice(website: true), title: translated(privately ? "Private window" : "Check website"),
      question: privately
        ? translated("Open “\(website)” in a private window?")
        : translated("Did you mean “\(website)”?"),
      verb: translated(privately ? "Open privately" : "Open website"),
      destructive: false, voice: voice, conversationalMessage: bubble)
  }

  private init(
    choice: ReviewChoice, title: String, question: String, verb: String, destructive: Bool,
    voice: Bool, conversationalMessage: String
  ) {
    self.choice = choice
    self.voice = voice
    self.conversationalMessage = conversationalMessage
    super.init()
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.hidesOnDeactivate = false
    panel.level = .popUpMenu
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.title = translated("Review Saga action")
    let content = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
    panel.contentView = content
    content.wantsLayer = true
    content.layer?.cornerRadius = 19
    content.layer?.cornerCurve = .continuous
    content.layer?.backgroundColor =
      NSColor(srgbRed: 0.065, green: 0.09, blue: 0.15, alpha: 1).cgColor
    content.layer?.borderWidth = 1
    content.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
    content.appearance = NSAppearance(named: .darkAqua)

    @discardableResult
    func line(
      _ value: String, _ height: CGFloat, _ y: CGFloat, _ size: CGFloat,
      _ weight: NSFont.Weight, _ color: NSColor = .white
    ) -> NSTextField {
      let label = NSTextField(wrappingLabelWithString: value)
      label.frame = CGRect(x: 19, y: y, width: 360, height: height)
      label.font = .systemFont(ofSize: size, weight: weight)
      label.textColor = color
      label.drawsBackground = false
      content.addSubview(label)
      return label
    }
    line("SAGA   /   " + title, 16, 147, 11, .semibold, .systemTeal)
    line(question, 54, 87, 16, .semibold)
    voiceHint = line(
      voice ? Self.say(choice.phrase) : translated("This request expires in 30 seconds."),
      24, 56, 13, .medium, voice ? .systemTeal : .lightGray)
    let cancel = NSButton(title: translated("Cancel"), target: self, action: #selector(decline))
    let confirm = NSButton(title: verb, target: self, action: #selector(approve))
    for (button, x, width) in [(cancel, 139, 92), (confirm, 232, 150)] {
      button.bezelStyle = .rounded
      button.frame = CGRect(x: x, y: 14, width: width, height: 32)
      button.keyEquivalent = ""
      content.addSubview(button)
    }
    confirm.hasDestructiveAction = destructive
    panel.defaultButtonCell = nil
  }

  func stopListening() {
    voice = false
    let key = TalkKey.current
    voiceHint?.stringValue =
      key == .off
      ? translated("The microphone is off. Choose an option below.")
      : translated("Hold \(key.sign) to answer, or choose below.")
  }
  /// The key to talk went down while this was already on the screen.
  func startListening() {
    voice = true
    voiceHint?.stringValue = Self.say(choice.phrase)
  }
  private static func say(_ phrase: String) -> String {
    translated("Say “\(phrase)” or click below.")
  }

  @objc private func decline() { choice.choose(false) }
  @objc private func approve() {
    guard panel.isVisible, let shown, .now >= shown.advanced(by: .milliseconds(450)) else { return }
    choice.choose(true)
  }

  func canBeRead(from moment: ContinuousClock.Instant) {
    if readable == nil { readable = moment }
  }
  func cannotBeRead() { readable = nil }
  private func wasReadable(for pause: Duration) -> Bool {
    readable.map { .now >= $0.advanced(by: pause) } ?? false
  }

  /// The question was closed. That is a no.
  func turnDown() { choice.choose(false) }

  @discardableResult
  func submitTyped(_ text: String) -> Bool {
    guard isConversational, shown != nil else { return false }
    guard wasReadable(for: .milliseconds(300)) else { return true }
    if choice.hearConversational(text, typed: true) { return true }
    choice.choose(false)
    return false
  }

  /// When something was last said that the question couldn't have asked for yet.
  private var early: ContinuousClock.Instant?
  /// Words that arrive now. Those from before the question could be read are kept in mind.
  func overhear() { if !takesAnswers { early = .now } }
  /// Words that were an answer to another question.
  func missed() { early = .now }
  /// A long pause can follow "Don’t", so that counts from when it was clear nothing more came. A plain
  /// yes was only too early, and may soon be said again.
  private func remember(_ transcript: String, ended: ContinuousClock.Instant) {
    var answer = choice
    if isConversational { answer.hearConversational(transcript) } else { answer.hear(transcript) }
    early = answer.accepted == true ? ended : .now
  }

  /// Live speech can arrive half a second late. Words from before the question could be read answer
  /// something else.
  var takesAnswers: Bool {
    guard let shown else { return false }
    if isConversational { return wasReadable(for: .milliseconds(700)) }
    return voice && panel.isVisible && .now >= shown.advanced(by: .milliseconds(700))
  }

  /// The whole answer, never a piece of it: "Si no estás seguro" starts like a yes. `began` is when its
  /// first word came. A line that arrives finished started about a second before.
  @discardableResult
  func hear(
    _ transcript: String, began: ContinuousClock.Instant = .now - .seconds(1),
    ended: ContinuousClock.Instant = .now
  ) -> Bool {
    guard takesAnswers else {
      remember(transcript, ended: ended)
      return true
    }
    // "Don’t" came too early to count, and "approve" right behind it is no yes. Only a no is clear then.
    // The same for "yes please" that started while the question before this one was up.
    if shown.map({ began < $0 }) == true || early.map({ began < $0 + .milliseconds(1200) }) == true {
      remember(transcript, ended: ended)
      var no = choice
      if isConversational { no.hearConversational(transcript) } else { no.hear(transcript) }
      if no.accepted == false { choice = no }
      return true
    }
    if isConversational {
      if choice.hearConversational(transcript) { return true }
      choice.choose(false)
      return false
    }
    choice.hear(transcript)
    if choice.site, choice.accepted == nil, !Answers.isUnfinished(transcript) {
      // A replacement name is a new turn. Never open the earlier proposal.
      choice.choose(false)
      return false
    }
    return true
  }

  func askConversational(
    targetApp: NSRunningApplication?, targetWindow: AXUIElement?,
    announce: (String) -> Void, dismiss: () -> Void,
    refocus: (() async -> Bool)? = nil,
    validate: () throws -> Void
  ) async throws {
    guard shown == nil else { throw Stop.changed }
    try validate()
    isConversational = true
    let start = ContinuousClock.now
    shown = start
    announce(conversationalMessage)
    defer {
      isConversational = false
      dismiss()
    }
    while choice.accepted == nil {
      try await Task.sleep(for: .milliseconds(125))
      guard .now < start.advanced(by: .seconds(60)) else { throw Stop.cancelled }
      let front = NSWorkspace.shared.frontmostApplication
      if front == .current {
        if IsSecureEventInputEnabled() { throw Stop.sensitive }
        if let targetApp, targetApp.isTerminated { throw Stop.focus }
      } else if let targetApp, front != targetApp {
        throw Stop.focus
      } else {
        try validate()
      }
    }
    guard choice.accepted == true else { throw Stop.cancelled }
    if NSWorkspace.shared.frontmostApplication == .current, let refocus {
      _ = await refocus()
    }
    try validate()
  }

  func ask(in bounds: CGRect, validate: () throws -> Void) async throws {
    guard shown == nil,
      let screen = NSScreen.screens.first(where: { flip($0.frame).contains(bounds) })
    else { throw Stop.changed }
    let usable = screen.visibleFrame
    let x = min(
      max(bounds.midX - panel.frame.width / 2, usable.minX), usable.maxX - panel.frame.width)
    let y = min(
      max(flip(bounds).midY - panel.frame.height / 2, usable.minY), usable.maxY - panel.frame.height
    )
    try validate()
    panel.setFrameOrigin(.init(x: x, y: y))
    panel.orderFrontRegardless()
    defer { panel.orderOut(nil) }
    let start = ContinuousClock.now
    shown = start
    while choice.accepted == nil {
      try await Task.sleep(for: .milliseconds(125))
      guard panel.isVisible, .now < start.advanced(by: .seconds(30)) else { throw Stop.cancelled }
      try validate()
    }
    guard choice.accepted == true else { throw Stop.cancelled }
    try validate()
  }
}

extension Operator {
  func reviewAction(
    _ offer: ButtonOffer, tree: AXDestinationTree,
    validate: () throws -> Void
  ) async throws {
    try tick("reviewAction")
    pointer.hide()
    let prompt = ActionReview(
      offer: offer, appName: NavigationPolicy.appName(tree.app), voice: voiceReview)
    review = prompt
    defer { review = nil }
    if let announce = onAskMessage {
      try await prompt.askConversational(
        targetApp: tree.app, targetWindow: tree.window,
        announce: announce, dismiss: { self.onAskCleared?() },
        refocus: { await self.refocus(app: tree.app, window: tree.window) },
        validate: validate)
    } else {
      try await prompt.ask(in: tree.bounds, validate: validate)
    }
    try await Task.sleep(for: .milliseconds(110))
    try ActionGuard.inputReady()
  }
}

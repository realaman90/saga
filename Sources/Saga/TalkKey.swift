import AppKit
import Carbon.HIToolbox
import CoreAudio

/// The key that is held down to talk.
enum TalkKey: String, CaseIterable {
  case command, leftCommand, rightCommand, control, option, off

  static let setting = "sagaTalkKey"
  /// Keys another app turned out to listen to as well.
  static let takenSetting = "sagaTalkKeyTaken"

  static func chosen(_ raw: String?) -> TalkKey { raw.flatMap(TalkKey.init) ?? .command }
  static var current: TalkKey { chosen(UserDefaults.standard.string(forKey: setting)) }

  /// What is printed on the key.
  var symbol: String {
    switch self {
    case .command, .leftCommand, .rightCommand: return "⌘"
    case .control: return "⌃"
    case .option: return "⌥"
    case .off: return ""
    }
  }
  /// "⌘", or "right ⌘". It always comes after "hold".
  var sign: String {
    switch self {
    case .leftCommand: return translated("left ⌘")
    case .rightCommand: return translated("right ⌘")
    default: return symbol
    }
  }
  var name: String {
    switch self {
    case .command: return translated("Either ⌘ Command")
    case .leftCommand: return translated("Left ⌘ Command")
    case .rightCommand: return translated("Right ⌘ Command")
    case .control: return translated("⌃ Control")
    case .option: return translated("⌥ Option")
    case .off: return translated("No key")
    }
  }
  var codes: [CGKeyCode] {
    switch self {
    case .command: return [55, 54]
    case .leftCommand: return [55]
    case .rightCommand: return [54]
    case .control: return [59, 62]
    case .option: return [58, 61]
    case .off: return []
    }
  }
  private var flag: NSEvent.ModifierFlags {
    switch self {
    case .command, .leftCommand, .rightCommand: return .command
    case .control: return .control
    case .option: return .option
    case .off: return []
    }
  }
  private static let all: NSEvent.ModifierFlags = [.command, .option, .control, .shift, .function]

  static func anyDown(_ flags: NSEvent.ModifierFlags) -> Bool { !flags.isDisjoint(with: all) }
  /// This key is down, and no other one with it.
  func isAlone(_ flags: NSEvent.ModifierFlags) -> Bool {
    guard self != .off, flags.intersection(Self.all) == flag else { return false }
    // Which of the two ⌘ keys it is.
    let left = flags.rawValue & 0x08 != 0, right = flags.rawValue & 0x10 != 0
    switch self {
    case .leftCommand: return left && !right
    case .rightCommand: return right && !left
    default: return true
    }
  }

  /// The next key to try when another app listens to this one too.
  func next(taken: Set<TalkKey>) -> TalkKey {
    [.command, .leftCommand, .rightCommand, .control, .option].first {
      // Either ⌘ is no use when one of them is taken.
      !taken.contains($0)
        && !($0 == .command && !taken.isDisjoint(with: [.leftCommand, .rightCommand]))
        && !([.leftCommand, .rightCommand].contains($0) && taken.contains(.command))
    } ?? .off
  }
}

/// Tells holding a key apart from using it for a shortcut, and from tapping it twice.
struct TalkKeyWatch {
  enum Move: Equatable { case begin, end, cancel, twice }

  /// Most shortcuts are over by then, and a slower one takes it back. Any longer, and the first
  /// word would be gone before the microphone is on.
  static let hold: TimeInterval = 0.22
  static let tap: TimeInterval = 0.2
  static let gap: TimeInterval = 0.4

  private(set) var downAt: TimeInterval?
  private(set) var talking = false
  /// The key is being used for something else until everything is let go.
  private var spoiled = false
  private var tapAt: TimeInterval?

  mutating func keys(alone: Bool, any: Bool, at now: TimeInterval) -> Move? {
    if talking {
      if alone { return nil }
      talking = false
      spoiled = any
      return any ? .cancel : .end
    }
    if alone {
      if !spoiled, downAt == nil { downAt = now }
      return nil
    }
    if any {
      spoiled = true
      downAt = nil
      tapAt = nil
      return nil
    }
    defer {
      downAt = nil
      spoiled = false
    }
    guard let down = downAt, now - down <= Self.tap else {
      tapAt = nil
      return nil
    }
    if let last = tapAt, down - last <= Self.gap {
      tapAt = nil
      return .twice
    }
    tapAt = now
    return nil
  }

  /// Another key, a click or a scroll: it was a shortcut after all.
  mutating func other() -> Move? {
    tapAt = nil
    if talking {
      talking = false
      spoiled = true
      return .cancel
    }
    if downAt != nil {
      downAt = nil
      spoiled = true
    }
    return nil
  }

  mutating func tick(at now: TimeInterval) -> Move? {
    guard !talking, let down = downAt, now - down >= Self.hold else { return nil }
    downAt = nil
    tapAt = nil
    talking = true
    return .begin
  }
}

/// The apps that use the microphone. It says who, and nothing about what they hear.
struct MicUsers {
  /// Another app began to listen at the moment the key went down, so it listens to that key too.
  static func newcomers(before: Set<pid_t>, now: Set<pid_t>, own: pid_t) -> [pid_t] {
    now.subtracting(before).subtracting([own]).sorted()
  }

  static func now() -> Set<pid_t> { Set(CallRoomPrograms.listening()) }

  /// Its name, or nil for the parts of macOS that listen along with every app.
  static func name(_ pid: pid_t) -> String? {
    guard let app = NSRunningApplication(processIdentifier: pid),
      app.bundleIdentifier?.hasPrefix("com.apple.") != true
    else { return nil }
    return app.localizedName
  }
}

/// macOS lets two apps use the same shortcut and tells neither of them. It does say which
/// shortcuts are its own.
enum MacShortcuts {
  static func uses(_ chord: SagaChord, in list: [[String: Any]]? = nil) -> Bool {
    var found: Unmanaged<CFArray>?
    let all: [[String: Any]]
    if let list {
      all = list
    } else {
      guard CopySymbolicHotKeys(&found) == noErr,
        let copied = found?.takeRetainedValue() as? [[String: Any]]
      else { return false }
      all = copied
    }
    return all.contains {
      ($0[kHISymbolicHotKeyEnabled as String] as? Bool) == true
        && ($0[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value == chord.key
        && ($0[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value == chord.modifiers
    }
  }
}

/// Looks at the keys, and says when somebody holds the talk key or taps it twice. It never keeps
/// or passes on what is typed.
@MainActor final class TalkKeyMonitor {
  private var watch = TalkKeyWatch()
  /// Keys in Saga itself, and in other apps.
  private var here: Any?
  private var elsewhere: Any?
  private var timer: Timer?
  private var away = 0
  private var micBefore = Set<pid_t>()
  private var pressedAt: TimeInterval = 0
  private(set) var pressed = false { didSet { if pressed != oldValue { onPress(pressed) } } }

  var key: () -> TalkKey = { TalkKey.current }
  var act: (TalkKeyWatch.Move) -> Void = { _ in }
  var onPress: (Bool) -> Void = { _ in }
  /// Another app listens to the same key. Its name, and the key that was down.
  var onSharedKey: (String, TalkKey, CGKeyCode) -> Void = { _, _, _ in }
  private var holds = 0
  /// Apps that opened the microphone at the same moment once. That can be chance.
  private var suspects = Set<String>()
  /// Saga presses keys itself while it works. Those don't count as somebody's shortcut.
  var acting: () -> Bool = { false }

  /// Call it again when macOS allows Accessibility. Other apps come in then.
  func start() {
    let kinds: NSEvent.EventTypeMask = [
      .flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
    ]
    let look: (NSEvent) -> Void = { [weak self] event in
      if DraftStroke.isOwn(event.cgEvent) || ComputerEvent.isOwn(event.cgEvent, keep: true) { return }
      // The rest of a flick keeps coming long after the fingers have left.
      if event.type == .scrollWheel, !event.momentumPhase.isEmpty { return }
      let flags = event.type == .flagsChanged ? event.modifierFlags : nil
      let at = event.timestamp
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.see(flags, at: at) } }
    }
    if here == nil {
      here = NSEvent.addLocalMonitorForEvents(matching: kinds) { look($0); return $0 }
    }
    if elsewhere == nil, AXIsProcessTrusted() {
      elsewhere = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: look)
    }
  }

  func stop() {
    [here, elsewhere].compactMap { $0 }.forEach(NSEvent.removeMonitor)
    (here, elsewhere) = (nil, nil)
    rest()
  }

  /// Flags for a change of ⌘, ⌥, ⌃ or ⇧. Nil for every other key, a click or a scroll.
  func see(_ flags: NSEvent.ModifierFlags?, at now: TimeInterval) {
    let key = key()
    guard key != .off else { return rest() }
    guard let flags else {
      if let move = watch.other() { act(move) }
      return
    }
    let alone = key.isAlone(flags)
    if alone, watch.downAt == nil, !watch.talking {
      micBefore = MicUsers.now()
      pressedAt = now
    }
    let move = watch.keys(alone: alone, any: TalkKey.anyDown(flags), at: now)
    pressed = alone
    if let move { act(move) }
    guard watch.downAt != nil || watch.talking else {
      timer?.invalidate()
      timer = nil
      return
    }
    guard timer == nil else { return }
    away = 0
    let clock = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick(at: ProcessInfo.processInfo.systemUptime) }
    }
    timer = clock
    RunLoop.main.add(clock, forMode: .common)
  }

  private func tick(at now: TimeInterval) {
    // macOS keeps some shortcuts to itself, and hides typing in a password field. The time of the
    // last key press still says that there was one.
    let sinceKey = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
    if !acting(), sinceKey < now - pressedAt - 0.02 {
      if let move = watch.other() { act(move) }
      return
    }
    // The moment it was let go can get lost.
    let down = key().codes.contains { CGEventSource.keyState(.hidSystemState, key: $0) }
    away = down ? 0 : away + 1
    if away >= 3 {
      let move = watch.keys(alone: false, any: false, at: now)
      rest()
      if let move { act(move) }
      return
    }
    if let move = watch.tick(at: now) {
      act(move)
      guard move == .begin else { return }
      let code = key().codes.first { CGEventSource.keyState(.hidSystemState, key: $0) } ?? 0
      lookAround(before: micBefore, code: code)
    }
  }

  /// Does somebody else open the microphone when this key goes down, and close it when it comes up?
  /// Then it is their key too. Once at the same moment and staying on is chance, twice isn't.
  private func lookAround(before: Set<pid_t>, code: CGKeyCode) {
    holds += 1
    let mine = holds
    let key = key()
    let own = ProcessInfo.processInfo.processIdentifier
    let began = ProcessInfo.processInfo.systemUptime
    Task { [weak self] in
      var other: (pid: pid_t, name: String)?
      while let self, self.watch.talking, self.holds == mine {
        if other == nil, ProcessInfo.processInfo.systemUptime - began < 1.2 {
          other = MicUsers.newcomers(before: before, now: MicUsers.now(), own: own).lazy
            .compactMap { pid in MicUsers.name(pid).map { (pid, $0) } }.first
        }
        try? await Task.sleep(for: .milliseconds(100))
      }
      guard let other else { return }
      var shared = self?.suspects.insert(other.name).inserted == false
      for _ in 0..<20 where !shared {
        try? await Task.sleep(for: .milliseconds(100))
        shared = !MicUsers.now().contains(other.pid)
      }
      if shared { self?.onSharedKey(other.name, key, code) }
    }
  }

  private func rest() {
    timer?.invalidate()
    timer = nil
    away = 0
    pressed = false
  }
}

/// What is said while the key is down. It is one request, however many pauses it has.
struct HeldTalk {
  private var places = [OwnWords?]()
  /// Sentences that are still being checked: during a call it can be somebody else.
  var open = Set<Int>()
  var letGo = false
  /// A part of it was never written down. Without it, the rest could mean something else.
  var lost = false
  /// A short sound without words. For a request that is a cough, for an answer it can be a “no”.
  var unclear = false
  /// The question that was on the screen when the key went down. Only that one can be answered.
  weak var question: ActionReview?
  let began = ProcessInfo.processInfo.systemUptime
  /// Listening was muted before, and is again afterwards.
  let wasMuted: Bool

  init(question: ActionReview? = nil, wasMuted: Bool) {
    self.question = question
    self.wasMuted = wasMuted
  }
  var words: [OwnWords] { places.compactMap { $0 } }
  mutating func reserve() -> Int {
    places.append(nil)
    open.insert(places.count - 1)
    return places.count - 1
  }
  mutating func fill(_ place: Int?, with words: OwnWords) {
    if let place, places.indices.contains(place) { places[place] = words } else { places.append(words) }
  }
}

extension Writer {
  func bindTalkKey() {
    talkKey.act = { [weak self] move in
      guard let self else { return }
      switch move {
      case .begin: self.startHeld()
      case .end: self.letGoHeld()
      case .cancel: self.dropHeld()
      case .twice:
        // Where keys are typed it starts nothing. What is already listening can always be stopped.
        guard self.voice != nil || self.native != nil || !self.access.hasKeyboard else { return }
        self.toggleListening()
      }
    }
    talkKey.onPress = { [weak self] in self?.access.talkKeyDown = $0 }
    talkKey.acting = { [weak self] in self?.lastOperator?.acting == true && self?.run != nil }
    talkKey.onSharedKey = { [weak self] in self?.leaveKey(to: $0, key: $1, code: $2) }
  }

  /// "⌘", or nil when no key is chosen or listening is switched off.
  var talkSign: String? {
    let key = TalkKey.current
    return key == .off || UserDefaults.standard.bool(forKey: "disableSagaVoice") ? nil : key.sign
  }

  private func startHeld() {
    // In Settings the key only shows that it works.
    if held?.letGo == true { return whisper(translated("One moment, I’m still writing that down.")) }
    guard voice == nil, native == nil, held == nil, !access.hasKeyboard,
      !UserDefaults.standard.bool(forKey: "disableSagaVoice"), Preferences.shared.configured,
      !Sharing.secureTyping
    else { return }
    dismissMorePopover()
    dismissLiveLauncher()
    comeOver()
    held = HeldTalk(question: lastOperator?.review, wasMuted: muted)
    muted = false
    spokenShare = Preferences.shared.askSees
    // Something heavy can lie on the key.
    heldTask = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .seconds(Writer.quietLimit)) } catch { return }
      self?.letGoHeld()
    }
    let microphone = Dictation(held: true)
    voice = microphone
    if run == nil { caption.stringValue = translated("One moment…") }
    win.orderFrontRegardless()
    showBar()
    listen(with: microphone) { [weak self] in
      guard let self else { return }
      // A question on the screen can be answered this way too.
      if self.run != nil {
        self.lastOperator?.voiceReview = true
        self.lastOperator?.review?.startListening()
      } else {
        // Only now does it hear anything.
        self.caption.stringValue = translated("Listening")
      }
      self.showBar()
    }
  }

  func letGoHeld() {
    guard let microphone = voice, held?.letGo == false else { return }
    // Too short to have heard anything.
    guard microphone.started else { return dropHeld() }
    held?.letGo = true
    if run == nil { caption.stringValue = translated("Thinking…") }
    showBar()
    heldTask?.cancel()
    heldTask = Task { @MainActor [weak self] in
      await microphone.end()
      let until = ProcessInfo.processInfo.systemUptime + 40
      while let self, self.voice === microphone, self.held != nil,
        !(microphone.ended && self.held?.open.isEmpty == true),
        ProcessInfo.processInfo.systemUptime < until
      {
        do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
      }
      guard let self, self.voice === microphone, self.held != nil else { return }
      if !microphone.ended || self.held?.open.isEmpty == false { self.held?.lost = true }
      self.deliverHeld()
    }
  }

  /// All of it at once, as if it had been typed.
  func deliverHeld() {
    guard let said = held else { return }
    held = nil
    let words = OwnWords.joined(said.words)
    let answering = run != nil && lastOperator?.review != nil
    let lost = said.lost || said.unclear && answering
    if lost || words.text.utf16.count > SpeechCoalescer.maxBufferedUTF16 {
      closeHeld(said)
      whisper(
        lost
          ? translated("I missed part of that. Say it again?")
          : translated("That was too long for me. Try it in shorter pieces."))
      return
    }
    if said.words.isEmpty {
      closeHeld(said)
      let long = ProcessInfo.processInfo.systemUptime - said.began > 1.2
      if long, aside == nil { whisper(translated("I didn’t hear anything.")) }
      return
    }
    if !handledAsCall(words) {
      if run != nil, let review = lastOperator?.review {
        // A question that came up meanwhile was not what they were answering.
        if review !== said.question || !review.hear(words.text) {
          lastOperator?.newerSpeech = true
          followupSpeech.append(words.text, revision: Preferences.shared.revision)
        }
      } else {
        let text = SpeechCoalescer.joined(said.words.map(\.text))
        triggerContextPrefetch(query: text)
        dispatchVoiceUtterance(text)
      }
    }
    closeHeld(said)
  }

  /// It was a shortcut after all. Nothing that was heard is used.
  func dropHeld() {
    // After letting go, only the next press can be a shortcut.
    guard let said = held, !said.letGo else { return }
    held = nil
    closeHeld(said)
  }

  private func closeHeld(_ said: HeldTalk) {
    heldTask?.cancel()
    heldTask = nil
    let microphone = voice
    voice = nil
    microphone?.close()
    lastOperator?.voiceReview = false
    lastOperator?.review?.stopListening()
    heldFollowup = followupSpeech.pending
    muted = said.wasMuted
    if run == nil {
      heard = nil
      caption.stringValue = idleVoiceCaption
    }
    showBar()
  }

  /// Listens without a key until it is asked to stop.
  func toggleListening() {
    guard held == nil else { return }
    if voice != nil, run != nil {
      // The task goes on. Only the listening ends.
      endVoiceLog("asked")
      stopListeningOnly()
      return
    }
    if native != nil || voice != nil {
      // It turns the voice off, not the captions of a call.
      captionsOn ? stopActiveSession() : stopSession()
      return
    }
    guard !UserDefaults.standard.bool(forKey: "disableSagaVoice") else {
      display(translated("Voice is off in Saga Settings."))
      return
    }
    guard Preferences.shared.configured else {
      access.show()
      return
    }
    win.orderFrontRegardless()
    startTalking(sees: Preferences.shared.talkSees ?? false)
  }

  /// Another app listens to the same key. Both would hear every request.
  func leaveKey(to name: String, key: TalkKey, code: CGKeyCode) {
    // They picked another one in the meantime.
    guard key == TalkKey.current else { return }
    let store = UserDefaults.standard
    var taken = Set((store.stringArray(forKey: TalkKey.takenSetting) ?? []).compactMap(TalkKey.init))
    let one: TalkKey = key == .command ? (code == 54 ? .rightCommand : .leftCommand) : key
    // They picked it again although it is shared. Then it is what they want.
    guard taken.insert(one).inserted else { return }
    store.set(taken.map(\.rawValue).sorted(), forKey: TalkKey.takenSetting)
    let next = key.next(taken: taken)
    store.set(next.rawValue, forKey: TalkKey.setting)
    showBar()
    let news: String
    switch next {
    case .off:
      news = translated(
        "\(name) listens to that key too. Pick a free one for me in Settings, under Shortcuts.")
    case .leftCommand:
      news = translated(
        "\(name) listens to that key too, so I moved. Hold left ⌘ to talk to me from now on. Settings, Shortcuts, has the others."
      )
    case .rightCommand:
      news = translated(
        "\(name) listens to that key too, so I moved. Hold right ⌘ to talk to me from now on. Settings, Shortcuts, has the others."
      )
    default:
      news = translated(
        "\(name) listens to that key too, so I moved. Hold \(next.symbol) to talk to me from now on. Settings, Shortcuts, has the others."
      )
    }
    tellAboutCall(news)
  }

  /// A few words in the bar that go away by themselves.
  func whisper(_ text: String) {
    aside = text
    asideTask?.cancel()
    asideTask = Task { @MainActor [weak self] in
      do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
      self?.aside = nil
      self?.showBar()
    }
    showBar()
  }
}

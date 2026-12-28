import AVFoundation
import AppKit
import Combine
import Foundation
import os

private let appLog = Logger(subsystem: "com.realaman90.saga", category: "app")

final class Panel: NSPanel {
  override var canBecomeKey: Bool { true }
  override func becomeKey() {
    super.becomeKey()
    OwnKeyboard.openedAt = ProcessInfo.processInfo.systemUptime
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
      let editor = firstResponder as? NSTextView
    {
      switch event.charactersIgnoringModifiers {
      case "v": editor.pasteAsPlainText(nil)
      case "c": editor.copy(nil)
      case "x": editor.cut(nil)
      case "a": editor.selectAll(nil)
      case "z": editor.undoManager?.undo()
      default: return super.performKeyEquivalent(with: event)
      }
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  /// Esc stops what Saga is doing. Closing this window would quit Saga.
  override func cancelOperation(_ sender: Any?) { (delegate as? Writer)?.stopTaskFromBar() }
}
@MainActor final class Writer: NSObject, NSWindowDelegate, NSApplicationDelegate {
  private(set) var win = Panel(
    contentRect: .init(x: 0, y: 0, width: 296, height: 56),
    styleMask: [.borderless, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
  var replies = [ReplyPanel]()
  let dismissal = ReplyDismissal()
  var replyTime = ReplyTime()
  /// The black shape of the docked notch, where answers unroll from. Nil away from a notch.
  var barShape: CGRect?
  var hovering = false
  let caption = NSTextField(labelWithString: "")
  /// The line beside the face, and the last thing Saga heard.
  let words = NSTextField(wrappingLabelWithString: "")
  var heard: String?
  var heardAt: TimeInterval = 0
  /// Where the bar is, or is on its way to.
  var barPlace: CGRect?
  var talk = TalkWatch()
  var talkShown = false
  var wasHearing = false
  let mic = NSButton(), moreButton = NSButton(), closeButton = NSButton(), stop = NSButton()
  let command = CommandField(), spinner = NSProgressIndicator()
  var compact = false, muted = false
  let talkKey = TalkKeyMonitor()
  /// What is being said while the talk key is down.
  var held: HeldTalk?
  var heldTask: Task<Void, Never>?
  /// Something said that way still waits for the task before it.
  var heldFollowup = false
  /// Whether the last thing said that way may use the screen.
  var spokenShare: Bool?
  /// A few words in the bar that go away by themselves.
  var aside: String?
  var asideTask: Task<Void, Never>?
  /// When listening began, and when it was last of any use.
  var voiceSince: TimeInterval = 0, voiceUsed: TimeInterval = 0
  var collapse: Timer?, meterTimer: Timer?
  var contextAt: TimeInterval = 0
  var conversation = Conversation()
  var followupSpeech = SpokenFollowup()
  var speechCoalescer = SpeechCoalescer()
  var speechFlushTask: Task<Void, Never>?
  /// Captions for a call. `calls` makes it, `callsMade` only looks.
  var callsMade: CallCaptions?
  var callConsent: AnyCancellable?
  let callCard = CallCard()
  let wasThatYou = WasThatYou()
  let spokenPlace = SpokenPlace()
  /// Some of the words that are waiting were said in a private window.
  var spokePrivately = false
  var callStarting: Task<Void, Never>?, callTelling: Task<Void, Never>?
  var callNews = [String]()
  /// Told once per call why the microphone seems deaf.
  var callHushed = false
  var activeRequest: String? {
    didSet { heard = activeRequest }
  }
  /// The settings it was asked with, and whether a Live voice service heard it.
  var activeRevision = 0, activeLive = false
  var expireConversation: Task<Void, Never>?
  let glass = GlassNotch.makeGlassSurface(cornerRadius: 18)
  let notchMotion = RiveNotchAdapter()
  let earLogoView = NSImageView()
  let earStatusDot = NSView()
  var contentBandRect: CGRect = .zero
  var contentRowCenterY: CGFloat { contentBandRect.midY }
  var dockedToHardwareNotch = false
  var isNotchTucked = false
  var forceNotchExpanded = false
  var hoverCollapseTimer: Timer?
  var showingConfirmEarIcon = false
  var testGeometryOverride: NotchGeometry?
  var morePopover: NotchMorePopover?
  let overlayController = OverlayController()
  let eyeFlight = EyeFlight()
  let moments = DoodleMoments()
  var overlaysEnabled = true { didSet { overlayController.enabled = overlaysEnabled } }
  let contextObserver = ContextObserver()
  private var preferenceSubscriptions = Set<AnyCancellable>()
  var confirmingMotion = false
  private var confirmMotionTask: Task<Void, Never>?
  let barDrag = BarDrag()
  let shortcuts = SagaShortcuts()
  var barPosition = BarPosition()
  var followTask: Task<Void, Never>?
  var homeTask: Task<Void, Never>?
  /// The bar has its place. Without that, as in tests, it never moves by itself.
  var positioned = false
  /// When they last typed something in another app.
  var typedAt: TimeInterval?
  var native: NativeSession?
  var liveLauncher: LiveLauncherPanel?
  var voice: Dictation?, limit: Timer?, startup: Timer?
  var universalLive = false
  var universalShare = false
  var run: Task<Void, Never>? {
    // Whoever waited for it gets the time to answer.
    didSet { if run == nil, oldValue != nil { voiceUsed = ProcessInfo.processInfo.systemUptime } }
  }
  var idleVoiceCaption: String {
    if let native { return native.caption }
    guard voice != nil else { return callLabel ?? "Saga" }
    if universalLive {
      return translated(universalShare ? "Live · Screen ON" : "Live · Mic only")
    }
    return callLabel ?? translated("Listening")
  }
  private(set) var activeSession: UUID?
  var sessionActive: Bool { native != nil || voice != nil || muted || run != nil }
  func syncSession() {
    guard sessionActive != (activeSession != nil) else { return }
    activeSession = sessionActive ? UUID() : nil
    access.refresh()
  }
  var sequence = 0
  var runStarted: TimeInterval = 0
  let annotation = Annotation()
  var presentation: Task<Void, Never>?
  var replyScene = 0
  var avoidTarget: CGRect?
  var backdrop: String { replies.last?.backing.rawValue ?? "hidden" }
  var fade: Timer?
  let access = Setup()
  var lastStatus = "idle"
  var lastOperator: Operator?
  var monitor: Any?
  let hid = HIDMonitor()
  private var keyWait: Timer?
  var contextWindow: NavigationWindow?
  let windowBookmark = WindowBookmark()
  func symbol(_ b: NSButton, _ name: String, _ label: String, _ size: CGFloat = 18) {
    b.image = NSImage(systemSymbolName: name, accessibilityDescription: label)?
      .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    b.toolTip = label
    b.setAccessibilityLabel(label)
  }
  func applicationDidFinishLaunching(_ note: Notification) {
    signal(SIGPIPE, SIG_IGN)
    win.delegate = self
    configureBar()
    reset()
    installPositioning()
    shortcuts.bind(self)
    bindTalkKey()
    bindPreferences()
    applyInvisibleOnShare(Preferences.shared.invisibleOnShare)
    syncContextObserver()
    win.orderFrontRegardless()
    access.attach(self)
    bindEvents()
    AXTreeCache.shared.startWorkspaceObservation()
    ReaderPreparation.shared.start()
    let memory = Preferences.shared.memory
    let remembers = Preferences.shared.memoryEnabled
    Task(priority: .utility) {
      if remembers { try? await memory.flush() }
      // Old lines go after their time, also when memory is off and nothing else opens it.
      while !Task.isCancelled {
        try? await memory.expire()
        try? await Task.sleep(for: .seconds(86_400))
      }
    }
    access.startSetup(quietly: StartsWithMac.openedSaga)
    Task(priority: .utility) {
      try? await Task.sleep(for: .seconds(2))
      InstantWords.shared.warm()
    }
    NewVersion.shared.start { [weak self] in
      // Not while the Mac starts, and not when Saga was put away. It says so when somebody turns to it.
      if let self, !self.access.waits, self.win.isVisible { self.mentionNewVersion() }
    }
  }

  /// A setting is announced just before it changes, so only the value handed over is the new one.
  /// Reading it again gives the old one: notes that were turned off would have stayed on.
  func bindPreferences(_ prefs: Preferences = .shared, observeSystem: Bool = true) {
    prefs.$invisibleOnShare
      .removeDuplicates()
      .sink { [weak self] hidden in
        self?.applyInvisibleOnShare(hidden)
      }
      .store(in: &preferenceSubscriptions)
    prefs.$seesScreen
      .removeDuplicates()
      .sink { [weak self] sees in
        // Turned off anywhere, it is off for what is being said now too.
        guard let self, !sees else { return }
        if self.spokenShare == true { self.spokenShare = false }
        guard self.universalShare else { return }
        self.universalShare = false
        if self.run == nil { self.caption.stringValue = self.idleVoiceCaption }
        self.showBar()
      }
      .store(in: &preferenceSubscriptions)
    prefs.$passiveContextOptIn
      .removeDuplicates()
      .sink { [weak self] on in
        self?.syncContextObserver(prefs, optIn: on, observeSystem: observeSystem)
      }
      .store(in: &preferenceSubscriptions)
    prefs.$excludedBundleIDs
      .removeDuplicates()
      .sink { [weak self] skipped in
        VisionCache.shared.clear()
        AXTreeCache.shared.invalidateAll()
        self?.syncContextObserver(prefs, excluded: skipped, observeSystem: observeSystem)
      }
      .store(in: &preferenceSubscriptions)
  }

  func syncContextObserver(
    _ prefs: Preferences = .shared, optIn: Bool? = nil, excluded: [String]? = nil,
    observeSystem: Bool = true
  ) {
    contextObserver.configure(
      optIn: optIn ?? prefs.passiveContextOptIn,
      excludedBundleIDs: excluded ?? prefs.excludedBundleIDs,
      observeSystem: observeSystem
    )
  }

  func triggerContextPrefetch(query: String, app: NSRunningApplication? = nil) {
    let prefs = Preferences.shared
    guard prefs.passiveContextOptIn else { return }
    let targetApp = app ?? NSWorkspace.shared.frontmostApplication
    let bundle = targetApp != .current ? targetApp?.bundleIdentifier : nil
    contextObserver.prefetch.triggerSpeculativePrefetch(
      query: query,
      activeAppBundle: bundle,
      activeWindowTitle: nil,
      excludedBundleIDs: prefs.excludedBundleIDs
    )
  }

  func applyInvisibleOnShare(_ hidden: Bool) {
    notchMotion.invisibleOnShare = hidden
    GlassNotch.setInvisibleOnShare(hidden, on: win)
    if !hidden && win.sharingType != .readOnly {
      recreateMainWindowForSharing()
    }
    dismissal.setInvisibleOnShare(hidden)
    for reply in replies {
      reply.setInvisibleOnShare(hidden)
    }
    // An answer hangs behind the notch, never in front of its eyes.
    if win.isVisible && replies.last?.hung == true { win.orderFrontRegardless() }
    overlayController.setInvisibleOnShare(hidden)
    moments.overlays.setInvisibleOnShare(hidden)
    eyeFlight.setInvisibleOnShare(hidden)
    hideCalls(hidden)
    liveLauncher?.setInvisibleOnShare(hidden)
    morePopover?.setInvisibleOnShare(hidden)
  }

  // macOS 27.2.1 latches NSWindow.sharingType = .none on an existing window
  // instance. Recreating the Panel preserves contentView, frame, and visibility
  // when the user switches Hide from screen share back off.
  private func recreateMainWindowForSharing() {
    let old = win
    let wasVisible = old.isVisible
    let content = old.contentView
    let frame = old.frame
    let level = old.level
    let behavior = old.collectionBehavior
    let alpha = old.alphaValue
    let title = old.title
    let becomesKey = old.becomesKeyOnlyIfNeeded
    old.delegate = nil
    old.contentView = nil
    old.orderOut(nil)

    let fresh = Panel(
      contentRect: frame,
      styleMask: [.borderless, .closable, .nonactivatingPanel],
      backing: .buffered,
      defer: false)
    fresh.delegate = self
    fresh.backgroundColor = .clear
    fresh.isOpaque = false
    fresh.hasShadow = false
    fresh.level = level
    fresh.hidesOnDeactivate = false
    fresh.isReleasedWhenClosed = false
    fresh.collectionBehavior = behavior
    fresh.title = title
    fresh.isMovableByWindowBackground = false
    fresh.becomesKeyOnlyIfNeeded = becomesKey
    fresh.alphaValue = alpha
    fresh.sharingType = .readOnly
    fresh.contentView = content
    win = fresh
    if wasVisible { fresh.orderFrontRegardless() }
  }

  func triggerConfirmMotion() {
    triggerConfirmBling()
  }

  func triggerConfirmBling() {
    confirmMotionTask?.cancel()
    confirmingMotion = true
    showBar()
    confirmMotionTask = Task { @MainActor [weak self] in
      let happy = self?.notchMotion.face == nil ? 850 : 1250
      do { try await Task.sleep(for: .milliseconds(happy)) } catch { return }
      guard !Task.isCancelled, let self else { return }
      self.confirmingMotion = false
      self.showBar()
    }
  }
  func configureBar() {
    win.backgroundColor = .clear
    win.isOpaque = false
    win.hasShadow = false
    win.level = .floating
    win.hidesOnDeactivate = false
    win.isReleasedWhenClosed = false
    win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    win.title = "Saga"
    win.isMovableByWindowBackground = false
    GlassNotch.setInvisibleOnShare(Preferences.shared.invisibleOnShare, on: win)
    let host = win.contentView!
    GlassNotch.applyGlassStyle(
      to: glass, cornerRadius: 18, topCornersFlush: false, screenOn: false, focused: false)
    host.addSubview(glass)
    notchMotion.mode = .idle
    notchMotion.audioLevel = 0
    notchMotion.screenOn = false
    notchMotion.invisibleOnShare = Preferences.shared.invisibleOnShare
    glass.addSubview(notchMotion)
    earLogoView.wantsLayer = true
    earLogoView.layer?.cornerRadius = 4.5
    earLogoView.layer?.masksToBounds = true
    earLogoView.imageScaling = .scaleProportionallyUpOrDown
    earLogoView.image = SagaArtwork.icon
    earLogoView.isHidden = true
    earLogoView.setAccessibilityLabel("Saga")
    host.addSubview(earLogoView)
    earStatusDot.wantsLayer = true
    earStatusDot.layer?.cornerRadius = 3
    earStatusDot.isHidden = true
    host.addSubview(earStatusDot)
    caption.alignment = .center
    caption.textColor = .white
    caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    host.addSubview(caption)
    for b in [closeButton, mic, moreButton] {
      b.isBordered = false
      b.title = ""
      b.imagePosition = .imageOnly
      b.contentTintColor = .white
      b.appearance = NSAppearance(named: .darkAqua)
      b.target = self
      b.focusRingType = .none
      host.addSubview(b)
    }
    closeButton.wantsLayer = true
    closeButton.layer?.cornerRadius = 9.5
    closeButton.layer?.backgroundColor =
      NSColor(calibratedRed: 0.18, green: 0.22, blue: 0.31, alpha: 0.93).cgColor
    closeButton.layer?.borderWidth = 0.8
    closeButton.layer?.borderColor = NSColor.white.withAlphaComponent(0.25).cgColor
    symbol(closeButton, "xmark", translated("Hide Saga"), 9)
    closeButton.action = #selector(putAway)
    mic.wantsLayer = true
    mic.layer?.cornerRadius = 14
    mic.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.11).cgColor
    mic.layer?.borderWidth = 0.7
    mic.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
    mic.action = #selector(speak)
    symbol(moreButton, "ellipsis", translated("More options"), 13)
    moreButton.contentTintColor = NSColor.white.withAlphaComponent(0.72)
    moreButton.action = #selector(toggleMorePopover)
    installBar(host)
  }
  @objc func motionSettingChanged() {
    notchMotion.motionSettingChanged()
    countDown()
    showBar()
  }

  /// Where Saga itself is on the screen: the bar with room to open, the answers, and a character that
  /// came by itself.
  var ownPlaces: [CGRect] {
    let bar = barPlace ?? win.frame
    let open = CGRect(
      x: bar.midX - max(bar.width, 340) / 2, y: bar.maxY - max(bar.height, 64),
      width: max(bar.width, 340), height: max(bar.height, 64))
    let answers = replies.last.map { $0.pane.isVisible ? [$0.restingFrame] : [] } ?? []
    return ([open] + answers).map(flip) + moments.overlays.characters.values
  }

  /// Clicks, keys and scrolling in other apps. Keys follow as soon as macOS allows Accessibility.
  private func watchOtherApps() {
    keyWait?.invalidate()
    keyWait = nil
    monitor.map(NSEvent.removeMonitor)
    monitor = NSEvent.addGlobalMonitorForEvents(
      matching: MacAccess.heard([
        .keyDown, .leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel,
      ])
    ) { [weak self] event in
      if DraftStroke.isOwn(event.cgEvent) || ComputerEvent.isOwn(event.cgEvent) { return }
      let timestamp = event.timestamp
      let released = event.type == .leftMouseUp
      let momentumScroll = event.type == .scrollWheel && event.momentumPhase != []
      let switching =
        event.type == .keyDown && event.modifierFlags.contains(.command)
        && event.keyCode == 48  // Command-Tab
      let escape = event.type == .keyDown && event.keyCode == 53
      let shortcut =
        event.type == .keyDown && !event.modifierFlags.intersection([.command, .control]).isEmpty
      DispatchQueue.main.async {
        if event.type == .keyDown && !shortcut { self?.typedAt = timestamp }
        if released || shortcut { self?.scheduleFollow() }
        if released || momentumScroll { return }
        // AppKit can deliver a queued input event after a new command begins.
        // Only subsequent input should interrupt the running task — keep the
        // live voice connection and conversation context intact.
        if self?.run != nil {
          let age = ProcessInfo.processInfo.systemUptime - (self?.runStarted ?? 0)
          guard age > 0.25, timestamp <= 0 || timestamp > (self?.runStarted ?? 0),
            escape || self?.lastOperator?.acting == true
          else { return }
          appLog.notice("task cancelled by global-monitor: type=\(event.type.rawValue, privacy: .public)")
          self?.cancelTask()
          self?.native?.cancelActiveTurn()
          self?.caption.stringValue = self?.idleVoiceCaption ?? "Saga"
          self?.showBar()
        } else {
          self?.lastOperator?.pointer.hide()
          self?.annotation.hide()
          if switching { self?.protectReplies() } else { self?.dismissReplies() }
        }
      }
    }
    talkKey.start()
    hid.start()
    guard !AXIsProcessTrusted() else { return }
    let wait = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { if AXIsProcessTrusted() { self?.watchOtherApps() } }
    }
    keyWait = wait
    RunLoop.main.add(wait, forMode: .common)
  }

  func bindEvents() {
    overlayController.onChange = { [weak self] in self?.showBar() }
    eyeFlight.face = { [weak self] in self?.notchMotion.face }
    overlayController.flight = eyeFlight
    bindMoments()
    overlayController.inTheWay = { [weak self] in .init(cards: self?.ownPlaces ?? []) }
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(motionSettingChanged),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    overlayController.sharesScreen = { [weak self] in
      guard let self else { return false }
      // The same rule the Share screen switch in the menu shows.
      return self.native?.video == true
        || (self.universalLive && self.voice != nil
          ? self.universalShare && Preferences.shared.imageSupport != .text
          : Preferences.shared.taskSharing)
    }
    hid.onSignal = { [weak self] signal in
      guard let self else { return }
      switch signal {
      case .none: break
      case .doubleEscape:
        if self.sessionActive || self.captionsOn {
          self.endVoiceLog("double-escape")
          self.stopSession()
        }
      case .mouseTakeover:
        guard self.run != nil else { return }
        if self.lastOperator?.review?.isConversational == true { return }
        let age = ProcessInfo.processInfo.systemUptime - self.runStarted
        guard age > 0.35, self.lastOperator?.acting == true else { return }
        appLog.notice("task cancelled by hid-mouse")
        self.cancelTask()
        self.native?.cancelActiveTurn()
        self.caption.stringValue = self.idleVoiceCaption
        self.showBar()
      case .takeover, .escape:
        guard self.run != nil, signal == .escape || self.lastOperator?.acting == true
        else { return }
        if self.isAnswering(at: NSEvent.mouseLocation) { return }
        let age = ProcessInfo.processInfo.systemUptime - self.runStarted
        guard age > 0.25 else { return }
        appLog.notice("task cancelled by hid-input")
        self.stopTask()
      }
    }
    watchOtherApps()
    let menu = NSMenu()
    let item = NSMenuItem()
    menu.addItem(item)
    let submenu = NSMenu()
    let setup = submenu.addItem(
      withTitle: translated("Saga Settings…"), action: #selector(showSetup), keyEquivalent: ",")
    setup.target = self
    let focusItem = submenu.addItem(
      withTitle: translated("Focus Saga"), action: #selector(expandNotchForInput), keyEquivalent: "k")
    focusItem.keyEquivalentModifierMask = [.command, .shift]
    focusItem.target = self
    submenu.addItem(
      withTitle: translated("Quit Saga"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    item.submenu = submenu
    let editItem = NSMenuItem()
    menu.addItem(editItem)
    let edit = NSMenu(title: translated("Edit"))
    edit.addItem(withTitle: translated("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: translated("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: translated("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(
      withTitle: translated("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    NSApp.mainMenu = menu
    let controls = NSMenu(title: "Saga")
    let dock = controls.addItem(
      withTitle: translated("Dock to Notch"), action: #selector(dockToNotch), keyEquivalent: "")
    dock.target = self
    let settings = controls.addItem(
      withTitle: translated("Saga Settings…"), action: #selector(showSetup), keyEquivalent: "")
    settings.target = self
    let end = controls.addItem(
      withTitle: translated("Stop Saga"), action: #selector(stopSession), keyEquivalent: "")
    end.target = self
    controls.addItem(.separator())
    controls.addItem(
      withTitle: translated("Quit Saga"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    barDrag.menu = controls
    barDrag.toolTip = translated("Drag to move. Right-click for Saga Settings.")
  }
  func applicationWillTerminate(_ note: Notification) {
    keyWait?.invalidate()
    hid.stop()
    AXTreeCache.shared.stopObserving()
    contextObserver.stopObserving()
    overlayController.clear()
    moments.leave()
    dismissMorePopover()
    stopCalls()
    reset()
    shortcuts.close()
    talkKey.stop()
    access.refresh(closing: true)
  }
  func windowWillClose(_ n: Notification) {
    stopCalls()
    reset()
    hideReply()
    NSApp.terminate(nil)
  }
  /// Only the task. A conversation goes on listening.
  func stopTask() {
    cancelTask()
    native?.cancelActiveTurn()
    caption.stringValue = idleVoiceCaption
    showBar()
  }
  func cancelTask() {
    followupSpeech = SpokenFollowup()
    if run != nil { rememberStopped() }
    activeRequest = nil
    guard run != nil else { return }
    sequence += 1
    lastStatus = "stopped"
    run?.cancel()
    // Its question goes too. Nothing is left to say yes to.
    if let review = lastOperator?.review, review.isWaiting {
      review.turnDown()
      hideReply()
    }
    lastOperator?.pointer.hide()
    run = nil
    comeBack()
  }
  // Stop active voice/live/task work while preserving recent conversation
  // context so follow-up commands ("now draw an architecture diagram") still
  // remember what app or site was just opened.
  func stopActiveSession() {
    dismissLiveLauncher()
    dismissMorePopover()
    confirmMotionTask?.cancel()
    confirmMotionTask = nil
    confirmingMotion = false
    hoverCollapseTimer?.invalidate()
    hoverCollapseTimer = nil
    forceNotchExpanded = false
    speechFlushTask?.cancel()
    speechFlushTask = nil
    speechCoalescer.reset()
    presentation?.cancel()
    startup?.invalidate()
    limit?.invalidate()
    limit = nil
    collapse?.invalidate()
    sequence += 1
    lastOperator?.pointer.hide()
    cancelTask()
    annotation.hide()
    let call = native
    native = nil
    call?.close()
    let last = voice
    voice = nil
    last?.close()
    held = nil
    heldTask?.cancel()
    heldTask = nil
    heldFollowup = false
    universalLive = false
    universalShare = false
    spokePrivately = false
    muted = false
    compact = false
    heard = nil
    // Captions carry on when only the microphone's time is up, and so does the Claude they use.
    if !captionsOn { ClaudeChild.endAll() }
    caption.stringValue = callLabel ?? "Saga"
    showBar()
  }
  func reset() {
    // A Live session may still add its last words while it closes.
    stopActiveSession()
    conversation.clear()
    expireConversation?.cancel()
    contextWindow = nil
  }
  func error(_ s: String) {
    endVoiceLog("failed")
    stopActiveSession()
    display(s)
  }

  /// Why listening ended, never what was said.
  func endVoiceLog(_ why: StaticString) {
    guard voice != nil || native != nil else { return }
    let long = Int(ProcessInfo.processInfo.systemUptime - voiceSince)
    appLog.notice("listening ended: \(why, privacy: .public) after=\(long, privacy: .public)s task=\(self.run != nil, privacy: .public)")
  }

  /// The microphone gave up. A task that is running doesn't need it.
  func loseMicrophone(_ reason: String) {
    guard run != nil else {
      error(reason)
      return
    }
    endVoiceLog("failed")
    stopListeningOnly()
    tellAboutCall(reason)
  }
  @objc func speak() {
    dismissMorePopover()
    guard !UserDefaults.standard.bool(forKey: "disableSagaVoice") else {
      display(translated("Voice is off in Saga Settings."))
      return
    }
    guard Preferences.shared.configured else {
      access.show()
      return
    }
    if voice?.started == true {
      mute()
      return
    }
    guard voice == nil, native == nil, run == nil || muted else { return }
    if Preferences.shared.mode == .native {
      if muted && universalLive {
        beginVoiceSession(universal: true, share: universalShare)
        return
      }
      // Asked once. ⌥-click asks again, and Settings has a switch for it.
      let again = NSApp.currentEvent?.modifierFlags.contains(.option) == true
      if let sees = Preferences.shared.talkSees, !again, liveLauncher == nil {
        startTalking(sees: sees)
      } else {
        chooseLiveSession()
      }
      return
    }
    beginVoiceSession(universal: false, share: false)
  }

  /// Listens the way the person chose before, without asking again.
  func startTalking(sees: Bool) {
    let settings = Preferences.shared
    dismissLiveLauncher()
    guard settings.mode == .native else { return beginVoiceSession(universal: false, share: false) }
    // Without the permissions it still listens, and sees nothing.
    let share =
      sees && settings.imageSupport != .text && AXIsProcessTrusted() && CGPreflightScreenCaptureAccess()
    if settings.isUniversalLive {
      beginVoiceSession(universal: true, share: share)
    } else if run == nil {
      startNative(share: share, revision: settings.revision)
    }
  }

  func startUniversalLive(share: Bool, revision: Int) {
    let settings = Preferences.shared
    guard !sessionActive, settings.configured, settings.isUniversalLive,
      revision == settings.revision,
      !UserDefaults.standard.bool(forKey: "disableSagaVoice")
    else { return }
    if share && (!AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess()) {
      access.show()
      access.section = .talk
      return
    }
    beginVoiceSession(universal: true, share: share && settings.imageSupport != .text)
  }

  private func beginVoiceSession(universal: Bool, share: Bool) {
    access.hide()
    comeOver()
    handBackKeyboard()
    limit?.invalidate()
    limit = nil
    muted = false
    universalLive = universal
    universalShare = share
    spokenShare = nil
    let v = Dictation()
    voice = v
    caption.stringValue = translated(universal ? "Starting Live…" : "Starting voice…")
    showBar()
    listen(with: v) { [weak self] in
      guard let self else { return }
      if self.run != nil { self.lastOperator?.voiceReview = true }
      self.caption.stringValue = self.run == nil ? self.idleVoiceCaption : translated("Working…")
      self.showBar()
      self.collapseLater()
      self.limitVoice { [weak self] timer in self?.expireVoice(timer) }
    }
  }

  /// Opens this microphone. `started` is called once it hears something.
  func listen(with v: Dictation, started: @escaping () -> Void) {
    v.vocabulary = { [weak self] in
      self?.conversation.speechNames(revision: Preferences.shared.talkRevision) ?? []
    }
    v.mayLeave = { [weak self] span in await self?.microphoneMayLeave(span) ?? false }
    v.missed = { [weak self, weak v] text in
      guard let self, let v, self.voice === v else { return }
      // Without this part, the rest could mean something else.
      if self.held != nil {
        self.held?.lost = true
        return
      }
      self.heard = nil
      self.whisper(text)
    }
    v.unclear = { [weak self, weak v] in
      guard let self, let v, self.voice === v else { return }
      self.held?.unclear = true
    }
    v.requestAccess { [weak self, weak v] problem in
      guard let self, let v, self.voice === v else { return }
      if let problem {
        self.loseMicrophone(problem)
        return
      }
      do {
        try v.record(
          send: { [weak self, weak v] text in
            guard let self, let v, self.voice === v else { return }
            self.hearMicrophone(v.lastSpoken ?? SpokenWords(text: text, span: nil), from: v)
          },
          failed: { [weak self, weak v] reason in
            guard let self, let v, self.voice === v else { return }
            self.loseMicrophone(reason)
          })
        guard self.voice === v else { return }
        self.voiceSince = ProcessInfo.processInfo.systemUptime
        started()
      } catch Stop.keyUnavailable {
        self.loseMicrophone(translated("Check the saved key for your speech provider in Saga Settings."))
      } catch Stop.changed {
        self.loseMicrophone(translated("Settings changed. Start the microphone again."))
      } catch { self.loseMicrophone(translated("Microphone unavailable. Type a request or try again.")) }
    }
  }

  /// Listening ends after five quiet minutes, not in the middle of a conversation.
  static let quietLimit: TimeInterval = 300
  /// A radio in the room can keep it going. That ends too.
  static let longestVoice: TimeInterval = 1800
  static func voiceLeft(since: TimeInterval, used: TimeInterval, now: TimeInterval) -> TimeInterval {
    min(used + quietLimit, since + longestVoice) - now
  }

  func limitVoice(taskCounts: Bool = false, _ end: @escaping @MainActor (Timer) -> Void) {
    voiceSince = ProcessInfo.processInfo.systemUptime
    voiceUsed = voiceSince
    waitForQuiet(taskCounts, end)
  }

  private func waitForQuiet(_ taskCounts: Bool, _ end: @escaping @MainActor (Timer) -> Void) {
    limit?.invalidate()
    let left = Self.voiceLeft(
      since: voiceSince, used: voiceUsed, now: ProcessInfo.processInfo.systemUptime)
    limit = Timer.scheduledTimer(withTimeInterval: max(1, left), repeats: false) { [weak self] timer in
      Task { @MainActor in
        guard let self, self.limit === timer else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // What is being said with the key held down is never cut off.
        let busy = self.held != nil || taskCounts && self.run != nil
        if busy { self.voiceUsed = now }
        if busy || Self.voiceLeft(since: self.voiceSince, used: self.voiceUsed, now: now) > 0.5 {
          self.waitForQuiet(taskCounts, end)
        } else {
          end(timer)
        }
      }
    }
  }

  // A voice session is shorter than some desktop tasks. Close the audio
  // path even during a review, and keep the Stop control on the current job.
  func expireVoice(_ timer: Timer) {
    guard limit === timer else { return }
    timer.invalidate()
    limit = nil
    endVoiceLog("quiet")
    // Only the microphone's time is up. What was said still counts for the next request.
    guard run != nil else {
      stopActiveSession()
      whisper(
        talkSign.map { translated("I stopped listening. Hold \($0) to talk.") }
          ?? translated("I stopped listening."))
      return
    }
    stopListening()
    muted = false
    endShare()
    showBar()
  }

  /// The task goes on, and so does what was already said for after it.
  func stopListeningOnly() {
    let waiting = followupSpeech
    limit?.invalidate()
    limit = nil
    stopListening()
    followupSpeech = waiting
    heldFollowup = waiting.pending
    muted = false
    endShare()
    showBar()
  }

  /// The screen was for as long as Saga listens. What still waits was said during that time.
  private func endShare() {
    guard universalLive else { return }
    spokenShare = universalShare
    universalLive = false
    universalShare = false
  }

  func stopListening() {
    let v = voice
    voice = nil
    held = nil
    heldTask?.cancel()
    heldTask = nil
    speechFlushTask?.cancel()
    speechFlushTask = nil
    speechCoalescer.reset()
    followupSpeech = SpokenFollowup()
    lastOperator?.voiceReview = false
    lastOperator?.review?.stopListening()
    collapse?.invalidate()
    compact = false
    v?.close()
  }

  /// What the microphone heard, once it is sure that the person said it.
  func hearSpoken(_ words: OwnWords, place: Int? = nil) {
    let text = words.text
    voiceUsed = ProcessInfo.processInfo.systemUptime
    if normalized(text).wholeMatch(
      of: /(?:hey )?(?:saga[, ]+)?(?:stop|cancel|stop listening|रुको|बस)[.!?।]*/) != nil
      || Answers.isStopListening(text)
    {
      speechFlushTask?.cancel()
      speechFlushTask = nil
      speechCoalescer.reset()
      endVoiceLog("said stop")
      stopSession()
      if LiveSpeech.endsListening(text) { moments.come(.quiet) }
      return
    }
    if held != nil {
      receiveVoice(words, place: place)
      return
    }
    if !muted, handledAsCall(words) {
      speechFlushTask?.cancel()
      speechFlushTask = nil
      speechCoalescer.reset()
      return
    }
    if let review = lastOperator?.review, run != nil {
      if !review.hear(text) {
        lastOperator?.newerSpeech = true
        followupSpeech.append(text, revision: Preferences.shared.revision)
      }
      return
    }
    receiveVoice(words)
  }

  /// Takes only words that are known to be the person's own, never plain text.
  func receiveVoice(_ words: OwnWords, place: Int? = nil) {
    let text = words.text
    guard voice != nil, !muted else { return }
    if held == nil { triggerContextPrefetch(query: text) }
    if run == nil {
      heard = [heard, text].compactMap { $0 }.joined(separator: " ")
      talk.heard(at: ProcessInfo.processInfo.systemUptime)
      showBar()
    }
    // One request, however many pauses it has. It counts when the key is let go.
    if held != nil {
      held?.fill(place, with: words)
      return
    }
    if let review = lastOperator?.review, run != nil, review.hear(text) {
      speechFlushTask?.cancel()
      speechFlushTask = nil
      speechCoalescer.reset()
      return
    }
    let now = ContinuousClock.now
    let ready = speechCoalescer.feed(text, at: now, talking: voice?.stillTalking == true)
    speechFlushTask?.cancel()
    speechFlushTask = nil
    if let ready { dispatchVoiceUtterance(ready) }
    // A very long text goes in two parts. The second one still has to be sent.
    guard speechCoalescer.hasPending else { return }
    // A short pause can cut a sentence in two. Wait for the rest while they are still talking.
    speechFlushTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
        guard !Task.isCancelled, let self, let voice = self.voice, !self.muted else { return }
        if let ready = self.speechCoalescer.flushReady(at: .now, talking: voice.stillTalking) {
          self.dispatchVoiceUtterance(ready)
          return
        }
        guard self.speechCoalescer.hasPending else { return }
      }
    }
  }

  func dispatchVoiceUtterance(_ text: String) {
    guard voice != nil, !muted else { return }
    if run != nil {
      if let review = lastOperator?.review, review.hear(text) {
        return
      }
      switch LiveSpeech.classify(text) {
      case .backchannel:
        return
      case .stop:
        cancelTask()
        caption.stringValue = idleVoiceCaption
        showBar()
        return
      case .command(let update):
        if let op = lastOperator, op.rounds == 0, op.steps == 0 {
          if !followupSpeech.pending, let initial = activeRequest,
            normalized(update).firstMatch(
              of: /^(?:no|sorry|actually|i mean|i meant|instead|never ?mind|wait)\b/
            ) == nil
          {
            // With other settings since then, the first part isn't said again.
            followupSpeech.append(initial, revision: activeRevision)
          }
          followupSpeech.append(update, revision: Preferences.shared.revision)
          op.newerSpeech = true
          appLog.notice("turn-1 task superseded by continuation speech")
          return
        }
        followupSpeech.append(update, revision: Preferences.shared.revision)
        if let op = lastOperator, op.rounds > 0 {
          op.steer(update)
          return
        }
        return
      }
    }
    if normalized(text).wholeMatch(
      of: /(?:hey )?(?:saga[, ]+)?(?:stop|cancel|stop listening|रुको|बस)[.!?।]*/) != nil
      || Answers.isStop(text)
    {
      stopSession()
      return
    }
    live(text, followup: true)
  }

  private func continueSpeaking() {
    guard followupSpeech.pending else { return }
    let next = followupSpeech.take(revision: Preferences.shared.revision)
    let byKey = heldFollowup
    heldFollowup = false
    guard byKey || voice != nil && !muted else { return }
    guard let next else {
      display(translated("I couldn't use that follow-up in time. Please say it again."))
      return
    }
    live(next, followup: true)
  }

  @objc func showSetup() { access.show() }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    win.orderFrontRegardless()
    if Front.openedItself() {
      access.comeBack()
      return false
    }
    // Somebody comes back from their email with a code. That isn't asking for Settings.
    if access.welcome.window == nil || !access.welcome.comesFirst() { access.show() }
    return false
  }
  func perform(
    needsScreen: Bool = true, onFailure: ((Stop) -> Void)? = nil, _ job: @escaping @MainActor (Operator) async throws -> String?
  ) {
    guard run == nil else { return }
    presentation?.cancel()
    avoidTarget = nil
    annotation.hide()
    access.hide()
    let seq = sequence
    lastOperator?.pointer.hide()
    let op = Operator()
    op.voiceReview = voice != nil && !muted
    op.onSteeringConsumed = { [weak self] in
      guard let self, self.sequence == seq else { return }
      self.followupSpeech = SpokenFollowup()
    }
    op.onAskMessage = { [weak self] message in
      guard let self, self.sequence == seq else { return }
      self.compact = false
      self.display(message, surface: .bubble)
      self.showBar()
    }
    op.onAskCleared = { [weak self] in
      guard let self, self.sequence == seq else { return }
      self.hideReply()
      self.showBar()
    }
    op.onArranged = { [weak self] in
      guard let self, self.sequence == seq else { return }
      self.followNow()
    }
    lastOperator = op
    momentBegins(op, seq)
    op.pointer.willApproach = { [weak self] box in
      guard let self, self.sequence == seq, self.run != nil else { return }
      let target = flip(box)
      self.barPosition.obstacle = target
      let screens = NSScreen.screens
      let there = BarPosition.display(for: target, in: screens.map(\.frame)).map { screens[$0] }
      let screen = (self.followsDisplay ? there : self.barScreen) ?? self.win.screen
      if let screen { self.placeBar(on: screen) }
    }
    op.didProgress = { [weak self, weak op] in
      guard let self, let op, self.sequence == seq else { return }
      self.lastStatus = op.phase
      if op.phase == "reviewAction" { self.momentAsks(op) }
      self.avoidTarget = op.activeBox
      if [
        "opening", "searching", "reading", "looking", "focusing", "locating", "scrolling",
        "arranging", "buildingSheet",
      ].contains(op.phase) {
        op.pointer.begin(below: flip(self.win.frame))
      }
      switch op.phase {
      case "planning":
        let noThink =
          !Preferences.shared.nativePreset && Preferences.shared.taskOptions.effort == .off
        self.caption.stringValue = translated(noThink ? "Working…" : "Thinking…")
      case "settingLevel": self.caption.stringValue = translated("Working…")
      case "preparingReader": self.caption.stringValue = translated("Preparing vision…")
      case "buildingSheet": self.caption.stringValue = translated("Building…")
      case "openingSheet": self.caption.stringValue = translated("Opening…")
      case "searching": self.caption.stringValue = translated("Searching…")
      case "scrolling": self.caption.stringValue = translated("Scrolling…")
      case "reviewAction", "reviewWebsite": self.caption.stringValue = translated("Waiting for you…")
      case "windowAction": self.caption.stringValue = translated("Changing window…")
      case "leavingFullScreen": self.caption.stringValue = translated("Leaving full screen…")
      case "restoringFocus": self.caption.stringValue = translated("Bringing window forward…")
      case "restoringFullScreen": self.caption.stringValue = translated("Restoring full screen…")
      case "keyboardAction": self.caption.stringValue = translated("Using shortcut…")
      case "mouseAction": self.caption.stringValue = translated("Moving pointer…")
      case "inspecting": self.caption.stringValue = translated("Checking controls…")
      case "savingDiagram": self.caption.stringValue = translated("Saving PNG…")
      case "appending": self.caption.stringValue = translated("Inserting text…")
      case "annotating":
        self.caption.stringValue = translated("Marking…")
      case "privacy", "isolating": self.caption.stringValue = translated("Screen check")
      case "reasoning":
        self.caption.stringValue = translated(op.rounds >= 8 ? "Step \(op.rounds + 1)…" : "Checking…")
      case "arranging", "tilingLeft", "tilingRight": self.caption.stringValue = translated("Arranging…")
      case "reading", "locating", "looking", "readingSchedules", "comparing":
        self.caption.stringValue = translated("Looking…")
      case "pointing", "checking": self.caption.stringValue = translated("Clicking…")
      case "verifying", "checkingValue", "checkingPixels": self.caption.stringValue = translated("Checking…")
      default: break
      }
      if !["planning", "answered", "completed", "reviewAction", "reviewWebsite"].contains(op.phase) {
        self.hideReply()
      }
      self.showBar()
      self.access.refresh()
    }
    caption.stringValue = translated("Working…")
    runStarted = ProcessInfo.processInfo.systemUptime
    run = Task { @MainActor [weak self] in
      guard let self else { return }
      // Catch grants changed outside the guide. Never prompt for them here.
      self.access.checkAccess()
      guard self.sequence == seq, !Task.isCancelled else { return }
      var note: String?
      var hint: AccessHint?
      var correction: String?
      var failure: Stop?
      let previous = Preferences.shared.latest?.id
      do {
        guard !needsScreen || self.access.grants.screen else { throw Stop.screen }
        note = try await job(op)
      } catch {
        let why = Stop.reason(for: error, phase: op.phase, steps: op.steps)
        failure = why
        if self.sequence == seq { onFailure?(why) }
        hint = self.access.hint(for: why)
        note =
          why == .manual
          ? nil
          : (hint?.message
            ?? Preferences.shared.planNote(for: why)
            ?? why.explanation(after: op.navigationSteps))
        if op.steps == 0, op.rounds <= 1, hint == nil,
          [.appTarget, .appUnavailable, .windowRequest, .siteName].contains(why),
          let suggestion = op.suggestedRequest
        {
          correction = suggestion
          note = translated(
            "Did you mean “\(suggestion)”? Review pauses listening. Check the draft before sending.")
        }
        if seq == self.sequence { self.lastStatus = String(describing: why) }
      }
      op.suggestedRequest = nil
      guard self.sequence == seq else {
        op.pointer.hide()
        return
      }
      Preferences.shared.finishUsage(
        after: previous, phase: op.phase, steps: op.steps, failure: failure, hint: hint,
        scrolls: op.scrolls, buttons: op.buttonPresses)
      op.pointer.finish()
      self.activeRequest = nil
      self.run = nil
      self.comeBack()
      self.momentEnds(op, done: failure == nil)
      if !op.newerSpeech {
        if CompletionFeedback.isRoutineCompletion(
          note, phase: op.phase, failure: failure, hint: hint, correction: correction,
          steps: op.steps)
        {
          self.triggerConfirmBling()
        } else if let note {
          self.display(note, hint: hint, correction: correction)
        }
      }
      self.access.refresh()
      self.caption.stringValue = self.idleVoiceCaption
      self.showBar()
      self.continueSpeaking()
    }
    showBar()
  }
}

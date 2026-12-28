import AppKit
import Combine
import SwiftUI

enum Section: String, CaseIterable, Identifiable {
  case talk = "Talk and see"
  case brain = "Brain"
  case memory = "Memory"
  case shortcuts = "Shortcuts"
  case account = "Account"
  var id: String { rawValue }
  /// The names stay in English inside. The list on the left shows them in the person's language.
  static let kept: [String.LocalizationValue] = [
    "Talk and see", "Brain", "Memory", "Shortcuts", "Account",
  ]
}

@MainActor final class Setup: NSObject, ObservableObject, NSWindowDelegate {
  weak var owner: Writer?
  @Published var section = Section.brain
  /// Called when the window goes away, so a microphone or a sign-in never outlives it.
  var closing: (() -> Void)?
  var accessStep: AccessStep { AccessStep(grants) }
  private let guide = NSPanel(
    contentRect: NSRect(origin: .zero, size: AccessPanelFrame.size),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  private var lastPane: String?
  private var flow = PermissionFlow()
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
  @Published private(set) var permissionHint = false
  private var settingsBounds: CGRect?
  var draggingFile = false
  private var firstRun = false
  private var prompted = Set<String>()
  @Published var grants = MacAccess(control: false, screen: false)
  @Published private(set) var conflicts = [String]()
  /// The talk key is down right now. The page about shortcuts shows it.
  @Published var talkKeyDown = false
  private var timer: Timer?
  let welcome: Welcome
  /// Asked for while somebody was being welcomed. It opens after that, unless the permissions do.
  private(set) var wanted: (() -> Void)?
  /// The person is in one of the windows where keys are typed, not used.
  var hasKeyboard: Bool { window.isKeyWindow || welcome.window?.isKeyWindow == true }
  init(welcome: Welcome? = nil) { self.welcome = welcome ?? Welcome() }
  private(set) var window = Setup.makeWindow()
  private static func makeWindow() -> NSWindow {
    NSWindow(
      contentRect: NSRect(origin: .zero, size: SettingsView.size),
      styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered,
      defer: false)
  }
  var permissionBundle: URL { Bundle.main.bundleURL }

  func attach(_ owner: Writer) {
    self.owner = owner
    dressWindow()
    // The notch has the same switch. A window that is already open follows it too.
    Preferences.shared.$invisibleOnShare.dropFirst().sink { [weak self] hidden in
      MainActor.assumeIsolated {
        self?.hideFromSharing(hidden)
        self?.hideSmallWindows(hidden)
      }
    }.store(in: &watching)
    for shown in [NSWindow.didBecomeKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
      NotificationCenter.default.publisher(for: shown).sink { [weak self] _ in
        MainActor.assumeIsolated { self?.hideSmallWindows(Preferences.shared.invisibleOnShare) }
      }.store(in: &watching)
    }
    guide.isReleasedWhenClosed = false
    guide.title = translated("Set up Saga")
    guide.isOpaque = false
    guide.backgroundColor = .clear
    guide.hasShadow = true
    guide.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
    guide.hidesOnDeactivate = false
    guide.isMovableByWindowBackground = true
    guide.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    checkAccess()
    updateControls()
  }
  private var watching = Set<AnyCancellable>()
  private func dressWindow() {
    window.delegate = self
    window.title = translated("Saga Settings")
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.backgroundColor = NSColor(NotebookColor.sheet)
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    window.center()
  }
  /// Settings can show who somebody uses and what is remembered, so it hides with the rest.
  func hideFromSharing(_ hidden: Bool) {
    GlassNotch.setInvisibleOnShare(hidden, on: window)
    welcome.hideFromSharing(hidden)
  }
  /// Its sheets, menus and questions are windows of their own.
  func hideSmallWindows(_ hidden: Bool) {
    for small in window.sheets + (window.childWindows ?? []) + [guide] {
      for one in [small] + small.sheets where (one.sharingType == .none) != hidden {
        GlassNotch.setInvisibleOnShare(hidden, on: one)
      }
    }
  }
  /// macOS 27.2.1 keeps an existing window hidden, so showing it again takes a new one. That
  /// waits until the window is closed: until then others see less, never more.
  private func freshWindowIfStuck(_ settings: Preferences) {
    guard !window.isVisible, !settings.invisibleOnShare, window.sharingType == .none else { return }
    window.delegate = nil
    window.contentView = nil
    window = Self.makeWindow()
    dressWindow()
  }
  func refresh(closing: Bool = false) {
    if closing {
      timer?.invalidate()
      timer = nil
    }
  }

  /// Started with the Mac, Saga keeps everything it wants to show or ask until somebody turns to it.
  private(set) var waits = false

  func startSetup(quietly: Bool = false) {
    waits = quietly
    if quietly { return StartsWithMac.shared.refresh() }
    let back = LanguageChoice.cameBack()
    welcome.greet { [weak self] in self?.goOn(back: back) }
  }

  /// Somebody turns to Saga for the first time since the Mac started it. What waited comes first, and nobody is
  /// listened to meanwhile.
  private func start(then wish: @escaping (Setup) -> Void) {
    owner?.endVoiceLog("settings")
    owner?.stopSession()
    wanted = { [weak self] in self.map(wish) }
    startSetup()
  }

  private func goOn(back: Bool) {
    let (wanted, page) = (wanted, section)
    self.wanted = nil
    let seen = UserDefaults.standard.bool(forKey: "seenAccessGuideV1")
    let had = UserDefaults.standard.bool(forKey: Self.hadAccess)
    if MacAccess.opensGuide(seen: seen, had: had, step: accessStep) {
      UserDefaults.standard.removeObject(forKey: Self.hadAccess)
      showGuide(first: !seen)
    } else if let wanted {
      wanted()
      section = page
    } else if back || !Preferences.shared.configured {
      show()
    } else {
      StartsWithMac.shared.begin()
    }
  }

  func showGuide(first: Bool = false) {
    if waits { return start { $0.showGuide(first: first) } }
    if welcome.comesFirst() { return wanted = { [weak self] in self?.showGuide(first: first) } }
    guard let owner else { return }
    firstRun = first
    owner.stopSession()
    closing?()
    window.orderOut(nil)
    if first { window.contentView = nil }
    lastPane = nil
    settingsBounds = nil
    draggingFile = false
    checkAccess()
    startTimer()
    let action = flow.begin(accessStep, at: now)
    handleGuide(action)
  }

  private func handleGuide(_ effect: PermissionFlow.Effect) {
    switch effect {
    case .unchanged: break
    case .withdraw:
      guide.orderOut(nil)
    case .present:
      guard let step = flow.presented else { return }
      permissionHint = false
      let sees = Preferences.shared.seesScreen
      guide.contentView = NSHostingView(
        rootView: PermissionPanel(setup: self, presented: step, sees: sees))
      guide.setContentSize(AccessPanelFrame.size(for: step, sees: sees))
      alignGuide(force: true)
      hideSmallWindows(Preferences.shared.invisibleOnShare)
      guide.orderFrontRegardless()
      openCurrentPane()
    case .complete:
      permissionHint = false
      let needsModel = firstRun && !Preferences.shared.configured
      dismissGuide()
      if needsModel {
        section = .brain
        presentSettings()
      } else {
        StartsWithMac.shared.begin(when: Preferences.shared.configured)
      }
    case .stop:
      permissionHint = true
      let needsSetup = firstRun && !Preferences.shared.configured
      dismissGuide()
      if needsSetup {
        presentSettings()
        section = .talk
      }
    }
  }

  func finishDrag(at point: CGPoint, accepted: Bool) {
    draggingFile = false
    guard flow.active else { return }
    let frame = AccessPanelFrame.settingsWindow() ?? settingsBounds
    let overSettings = frame?.contains(point) ?? false
    let settingsActive =
      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
    if overSettings || (accepted && settingsActive) {
      permissionHint = true
      let effect = flow.droppedInSettings(at: now)
      handleGuide(effect)
    }
    // Let AppKit end the drag before changing or disposing of the source.
    Task { @MainActor [weak self] in
      guard let self, self.flow.active, !self.draggingFile else { return }
      self.checkAccess()
      self.followGuide()
    }
  }

  private func alignGuide(force: Bool = false) {
    guard !draggingFile, force || (NSEvent.pressedMouseButtons & 1) == 0 else { return }
    let frame = AccessPanelFrame.settingsWindow()
    guard force || (frame != nil && frame != settingsBounds) else { return }
    settingsBounds = frame
    let screen =
      frame.flatMap { box in
        NSScreen.screens.max { a, b in
          let lhs = a.frame.intersection(box)
          let rhs = b.frame.intersection(box)
          return lhs.width * lhs.height < rhs.width * rhs.height
        }
      } ?? owner?.win.screen ?? NSScreen.main
    guard let screen else { return }
    guide.setFrameOrigin(AccessPanelFrame.origin(in: screen.visibleFrame, settings: frame, size: guide.frame.size))
  }

  private func followGuide() {
    guard flow.active, !draggingFile else { return }
    let left = settingsBounds != nil && AccessPanelFrame.settingsWindow() == nil
    let effect = flow.update(accessStep, at: now, leftSettings: left)
    handleGuide(effect)
    if guide.isVisible { alignGuide() }
  }

  func openCurrentPane(dragging: Bool = false) {
    guard let pane = accessStep.pane else { return }
    if dragging && pane == lastPane
      && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
    {
      return
    }
    lastPane = pane
    openPane(pane)
    if !dragging {
      Task { @MainActor [weak self] in
        try? await Task.sleep(nanoseconds: 220_000_000)
        guard let self, self.guide.isVisible, self.lastPane == pane else { return }
        self.alignGuide()
        self.guide.orderFrontRegardless()
      }
    }
  }

  func dismissGuide() {
    UserDefaults.standard.set(true, forKey: "seenAccessGuideV1")
    firstRun = false
    flow.cancel()
    timer?.invalidate()
    timer = nil
    guide.orderOut(nil)
    guide.contentView = nil
    lastPane = nil
    settingsBounds = nil
  }

  func finishGuide() {
    dismissGuide()
    presentSettings()
    section = .talk
  }

  // A new NSWindow can already contain an empty AppKit NSView. Only a
  // Settings host counts as initialized. Reuse it to preserve any active edit.
  func installSettingsContent(_ settings: Preferences) {
    guard !(window.contentView is NSHostingView<SettingsView>) else { return }
    if !settings.configured { section = .brain }
    let host = NSHostingView(rootView: SettingsView(setup: self, settings: settings))
    window.contentView = host
    window.setContentSize(Self.fitting(window.screen ?? NSScreen.main))
    window.center()
  }

  /// Everything fits on a small screen too. The pages scroll.
  static func fitting(_ screen: NSScreen?) -> NSSize { fitting(height: screen?.visibleFrame.height) }
  static func fitting(height: CGFloat?) -> NSSize {
    let room = height.map { max(480, $0 - 16) } ?? SettingsView.size.height
    return NSSize(width: SettingsView.size.width, height: min(SettingsView.size.height, room))
  }

  /// The window that somebody left for the browser, as they left it.
  func comeBack() {
    guard let left = welcome.window ?? (window.isVisible || window.isMiniaturized ? window : nil)
    else { return }
    if left.isMiniaturized { left.deminiaturize(nil) }
    left.makeKeyAndOrderFront(nil)
  }

  func show() {
    if waits { return start { $0.show() } }
    if welcome.comesFirst() { return wanted = { [weak self] in self?.show() } }
    if flow.active || guide.isVisible {
      finishGuide()
      return
    }
    presentSettings()
  }

  private func presentSettings() {
    guard let owner else { return }
    // Never let an active task observe the credential editor or keep the
    // microphone open while the user changes routes.
    owner.endVoiceLog("settings")
    owner.stopSession()
    owner.win.orderFrontRegardless()
    freshWindowIfStuck(.shared)
    hideFromSharing(Preferences.shared.invisibleOnShare)
    installSettingsContent(.shared)
    checkAccess()
    NSApp.activate(ignoringOtherApps: true)
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    startTimer()
  }

  private func startTimer() {
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
      Task { @MainActor in
        guard let self else { return }
        guard self.window.isVisible || self.flow.active else {
          self.hide()
          return
        }
        if self.section == .talk || self.flow.active {
          guard !self.draggingFile else { return }
          self.checkAccess()
          self.followGuide()
        }
      }
    }
  }

  func closeSettings() {
    guard window.attachedSheet == nil else { return }
    window.performClose(nil)
  }

  func hide() {
    flow.cancel()
    firstRun = false
    draggingFile = false
    timer?.invalidate()
    timer = nil
    guide.orderOut(nil)
    guide.contentView = nil
    closing?()
    closing = nil
    window.orderOut(nil)
    window.contentView = nil
    StartsWithMac.shared.begin(when: Preferences.shared.configured && welcome.window == nil)
  }
  func windowWillClose(_ notification: Notification) { hide() }

  /// macOS allowed everything once.
  private static let hadAccess = "hadMacAccessV1"

  func checkAccess() {
    let current = MacAccess.current
    if grants != current { grants = current }
    if accessStep == .done { UserDefaults.standard.set(true, forKey: Self.hadAccess) }
  }
  func openPane(_ pane: String) {
    guard
      [
        "Privacy_Accessibility", "Privacy_ScreenCapture", "Privacy_Microphone",
        "Privacy_SpeechRecognition",
      ].contains(pane),
      let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane)
    else { return }
    NSWorkspace.shared.open(url)
  }

  func requestNativePrompt() {
    checkAccess()
    guard let pane = accessStep.pane else { return }
    guard prompted.insert(pane).inserted else {
      openCurrentPane()
      return
    }
    if !grants.control {
      let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
      _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
      if !AXIsProcessTrusted() { openPane("Privacy_Accessibility") }
    } else if !grants.screen {
      if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
      if !CGPreflightScreenCaptureAccess() { openPane("Privacy_ScreenCapture") }
    }
    checkAccess()
  }
  func updateControls() {
    owner?.shortcuts.reload()
    conflicts = owner?.shortcuts.conflicts ?? []
    owner?.showBar()
    owner?.scheduleFollow()
  }
  func reveal() { NSWorkspace.shared.activateFileViewerSelecting([permissionBundle]) }
  func showSheets() {
    let fm = FileManager.default
    let folder = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Saga/Workbooks", isDirectory: true)
    do {
      try fm.createDirectory(
        at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      NSWorkspace.shared.open(folder)
    } catch { NSSound.beep() }
  }
}

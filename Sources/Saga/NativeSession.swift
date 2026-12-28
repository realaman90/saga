import AVFoundation
import AppKit
import Carbon
import os

private let liveLog = Logger(subsystem: "com.realaman90.saga", category: "live")

private final class LauncherButton: NSButton {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class LauncherPanel: NSPanel {
  override var canBecomeKey: Bool { false }
}

// Non-activating floating launcher for Native Live sessions. Avoids macOS 27.2's
// inactive-app NSPopupMenuWindow rendering/dismissal failure and keeps the user's
// frontmost window active so window sharing starts immediately without a focus pause.
@MainActor final class LiveLauncherPanel {
  private let panel: LauncherPanel
  private let settings: Preferences
  private var revision: Int
  private let onStart: (Bool, Int) -> Void
  private let onClose: () -> Void
  private var globalMonitor: Any?
  private var localMonitor: Any?
  private var closed = false

  init(
    settings: Preferences, anchor: CGRect, anchorView: NSView, screen: CGRect,
    onStart: @escaping (Bool, Int) -> Void, onClose: @escaping () -> Void
  ) {
    self.settings = settings
    self.revision = settings.revision
    self.onStart = onStart
    self.onClose = onClose
    let model = settings.liveModel
    let universal = settings.isUniversalLive

    let panel = LauncherPanel(
      contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.level = .popUpMenu
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.title = universal ? translated("Any Model · Text-Only Live") : model.title
    GlassNotch.setInvisibleOnShare(settings.invisibleOnShare, on: panel)
    self.panel = panel

    let glass = NSVisualEffectView()
    glass.appearance = NSAppearance(named: .darkAqua)
    glass.material = .hudWindow
    glass.blendingMode = .behindWindow
    glass.state = .active
    glass.wantsLayer = true
    glass.layer?.cornerRadius = 14
    glass.layer?.masksToBounds = true
    glass.layer?.borderWidth = 1
    glass.layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
    glass.translatesAutoresizingMaskIntoConstraints = false

    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
    stack.translatesAutoresizingMaskIntoConstraints = false

    func makeLabel(_ text: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat)
      -> NSTextField
    {
      let field = NSTextField(wrappingLabelWithString: text)
      field.font = .systemFont(ofSize: size, weight: weight)
      field.textColor = NSColor.white.withAlphaComponent(alpha)
      field.maximumNumberOfLines = 2
      field.preferredMaxLayoutWidth = 288
      return field
    }

    stack.addArrangedSubview(
      makeLabel(
        translated("\(panel.title) · until it’s quiet for 5 minutes"),
        size: 13, weight: .semibold, alpha: 0.96))

    var details = [String]()
    // A plan is kept by its English name.
    let tasks = translated(kept: settings.taskSourceLabel)
    let decisions = settings.decisionSourceLabel.map { translated(kept: $0) }
    if universal {
      details.append(
        settings.speech.map {
          translated("Speech · \(translated(kept: $0.source.id)) · \($0.model)")
        }
          ?? translated("Speech · On this Mac · Apple Speech"))
      details.append(translated("Tasks · \(tasks) · \(settings.taskID)"))
      if let dec = decisions {
        details.append(translated("Decisions · \(dec) · \(settings.activeDecisionModel)"))
      }
      details.append(translated("Zero voice-back. Replies show as text only when needed."))
    } else {
      details.append(translated("Live microphone audio goes to \(model.provider.rawValue)."))
      if settings.clientDelegation {
        details.append(translated("Tasks · \(tasks) · \(settings.taskID)"))
        if let dec = decisions {
          let model = settings.activeDecisionModel
          details.append(
            settings.usesVisualDecision
              ? translated("Visual decisions · \(dec) · \(model)")
              : translated("Control matching · \(dec) · \(model)"))
        }
        if !settings.isLocalTask && settings.taskOptions.fast {
          details.append(translated("Fast mode is on and may cost more."))
        }
        if !settings.isLocalTask && settings.active == .openRouter {
          details.append(translated("OpenRouter may forward data to an upstream provider."))
        }
      } else if model == .openAI {
        details.append(translated("GPT-6 Luna handles delegated tasks."))
      } else {
        details.append(translated("Reasoning effort · \(settings.duplexEffort.title)"))
      }
      details.append(translated("Sharing follows focus. Sensitive content can slip through."))
    }
    for line in details {
      stack.addArrangedSubview(makeLabel(line, size: 11.5, weight: .regular, alpha: 0.72))
    }

    func makeActionButton(
      _ title: String, primary: Bool, action: Selector, tag: Int = 0
    ) -> LauncherButton {
      let btn = LauncherButton()
      btn.title = title
      btn.isBordered = false
      btn.wantsLayer = true
      btn.layer?.cornerRadius = 8
      btn.layer?.backgroundColor =
        primary
        ? NSColor.systemBlue.cgColor
        : NSColor.white.withAlphaComponent(0.12).cgColor
      btn.attributedTitle = NSAttributedString(
        string: title,
        attributes: [
          .font: NSFont.systemFont(ofSize: 12.5, weight: primary ? .semibold : .medium),
          .foregroundColor: NSColor.white.withAlphaComponent(primary ? 1.0 : 0.92),
        ])
      btn.target = self
      btn.action = action
      btn.tag = tag
      btn.focusRingType = .none
      btn.translatesAutoresizingMaskIntoConstraints = false
      btn.heightAnchor.constraint(equalToConstant: 32).isActive = true
      btn.widthAnchor.constraint(equalToConstant: 288).isActive = true
      return btn
    }

    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.heightAnchor.constraint(equalToConstant: 4).isActive = true
    stack.addArrangedSubview(spacer)

    if universal {
      if settings.imageSupport != .text {
        let shareBtn = makeActionButton(
          translated("Start listening + share screen"), primary: true, action: #selector(pick(_:)), tag: 1)
        let controlsBtn = makeActionButton(
          translated("Start listening (controls only)"), primary: false, action: #selector(pick(_:)), tag: 0)
        stack.addArrangedSubview(shareBtn)
        stack.addArrangedSubview(controlsBtn)
      } else {
        let controlsBtn = makeActionButton(
          translated("Start listening (controls only)"), primary: true, action: #selector(pick(_:)), tag: 0)
        stack.addArrangedSubview(controlsBtn)
      }
    } else {
      let silentToggle = LauncherButton()
      silentToggle.setButtonType(.switch)
      silentToggle.state = settings.liveTextOnly ? .on : .off
      silentToggle.attributedTitle = NSAttributedString(
        string: translated("Reply in text only (no voice back)"),
        attributes: [
          .font: NSFont.systemFont(ofSize: 12, weight: .medium),
          .foregroundColor: NSColor.white.withAlphaComponent(0.9),
        ])
      silentToggle.target = self
      silentToggle.action = #selector(toggleSilent(_:))
      silentToggle.focusRingType = .none
      silentToggle.translatesAutoresizingMaskIntoConstraints = false
      silentToggle.widthAnchor.constraint(equalToConstant: 288).isActive = true
      stack.addArrangedSubview(silentToggle)

      let shareBtn = makeActionButton(
        translated("Start voice + share front window"), primary: true, action: #selector(pick(_:)), tag: 1)
      let voiceBtn = makeActionButton(
        translated("Start voice only"), primary: false, action: #selector(pick(_:)), tag: 0)
      stack.addArrangedSubview(shareBtn)
      stack.addArrangedSubview(voiceBtn)
    }
    let cancelBtn = LauncherButton()
    cancelBtn.title = translated("Cancel")
    cancelBtn.isBordered = false
    cancelBtn.attributedTitle = NSAttributedString(
      string: translated("Cancel"),
      attributes: [
        .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
        .foregroundColor: NSColor.white.withAlphaComponent(0.62),
      ])
    cancelBtn.target = self
    cancelBtn.action = #selector(cancel)
    cancelBtn.focusRingType = .none
    cancelBtn.translatesAutoresizingMaskIntoConstraints = false
    cancelBtn.heightAnchor.constraint(equalToConstant: 24).isActive = true
    cancelBtn.widthAnchor.constraint(equalToConstant: 288).isActive = true
    stack.addArrangedSubview(cancelBtn)

    glass.addSubview(stack)
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
      stack.topAnchor.constraint(equalTo: glass.topAnchor),
      stack.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
    ])

    let container = NSView()
    container.addSubview(glass)
    NSLayoutConstraint.activate([
      glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
      glass.trailingAnchor.constraint(equalTo: container.trailingAnchor),
      glass.topAnchor.constraint(equalTo: container.topAnchor),
      glass.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    panel.contentView = container
    container.layoutSubtreeIfNeeded()
    let fitting = stack.fittingSize
    let size = NSSize(width: max(320, ceil(fitting.width)), height: max(220, ceil(fitting.height)))

    var x = anchor.midX - size.width / 2
    x = max(screen.minX + 8, min(x, screen.maxX - size.width - 8))
    var y = anchor.minY - size.height - 8
    if y < screen.minY + 8 {
      y = min(screen.maxY - size.height - 8, anchor.maxY + 8)
    }
    panel.setFrame(NSRect(origin: NSPoint(x: round(x), y: round(y)), size: size), display: true)
    panel.orderFrontRegardless()

    globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [weak self] _ in
      Task { @MainActor in self?.dismiss() }
    }
    localMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .keyDown]
    ) { [weak self, weak anchorView] event in
      guard let self else { return event }
      if event.type == .keyDown && event.keyCode == 53 {
        self.dismiss()
        return nil
      }
      if event.type == .leftMouseDown || event.type == .rightMouseDown,
        event.window !== self.panel
      {
        // Let clicking the mic button itself toggle the launcher closed on mouseUp.
        if let anchorView, event.window === anchorView.window,
          anchorView.bounds.contains(anchorView.convert(event.locationInWindow, from: nil))
        {
          return event
        }
        self.dismiss()
      }
      return event
    }
  }

  @objc private func toggleSilent(_ sender: NSButton) {
    settings.setLiveTextOnly(sender.state == .on)
    revision = settings.revision
  }

  @objc private func pick(_ sender: NSButton) {
    let share = sender.tag == 1
    // From now on it starts this way without asking.
    let current = revision == settings.revision
    // With a model that can't look there was nothing to choose.
    if !settings.isUniversalLive || settings.imageSupport != .text { settings.rememberTalkSees(share) }
    // Only this choice may have changed since the question came up.
    let rev = current ? settings.revision : revision
    let start = onStart
    dismiss()
    start(share, rev)
  }

  @objc private func cancel() {
    dismiss()
  }

  func setInvisibleOnShare(_ hidden: Bool) {
    GlassNotch.setInvisibleOnShare(hidden, on: panel)
  }

  func dismiss() {
    guard !closed else { return }
    closed = true
    if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
    if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    globalMonitor = nil
    localMonitor = nil
    panel.orderOut(nil)
    onClose()
  }
}

extension Writer {
  func dismissLiveLauncher() {
    let current = liveLauncher
    liveLauncher = nil
    current?.dismiss()
    if dockedToHardwareNotch && !hovering {
      scheduleHoverCollapse()
    }
  }

  func chooseLiveSession() {
    if liveLauncher != nil {
      dismissLiveLauncher()
      return
    }
    let settings = Preferences.shared
    let screen = (win.screen ?? NSScreen.main)?.visibleFrame ?? win.frame
    liveLauncher = LiveLauncherPanel(
      settings: settings, anchor: win.frame, anchorView: mic, screen: screen,
      onStart: { [weak self] share, revision in
        if settings.isUniversalLive {
          self?.startUniversalLive(share: share, revision: revision)
        } else {
          self?.startNative(share: share, revision: revision)
        }
      },
      onClose: { [weak self] in
        guard let self else { return }
        self.liveLauncher = nil
        if self.dockedToHardwareNotch && !self.hovering {
          self.scheduleHoverCollapse()
        }
      })
  }

  func startNative(share: Bool, revision: Int) {
    let settings = Preferences.shared
    guard !sessionActive, settings.configured, settings.mode == .native,
      revision == settings.revision,
      !UserDefaults.standard.bool(forKey: "disableSagaVoice")
    else { return }
    if share && (!AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess()) {
      access.show()
      access.section = .talk
      return
    }
    // It sends the microphone out before Saga can check who is talking.
    guard callsMade?.allowsLiveVoice != false else {
      display(translated("Stop captions first. They can’t run together with Native Live."))
      return
    }
    // Another key can be somebody else's account. It hears nothing before Settings got a yes.
    guard settings.mayHear(settings.liveModel.provider) else {
      access.show()
      access.section = .brain
      return
    }
    access.hide()
    comeOver()
    handBackKeyboard()
    let session = NativeSession(owner: self, settings: settings, video: share)
    native = session
    caption.stringValue = translated("Starting Native Live…")
    showBar()
    session.start()
  }
}

@MainActor final class NativeSession {
  private weak var owner: Writer?
  private let settings: Preferences
  private let revision: Int
  private let model: LiveModel
  private let client: Bool
  private let silent: Bool
  private let transport = Network()
  private let peer = LivePeer()
  private var socket: LiveSocket?
  private var decoder: LiveWire.Decoder
  private var speech = LiveSpeech()
  private var midTaskSpeech = LiveSpeech()
  private var talk = LiveTalk()
  private var assistantBuffer = ""
  private var assistantFlush: Task<Void, Never>?
  private var suppressAssistantUntil: ContinuousClock.Instant?
  private var recentMidTaskCommand: (text: String, at: ContinuousClock.Instant)?
  private var turn: LiveTurn?
  private var connect: Task<Void, Never>?
  private var capture: Task<Void, Never>?
  private var dispatch: Task<Void, Never>?
  private var midTaskDispatch: Task<Void, Never>?
  private var restingStop: Task<Void, Never>?
  private var saidStop: SaidStop?
  private var queued: LiveWire.Call?
  private var fastSettling = false
  private var lastFrameSentAt: ContinuousClock.Instant?
  private var lastVerifiedFrame: String?
  private var lastVerifiedBundleID: String?
  private var closed = false
  private var viewStatus = LiveViewStatus.off
  private(set) var ready = false
  let video: Bool

  var inputMeter: LevelMeter? { ready && !closed ? socket?.meter : nil }
  /// The microphone is on, even for the services that tell us nothing about its level.
  var micOn: Bool { ready && !closed }
  var caption: String {
    let provider = model == .openAI ? "GPT-Live" : model.provider.rawValue
    if let socket, ready {
      if silent { return translated("\(provider) · Mic · Text") }
      return translated(socket.speaking ? "\(provider) · Speaking" : "\(provider) · Listening")
    }
    if video && viewStatus == .waiting { return translated("\(provider) · Preparing view") }
    if video && viewStatus != .sharing { return translated("\(provider) · View paused") }
    if silent {
      return translated(video ? "\(provider) · Screen ON · Text" : "\(provider) · Mic · Text")
    }
    return translated(video ? "\(provider) · Sharing window" : "\(provider) · Live voice")
  }

  init(owner: Writer, settings: Preferences, video: Bool) {
    self.owner = owner
    self.settings = settings
    self.video = video
    model = settings.liveModel
    revision = settings.revision
    client = settings.clientDelegation
    silent = settings.liveTextOnly
    decoder = LiveWire.Decoder(model, client: client, silent: silent)
  }

  private var active: Bool {
    !closed && owner?.native === self && settings.revision == revision && settings.configured
  }

  /// Only what this service heard before. It sits next to the rules the service follows, so nothing
  /// read from the screen goes along. Words on a page must never sound like a rule.
  private var earlier: [[String: String]] {
    owner?.conversation.recent(revision: settings.talkRevision, screen: false, live: true) ?? []
  }

  private func keepTalk(_ said: LiveTalk.Exchange?) {
    guard let said, settings.revision == revision else { return }
    owner?.rememberTalk(said, seen: video, revision: revision)
  }

  func start() {
    guard let owner, active else { return }
    peer.onLoad = { [weak self] in self?.negotiate() }
    peer.onFailure = { [weak self] in self?.fail() }
    peer.onEvent = { [weak self] in self?.receive($0) }
    owner.startup = Timer.scheduledTimer(withTimeInterval: 35, repeats: false) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.active, !self.ready else { return }
        self.fail(translated("Live connection timed out. Check your API access and network."))
      }
    }
    connect = Task { [weak self] in
      let granted = await AVCaptureDevice.requestAccess(for: .audio)
      guard let self, active, let host = self.owner?.win.contentView else { return }
      guard granted else {
        fail(translated("Allow Saga in System Settings → Privacy & Security → Microphone."))
        return
      }
      if model == .openAI && !video {
        do {
          let api = try ProviderAPI(.openAI, settings.credential(for: .openAI))
          let link = LiveSocket(
            request: try api.liveSocketRequest(),
            active: { [weak self] in self?.active == true },
            deliver: { [weak self] value in self?.receive(value) },
            failure: { [weak self] reason in self?.socketError(reason) })
          socket = link
          try link.start(client: client, silent: silent, earlier: earlier)
        } catch { socketError(error as? Stop ?? .network) }
        return
      }
      do { try peer.load(in: host) } catch { fail(translated("Couldn’t load the bundled live audio service.")) }
    }
  }

  private func socketError(_ reason: Stop) {
    switch reason {
    case .unreadable:
      fail(
        translated(
          "The audio device changed or couldn’t start. Check your mic and speakers, then restart Live."))
    case .providerEnvelope, .providerJSON:
      fail(translated("GPT-Live returned unreadable audio or a malformed session event."))
    case .network, .timeout:
      fail(translated("The GPT-Live voice connection stopped. Check your network, then start a new session."))
    default:
      fail(reason.explanation(after: []))
    }
  }

  private func negotiate() {
    connect = Task { [weak self] in
      guard let self, active else { return }
      do {
        let api = try ProviderAPI(model.provider, settings.credential(for: model.provider))
        let offer = try await peer.run(
          "return await sagaPeer.start(duplex, video, silent)",
          ["duplex": model == .duplex, "video": video, "silent": silent])
        guard active, let sdp = offer as? String else { throw Stop.changed }
        let answer = try await api.liveAnswer(
          model, client: client, video: video, duplexEffort: settings.duplexEffort,
          offer: sdp, via: transport, silent: silent, earlier: earlier)
        guard active else { throw Stop.changed }
        _ = try await peer.run("await sagaPeer.answer(sdp)", ["sdp": answer])
      } catch let reason as Stop {
        fail(reason.explanation(after: []))
      } catch {
        fail(translated("Couldn’t set up live audio. Check microphone access and WebRTC connectivity."))
      }
    }
  }

  func close() {
    guard !closed else { return }
    keepTalk(talk.take())
    closed = true
    connect?.cancel()
    dispatch?.cancel()
    restingStop?.cancel()
    saidStop = nil
    midTaskDispatch?.cancel()
    assistantFlush?.cancel()
    assistantFlush = nil
    assistantBuffer = ""
    suppressAssistantUntil = nil
    capture?.cancel()
    turn?.finish(error: .cancelled)
    transport.cancel()
    socket?.close()
    socket = nil
    peer.close()
    speech = LiveSpeech()
    midTaskSpeech = LiveSpeech()
    recentMidTaskCommand = nil
    lastFrameSentAt = nil
    lastVerifiedFrame = nil
    lastVerifiedBundleID = nil
  }

  private func fail(
    _ message: String = translated("The live connection ended. Start a new session to retry.")
  ) {
    guard !closed, owner?.native === self else { return }
    owner?.error(message)
  }

  private func receive(_ value: Payload) {
    guard active, let owner else {
      fail()
      return
    }
    switch decoder.receive(value) {
    case .failure: fail()
    case .ended:
      owner.endVoiceLog("service")
      owner.stopSession()
      owner.whisper(translated("\(model.provider.name) ended the conversation."))
    case .ready:
      guard !ready else { return }
      viewStatus = video ? .waiting : .off
      ready = true
      owner.startup?.invalidate()
      // Also when something was changed meanwhile: Settings promises these five minutes.
      // A task here needs the connection, so it may finish first.
      owner.limitVoice(taskCounts: true) { [weak self] _ in
        guard let self, !self.closed, let owner = self.owner, owner.native === self else { return }
        owner.endVoiceLog("quiet")
        owner.stopSession()
        owner.whisper(translated("I stopped listening."))
      }
      owner.showBar()
      if video { startCapture() }
    case .interrupted:
      clearAssistantBuffer()
      speech.newSentence()
      // Keep an unstarted queued call alive across trailing syllables or room noise,
      // extending the brief settlement timer so any extra spoken details merge cleanly.
      if queued != nil {
        scheduleStart()
      }
    case .saidAloud(let text):
      owner.voiceUsed = ProcessInfo.processInfo.systemUptime
      if ready, owner.run == nil, queued == nil { talk.said(text) }
    case .assistantText(let delta):
      guard silent, ready, !delta.isEmpty else { return }
      if owner.run == nil, queued == nil { talk.said(delta) }
      if owner.run != nil || queued != nil {
        clearAssistantBuffer()
        return
      }
      if let until = suppressAssistantUntil, ContinuousClock.now < until { return }
      if assistantBuffer.utf16.count + delta.utf16.count <= 1200 {
        assistantBuffer += delta
      }
      assistantFlush?.cancel()
      assistantFlush = Task { [weak self] in
        do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
        guard !Task.isCancelled else { return }
        self?.flushAssistantReply()
      }
    case .assistantDone:
      guard silent, ready else { return }
      flushAssistantReply()
    case .words(let text):
      guard ready, !text.isEmpty else { return }
      owner.voiceUsed = ProcessInfo.processInfo.systemUptime
      restingStop?.cancel()
      if saidStop?.endsListening(with: text) == true {
        owner.stopSession()
        return
      }
      if owner.run != nil {
        // An answer arrives in pieces, so a question on the screen waits for the whole of it, below.
        let asked = owner.lastOperator?.review
        asked?.overhear()
        // Halt immediately on explicit stop words without waiting for phrase settlement.
        if midTaskSpeech.append(text) {
          midTaskDispatch?.cancel()
          midTaskDispatch = nil
          stop(midTaskSpeech.take() ?? text, lastly: text)
          return
        }
        midTaskDispatch?.cancel()
        midTaskDispatch = Task { [weak self] in
          do { try await Task.sleep(for: .milliseconds(asked == nil ? 450 : 700)) } catch { return }
          // A pause isn't always the end: "Yes … but change the recipient first." While the person is
          // still talking, the question waits a little longer.
          for _ in 0..<15 where asked != nil && self?.decoder.userSpeaking == true {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
          }
          guard !Task.isCancelled, let self, active, let owner = self.owner else { return }
          let began = midTaskSpeech.began ?? .now, ended = midTaskSpeech.updated ?? .now
          guard let phrase = midTaskSpeech.take() else { return }
          if owner.run == nil {
            if case .command = LiveSpeech.classify(phrase) {
              _ = speech.append(phrase)
              if queued != nil { scheduleStart() }
            }
            return
          }
          if LiveSpeech.classify(phrase) == .stop, LiveSpeech.endsListening(phrase) {
            owner.stopSession()
            return
          }
          if let review = owner.lastOperator?.review {
            if review !== asked {
              // Another question came up meanwhile. These words were never about that one.
              review.missed()
              if LiveSpeech.classify(phrase) != .stop { return }
            } else if review.hear(phrase, began: began, ended: ended) {
              return
            }
          }
          switch LiveSpeech.classify(phrase) {
          case .backchannel:
            return
          case .stop:
            stop(phrase)
          case .command(let update):
            // Coalesced mid-task speech steers the active task in tandem instead of killing it.
            recentMidTaskCommand = (update, .now)
            owner.lastOperator?.steer(update)
          }
        }
        return
      }
      if speech.append(text) {
        owner.stopSession()
        return
      }
      if queued != nil {
        scheduleStart()
      } else {
        keepTalk(talk.heard(text))
        rest()
      }
      owner.hearLive(text)
    case .turnEnded:
      // The remote Responses backend completed a response without issuing a saga_mac
      // call while a ticket was pending. Release the stuck turn immediately instead of
      // blocking Mac controls until the 45s timeout expires.
      if let turn, turn.waitingForPlan {
        liveLog.notice("live backend ended response without tool call; releasing pending turn")
        turn.finish(error: .model)
        owner.cancelTask()
        owner.caption.stringValue = caption
        owner.showBar()
      }
    case .invalidCall(let id, let reason):
      // Recoverable malformed tool call: instruct the voice model to retry without
      // tearing down the WebRTC / WebSocket voice session.
      guard ready else { return }
      liveLog.notice("live invalid tool call: reason=\(reason, privacy: .public)")
      send(id, ["status": "retry", "reason": reason])
    case .call(let call):
      guard ready else {
        fail()
        return
      }
      if call.ticket == "start" {
        // If a previous server-side turn is stuck waiting for a remote plan and the
        // live session issued a brand-new start delegation, release the stale turn
        // and carry over the user's fresh spoken command that triggered it.
        if owner.run != nil, turn?.waitingForPlan == true {
          let pendingPhrase = midTaskSpeech.take()
          let freshRecent: String?
          if let saved = recentMidTaskCommand, ContinuousClock.now - saved.at < .seconds(8) {
            freshRecent = saved.text
          } else {
            freshRecent = nil
          }
          let carried = pendingPhrase ?? freshRecent
          liveLog.notice("replacing stale waiting live turn with new start call")
          interrupt()
          if let carried, !speech.hasWords {
            _ = speech.append(carried)
          }
        }
        if queued == nil, owner.run == nil {
          keepTalk(talk.became(aTask: true))
          queued = call
          scheduleStart()
          return
        }
      }
      if turn?.accept(call) != true {
        let isStart = call.ticket == "start"
        let hasRun = owner.run != nil
        let hasQueued = queued != nil
        let freshInstruction = PublicHomepage.withoutKeys(call.instruction).trimmingCharacters(in: .whitespacesAndNewlines)
        if isStart && hasRun && !freshInstruction.isEmpty && !Sharing.sensitive(freshInstruction) {
          recentMidTaskCommand = (freshInstruction, .now)
          owner.lastOperator?.steer(freshInstruction)
          liveLog.notice("live start call while busy routed as mid-task steering")
          send(call.id, ["status": "steered"])
          return
        }
        liveLog.notice(
          "live call rejected stale/busy: ticketStart=\(isStart, privacy: .public) hasRun=\(hasRun, privacy: .public) hasQueued=\(hasQueued, privacy: .public)"
        )
        send(call.id, ["status": "stopped", "reason": "stale or busy"])
      }
    case .ignore:
      // When Gemini Duplex signals output.transcript.stop while a start call is
      // waiting for speech settlement, tighten the timer once so action begins immediately.
      if queued != nil && !fastSettling && !decoder.userSpeaking && speech.hasWords {
        scheduleStart()
      }
    }
  }

  func cancelActiveTurn() {
    guard let turn, !turn.closed else { return }
    turn.finish(error: .cancelled)
  }

  private func stop(_ phrase: String, lastly piece: String? = nil) {
    if LiveSpeech.endsListening(phrase) {
      owner?.stopSession()
      return
    }
    interrupt()
    // "Okay, stop" can go on with "listening". "Don’t stop" can too, and means the opposite.
    let whole = LiveSpeech.classify(phrase) == .stop
    let negated = normalized(phrase).firstMatch(of: /\b(?:don['’]?t|do not|never|not)\b/) != nil
    saidStop = whole ? SaidStop(phrase) : negated ? nil : piece.map { SaidStop($0) }
  }

  /// "Avbryt" with nothing to stop ends the talk, like "cancel" does. "Avbryt mötet" goes on, so this
  /// waits a moment. In "Skriv ordet avbryt" it is only a word.
  private func rest() {
    guard LiveSpeech.classify(speech.sentence) == .stop else { return }
    restingStop = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
      guard !Task.isCancelled, let self, active, queued == nil, let owner, owner.run == nil else { return }
      owner.stopSession()
    }
  }

  private func interrupt() {
    midTaskDispatch?.cancel()
    midTaskDispatch = nil
    midTaskSpeech = LiveSpeech()
    recentMidTaskCommand = nil
    guard let turn, !turn.closed else { return }
    turn.finish(error: .cancelled)
    owner?.cancelTask()
    owner?.caption.stringValue = caption
    owner?.showBar()
  }

  // OpenAI may delegate just before the tail of the caller's transcript.
  // Debounce deltas, consume once, and fall back to call.instruction if supplied.
  private func scheduleStart() {
    dispatch?.cancel()
    let pause: Duration
    if speech.hasWords && model == .duplex && !decoder.userSpeaking {
      fastSettling = true
      pause = .milliseconds(120)
    } else {
      fastSettling = false
      pause = speech.settlement
    }
    dispatch = Task { [weak self] in
      do { try await Task.sleep(for: pause) } catch { return }
      guard !Task.isCancelled, let self, active, let call = queued, let owner else { return }
      queued = nil
      fastSettling = false
      let spoken = speech.take()
      if let spoken, LiveSpeech.classify(spoken) == .stop {
        owner.stopSession()
        return
      }
      let fallback = PublicHomepage.withoutKeys(call.instruction).trimmingCharacters(in: .whitespacesAndNewlines)
      let requestText = spoken ?? (
        !fallback.isEmpty && fallback.utf16.count <= 500 && !Sharing.sensitive(fallback)
          ? fallback : nil
      )
      guard owner.run == nil, owner.win.screen != nil, let text = requestText else {
        send(call.id, ["status": "stopped", "reason": "Ask the caller to repeat the request."])
        return
      }
      let next = LiveTurn(
        settings: settings, video: video, id: call.id,
        frame: { [weak self] jpeg in
          guard let self, active else { throw Stop.cancelled }
          try await show(jpeg)
        }, respond: { [weak self] id, result in self?.send(id, result) })
      next.updateView(viewStatus)
      recentMidTaskCommand = nil
      turn = next
      if owner.spokenPlace.wasPrivate(lately: 20) { owner.spokePrivately = true }
      owner.live(text, followup: true, turn: next)
    }
  }

  private func clearAssistantBuffer() {
    assistantFlush?.cancel()
    assistantFlush = nil
    assistantBuffer = ""
  }

  private func flushAssistantReply() {
    assistantFlush?.cancel()
    assistantFlush = nil
    let text = assistantBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
    assistantBuffer = ""
    guard silent, active, let owner, owner.run == nil, queued == nil, !text.isEmpty else { return }
    if let until = suppressAssistantUntil, ContinuousClock.now < until { return }
    // Skip routine completion chatter; trigger the subtle notch bling instead of a text bubble.
    if LiveSpeech.classify(text) == .backchannel {
      return
    }
    if CompletionFeedback.isRoutineCompletion(
      text, phase: "completed", failure: nil, hint: nil, correction: nil)
    {
      owner.triggerConfirmBling()
      return
    }
    guard !Sharing.sensitive(text) else { return }
    owner.display(text, surface: .bubble)
  }

  private func send(_ id: String, _ result: Payload) {
    guard active else { return }
    if let status = result["status"] as? String {
      if status == "verified" {
        owner?.triggerConfirmBling()
      }
      if silent, ["verified", "reply", "stopped"].contains(status) {
        clearAssistantBuffer()
        suppressAssistantUntil = ContinuousClock.now.advanced(by: .milliseconds(2500))
      }
    }
    Task { [weak self] in
      guard let self, active else { return }
      do {
        let events = try LiveWire.results(model: model, client: client, id: id, output: result)
        if let socket {
          try socket.send(events)
        } else {
          _ = try await peer.run("sagaPeer.send(events)", ["events": events])
        }
      } catch { fail() }
    }
  }

  static func canStreamFrame(
    bundleID: String,
    windowTitle: String,
    isPrivate: Bool = false,
    secureInput: Bool = IsSecureEventInputEnabled(),
    excludedBundleIDs: [String]
  ) -> Bool {
    PrivacyFilter.shouldCapture(
      bundleID: bundleID,
      windowTitle: windowTitle,
      isPrivate: isPrivate,
      secureInput: secureInput,
      excludedBundleIDs: excludedBundleIDs,
      forTask: true
    )
  }

  private func show(
    _ jpeg: String, pause: LiveViewStatus = .unavailable, bundleID: String? = nil
  ) async throws {
    guard video, active else { throw Stop.cancelled }
    if jpeg.isEmpty {
      lastVerifiedFrame = nil
      lastVerifiedBundleID = nil
      _ = try await peer.run("await sagaPeer.frame(image)", ["image": ""])
    } else {
      if jpeg != lastVerifiedFrame {
        _ = try await peer.run("await sagaPeer.frame(image)", ["image": jpeg])
        lastVerifiedFrame = jpeg
      }
      if let bundleID { lastVerifiedBundleID = bundleID }
      lastFrameSentAt = .now
    }
    let status: LiveViewStatus = jpeg.isEmpty ? pause : .sharing
    turn?.updateView(status)
    if viewStatus != status {
      viewStatus = status
      owner?.showBar()
    }
  }

  private func startCapture() {
    capture = Task { [weak self] in
      let eyes = Eyes()
      while !Task.isCancelled {
        guard let self, active else {
          self?.fail()
          return
        }
        let interval: Duration
        switch LiveCapturePacing.next(
          taskRunning: owner?.run != nil, lastFrameSentAt: lastFrameSentAt)
        {
        case .deferBriefly(let delay):
          do { try await Task.sleep(for: delay) } catch { return }
          continue
        case .capture(let nextInterval):
          interval = nextInterval
        }
        let next = ContinuousClock.now.advanced(by: interval)
        var jpeg = ""
        var pause = LiveViewStatus.unavailable
        var holdLastFrame = false
        var verifiedBundle: String?
        do {
          try MacAccess.current.requireDesktop()
          // Keep the stream blank until the reader can check a window.
          _ = try ReaderPreparation.shared.revisionForFrame()
          let excluded = settings.excludedBundleIDs
          guard let app = NSWorkspace.shared.frontmostApplication else { throw Stop.focus }
          if app == .current {
            // Saga's own notch, popover, or reply briefly took focus: hold the
            // last verified non-sensitive app frame instead of blanking to black,
            // unless secure input engaged or the previously captured app was excluded.
            let heldAllowed =
              lastVerifiedBundleID.map {
                !PrivacyFilter.isExcludedBundle($0, customExcluded: excluded)
              } ?? true
            if !Sharing.secureTyping, heldAllowed,
              let held = lastVerifiedFrame, !held.isEmpty
            {
              holdLastFrame = true
              jpeg = held
            } else {
              throw heldAllowed ? Stop.focus : Stop.sensitive
            }
          } else {
            let view = try Viewport.read(app)
            try Sharing.check(app, view)
            guard await WindowSide.settle(view.window, of: app) else { throw Stop.focus }
            let axTitle = (axValueOf(view.window, kAXTitleAttribute) as? String) ?? ""
            guard
              PrivacyFilter.shouldCaptureForeground(
                app: app, window: view.window, windowTitle: axTitle,
                excludedBundleIDs: excluded, forTask: true)
            else {
              throw Stop.sensitive
            }
            let frame = try await eyes.isolated(app, view: view, maxDimension: 1440)
            let checked = try await ScreenCheck.bounded(
              until: ContinuousClock.now.advanced(by: .seconds(5)))
            {
              try await frame.checkedJPEG(cache: .shared, excludedBundleIDs: excluded)
            }
            let currentExcluded = settings.excludedBundleIDs
            let currentFront = NSWorkspace.shared.frontmostApplication
            let heldAllowed =
              lastVerifiedBundleID.map {
                !PrivacyFilter.isExcludedBundle($0, customExcluded: currentExcluded)
              } ?? true
            if currentFront == .current, !Sharing.secureTyping, heldAllowed,
              let held = lastVerifiedFrame, !held.isEmpty
            {
              holdLastFrame = true
              jpeg = held
            } else {
              guard currentFront == app else { throw Stop.focus }
              let fresh = try Viewport.read(app)
              guard CFEqual(fresh.window, view.window), fresh.box == view.box else {
                throw Stop.changed
              }
              try Sharing.check(app, fresh)
              let freshTitle = (axValueOf(fresh.window, kAXTitleAttribute) as? String) ?? ""
              guard
                PrivacyFilter.shouldCaptureForeground(
                  app: app, window: fresh.window, windowTitle: freshTitle,
                  excludedBundleIDs: currentExcluded, forTask: true)
              else {
                throw Stop.sensitive
              }
              jpeg = checked
              verifiedBundle = app.bundleIdentifier
            }
          }
        } catch {
          pause = ReaderPreparation.shared.preparing && error as? Stop == .screenTimeout
            ? .waiting : .paused(error)
          if viewStatus != pause {
            let reason: String
            if let stop = error as? Stop {
              reason = stop.rawValue
            } else {
              let ns = error as NSError
              reason = "\(ns.domain)(\(ns.code))"
            }
            liveLog.notice(
              "live capture paused: reason=\(reason, privacy: .public) preparing=\(ReaderPreparation.shared.preparing, privacy: .public)"
            )
          }
          lastVerifiedFrame = nil
          lastVerifiedBundleID = nil
          jpeg = ""
        }
        do {
          try Task.checkCancellation()
          if !holdLastFrame {
            try await show(jpeg, pause: pause, bundleID: verifiedBundle)
          }
          try await Task.sleep(until: next, clock: .continuous)
        } catch {
          fail()
          return
        }
      }
    }
  }
}

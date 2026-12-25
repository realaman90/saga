import AVFoundation
import AppKit
import Carbon
import CoreAudio
import ScreenCaptureKit

// Hears one app. Nothing here knows about words, requests or models, and no picture is ever taken.

/// The app Saga listens to. Every tab and window of it is heard, so the name is what people see.
struct CallApp: Equatable, Sendable {
  let pid: pid_t
  let bundleID: String
  let name: String

  init(pid: pid_t, bundleID: String, name: String) {
    self.pid = pid
    self.bundleID = bundleID
    self.name = Self.short[bundleID] ?? name
  }

  init?(_ app: NSRunningApplication) {
    guard !app.isTerminated, app.processIdentifier > 0, let id = app.bundleIdentifier, !id.isEmpty
    else { return nil }
    self.init(pid: app.processIdentifier, bundleID: id, name: app.localizedName ?? id)
  }

  private static let short = [
    "us.zoom.xos": "Zoom", "com.google.Chrome": "Chrome", "com.microsoft.teams2": "Teams",
    "com.microsoft.edgemac": "Edge", "com.brave.Browser": "Brave",
  ]
  private static let callApps = [
    "us.zoom.xos", "com.microsoft.teams2", "com.microsoft.teams", "com.apple.FaceTime",
    "com.cisco.webexmeetingsapp", "com.webex.meetingmanager", "net.whatsapp.WhatsApp",
    "com.skype.skype", "com.hnc.Discord", "com.tinyspeck.slackmacgap",
  ]
  private static let browsers = [
    "com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser",
    "org.mozilla.firefox", "company.thebrowser.Browser", "company.thebrowser.dia",
    "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
  ]

  var isBrowser: Bool { Self.browsers.contains(bundleID) }

  /// "This call" is the call app in front, or a browser in front that is making sound, or the only
  /// call app that is making sound, or the browser in front, or the only call app there is.
  static func meant(front: CallApp?, running: [CallApp], playing: (CallApp) -> Bool) -> CallApp? {
    if let front, callApps.contains(front.bundleID) { return front }
    // A call in Chrome, while a voice message plays in Slack behind it.
    if let front, front.isBrowser, playing(front) { return front }
    let calls = running.filter { callApps.contains($0.bundleID) }
    let loud = calls.filter(playing)
    if loud.count == 1 { return loud[0] }
    if let front, front.isBrowser { return front }
    if calls.count == 1 { return calls[0] }
    // Another app only when there is something to hear in it.
    return front.flatMap { playing($0) ? $0 : nil }
  }

  /// A browser and some call apps play their sound from a helper: a program inside the app's own
  /// folder that the app started. A name that looks like it proves nothing.
  func includes(_ other: pid_t) -> Bool {
    if other == pid { return true }
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(other, PROC_PIDTBSDINFO, 0, &info, size) == size,
      pid_t(bitPattern: info.pbi_ppid) == pid,
      let folder = NSRunningApplication(processIdentifier: pid)?.bundleURL?.resolvingSymlinksInPath()
    else { return false }
    var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(other, &path, UInt32(path.count)) > 0 else { return false }
    return Self.isInside(String(cString: path), folder: folder.path)
  }

  static func isInside(_ path: String, folder: String) -> Bool { path.hasPrefix(folder + "/") }

  @MainActor static func meant() -> CallApp? {
    let own = ProcessInfo.processInfo.processIdentifier
    let running = NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular && $0.processIdentifier != own
    }
    let front =
      NSWorkspace.shared.frontmostApplication.flatMap { $0.processIdentifier == own ? nil : $0 }
      ?? VisionAnchors.frontmostNonSagaWindowSnapshot().flatMap {
        NSRunningApplication(processIdentifier: $0.ownerPID)
      }
    let playing = Room.players() ?? []
    return meant(front: front.flatMap(CallApp.init), running: running.compactMap(CallApp.init)) {
      app in playing.contains(where: app.includes)
    }
  }
}

/// A moment of an app's sound. It has its own type so it cannot be handed to anything that takes
/// the microphone: a speech session, a live provider or a request.
struct CallSound: Sendable {
  /// 24 kHz, one channel. Only the caption recognisers read this. `CallCaptionsChecks` fails the
  /// build when another file does.
  let samplesForCaptions: [Int16]
  /// The exact time it was played, on the Mac's own clock.
  let start: TimeInterval
  let end: TimeInterval
  /// How loud its loudest side was, on the scale of the samples. This answers "could the microphone
  /// have heard this?".
  let level: Double

  init(
    _ samples: [Int16], start: TimeInterval? = nil, end: TimeInterval, level: Double? = nil
  ) {
    samplesForCaptions = samples
    // Never longer than the sound that is really in it. A hole must not look like silence.
    let length = Double(samples.count) / Double(LivePCM.rate)
    self.start = max(start ?? end - length, end - length - 0.02)
    self.end = end
    let energy = samples.reduce(0.0) { $0 + Double($1) * Double($1) }
    self.level = level ?? (samples.isEmpty ? 0 : (energy / Double(samples.count)).squareRoot())
  }
}

/// Why listening ended, or could not start. `text` is what the person reads.
enum CallEnding: Error, Equatable {
  case asked, timeUp, asleep, locked, quit(String), blocked(String), privateWindow, cannotCheck
  /// The browser did not answer. Nothing is written down until it does.
  case unreadable
  case needsScreenAccess, needsSpeechAccess, noApp, soundFailed, speechFailed, settingsChanged
  case needsLanguage(String), noLanguage(String), needsYes(String), liveVoice

  var text: String? {
    switch self {
    case .asked: return nil
    case .timeUp: return translated("Captions stopped after two hours.")
    case .asleep, .locked: return translated("Captions stopped when your Mac locked.")
    case .quit(let app): return translated("\(app) closed, so captions stopped.")
    case .blocked(let app): return translated("Saga doesn’t listen to \(app).")
    case .privateWindow: return translated("Saga doesn’t listen while a private window is open.")
    case .cannotCheck: return translated("Allow Accessibility, so Saga can stay out of private windows.")
    case .unreadable: return translated("Saga couldn’t see if a private window is open. Try again.")
    case .needsScreenAccess: return translated("Allow Screen & System Audio Recording to hear the call.")
    case .needsSpeechAccess: return translated("Allow Speech Recognition to caption the call.")
    case .noApp: return translated("Open the call first.")
    case .soundFailed: return translated("The call’s sound stopped. Try again.")
    case .speechFailed: return translated("Captions couldn’t keep going. Try again.")
    case .settingsChanged: return translated("Speech settings changed, so captions stopped.")
    case .needsLanguage(let name): return translated("\(name) needs a download first.")
    case .noLanguage(let name): return translated("This Mac can’t caption \(name).")
    case .needsYes(let provider): return translated("\(provider) would hear the other people too.")
    case .liveVoice: return translated("Turn off Native Live first.")
    }
  }
}

/// Checked before listening starts and every second after that.
enum CallAppCheck {
  static func allowed(
    _ app: CallApp, titles: [String], excluded: [String],
    own: pid_t = ProcessInfo.processInfo.processIdentifier
  ) -> CallEnding? {
    guard app.pid != own, !Sharing.protectedApp(app.bundleID),
      !PrivacyFilter.isExcludedBundle(app.bundleID, customExcluded: excluded)
    else { return .blocked(app.name) }
    return titles.contains(where: PrivacyFilter.isPrivateWindowTitle) ? .privateWindow : nil
  }

  static func locked(
    _ session: [String: Any]? = CGSessionCopyCurrentDictionary() as? [String: Any]
  ) -> Bool {
    guard let session else { return true }
    return session["CGSSessionScreenIsLocked"] as? Bool == true
      || session[kCGSessionOnConsoleKey as String] as? Bool != true
  }
}

/// Watches the chosen app while Saga listens to it. A sound filter covers every window of an app,
/// so one private window is enough to stop.
@MainActor final class CallAppWatch {
  private let app: CallApp
  private var plain = [(window: AXUIElement, looks: Int)]()

  init(_ app: CallApp) { self.app = app }

  func problem() -> CallEnding? {
    guard let running = NSRunningApplication(processIdentifier: app.pid), !running.isTerminated,
      running.bundleIdentifier == app.bundleID
    else { return .quit(app.name) }
    let excluded = Preferences.shared.excludedBundleIDs
    let rows =
      CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    let titles = rows.compactMap { row -> String? in
      guard (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.pid else { return nil }
      return row[kCGWindowName as String] as? String
    }
    if let problem = CallAppCheck.allowed(app, titles: titles, excluded: excluded) { return problem }
    let browser = app.isBrowser || WindowSide.isBrowser(running)
    guard AXIsProcessTrusted() else { return browser ? .cannotCheck : nil }
    let problem = privateWindow(running, excluded: excluded)
    // Only a browser can hide a private window from the check above.
    return problem == .unreadable && !browser ? nil : problem
  }

  /// Some browsers only say "Private" in the toolbar. A window never changes sides, but its toolbar
  /// can be late, so each one is looked at a few times.
  private func privateWindow(_ running: NSRunningApplication, excluded: [String]) -> CallEnding? {
    let root = AXUIElementCreateApplication(app.pid)
    AXUIElementSetMessagingTimeout(root, 0.15)
    func typingSecret() -> Bool {
      IsSecureEventInputEnabled()
        || child(root, kAXFocusedUIElementAttribute)
          .map { axValueOf($0, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole } ?? false
    }
    guard let windows = axValueOf(root, kAXWindowsAttribute) as? [AXUIElement] else {
      return .unreadable
    }
    plain.removeAll { old in !windows.contains { CFEqual($0, old.window) } }
    var problem: CallEnding?
    for window in windows {
      let known = plain.firstIndex { CFEqual($0.window, window) }
      if let known, plain[known].looks >= 3 { continue }
      let title = axValueOf(window, kAXTitleAttribute) as? String ?? ""
      if PrivacyFilter.isPrivateWindowTitle(title) { return .privateWindow }
      // A window that does not answer looks the same as one without a private sign.
      func answers() -> Bool {
        AXUIElementSetMessagingTimeout(window, 0.15)
        return (axValueOf(window, kAXChildrenAttribute) as? [AXUIElement])?.isEmpty == false
      }
      guard answers() else {
        problem = .unreadable
        continue
      }
      // An empty title on purpose: words such as "password" in a title do not make sound private.
      if PrivacyFilter.shouldCaptureForeground(
        app: running, window: window, windowTitle: "", excludedBundleIDs: excluded)
      {
        guard answers() else {
          problem = .unreadable
          continue
        }
        if let known { plain[known].looks += 1 } else { plain.append((window, 1)) }
      } else if typingSecret() || PrivacyFilter.couldNotTell {
        // The shared check also says no while a password is being typed, and to a browser that is too
        // slow to answer. Neither says that a window is private.
        problem = .unreadable
      } else {
        return .privateWindow
      }
    }
    return problem
  }
}

/// Tells when the Mac goes to sleep, locks, or switches to another person's account.
@MainActor final class SleepWatch {
  private var tokens = [(NotificationCenter, NSObjectProtocol)]()

  init(
    workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
    system: NotificationCenter = DistributedNotificationCenter.default(),
    _ gone: @escaping @MainActor (CallEnding) -> Void
  ) {
    let events: [(NotificationCenter, Notification.Name, CallEnding)] = [
      (workspace, NSWorkspace.willSleepNotification, .asleep),
      (workspace, NSWorkspace.sessionDidResignActiveNotification, .locked),
      (system, Notification.Name("com.apple.screenIsLocked"), .locked),
    ]
    for (center, name, ending) in events {
      tokens.append(
        (
          center,
          center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { gone(ending) }
          }
        ))
    }
  }

  func stop() {
    tokens.forEach { $0.removeObserver($1) }
    tokens.removeAll()
  }
}

/// Where the call's sound comes from. Tests play made-up sound through the same door.
@MainActor protocol CallSoundSource: AnyObject {
  func start(
    _ app: CallApp, sound: @escaping @Sendable (CallSound) -> Void,
    ended: @escaping @Sendable (CallEnding) -> Void
  ) async throws
  func stop()
}

@MainActor final class SystemAudio: CallSoundSource {
  private var stream: SCStream?
  private var output: SoundOutput?
  private var turn = 0

  static func configuration() -> SCStreamConfiguration {
    let c = SCStreamConfiguration()
    c.capturesAudio = true
    c.excludesCurrentProcessAudio = true
    c.sampleRate = 48_000
    // Both sides, because mixing them can hide a sound that people do hear.
    c.channelCount = 2
    // macOS always prepares a picture. Nobody receives it, so make it tiny and rare.
    c.width = 2
    c.height = 2
    c.minimumFrameInterval = CMTime(value: 60, timescale: 1)
    c.showsCursor = false
    return c
  }

  func start(
    _ app: CallApp, sound: @escaping @Sendable (CallSound) -> Void,
    ended: @escaping @Sendable (CallEnding) -> Void
  ) async throws {
    stop()
    let mine = turn
    guard CGPreflightScreenCaptureAccess() else { throw CallEnding.needsScreenAccess }
    let content = try await Self.content()
    guard mine == turn else { throw CallEnding.asked }
    // Exactly this process. Another app with a similar name is not the one that was chosen.
    guard
      let chosen = content.applications.first(where: {
        $0.processID == app.pid && $0.bundleIdentifier == app.bundleID
      }), let display = content.displays.first
    else { throw CallEnding.noApp }
    let output = SoundOutput(sound: sound, ended: ended)
    // Known before it starts, so a stop in between closes it at once.
    self.output = output
    let stream = SCStream(
      filter: SCContentFilter(display: display, including: [chosen], exceptingWindows: []),
      configuration: Self.configuration(), delegate: output)
    self.stream = stream
    do {
      try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: output.queue)
      try await stream.startCapture()
    } catch {
      output.close()
      if mine == turn { self.stream = nil }
      throw (error as NSError).code == SCStreamError.userDeclined.rawValue
        ? CallEnding.needsScreenAccess : CallEnding.soundFailed
    }
    // Stop can arrive while macOS is still starting the stream.
    guard mine == turn else {
      output.close()
      try? await stream.stopCapture()
      throw CallEnding.asked
    }
  }

  /// macOS sometimes never answers when two programs ask for this list at the same moment. Asking
  /// again works.
  private static func content() async throws -> SCShareableContent {
    for _ in 0..<3 {
      do {
        return try await ScreenCheck.bounded(until: .now.advanced(by: .seconds(3))) {
          try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        }
      } catch Stop.screenTimeout { continue } catch { break }
    }
    throw CallEnding.soundFailed
  }

  func stop() {
    turn += 1
    output?.close()
    output = nil
    if let stream {
      self.stream = nil
      Task { try? await stream.stopCapture() }
    }
  }
}

/// Runs on its own queue. Hands over a tenth of a second at a time, so the rest of the app wakes
/// ten times a second and not fifty.
final class SoundOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  let queue = DispatchQueue(label: "com.realaman90.saga.call-sound", qos: .userInitiated)
  private let lock = NSLock()
  private var sound: (@Sendable (CallSound) -> Void)?
  private var ended: (@Sendable (CallEnding) -> Void)?
  private var converter: AVAudioConverter?
  private var waiting = [Int16]()
  private var since: TimeInterval = 0, until: TimeInterval = 0
  private var level = 0.0

  init(
    sound: @escaping @Sendable (CallSound) -> Void,
    ended: @escaping @Sendable (CallEnding) -> Void
  ) {
    self.sound = sound
    self.ended = ended
  }

  func close() {
    lock.lock()
    sound = nil
    ended = nil
    lock.unlock()
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    if type == .audio { take(buffer) }
  }

  func take(_ buffer: CMSampleBuffer) {
    guard buffer.isValid, buffer.numSamples > 0 else { return }
    lock.lock()
    let send = sound
    lock.unlock()
    guard let send, let (samples, loud) = try? convert(buffer) else { return }
    // The Mac's own clock, the same one the microphone's times use.
    let began = buffer.presentationTimeStamp.seconds
    // A piece went missing. What came before it is handed over by itself, so the hole stays a hole.
    if !waiting.isEmpty, abs(began - until) > 0.002 { hand(send) }
    if waiting.isEmpty { since = began }
    until = began + Double(buffer.numSamples) / (converter?.inputFormat.sampleRate ?? 48_000)
    waiting.append(contentsOf: samples)
    level = max(level, loud)
    if waiting.count >= LivePCM.rate / 10 { hand(send) }
  }

  private func hand(_ send: @Sendable (CallSound) -> Void) {
    send(CallSound(waiting, start: since, end: until, level: level))
    waiting.removeAll(keepingCapacity: true)
    level = 0
  }

  /// One channel for the recogniser, and how loud the loudest one was.
  private func convert(_ buffer: CMSampleBuffer) throws -> ([Int16], Double) {
    guard let description = buffer.formatDescription else { throw Stop.unreadable }
    let format = AVAudioFormat(cmAudioFormatDescription: description)
    return try buffer.withAudioBufferList { list, _ in
      guard
        let pcm = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list.unsafePointer)
      else { throw Stop.unreadable }
      let (mono, level) = try Self.mix(pcm)
      // The format can change when the Mac switches to other speakers or headphones.
      if converter?.inputFormat != mono.format {
        converter = try LivePCM.inputConverter(from: mono.format)
      }
      guard let converter else { throw Stop.unreadable }
      let samples = try LivePCM.convert(mono, using: converter).withUnsafeBytes {
        Array($0.bindMemory(to: Int16.self))
      }
      return (samples, level)
    }
  }

  static func mix(_ pcm: AVAudioPCMBuffer) throws -> (AVAudioPCMBuffer, level: Double) {
    let count = Int(pcm.frameLength), sides = Int(pcm.format.channelCount)
    guard count > 0, sides > 0, let from = pcm.floatChannelData,
      let format = AVAudioFormat(standardFormatWithSampleRate: pcm.format.sampleRate, channels: 1),
      let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: pcm.frameLength),
      let to = mono.floatChannelData?[0]
    else { throw Stop.unreadable }
    mono.frameLength = pcm.frameLength
    for i in 0..<count { to[i] = 0 }
    var level = 0.0
    for side in 0..<sides {
      var energy = 0.0
      for i in 0..<count {
        let value = from[side][i * pcm.stride]
        energy += Double(value) * Double(value)
        to[i] += value / Float(sides)
      }
      level = max(level, (energy / Double(count)).squareRoot() * 32_767)
    }
    return (mono, level)
  }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    lock.lock()
    let tell = ended
    lock.unlock()
    // The person can end it from the menu bar too. That is a stop, not a fault.
    tell?((error as NSError).code == SCStreamError.userStopped.rawValue ? .asked : .soundFailed)
  }
}

import AppKit
import CoreAudio
import Foundation

// Protects the microphone during a call. On speakers it hears the caller too, so words that arrive
// there may not be the person's own. When it is not sure, nothing happens.

/// Where the call's sound comes out.
struct HearingRoute: Equatable, Sendable {
  /// `head` is only for things that can be nothing else.
  enum Kind { case head, room, unknown }

  let kind: Kind
  let devices: [String]
  /// The sound can come out a second or more later, as with AirPlay. Then silence now says nothing
  /// about what the microphone hears now.
  let late: Bool

  /// A call app can play somewhere else than the Mac's own choice, so every device that is running
  /// counts, and one in the room is enough. Something that cannot be read is never left out.
  static func current() -> HearingRoute {
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard let chosen = value(system, kAudioHardwarePropertyDefaultOutputDevice),
      let all = list(system, kAudioHardwarePropertyDevices)
    else { return HearingRoute(kinds: [.unknown], devices: [], late: true) }
    let playing = all.filter { device in
      guard !isOwn(device) else { return false }
      let streams = list(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
      return streams?.isEmpty != true
        && (device == chosen || value(device, kAudioDevicePropertyDeviceIsRunningSomewhere) != 0)
    }
    return HearingRoute(
      kinds: playing.map(kind),
      devices: playing.map { text($0, kAudioDevicePropertyDeviceUID) ?? String($0) }.sorted(),
      late: playing.contains { isLate(value($0, kAudioDevicePropertyTransportType)) })
  }

  /// Only what is known to be quick counts as quick.
  static func isLate(_ transport: UInt32?) -> Bool {
    ![
      kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeHDMI,
      kAudioDeviceTransportTypeDisplayPort,
    ].contains(transport ?? 0)
  }

  /// Saga's own microphone can add a private device that joins others together. Nobody else can see
  /// or use a private one, so the call never plays there.
  fileprivate static func isOwn(_ device: AudioObjectID) -> Bool {
    guard value(device, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeAggregate
    else { return false }
    var place = address(kAudioAggregateDevicePropertyComposition)
    var parts: Unmanaged<CFDictionary>?
    var size = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
    guard AudioObjectGetPropertyData(device, &place, 0, nil, &size, &parts) == noErr,
      let made = parts?.takeRetainedValue() as? [String: Any]
    else { return false }
    return (made[kAudioAggregateDeviceIsPrivateKey] as? NSNumber)?.boolValue == true
  }

  init(kinds: [Kind], devices: [String], late: Bool = false) {
    self.late = late
    kind =
      kinds.contains(.room)
      ? .room : kinds.isEmpty || kinds.contains(.unknown) ? .unknown : .head
    self.devices = devices
  }

  /// What the device says it is. Loudspeakers can be plugged into the Mac's headphone socket or into
  /// a small adapter that calls itself headphones, and many devices say nothing useful. Those stay
  /// unknown. A wireless headset or a USB headset is one piece.
  static func kind(terminal: UInt32?, transport: UInt32?) -> Kind {
    // 0x0302 and 0x0402 are the USB codes for headphones and headsets.
    let head = terminal == kAudioStreamTerminalTypeHeadphones || terminal == 0x0302
    switch transport {
    case kAudioDeviceTransportTypeBuiltIn: return head || terminal == nil ? .unknown : .room
    case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
      return head || terminal == 0x0402 ? .head : .unknown
    case kAudioDeviceTransportTypeUSB: return terminal == 0x0402 ? .head : .unknown
    default: return .unknown
    }
  }

  private static func kind(_ device: AudioObjectID) -> Kind {
    let transport = value(device, kAudioDevicePropertyTransportType)
    let streams = list(device, kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput) ?? []
    let kinds = streams.map {
      kind(terminal: value($0, kAudioStreamPropertyTerminalType), transport: transport)
    }
    return HearingRoute(kinds: kinds, devices: []).kind
  }

  fileprivate static func address(
    _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
  ) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
      mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
  }

  fileprivate static func value(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector)
    -> UInt32?
  {
    var place = address(selector, kAudioObjectPropertyScopeGlobal)
    var value: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    return AudioObjectGetPropertyData(object, &place, 0, nil, &size, &value) == noErr ? value : nil
  }

  /// Nil when it cannot be read, which is not the same as empty.
  fileprivate static func list(
    _ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
  ) -> [AudioObjectID]? {
    var place = address(selector, scope)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &place, 0, nil, &size) == noErr else { return nil }
    guard size > 0 else { return [] }
    var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(object, &place, 0, nil, &size, &ids) == noErr else { return nil }
    return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
  }

  fileprivate static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector)
    -> String?
  {
    var place = address(selector, kAudioObjectPropertyScopeGlobal)
    var text: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(object, &place, 0, nil, &size, &text) == noErr else { return nil }
    return text?.takeRetainedValue() as String?
  }
}

/// What can be heard around the Mac at one moment.
struct Room: Equatable, Sendable {
  let route: HearingRoute
  /// Another app is playing. Saga does not listen to that one, so nobody knows what it says.
  let others: Bool

  static func now(_ app: CallApp) -> Room {
    let route = HearingRoute.current()
    guard route.kind != .head else { return Room(route: route, others: false) }
    let own = ProcessInfo.processInfo.processIdentifier
    let others = players()?.contains { $0 != own && !app.includes($0) }
    return Room(route: route, others: others ?? true)
  }

  /// The programs that play sound right now. It says who, and nothing about what. Nil when one of
  /// them cannot be read.
  static func players() -> [pid_t]? {
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard let list = HearingRoute.list(system, kAudioHardwarePropertyProcessObjectList), !list.isEmpty
    else { return nil }
    var found = [pid_t]()
    for process in list {
      guard let plays = HearingRoute.value(process, kAudioProcessPropertyIsRunningOutput) else {
        return nil
      }
      guard plays != 0 else { continue }
      guard let pid = HearingRoute.value(process, kAudioProcessPropertyPID) else { return nil }
      found.append(pid_t(bitPattern: pid))
    }
    return found
  }
}

/// The programs that use the microphone right now.
enum CallRoomPrograms {
  static func listening() -> [pid_t] {
    let system = AudioObjectID(kAudioObjectSystemObject)
    return (HearingRoute.list(system, kAudioHardwarePropertyProcessObjectList) ?? []).compactMap {
      guard HearingRoute.value($0, kAudioProcessPropertyIsRunningInput).map({ $0 != 0 }) == true
      else { return nil }
      return HearingRoute.value($0, kAudioProcessPropertyPID).map(pid_t.init(bitPattern:))
    }
  }
}

/// The moments at which something about the sound around the Mac changed. Written from macOS's own
/// thread, so a change is known here before any words about it can arrive.
final class RoomChanges: @unchecked Sendable {
  private let lock = NSLock()
  private var times = [TimeInterval]()
  private var darkSince: TimeInterval?
  private var dark = [(from: TimeInterval, to: TimeInterval)]()

  func mark(_ at: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    lock.lock()
    defer { lock.unlock() }
    times.append(at)
    if times.count > 4_000 { times.removeFirst(2_000) }
  }
  /// macOS does not tell, so nothing can be proven about that time, also not afterwards.
  func lose(_ lost: Bool, _ at: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    lock.lock()
    defer { lock.unlock() }
    if lost {
      darkSince = darkSince ?? at
    } else if let since = darkSince {
      dark = dark.suffix(200) + [(since, at)]
      darkSince = nil
    }
  }
  func any(from: TimeInterval, to: TimeInterval) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return times.contains { $0 >= from && $0 <= to } || (times.first ?? 0) > to
      || darkSince.map { $0 <= to } ?? false || dark.contains { $0.from <= to && $0.to >= from }
  }
}

/// Lets macOS tell when a program starts or stops playing, and when the sound moves to another
/// device. Looking now and then would miss a sound that comes and goes between two looks.
final class RoomWatch: @unchecked Sendable {
  private enum News { case sound, devices, moved, restarted }
  private let app: CallApp
  private let changes: RoomChanges
  /// True when a device came, went or was plugged into something.
  private let tell: @Sendable (_ moved: Bool) -> Void
  private let queue = DispatchQueue(label: "com.realaman90.saga.room", qos: .userInitiated)
  private var known = Set<AudioObjectID>()
  private var devices = Set<AudioObjectID>()
  private var removals = [AudioObjectID: [() -> Void]]()
  private var stopped = false
  private var deaf = false

  init(_ app: CallApp, _ changes: RoomChanges, tell: @escaping @Sendable (Bool) -> Void) {
    self.app = app
    self.changes = changes
    self.tell = tell
  }

  /// Returns once every program and device that exists now is being watched.
  func begin() {
    queue.sync {
      changes.lose(false)
      attach()
    }
  }

  func stop() {
    queue.async { [self] in
      stopped = true
      detach()
    }
  }

  private func attach() {
    let system = AudioObjectID(kAudioObjectSystemObject)
    for (selector, news) in [
      (kAudioHardwarePropertyProcessObjectList, News.sound), (kAudioHardwarePropertyDevices, .devices),
      (kAudioHardwarePropertyDefaultOutputDevice, .moved),
      (kAudioHardwarePropertyServiceRestarted, .restarted),
    ] { listen(system, HearingRoute.address(selector), news) }
    follow()
  }

  private func detach() {
    removals.values.joined().forEach { $0() }
    removals.removeAll()
    known.removeAll()
  }

  private func changed(_ news: News) {
    guard !stopped else { return }
    changes.mark()
    let before = devices
    if news == .restarted {
      // macOS forgets everybody who was listening.
      detach()
      attach()
    } else {
      follow()
    }
    tell(news == .moved || news == .restarted || devices != before)
  }

  private func listen(_ object: AudioObjectID, _ place: AudioObjectPropertyAddress, _ news: News) {
    var place = place
    let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.changed(news) }
    guard AudioObjectAddPropertyListenerBlock(object, &place, queue, block) == noErr else {
      // Something that is gone already was in the list, and that change is marked.
      if HearingRoute.value(object, kAudioObjectPropertyClass) != nil {
        deaf = true
        changes.lose(true)
      }
      return
    }
    removals[object, default: []].append { [queue] in
      var place = place
      AudioObjectRemovePropertyListenerBlock(object, &place, queue, block)
    }
  }

  private func follow() {
    guard !stopped else { return }
    let system = AudioObjectID(kAudioObjectSystemObject)
    guard let programs = HearingRoute.list(system, kAudioHardwarePropertyProcessObjectList),
      let outputs = HearingRoute.list(system, kAudioHardwarePropertyDevices)?.filter({
        !HearingRoute.isOwn($0)
      })
    else {
      changes.lose(true)
      queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.follow() }
      return
    }
    let all = Set(programs + outputs)
    for gone in known.subtracting(all) { removals.removeValue(forKey: gone)?.forEach { $0() } }
    let new = all.subtracting(known)
    known = all
    devices = Set(outputs)
    let own = ProcessInfo.processInfo.processIdentifier
    for program in programs where new.contains(program) {
      // The call's own sound is heard, and Saga's own voice has its own check.
      let pid = HearingRoute.value(program, kAudioProcessPropertyPID).map(pid_t.init(bitPattern:))
      if let pid, pid == own || app.includes(pid) { continue }
      // Everything it tells. The start of a sound does not arrive under the name one would expect.
      listen(
        program,
        AudioObjectPropertyAddress(
          mSelector: kAudioObjectPropertySelectorWildcard,
          mScope: kAudioObjectPropertyScopeWildcard,
          mElement: kAudioObjectPropertyElementWildcard), .sound)
    }
    for device in outputs where new.contains(device) {
      for (selector, news) in [
        (kAudioDevicePropertyDeviceIsRunningSomewhere, News.sound),
        (kAudioDevicePropertyStreams, .moved), (kAudioDevicePropertyDataSource, .moved),
        (kAudioDevicePropertyJackIsConnected, .moved),
      ] {
        for scope in [kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyScopeOutput] {
          listen(device, HearingRoute.address(selector, scope), news)
        }
      }
    }
    // It could have started before anybody was watching it.
    if !new.isEmpty { changes.mark() }
    if !deaf { changes.lose(false) }
  }
}

/// Words that are known to be the person's own: they typed them, or the guard let them through.
/// Anything that can act should take this and not a plain `String`.
struct OwnWords: Equatable, Sendable {
  let text: String
  init(typed: String) { text = typed }
  fileprivate init(_ said: SpokenWords) { text = said.text }
  /// Everything that was said while the key was down. Each part was checked before.
  static func joined(_ parts: [OwnWords]) -> OwnWords {
    OwnWords(typed: parts.map(\.text).joined(separator: " "))
  }
}

/// Decides whether something the microphone heard was the person.
///
/// During a call it only says yes with proof: the sound was on somebody's head the whole time, or
/// the room was silent the whole time. Anything that is missing, late or unclear is not proof.
@MainActor final class CallGuard {
  enum Verdict: Equatable {
    case yours(OwnWords)
    /// The caller said it. Drop it without a word.
    case echo
    /// Ask "Was that you?" and do nothing until a click.
    case unsure
    /// An approval, on speakers. Only a click counts.
    case needsClick
  }
  /// `told` is what the person said about a device that the Mac cannot judge.
  enum Wear { case proven, told, no }

  /// How long times and sounds are kept to compare with. A cloud recogniser can hand over words
  /// half a minute after they were said.
  static let memory: TimeInterval = 60
  /// How long the words themselves are kept after captions stop.
  static let wordsAfterStop: Duration = .seconds(5)
  /// Sound needs a moment from the speaker to the microphone, and the edges of a word are vague.
  private static let before: TimeInterval = 0.35, after: TimeInterval = 0.15
  /// The most time between two looks at the room that still counts as watching it.
  private static let blink: TimeInterval = 1.7
  /// News from macOS about a change takes about 0.03 seconds.
  private static let news: TimeInterval = 0.2
  /// Loud enough to be sure that Saga really hears this app.
  private static let voice = 50.0
  /// The most that still counts as silence. Speech this soft is lost in any room.
  private static let hush = 16.0

  private struct Sound { let from, to: TimeInterval; let level: Double }
  private struct Said { let from, to: TimeInterval; let words: CallWords; let final: Bool }
  private struct Look {
    let began, done: TimeInterval
    let kind: HearingRoute.Kind
    let wear: Wear
    let others: Bool
  }

  typealias Watch =
    @Sendable (CallApp, RoomChanges, _ tell: @escaping @Sendable (_ moved: Bool) -> Void) -> RoomWatch?

  let changes = RoomChanges()
  private let look: @Sendable (CallApp) -> Room
  private let watch: Watch
  private let clock: () -> TimeInterval
  private let pace: Duration?
  private let pause: Duration
  private var app: CallApp?
  private var sessions = [(from: TimeInterval, to: TimeInterval?)]()
  private var sounds = [Sound]()
  private var loudest = 0.0
  private var said = [Said]()
  private var looks = [Look]()
  private var devices = [String]()
  private var trusted: [String]?
  private var lastQuestion: TimeInterval = -.infinity
  private var watching: Task<Void, Never>?
  private var roomWatch: RoomWatch?
  private var forgetting: Task<Void, Never>?
  private var line: Task<Void, Never>?
  private var inLine = 0
  private var round = 0

  /// `pace` nil means nobody looks by itself, for tests.
  init(
    look: @escaping @Sendable (CallApp) -> Room = { Room.now($0) },
    watch: @escaping Watch = { app, changes, tell in
      let watch = RoomWatch(app, changes, tell: tell)
      watch.begin()
      return watch
    },
    clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
    pace: Duration? = .milliseconds(500), pause: Duration = .milliseconds(250)
  ) {
    self.look = look
    self.watch = watch
    self.clock = clock
    self.pace = pace
    self.pause = pause
  }

  /// True unless the call can only be heard on headphones.
  var isCareful: Bool { looks.last.map { $0.wear == .no } ?? true }
  /// The devices that may be headphones, when the Mac cannot tell. Its own speakers never are.
  var maybeHeadphones: [String]? { looks.last?.kind == .unknown ? devices : nil }

  // MARK: What the call plays

  /// Returns after the first look at the room.
  func begin(_ app: CallApp) async {
    end()
    forgetting?.cancel()
    round += 1
    let mine = round
    self.app = app
    sessions.append((clock(), nil))
    // Loudspeakers can be in the socket this time.
    trusted = nil
    looks.removeAll()
    lastQuestion = -.infinity
    restart()
    // From here on every change is known. Only then does a look say something about later.
    let room = await Task.detached(priority: .userInitiated) { [watch, changes] in
      watch(app, changes) { [weak self] moved in
        Task { @MainActor in
          guard let self, self.round == mine else { return }
          if moved { self.trusted = nil }
          await self.lookNow()
        }
      }
    }.value
    guard mine == round, sessions.last?.to == nil else {
      room?.stop()
      return
    }
    roomWatch = room
    await lookNow()
    guard let pace, mine == round, sessions.last?.to == nil else { return }
    watching = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: pace)
        guard !Task.isCancelled else { return }
        await self?.lookNow()
      }
    }
  }

  private func lookNow() async {
    guard let app, sessions.last?.to == nil else { return }
    let mine = round
    let began = clock()
    let room = await Task.detached(priority: .userInitiated) { [look] in look(app) }.value
    // A slow look belongs to the call it was made for, never to the next one.
    guard mine == round, sessions.last?.to == nil else { return }
    see(room, began: began, done: clock())
  }

  /// The sound starts again. Until something is heard, silence proves nothing.
  func restart() { loudest = 0 }

  /// Words can still arrive from the microphone after captions stop. The caller's words are thrown
  /// away almost at once. When there was sound is kept a little longer.
  func end() {
    watching?.cancel()
    watching = nil
    roomWatch?.stop()
    roomWatch = nil
    app = nil
    guard let last = sessions.last, last.to == nil else { return }
    round += 1
    sessions[sessions.count - 1].to = clock()
    forgetting?.cancel()
    forgetting = Task { [weak self] in
      try? await Task.sleep(for: Self.wordsAfterStop)
      guard !Task.isCancelled else { return }
      self?.said.removeAll()
      try? await Task.sleep(for: .seconds(Self.memory))
      guard !Task.isCancelled, let self else { return }
      self.sounds.removeAll()
      self.looks.removeAll()
    }
  }

  func see(_ room: Room, began: TimeInterval, done: TimeInterval) {
    // Two looks can finish in the wrong order. The older one has nothing to add.
    if let last = looks.last, began < last.began { return }
    devices = room.route.devices
    // Another device, even for a moment, ends what the person said about this one.
    if room.route.kind != .unknown || trusted != devices { trusted = nil }
    let wear: Wear =
      switch room.route.kind {
      case .head: .proven
      case .unknown: trusted == nil ? .no : .told
      case .room: .no
      }
    looks.append(
      Look(
        began: began, done: done, kind: room.route.kind, wear: wear,
        // What comes out late is as unknown as another app.
        others: room.others || room.route.late))
    let old = clock() - Self.memory
    looks.removeAll { $0.done < old }
    sounds.removeAll { $0.to < old }
    said.removeAll { $0.to < old }
    sessions.removeAll { ($0.to ?? .infinity) < old - 600 }
  }

  func heard(_ sound: CallSound) {
    loudest = max(loudest, sound.level)
    sounds.append(Sound(from: sound.start, to: sound.end, level: sound.level))
  }

  func heard(_ words: CallWords, from: TimeInterval, to: TimeInterval, final: Bool) {
    if let last = said.last, !last.final { said.removeLast() }
    said.append(Said(from: from, to: to, words: words, final: final))
  }

  // MARK: Proof

  /// The looks right before, during and right after a stretch of time. Nil when nobody was looking,
  /// or when anything changed in between, because then they do not say what happened there.
  private func watched(_ from: TimeInterval, _ to: TimeInterval) -> ArraySlice<Look>? {
    guard let first = looks.lastIndex(where: { $0.done <= from }),
      let last = looks.firstIndex(where: { $0.began >= to }), first < last,
      clock() >= looks[last].done + Self.news,
      !changes.any(from: looks[first].began, to: looks[last].done + Self.news)
    else { return nil }
    let part = looks[first...last]
    let whole = zip(part, part.dropFirst()).allSatisfy { $1.began - $0.done <= Self.blink }
    return whole ? part : nil
  }

  private func wear(_ from: TimeInterval, _ to: TimeInterval) -> Wear {
    guard let looks = watched(from, to), !looks.contains(where: { $0.wear == .no }) else { return .no }
    return looks.contains { $0.wear == .told } ? .told : .proven
  }

  /// Every moment has to be there. Sound that never arrived is not silence.
  private func isWhole(_ from: TimeInterval, _ to: TimeInterval) -> Bool {
    var known = from
    for sound in sounds.sorted(by: { $0.from < $1.from }) where sound.to > known {
      guard sound.from <= known + 0.01 else { return false }
      known = sound.to
      if known >= to { return true }
    }
    return false
  }

  private func wasSilent(_ from: TimeInterval, _ to: TimeInterval) -> Bool {
    // Compared with how loud this call gets, because a soft call can be played on loud speakers.
    let limit = min(Self.hush, loudest / 100)
    return loudest >= Self.voice && isWhole(from, to)
      && !sounds.contains { $0.to > from && $0.from < to && $0.level > limit }
  }

  private func wasQuiet(_ from: TimeInterval, _ to: TimeInterval) -> Bool {
    guard let looks = watched(from, to), !looks.contains(where: \.others) else { return false }
    return wasSilent(from, to)
  }

  private func match(_ text: String, _ from: TimeInterval, _ to: TimeInterval) -> Bool {
    let near = said.filter { $0.to >= from && $0.from <= to }.map(\.words)
    let match = CallWords.likeness(of: text, in: near)
    return match.share >= (match.words <= 2 ? 1 : 0.6)
  }

  // MARK: What the microphone heard

  /// Ask this about every sentence from the microphone before anything else sees it: stop words,
  /// approvals and requests alike. `then` is called once per sentence, in order. Outside a call
  /// that happens right away, as if this were not here.
  ///
  /// A moment can pass before the answer, so `approving` is asked again at the end, and `then` must
  /// check that its own turn is still the current one.
  func check(
    _ said: SpokenWords, approving: @escaping () -> Bool, then: @escaping (Verdict) -> Void
  ) {
    let at = clock()
    if inLine == 0, case .yours(let words) = judge(said, approving: approving(), at: at) {
      return then(.yours(words))
    }
    inLine += 1
    line = Task { [weak self, line] in
      await line?.value
      guard let self else { return }
      let verdict = await self.decide(said, approving: approving, at: at)
      self.inLine -= 1
      then(verdict)
    }
  }

  /// The longest a sentence waits for proof, from the moment it arrived.
  private static let patience: TimeInterval = 2

  /// The microphone can be faster than the captions, and the caller's words are what shows that
  /// something was an echo. So a doubtful sentence waits a moment, but never on top of the wait of
  /// the one before it. Waiting never turns a sentence
  /// without a time into a safe one: `at` stays the moment it arrived.
  ///
  /// It asks about one doubtful sentence at a time. A long call in another language would otherwise
  /// put up a question for every sentence. Words that name Saga or ask about the call always get one.
  func decide(_ said: SpokenWords, approving: () -> Bool, at: TimeInterval? = nil) async -> Verdict {
    let at = at ?? clock()
    var verdict = judge(said, approving: approving(), at: at)
    for _ in 0..<8
    where clock() < at + Self.patience
      && (verdict == .unsure
        // On headphones nothing echoes, once the look that proves it is there.
        || ((verdict == .needsClick || verdict == .echo) && looks.last?.wear == .proven))
    {
      try? await Task.sleep(for: pause)
      verdict = judge(said, approving: approving(), at: at)
    }
    guard verdict == .unsure else { return verdict }
    let meant =
      normalized(said.text).contains("saga") || CallRequest(line: said.text, listening: true) != nil
    guard meant || clock() - lastQuestion > 20 else { return .echo }
    lastQuestion = clock()
    return .unsure
  }

  /// When something was said, with a little room on both sides, and whether that can be trusted.
  private func when(_ span: SpokenSpan?, at: TimeInterval) -> (
    from: TimeInterval, to: TimeInterval, known: Bool
  ) {
    guard let span, span.from.isFinite, span.to.isFinite, span.to > span.from, span.to <= at + 0.5
    else { return (at - Self.memory, at + Self.after, false) }
    // Too long ago means that nothing is left to compare it with.
    return (span.from - Self.before, span.to + Self.after, span.from > at - Self.memory)
  }

  private func duringCall(_ from: TimeInterval, _ to: TimeInterval) -> Bool {
    sessions.contains { $0.from < to && ($0.to ?? .infinity) > from }
  }

  func judge(_ spoken: SpokenWords, approving: Bool, at: TimeInterval? = nil) -> Verdict {
    let yours = Verdict.yours(OwnWords(spoken))
    let (from, to, known) = when(spoken.span, at: at ?? clock())
    // Said when no call was being heard: the same as if this were not here.
    guard duringCall(from, to) else { return yours }
    let wear = known ? wear(from, to) : .no
    if wear == .proven {
      // The very same words at the very same moment. Then maybe it is not on anybody's head.
      guard match(spoken.text, from - 1, to + 1) else { return yours }
      return approving ? .needsClick : .unsure
    }
    if approving { return .needsClick }
    let quiet = known && wasQuiet(from, to)
    if match(spoken.text, from - 4, to + 4) {
      // The same words, but the caller was silent then: maybe the person repeated them.
      return quiet || wear == .told ? .unsure : .echo
    }
    if quiet { return yours }
    // On what the person called headphones, the caller's words still have to be known, and be
    // different ones.
    let captioned = said.contains { $0.to >= from && $0.from <= to }
    if wear == .told, isWhole(from, to), captioned || wasSilent(from, to) { return yours }
    return .unsure
  }

  /// For a microphone that sends its sound to a provider. False when somebody else on the call can
  /// be in it. They did not agree to that.
  func mayLeave(_ span: SpokenSpan?) async -> Bool {
    let at = clock()
    for _ in 0..<8 {
      let (from, to, known) = when(span, at: at)
      guard duringCall(from, to) else { return true }
      if known, wear(from, to) == .proven || wasQuiet(from, to) { return true }
      // Counted from when it was said. Clips that wait for each other would pile up.
      guard clock() < (known ? to : at) + Self.patience else { return false }
      try? await Task.sleep(for: pause)
    }
    return false
  }

  /// The person clicked "Yes, on headphones". It counts from now on, for the devices the question
  /// was about, until another device plays or captions stop.
  func trustHeadphones(_ asked: [String]) {
    guard maybeHeadphones == asked else { return }
    trusted = asked
  }

  /// The person clicked Yes on "Was that you?".
  fileprivate func confirmed(_ said: SpokenWords) -> OwnWords { OwnWords(said) }
}

// MARK: - "Was that you?"

/// Asks with buttons. A voice cannot answer it, and it goes away by itself, which means no.
///
/// A card that is open stays. If a new question took its place, a click that was meant for the old
/// one could say yes to somebody else's words.
@MainActor final class WasThatYou {
  static let wait: Duration = .seconds(10)
  let seat: QuestionSeat
  var panel: NSPanel? { seat.panel }
  private var timer: Task<Void, Never>?
  private var answer: ((Bool) -> Void)?
  private var asked = 0

  init(show: Bool = true, settle: TimeInterval = 0.7) { seat = QuestionSeat(show: show, settle: settle) }

  /// `reply` gets the words only from a click on Yes, and nil in every other case.
  func ask(
    _ said: SpokenWords, _ ears: CallGuard, under bar: NSRect? = nil, invisibleOnShare: Bool? = nil,
    reply: @escaping (OwnWords?) -> Void
  ) {
    guard answer == nil else { return reply(nil) }
    asked += 1
    let mine = asked
    answer = { [weak ears] yes in reply(yes ? ears?.confirmed(said) : nil) }
    // A yes counts for everything that was said, so all of it has to fit on the card.
    guard WasThatYouCard.fits(said.text) else { return finish(false) }
    let devices = ears.maybeHeadphones
    let card = WasThatYouCard(said.text, headphones: devices != nil) { [weak self, weak ears] choice in
      // A click on an old card does not answer a new question.
      guard let self, self.asked == mine, self.answer != nil, self.seat.takesClicks else { return }
      if choice == .headphones, let devices { ears?.trustHeadphones(devices) }
      self.finish(choice != .no)
    }
    seat.open(
      card, under: bar, invisibleOnShare: invisibleOnShare ?? Preferences.shared.invisibleOnShare)
    timer = Task { [weak self] in
      try? await Task.sleep(for: Self.wait)
      if !Task.isCancelled { self?.close() }
    }
  }

  /// Nobody clicked, so the answer is no.
  func close() { finish(false) }

  private func finish(_ yes: Bool) {
    timer?.cancel()
    timer = nil
    seat.close()
    let reply = answer
    answer = nil
    reply?(yes)
  }
}

final class WasThatYouCard: PaperView {
  enum Choice { case yes, no, headphones }
  private static let tallest: CGFloat = 200
  private let choose: (Choice) -> Void
  private(set) var buttons = [NSButton]()

  private static func label(_ spoken: String) -> NSTextField {
    let words = NSTextField(wrappingLabelWithString: translated("“\(spoken)”"))
    Paper.style(words, Pen.font(13, .semibold), 0.62)
    return words
  }

  static func fits(_ spoken: String) -> Bool {
    spoken.count < 600 && Paper.fit(label(spoken), maxWidth: 268).height <= tallest
  }

  init(_ spoken: String, headphones: Bool, choose: @escaping (Choice) -> Void) {
    self.choose = choose
    super.init(frame: .zero)
    radius = 18
    let words = Self.label(spoken)
    let question = NSTextField(labelWithString: translated("Was that you?"))
    Paper.style(question, Pen.font(16, .bold))
    let inner: CGFloat = headphones ? 292 : 268
    let wordsSize = Paper.fit(words, maxWidth: inner, maxHeight: Self.tallest)
    let questionSize = Paper.fit(question, maxWidth: inner)
    addSubview(words)
    addSubview(question)
    words.frame = CGRect(origin: CGPoint(x: 18, y: 14), size: wordsSize)
    question.frame = CGRect(origin: CGPoint(x: 18, y: 18 + wordsSize.height), size: questionSize)
    var x: CGFloat = 18
    let y = question.frame.maxY + 12
    for (title, choice) in [(translated("Yes"), Choice.yes), (translated("No"), .no)] {
      let button = make(title, choice, filled: choice == .yes)
      button.frame = CGRect(x: x, y: y, width: 62, height: 30)
      x += 70
    }
    if headphones {
      let button = make(translated("Yes, on headphones"), .headphones, filled: false)
      button.frame = CGRect(x: x, y: y, width: inner + 18 - x, height: 30)
    }
    frame.size = CGSize(width: inner + 36, height: y + 46)
  }

  required init?(coder: NSCoder) { nil }

  private func make(_ title: String, _ choice: Choice, filled: Bool) -> NSButton {
    let button = NSButton(title: title, target: self, action: #selector(press))
    button.isBordered = false
    button.focusRingType = .none
    button.wantsLayer = true
    button.layer?.cornerRadius = 15
    button.layer?.backgroundColor =
      (filled ? Pen.coral : Pen.navy.withAlphaComponent(0.08)).cgColor
    button.attributedTitle = NSAttributedString(
      string: title,
      attributes: [
        .font: Pen.font(12.5, .bold), .foregroundColor: filled ? NSColor.white : Pen.navy,
      ])
    button.tag = choice == .yes ? 0 : choice == .no ? 1 : 2
    buttons.append(button)
    addSubview(button)
    return button
  }

  @objc private func press(_ sender: NSButton) {
    choose(sender.tag == 0 ? .yes : sender.tag == 1 ? .no : .headphones)
  }
}

// MARK: - Things the person agreed to

/// Small yes and no answers, and the language picked last. Never any words from a call.
@MainActor final class CallConsent {
  private let defaults: UserDefaults
  private static let cloud = "calls.cloudSpeech.v1"
  private static let toldKey = "calls.toldOthers.v1"
  private static let placeKey = "calls.wordsGoTo.v1"
  private static let languageKey = "calls.language.v1"

  init(defaults: UserDefaults = .standard) { self.defaults = defaults }

  /// A yes for the person's own voice is not a yes for somebody else's, and it is for one
  /// provider only.
  func allows(_ provider: Provider) -> Bool { defaults.string(forKey: Self.cloud) == provider.id }
  /// The name of the provider that has a yes, for Settings.
  var provider: String? { Provider.allCases.first(where: allows)?.rawValue }
  func allow(_ provider: Provider) { defaults.set(provider.id, forKey: Self.cloud) }
  func withdraw() {
    defaults.removeObject(forKey: Self.cloud)
    onWithdraw?()
    NotificationCenter.default.post(name: Self.withdrawn, object: nil)
  }
  /// Settings can take the yes back while captions run.
  static let withdrawn = Notification.Name("SagaCallConsentWithdrawn")
  /// Captions that use the provider stop in the same moment.
  var onWithdraw: (() -> Void)?

  var told: Bool { defaults.bool(forKey: Self.toldKey) }
  func markTold() { defaults.set(true, forKey: Self.toldKey) }

  /// Who was last named as the place the call's words go to for a translation or an answer.
  var wordsGoTo: String? {
    get { defaults.string(forKey: Self.placeKey) }
    set { defaults.set(newValue, forKey: Self.placeKey) }
  }

  var language: String? {
    get { defaults.string(forKey: Self.languageKey) }
    set { defaults.set(newValue, forKey: Self.languageKey) }
  }
}

// MARK: - What the person asks for

/// Requests about the call. Made only from the person's own words.
enum CallRequest: Equatable {
  /// Language codes. Nil means not mentioned.
  case translate(from: String?, into: String?)
  case captions(from: String?)
  case stop
  case question(CallQuestion)

  init?(_ words: OwnWords, listening: Bool) { self.init(line: words.text, listening: listening) }

  fileprivate init?(line request: String, listening: Bool) {
    let line = normalized(request).replacing(/[.!?,]+/, with: " ")
      .split(separator: " ").joined(separator: " ")
      .replacing(/^(?:(?:hey|okay|ok|please|saga|can you|could you|would you|will you) )+/, with: "")
      .replacing(/(?: (?:please|now|for me|saga))+$/, with: "")
    // "Into Markdown" or "in Photos" is about something else than a call.
    func known(_ words: Substring?...) -> Bool {
      words.allSatisfy { word in word.map { Self.code(String($0)) != nil } ?? true }
    }
    func language(_ word: Substring?) -> String? { word.flatMap { Self.code(String($0)) } }
    if let match = line.wholeMatch(
      of: /(?:live )?(?:translate|interpret) (?:this|the|my) (?:(?:phone |video |zoom |teams )?(?:call|meeting|conversation)|(video))(?: from ([a-z]+))?(?: (?:to|into|in) ([a-z]+))?/),
      known(match.2, match.3), match.1 == nil || match.3 != nil
    {
      self = .translate(from: language(match.2), into: language(match.3))
    } else if let match = line.wholeMatch(
      of: /(?:turn on |start |show |give me |put on )?(?:live )?(?:captions|subtitles)(?: (?:for|on) (?:this|the|my) (?:call|meeting))?(?: (?:from|in) ([a-z]+))?/),
      known(match.1)
    {
      self = .captions(from: language(match.1))
    } else if line.wholeMatch(of: /(?:caption|subtitle|listen to) (?:this|the|my) (?:call|meeting|video|app)/) != nil {
      self = .captions(from: nil)
    } else if listening,
      line.wholeMatch(
        of: /(?:stop|turn off|end|hide) (?:the |my )?(?:live )?(?:captions|subtitles|captioning|translating|translation|listening to (?:this|the|my) (?:call|meeting|video|app)|translating (?:this|the|my) (?:call|meeting|video))/)
        != nil
    {
      self = .stop
    } else if listening,
      line.wholeMatch(
        of: /(?:sum up|summari[sz]e|recap|give me a (?:summary|recap) of) (?:this|the|my) (?:call|meeting|conversation)(?: so far)?/)
        != nil
    {
      self = .question(.summary)
    } else if listening, Self.asksAboutCall(line) {
      self = .question(.ask(String(request.prefix(1500))))
    } else {
      return nil
    }
  }

  /// "What did they just say?", or any question that names the call. A question about an email or a
  /// film is not for the call, even when it starts the same way.
  private static func asksAboutCall(_ line: String) -> Bool {
    let question = /^(?:what|who|when|where|why|how|did|does|do|has|have|is|was|were|which)\b.*/
    guard line.wholeMatch(of: question) != nil else { return false }
    // "Who is in the meeting tomorrow?" is for the calendar.
    if line.contains(/\b(?:in|on|during) (?:this|the) (?:call|meeting|conversation)\b/),
      !line.contains(/\b(?:tomorrow|tonight|next|later|upcoming|calendar|scheduled?|invited)\b/)
    {
      return true
    }
    guard
      !line.contains(
        /\b(?:e-?mails?|mails?|messages?|slack|chats?|texts?|documents?|docs?|files?|pages?|notes?|articles?|posts?|videos?|films?|movies?|shows?|episodes?|games?|matches|match|news|books?|yesterday|last (?:week|night|time))\b/)
    else { return false }
    let said =
      /^(?:what (?:did|do|does|have|has) (?:they|he|she|the caller|the others|the speaker|everyone|everybody) (?:just )?(?:say|said|mean|mention|ask|decide|agree on|want)|did (?:they|he|she|the caller|the others|the speaker|anyone|anybody) (?:just )?(?:say|mention|ask|agree|decide)|what was (?:just )?said|what was that about$|what did i (?:just )?miss$)\b/
    return line.firstMatch(of: said) != nil
  }

  /// "french" to "fr". English names, because that is what the rest of these requests are in.
  static func code(_ name: String) -> String? {
    let english = Locale(identifier: "en")
    return Locale.LanguageCode.isoLanguageCodes.map(\.identifier).first {
      $0.count == 2 && english.localizedString(forLanguageCode: $0)?.lowercased() == name.lowercased()
    }
  }
}

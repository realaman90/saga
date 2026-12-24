import AVFoundation
import AppKit
import AudioToolbox
import CoreAudio
import ScreenCaptureKit

// Made-up sound only. Nothing here starts a capture.
extension NativeChecks {
  @MainActor static func systemAudioChecks() async throws {
    // One app, sound only, never Saga's own voice.
    let config = SystemAudio.configuration()
    try require(config.capturesAudio && config.excludesCurrentProcessAudio)
    try require(config.sampleRate == 48_000 && config.channelCount == 2)
    try require(config.width == 2 && config.height == 2)

    // Loudness. This decides whether the microphone could have heard the call.
    let quiet = CallSound([Int16](repeating: 20, count: 2_400), end: 10)
    let loud = CallSound(tone(0.1, level: 900), end: 10)
    try require(abs(quiet.level - 20) < 0.1 && loud.level > 500 && CallSound([], end: 1).level == 0)
    try require(abs(loud.start - 9.9) < 0.001)
    // A piece can never claim to be longer than the sound that is in it.
    try require(CallSound([Int16](repeating: 0, count: 2_400), start: 5, end: 10).start > 9.87)
    try holeChecks()

    // "This call" is the call in front, or the only one that is running.
    let zoom = CallApp(pid: 10, bundleID: "us.zoom.xos", name: "zoom.us")
    let teams = CallApp(pid: 11, bundleID: "com.microsoft.teams2", name: "Microsoft Teams")
    let chrome = CallApp(pid: 12, bundleID: "com.google.Chrome", name: "Google Chrome")
    let notes = CallApp(pid: 13, bundleID: "com.apple.Notes", name: "Notes")
    try require(zoom.name == "Zoom" && chrome.name == "Chrome" && notes.name == "Notes")
    func meant(_ front: CallApp?, _ running: [CallApp], loud: [CallApp] = []) -> CallApp? {
      CallApp.meant(front: front, running: running) { loud.contains($0) }
    }
    try require(meant(zoom, [zoom, chrome], loud: [chrome]) == zoom)
    try require(meant(chrome, [zoom, chrome]) == chrome)
    // A call that is going on wins from a browser that happens to be in front.
    try require(meant(chrome, [zoom, chrome], loud: [zoom]) == zoom)
    // Unless that browser is where the sound comes from.
    try require(meant(chrome, [zoom, chrome], loud: [zoom, chrome]) == chrome)
    try require(meant(notes, [notes, zoom]) == zoom)
    try require(meant(notes, [notes, zoom, teams], loud: [teams]) == teams)
    try require(meant(nil, []) == nil)
    // Any other app only when there is something to hear.
    try require(meant(notes, [notes]) == nil && meant(notes, [notes], loud: [notes]) == notes)
    // Helpers live inside their app and were started by it. A name that looks like it is not enough.
    try require(zoom.includes(10) && !zoom.includes(ProcessInfo.processInfo.processIdentifier))
    try require(CallApp.isInside("/Apps/A.app/Contents/Helper", folder: "/Apps/A.app"))
    try require(!CallApp.isInside("/Apps/A.app.radio/Contents/Radio", folder: "/Apps/A.app"))

    // Blocked apps stay blocked, and one private window is enough to stop.
    func check(_ id: String, titles: [String] = [], pid: pid_t = 50) -> CallEnding? {
      CallAppCheck.allowed(
        CallApp(pid: pid, bundleID: id, name: "App"), titles: titles,
        excluded: ["com.example.blocked"], own: 99)
    }
    try require(check("us.zoom.xos", titles: ["Zoom Meeting"]) == nil)
    try require(check("com.example.blocked") == .blocked("App"))
    try require(check("com.1password.1password") == .blocked("App"))
    try require(check("us.zoom.xos", pid: 99) == .blocked("Zoom"))
    try require(
      check("com.google.Chrome", titles: ["News", "New Incognito Tab - Google Chrome (Incognito)"])
        == .privateWindow)

    // A locked Mac, another person's session, and no session at all.
    let open: [String: Any] = [kCGSessionOnConsoleKey as String: true]
    try require(!CallAppCheck.locked(open))
    try require(CallAppCheck.locked(open.merging(["CGSSessionScreenIsLocked": true]) { $1 }))
    try require(CallAppCheck.locked([kCGSessionOnConsoleKey as String: false]))
    try require(CallAppCheck.locked([:]))

    // Sleep, lock and switching accounts each arrive once, and not after a stop.
    let workspace = NotificationCenter()
    let system = NotificationCenter()
    var seen = [CallEnding]()
    let watch = SleepWatch(workspace: workspace, system: system) { seen.append($0) }
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    system.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
    try require(seen == [.asleep, .locked, .locked])
    watch.stop()
    workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    try require(seen.count == 3)

    // Where the sound comes out. Only something worn on the head is private.
    let head = kAudioStreamTerminalTypeHeadphones
    let (inside, usb, air) = (
      kAudioDeviceTransportTypeBuiltIn, kAudioDeviceTransportTypeUSB,
      kAudioDeviceTransportTypeBluetooth
    )
    try require(HearingRoute.kind(terminal: head, transport: air) == .head)
    try require(HearingRoute.kind(terminal: 0x0402, transport: usb) == .head)
    // Loudspeakers can be in the Mac's own socket, or in an adapter that calls itself headphones.
    try require(HearingRoute.kind(terminal: head, transport: inside) == .unknown)
    try require(HearingRoute.kind(terminal: head, transport: usb) == .unknown)
    try require(HearingRoute.kind(terminal: 0x0302, transport: usb) == .unknown)
    // 0x0301 is a loudspeaker.
    try require(HearingRoute.kind(terminal: 0x0301, transport: inside) == .room)
    try require(HearingRoute.kind(terminal: 0x0301, transport: air) == .unknown)
    try require(HearingRoute.kind(terminal: nil, transport: inside) == .unknown)
    try require(HearingRoute.kind(terminal: head, transport: nil) == .unknown)
    // Only what is known to be quick counts as quick.
    try require(!HearingRoute.isLate(inside) && !HearingRoute.isLate(usb))
    try require(HearingRoute.isLate(kAudioDeviceTransportTypeAirPlay) && HearingRoute.isLate(nil))
    try require(HearingRoute(kinds: [], devices: []).kind == .unknown)
    try require(HearingRoute(kinds: [.head, .unknown], devices: []).kind == .unknown)
    try require(HearingRoute(kinds: [.head, .unknown, .room], devices: []).kind == .room)
    // Reading this Mac's real devices never fails, whatever is plugged in.
    try require(!HearingRoute.current().devices.isEmpty || HearingRoute.current().kind == .unknown)
    print("Computer sound: one app, loudness, blocked apps, locking and speakers passed.")
  }

  /// The way macOS hands over sound: small pieces with a time. Some can go missing.
  @MainActor private static func holeChecks() throws {
    func piece(at time: Double, left: Float, right: Float) throws -> CMSampleBuffer {
      let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
      let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
      pcm.frameLength = 960
      for i in 0..<960 {
        let wave = Float(sin(Double(i) * 2 * .pi / 48))
        pcm.floatChannelData![0][i] = left * wave
        pcm.floatChannelData![1][i] = right * wave
      }
      var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: 48_000),
        presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 1_000_000),
        decodeTimeStamp: .invalid)
      var buffer: CMSampleBuffer?
      CMSampleBufferCreate(
        allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
        formatDescription: format.formatDescription, sampleCount: 960, sampleTimingEntryCount: 1,
        sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil,
        sampleBufferOut: &buffer)
      let status = CMSampleBufferSetDataBufferFromAudioBufferList(
        buffer!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0,
        bufferList: pcm.audioBufferList)
      try require(status == noErr)
      CMSampleBufferSetDataReady(buffer!)
      return buffer!
    }
    final class Box: @unchecked Sendable { var got = [CallSound]() }
    let box = Box()
    let output = SoundOutput(sound: { box.got.append($0) }, ended: { _ in })
    // Forty thousandths of a second, then a hole of 0.8 seconds, then sound again.
    for i in 0..<2 { output.take(try piece(at: 101 + Double(i) * 0.02, left: 0, right: 0)) }
    for i in 0..<5 { output.take(try piece(at: 101.84 + Double(i) * 0.02, left: 0, right: 0)) }
    try require(box.got.count == 2)
    try require(abs(box.got[0].end - 101.04) < 0.001 && abs(box.got[1].start - 101.84) < 0.001)
    // Left and right can cancel each other on paper. In the room they do not.
    for i in 0..<5 { output.take(try piece(at: 102 + Double(i) * 0.02, left: 0.3, right: -0.3)) }
    try require(box.got.count == 3 && box.got[2].level > 5_000)
    output.close()
    output.take(try piece(at: 103, left: 0.3, right: 0.3))
    try require(box.got.count == 3)

    // Watching what plays on this Mac only reads, and it can be stopped again.
    let changes = RoomChanges()
    let watch = RoomWatch(CallApp(pid: 1, bundleID: "x", name: "x"), changes) { _ in }
    watch.begin()
    watch.stop()
    changes.mark(5)
    try require(changes.any(from: 4, to: 6) || changes.any(from: 0, to: .infinity))
    let own = RoomChanges()
    own.mark(5)
    try require(own.any(from: 4, to: 6) && !own.any(from: 5.1, to: 9))
    own.lose(true, 8)
    try require(own.any(from: 7, to: 9) && !own.any(from: 5.1, to: 7))
    own.lose(false, 20)
    try require(own.any(from: 12, to: 13) && !own.any(from: 21, to: 22))
  }

  /// A steady made-up tone.
  static func tone(_ seconds: Double, level: Double = 6_000) -> [Int16] {
    (0..<Int(seconds * Double(LivePCM.rate))).map {
      Int16(level * sin(Double($0) * 2 * .pi * 220 / Double(LivePCM.rate)))
    }
  }
}

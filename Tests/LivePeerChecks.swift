import AppKit

extension NativeChecks {
  // Exercise the real WebKit page without calling the system microphone or
  // connecting to a provider. Supply only a synthetic Web Audio track.
  @MainActor static func peerCheck() async throws {
    try await peerCheck(model: .openAI)
    try await peerCheck(model: .duplex)
    print(
      "Local WebRTC loopbacks, synthetic audio, H.264, both event channels and media teardown passed."
    )
  }

  @MainActor private static func peerCheck(model: LiveModel) async throws {
    // WebKit suspends the synthetic audio source in a detached view.
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 32, height: 18),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.ignoresMouseEvents = true
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    // WebKit needs a window on a display. Keep the synthetic source behind
    // normal windows, without making it key or activating the test app.
    panel.alphaValue = 0.005
    panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
    if let frame = NSScreen.main?.visibleFrame {
      panel.setFrameOrigin(NSPoint(x: frame.minX + 6, y: frame.minY + 6))
    }
    panel.orderBack(nil)
    guard !panel.isKeyWindow else { throw Stop.focus }
    defer { panel.orderOut(nil) }
    guard let host = panel.contentView else { throw Stop.bridge }
    let peer = LivePeer()
    defer { peer.close() }
    var loaded = false
    var received = false
    var decoder = LiveWire.Decoder(model, client: false)
    peer.onEvent = { event in received = decoder.receive(event) == .ready }
    peer.onLoad = { loaded = true }
    try peer.load(in: host, script: URL(fileURLWithPath: "Resources/LivePeer.js"))
    for _ in 0..<100 {
      if loaded { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    guard loaded else { throw Stop.timeout }
    let test = """
      if (typeof navigator.mediaDevices?.getUserMedia !== "function") return "no microphone API";
      if (!window.isSecureContext || !window.sagaPeer) return "no secure peer";
      const audio = new AudioContext();
      const mic = audio.createMediaStreamDestination();
      const oscillator = audio.createOscillator();
      oscillator.connect(mic);
      oscillator.start();
      audio.resume();
      const stream = mic.stream;
      Object.defineProperty(navigator.mediaDevices, "getUserMedia", {value: async () => stream});
      const capture = HTMLCanvasElement.prototype.captureStream;
      let video;
      HTMLCanvasElement.prototype.captureStream = function(...args) {
        video = capture.apply(this, args);
        return video;
      };
      const sdp = await sagaPeer.start(duplex, true);
      if (!sdp.includes("m=audio") || !sdp.includes("H264") || !sdp.includes("m=application")) return "incomplete SDP";
      const remote = new RTCPeerConnection();
      const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
      let acknowledged = false, channel, closing = false;
      remote.ondatachannel = ({channel: dc}) => {
        channel = dc;
        if (duplex) return;
        dc.onopen = () => dc.send(new TextEncoder().encode(JSON.stringify({type: "session.started"})));
        dc.onmessage = ({data}) => {
          const message = JSON.parse(data);
          if (message.type === "response.create") acknowledged = true;
          if (message.type === "session.close") {
            closing = true;
            dc.send(JSON.stringify({type: "session.closed"}));
          }
        };
      };
      await remote.setRemoteDescription({type: "offer", sdp});
      // Google opens a second channel and sends binary UTF-8 JSON on it.
      // Keep the client-created channel open and silent, just like the live peer.
      if (duplex) {
        const events = remote.createDataChannel("events");
        const emit = event => events.send(new TextEncoder().encode(JSON.stringify(event)));
        events.onopen = () => emit({event_type: "interaction.connected"});
        events.onmessage = ({data}) => {
          const message = JSON.parse(data);
          if (message.event_type === "function_result") acknowledged = true;
          if (message.event_type === "interaction.complete") {
            closing = true;
            emit({event_type: "interaction.completed"});
          }
        };
      }
      await remote.setLocalDescription(await remote.createAnswer());
      for (let i=0; i<60 && remote.iceGatheringState !== "complete"; i++) await sleep(50);
      await sagaPeer.answer(remote.localDescription.sdp);
      for (let i=0; i<100 && channel?.readyState !== "open"; i++) await sleep(50);
      if (channel?.readyState !== "open") return "local channel " + remote.connectionState;
      if (channel.label !== (duplex ? "events" : "oai-events")) return "wrong channel";
      const pattern = document.createElement("canvas");
      const ctx = pattern.getContext("2d");
      let videoBytes = 0, audioBytes = 0;
      for (let i=0; i<4 && !(videoBytes && audioBytes); i++) {
        ctx.fillStyle = i % 2 ? "red" : "blue";
        ctx.fillRect(0, 0, pattern.width, pattern.height);
        await sagaPeer.frame(pattern.toDataURL("image/jpeg").split(",")[1]);
        await sleep(1100);
        for (const stat of (await remote.getStats()).values()) {
          if (stat.type !== "inbound-rtp") continue;
          if (stat.kind === "video") videoBytes = stat.bytesReceived;
          if (stat.kind === "audio") audioBytes = stat.bytesReceived;
        }
      }
      if (!videoBytes || !audioBytes) return "missing inbound media " + audio.state + " bytes " + audioBytes + " " + videoBytes;
      await sagaPeer.frame("");
      sagaPeer.send([duplex ? {event_type: "function_result"} : {type: "response.create"}]);
      for (let i=0; i<40 && !acknowledged; i++) await sleep(25);
      sagaPeer.close();
      for (let i=0; i<40 && !closing; i++) await sleep(25);
      remote.close();
      await audio.close();
      if (!acknowledged || !closing) return "result not received";
      if (video.getTracks()[0].readyState !== "ended") return "still sharing";
      return stream.getTracks()[0].readyState;
      """
    let state = try await peer.run(test, ["duplex": model == .duplex]) as? String
    guard state == "ended", received else {
      print("Unexpected peer state", state ?? "unknown")
      throw Stop.bridge
    }
  }
}

// Bundled in an isolated WebKit page. Signalling, permissions and device
// control belong to Swift. No API credentials, network fetches or navigation.
(() => {
  const post = (type, value) => window.webkit.messageHandlers.sagaLive.postMessage({type, value});
  let peer, channel, input, output, canvas, videoTrack, redraw;
  let closed = false, google = false, sequence = 0;
  const fail = () => { if (!closed) post("failure", null); };
  const tracks = () => [...(input?.getTracks() ?? []), ...(videoTrack ? [videoTrack] : [])];
  const channels = new Set();
  const openChannel = () => channel?.readyState === "open" ? channel :
    [...channels].find(dc => dc.readyState === "open");
  const finish = () => {
    for (const dc of channels) dc.close();
    peer?.close();
  };

  // Google can send events on a second channel it opens itself. Reply on the
  // channel carrying the events, keeping the local one available as a fallback.
  const listen = dc => {
    channels.add(dc);
    dc.binaryType = "arraybuffer";
    dc.onclose = () => {
      channels.delete(dc);
      if (!openChannel()) fail();
    };
    dc.onerror = fail;
    dc.onmessage = ({data}) => {
      try {
        if (data instanceof ArrayBuffer && data.byteLength <= 512000) {
          data = new TextDecoder("utf-8", {fatal: true}).decode(data);
        }
        if (typeof data !== "string" || data.length > 512000) throw Error();
        const event = JSON.parse(data);
        if (closed) {
          if (event.type === "session.closed" || event.event_type === "interaction.completed" ||
              event.status === "completed") finish();
          return;
        }
        channel = dc;
        post("event", event);
      } catch { fail(); }
    };
  };

  window.sagaPeer = {
    async start(duplex, video, silent = false) {
      if (closed || peer) throw Error();
      google = duplex;
      peer = new RTCPeerConnection();
      output = document.createElement("audio");
      output.autoplay = !silent;
      output.muted = !!silent;
      output.volume = silent ? 0 : 1;
      document.body.appendChild(output);
      peer.ontrack = ({track}) => {
        if (closed || track.kind !== "audio") return;
        output.srcObject = new MediaStream([track]);
        if (!silent) output.play().catch(fail);
      };
      peer.onconnectionstatechange = () => {
        if (["failed", "closed", "disconnected"].includes(peer.connectionState)) fail();
      };
      input = await navigator.mediaDevices.getUserMedia({
        audio: {echoCancellation: true, noiseSuppression: true}, video: false
      });
      if (closed) {
        tracks().forEach(t => t.stop());
        return;
      }
      for (const track of input.getAudioTracks()) {
        track.onended = fail;
        peer.addTrack(track, input);
      }
      if (video) {
        // Only Swift's privacy-checked front-window images are drawn here.
        // Keep the canvas mounted as a 1x1 visible element inside document.body
        // so WebKit never suspends or throttles captureStream() for an offscreen node.
        canvas = document.createElement("canvas");
        canvas.width = 1280;
        canvas.height = 720;
        canvas.style.position = "fixed";
        canvas.style.left = "0";
        canvas.style.top = "0";
        canvas.style.width = "1px";
        canvas.style.height = "1px";
        canvas.style.opacity = "0.01";
        canvas.style.pointerEvents = "none";
        document.body.appendChild(canvas);
        const ctx = canvas.getContext("2d");
        ctx.fillStyle = "#000000";
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        const videoStream = canvas.captureStream(5);
        videoTrack = videoStream.getVideoTracks()[0];
        videoTrack.onended = fail;
        peer.addTransceiver(videoTrack, {direction: "sendonly", streams: [videoStream]});
      }
      if (google) {
        peer.ondatachannel = ({channel: dc}) => {
          if (closed || channels.size >= 2 || (dc.label !== "events" && dc.label !== "")) {
            dc.close();
            return;
          }
          listen(dc);
        };
      }
      listen(peer.createDataChannel(google ? "events" : "oai-events"));
      await peer.setLocalDescription(await peer.createOffer());
      if (peer.iceGatheringState !== "complete") {
        await new Promise(resolve => {
          const timer = setTimeout(resolve, 3000);
          peer.onicegatheringstatechange = () => {
            if (peer.iceGatheringState === "complete") {
              clearTimeout(timer);
              resolve();
            }
          };
        });
      }
      if (!closed) return peer.localDescription.sdp;
    },
    async answer(sdp) {
      if (closed) return;
      await peer.setRemoteDescription({type: "answer", sdp});
      if (videoTrack && !peer.getTransceivers().some(t =>
        t.sender.track === videoTrack && ["sendonly", "sendrecv"].includes(t.currentDirection)
      )) throw Error();
      if (videoTrack) {
        // Sparse updates can stall WebKit's video encoder. Repeat the last
        // checked image between captures without acquiring new screen data.
        const ctx = canvas.getContext("2d");
        redraw = setInterval(() => ctx.drawImage(canvas, 0, 0), 250);
      }
    },
    async frame(jpeg) {
      if (!canvas || closed) return;
      const seq = ++sequence;
      const ctx = canvas.getContext("2d");
      if (!jpeg) {
        ctx.fillStyle = "#000000";
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        return;
      }
      const image = new Image();
      image.src = "data:image/jpeg;base64," + jpeg;
      await image.decode();
      if (closed || sequence !== seq) return;
      const scale = Math.min(canvas.width / image.width, canvas.height / image.height);
      const w = Math.round(image.width * scale), h = Math.round(image.height * scale);
      ctx.fillStyle = "#000000";
      ctx.fillRect(0, 0, canvas.width, canvas.height);
      ctx.drawImage(image, (canvas.width - w) / 2, (canvas.height - h) / 2, w, h);
    },
    send(events) {
      const active = openChannel();
      if (closed || !active) throw Error();
      for (const event of events) {
        const json = JSON.stringify(event);
        if (new TextEncoder().encode(json).length > (peer.sctp?.maxMessageSize || 65536)) throw Error();
        active.send(json);
      }
    },
    close() {
      if (closed) return;
      closed = true;
      clearInterval(redraw);
      tracks().forEach(t => t.stop());
      if (canvas) { canvas.remove(); canvas = null; }
      if (output) { output.pause(); output.srcObject = null; output.remove(); }
      const active = openChannel();
      if (!active) return finish();
      setTimeout(finish, 1500);
      active.send(JSON.stringify(google ? {event_type: "interaction.complete"} : {type: "session.close"}));
    }
  };
})();

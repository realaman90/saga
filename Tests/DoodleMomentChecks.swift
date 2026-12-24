import AppKit

extension NativeChecks {
  /// Characters that come by themselves: only when it suits the person, one at a time, and not for long.
  @MainActor static func doodleMomentChecks() async throws {
    try withDoodles { _ in
      final class Room {
        var welcome = true, drawn = false, typing = false, inCall = false, watching = false
        var front: CGRect?
        var notes: [CGRect] = []
        var now: TimeInterval = 1_000
      }
      let room = Room()
      let window = VisionAnchors.screens.first.map {
        CGRect(
          x: $0.usable.minX + 200, y: $0.usable.minY + 200, width: $0.usable.width - 400,
          height: $0.usable.height - 300)
      }
      guard let window else { return print("No screen here, so nobody can come by.") }
      room.front = window
      @MainActor func fresh() -> DoodleMoments {
        let moments = DoodleMoments(presentOnScreen: false)
        moments.room = DoodleRoom(
          welcome: { room.welcome }, drawn: { room.drawn }, notes: { room.notes }, typing: { room.typing },
          inCall: { room.inCall }, watching: { room.watching }, front: { room.front },
          hidden: { true }, now: { room.now })
        return moments
      }

      // Each moment has its own character, and it can be hidden from sharing like everything else.
      try require(Set(DoodleMoments.Moment.allCases.map(\.name)).count == DoodleMoments.Moment.allCases.count)
      for moment in DoodleMoments.Moment.allCases {
        let moments = fresh()
        try require(moments.come(moment, beside: moment.belongs ? window.insetBy(dx: 300, dy: 200) : nil))
        try require(moments.showing == moment && moments.overlays.activeIDs == ["moment"])
        guard let panel = moments.overlays.panel(for: "moment") else { throw Stop.noTarget }
        try require(panel.contentView is DoodleView && panel.ignoresMouseEvents && panel.sharingType == .none)
        moments.leave()
        try require(moments.showing == nil && moments.overlays.activeIDs.isEmpty)
      }

      // Not while the person types, talks to others, watches something or asked for a drawing.
      let quiet: [(ReferenceWritableKeyPath<Room, Bool>, Bool)] = [
        (\.typing, true), (\.inCall, true), (\.watching, true), (\.drawn, true), (\.welcome, false),
      ]
      for (path, value) in quiet {
        let before = room[keyPath: path]
        room[keyPath: path] = value
        try require(!fresh().come(.finished) && !fresh().come(.busy))
        // A question about a careful step still gets its hedgehog. Only a call or the switch stop it.
        let asked = fresh().come(.careful, beside: window.insetBy(dx: 300, dy: 200))
        try require(asked == (path == \.typing || path == \.watching || path == \.drawn))
        room[keyPath: path] = before
      }

      // It never comes over a note, and a note that appears after it goes round it.
      let question = CGRect(x: window.midX - 60, y: window.midY - 20, width: 120, height: 40)
      for moment in [DoodleMoments.Moment.careful, .praise] {
        let guest = fresh()
        try require(guest.come(moment, beside: question))
        guard let body = guest.overlays.characters["moment"] else { throw Stop.noTarget }
        let notes = OverlayController(presentOnScreen: false)
        notes.inTheWay = { .init(cards: Array(guest.overlays.characters.values)) }
        let screen = VisionAnchors.screens[0].usable
        for spot in [question, body] {
          notes.render(
            try OverlayScene.decode(
              from: #"{"primitives":[{"kind":"callout","id":"n","step":1,"title":"Look","body":"This is where it goes.","anchor":{"kind":"screen","rect":{"x":\#(spot.minX),"y":\#(spot.minY),"width":\#(spot.width),"height":\#(spot.height),"units":"absolute"}}}]}"#),
            on: screen)
          guard let card = notes.papers.first?.box else { throw Stop.noTarget }
          try require(!OverlaySeats.covers(card, body))
        }
        guest.leave()
        try require(guest.overlays.characters.isEmpty)
        room.notes = [body.insetBy(dx: 20, dy: 20)]
        try require(!fresh().come(moment, beside: question))
        // The list it cheers for is a note too, and there it may stand.
        room.notes = [question]
        try require(fresh().come(moment, beside: question))
        room.notes = []
      }

      // It leaves after a few seconds, or as soon as it doesn't suit any more.
      let one = fresh()
      try require(one.come(.finished))
      try require(!one.isOver(.finished, since: room.now, nil))
      try require(one.isOver(.finished, since: room.now - DoodleMoments.stays, nil))
      try require(!one.isOver(.busy, since: room.now - 90, { false }) && one.isOver(.busy, since: room.now, { true }))
      room.typing = true
      try require(one.isOver(.finished, since: room.now, nil))
      room.typing = false
      // One at a time: the next one takes its place. The same one doesn't come every time.
      try require(one.come(.remembered) && one.overlays.activeIDs == ["moment"] && one.showing == .remembered)
      try require(!one.come(.finished))
      room.now += DoodleMoments.rest
      try require(one.come(.finished))
      one.leave()
      // With no window in front it stands in the corner of the screen.
      room.front = nil
      try require(one.come(.busy))
      one.leave()

      for label in ["Send", "send", "Send message", "Skicka", "Senden", "Enviar"] {
        try require(DoodleMoments.sends(label))
      }
      for label in ["Send code", "Resend", "Send feedback to Apple", "Save", "Sender", ""] {
        try require(!DoodleMoments.sends(label))
      }
      try require(DoodleRoom.isApp("/Applications/zoom.us.app/Contents/MacOS/zoom.us"))
      try require(DoodleRoom.isApp("/usr/libexec/avconferenced"))
      try require(!DoodleRoom.isApp("/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd"))
      print("Characters that come by themselves passed.")
    }
  }
}

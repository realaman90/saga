import AppKit

extension NativeChecks {
  @MainActor static func overlaySceneChecks() async throws {
    try notesStayApart()
    // 1. Codable round-trip of all 7 primitives & 5 anchor kinds from cross-platform JSON
    let json = #"""
      {
        "version": 1,
        "sceneId": "native-roundtrip-1",
        "replace": true,
        "ttlMs": 15000,
        "primitives": [
          {
            "kind": "bubble",
            "id": "b1",
            "text": "Welcome to the demo.",
            "sourceText": "डेमो में आपका स्वागत है।",
            "anchor": {
              "kind": "face",
              "speakerIndex": 0,
              "fallbackRect": { "x": 0.1, "y": 0.1, "width": 0.2, "height": 0.25 },
              "placement": "bottom"
            },
            "streaming": true,
            "maxWidth": 400,
            "accent": "teal",
            "opacity": 0.95
          },
          {
            "kind": "spotlight",
            "id": "spot-1",
            "target": {
              "kind": "screen",
              "rect": { "x": 0.2, "y": 0.2, "width": 0.4, "height": 0.35, "units": "normalized" }
            },
            "padding": 12,
            "cornerRadius": 16,
            "scrimOpacity": 0.5,
            "label": "Focus target",
            "accent": "blue"
          },
          {
            "kind": "callout",
            "id": "call-1",
            "step": 1,
            "title": "Select Export",
            "body": "Pick PNG or PDF in the toolbar.",
            "anchor": {
              "kind": "control",
              "label": "Export",
              "role": "AXButton",
              "identifier": "toolbar-export",
              "fallbackRect": { "x": 920, "y": 84, "width": 96, "height": 30, "units": "absolute" },
              "placement": "bottom"
            },
            "accent": "amber"
          },
          {
            "kind": "arrow",
            "id": "arrow-1",
            "from": {
              "kind": "screen",
              "point": { "x": 0.25, "y": 0.2, "units": "normalized" }
            },
            "to": {
              "kind": "text",
              "query": "Confirm",
              "occurrence": 0,
              "fallbackRect": { "x": 0.65, "y": 0.65, "width": 0.12, "height": 0.05 }
            },
            "curvature": 0.28,
            "strokeWidth": 3.5,
            "label": "Next",
            "accent": "coral"
          },
          {
            "kind": "highlight",
            "id": "hl-1",
            "target": {
              "kind": "screen",
              "rect": { "x": 140, "y": 320, "width": 260, "height": 36, "units": "absolute" }
            },
            "shape": "band",
            "padding": 6,
            "strokeWidth": 2.0,
            "label": "Metric",
            "accent": "green"
          },
          {
            "kind": "checklist",
            "id": "chk-1",
            "title": "Preflight",
            "items": [
              { "id": "step-1", "label": "Run tests", "done": true },
              { "id": "step-2", "label": "Verify signature", "done": false }
            ],
            "anchor": { "kind": "screen", "placement": "topRight" },
            "interactive": true,
            "accent": "blue"
          },
          {
            "kind": "sticky",
            "id": "stick-1",
            "title": "Window Cue",
            "body": "Follow up on latency benchmark.",
            "windowId": 4242,
            "anchor": { "kind": "window", "windowId": 4242, "placement": "topRight" },
            "accent": "purple"
          }
        ]
      }
      """#

    let decoded = try OverlayScene.decode(from: json)
    try require(decoded.version == 1)
    try require(decoded.sceneId == "native-roundtrip-1")
    try require(decoded.primitives.count == 7)
    try require(
      decoded.primitives.map(\.kind) == [
        .bubble, .spotlight, .callout, .arrow, .highlight, .checklist, .sticky,
      ])

    let encoded = try JSONEncoder().encode(decoded)
    let roundTripped = try OverlayScene.decode(from: encoded)
    try require(roundTripped == decoded)

    // Strict rejection checks in Swift decoder
    let badPayloads = [
      #"{"version":2,"primitives":[]}"#,
      #"{"version":1,"primitives":[],"unknownKey":true}"#,
      #"{"version":1,"primitives":[{"kind":"sticky","id":"a","body":"ok"},{"kind":"sticky","id":"a","body":"dup"}]}"#,
      #"{"version":1,"primitives":[{"kind":"bubble","id":"b","text":"sk-secretkey1234567890","anchor":{"kind":"screen","placement":"top"}}]}"#,
      #"{"version":1,"primitives":[{"kind":"bubble","id":"b","text":"javascript:alert(1)","anchor":{"kind":"screen","placement":"top"}}]}"#,
      #"{"version":1,"primitives":[{"kind":"spotlight","id":"s","target":{"kind":"screen","rect":{"x":0.8,"y":0.1,"width":0.5,"height":0.2}}}]}"#,
      #"{"version":1,"primitives":[{"kind":"checklist","id":"c","items":[],"anchor":{"kind":"screen","placement":"topRight"}}]}"#,
      #"{"version":1,"primitives":[{"kind":"sticky","id":"st","body":"ok","windowId":0}]}"#,
    ]
    for bad in badPayloads {
      try require((try? OverlayScene.decode(from: bad)) == nil)
    }

    // 2. OverlayController render, click-through isolation, sharingType, streaming updateBubble, checklist toggle, WindowSticky tracking, clear
    _ = NSApplication.shared
    let screenFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear() }

    let initialWindow = TrackedWindowState(
      windowID: 4242,
      bounds: CGRect(x: 160, y: 100, width: 760, height: 540),
      ownerPID: 5555,
      bundleIdentifier: "com.example.demo",
      layer: 0,
      isOnScreen: true,
      isFrontmostApp: true,
      alpha: 1.0)
    let context = AnchorResolutionContext(
      screenFrame: screenFrame,
      targetWindowID: 4242,
      targetWindowBounds: initialWindow.bounds,
      injectedFaces: [
        CGRect(x: 120, y: 140, width: 140, height: 140),
        CGRect(x: 520, y: 130, width: 220, height: 220),
      ],
      injectedReadings: [
        Reading(text: "Confirm", box: CGRect(x: 940, y: 610, width: 110, height: 28))
      ],
      windowLookup: { id in id == 4242 ? initialWindow : nil })

    controller.render(decoded, context: context, invisibleOnShare: false)
    try require(controller.activeIDs.count == 7)
    try require(controller.activePanels.count == 7)
    try require(!controller.invisibleOnShare)

    // Verify click-through: ONLY interactive checklist panel accepts mouse events.
    for id in controller.activeIDs {
      guard let panel = controller.panel(for: id) else { throw Stop.noTarget }
      if id == "chk-1" {
        try require(!panel.ignoresMouseEvents)
        // Checklist panel is tightly bounded around the HUD card, never full-screen.
        try require(panel.frame.width < 400 && panel.frame.height < 400)
      } else {
        try require(panel.ignoresMouseEvents)
      }
      try require(panel.sharingType == .readOnly)
    }

    // Verify setInvisibleOnShare propagates .none and .readOnly across ALL panels.
    controller.setInvisibleOnShare(true)
    try require(controller.invisibleOnShare)
    for panel in controller.activePanels {
      try require(panel.sharingType == .none)
    }
    controller.setInvisibleOnShare(false)
    try require(!controller.invisibleOnShare)
    for panel in controller.activePanels {
      try require(panel.sharingType == .readOnly)
    }

    // Verify FloatingBubble in-place streaming update does NOT recreate or flash the panel.
    guard let bubblePanelBefore = controller.panel(for: "b1"),
      let bubbleView = bubblePanelBefore.contentView as? FloatingBubbleView
    else { throw Stop.noTarget }
    let panelIdentityBefore = ObjectIdentifier(bubblePanelBefore)
    let initialHeight = bubblePanelBefore.frame.height
    let updated = controller.updateBubble(
      id: "b1",
      text:
        "Welcome to the demo. Here is a longer live-streamed sentence that wraps across multiple lines smoothly in place without flashing.",
      sourceText: "डेमो में आपका स्वागत है। यह लाइव अनुवाद है।")
    try require(updated)
    guard let bubblePanelAfter = controller.panel(for: "b1") else { throw Stop.noTarget }
    try require(ObjectIdentifier(bubblePanelAfter) == panelIdentityBefore)
    try require(bubblePanelAfter.alphaValue >= 0.9)
    try require(bubbleView.text.contains("multiple lines smoothly"))
    try require(bubbleView.sourceText == "डेमो में आपका स्वागत है। यह लाइव अनुवाद है।")
    try require(bubblePanelAfter.frame.height >= initialHeight)
    // Unsafe bubble update rejected without mutating text
    try require(!controller.updateBubble(id: "b1", text: "sk-leakedtoken1234567890"))
    try require(bubbleView.text.contains("multiple lines smoothly"))

    // Verify ChecklistHUD interactive toggle via real button click & programmatic API.
    var toggleEvents: [(String, String, Bool)] = []
    controller.onChecklistToggle = { overlayID, itemID, done in
      toggleEvents.append((overlayID, itemID, done))
    }
    guard let btn = controller.checklistButton(overlayID: "chk-1", itemID: "step-2") else {
      throw Stop.noTarget
    }
    btn.performClick(nil)
    try require(toggleEvents.count == 1)
    try require(toggleEvents[0] == ("chk-1", "step-2", true))
    try require(controller.checklistState(overlayID: "chk-1")?.first(where: { $0.id == "step-2" })?.done == true)

    let toggledBack = controller.toggleChecklistItem(overlayID: "chk-1", itemID: "step-2")
    try require(toggledBack == false)
    try require(toggleEvents.count == 2)
    try require(toggleEvents[1] == ("chk-1", "step-2", false))

    // Verify WindowSticky tracks window movement and hides cleanly on app/window switch or protected app.
    try require(controller.isPanelShown(id: "stick-1"))
    let stickyXBefore = controller.panel(for: "stick-1")!.frame.minX
    let movedWindow = TrackedWindowState(
      windowID: 4242,
      bounds: CGRect(x: 360, y: 120, width: 760, height: 540),
      ownerPID: 5555,
      bundleIdentifier: "com.example.demo",
      layer: 0,
      isOnScreen: true,
      isFrontmostApp: true,
      alpha: 1.0)
    controller.syncTrackedStickies { id in id == 4242 ? movedWindow : nil }
    try require(controller.isPanelShown(id: "stick-1"))
    try require(abs(controller.panel(for: "stick-1")!.frame.minX - (stickyXBefore + 200)) <= 2)

    let switchedAway = TrackedWindowState(
      windowID: 4242,
      bounds: movedWindow.bounds,
      ownerPID: 5555,
      bundleIdentifier: "com.example.demo",
      layer: 0,
      isOnScreen: true,
      isFrontmostApp: false,
      alpha: 1.0)
    controller.syncTrackedStickies { id in id == 4242 ? switchedAway : nil }
    try require(!controller.isPanelShown(id: "stick-1"))

    let protectedAppWindow = TrackedWindowState(
      windowID: 4242,
      bounds: movedWindow.bounds,
      ownerPID: 5555,
      bundleIdentifier: "com.apple.keychainaccess",
      layer: 0,
      isOnScreen: true,
      isFrontmostApp: true,
      alpha: 1.0)
    controller.syncTrackedStickies { id in id == 4242 ? protectedAppWindow : nil }
    try require(!controller.isPanelShown(id: "stick-1"))

    controller.syncTrackedStickies { id in id == 4242 ? movedWindow : nil }
    try require(controller.isPanelShown(id: "stick-1"))

    // Verify hide(id:) and clear() and direct render(..., invisibleOnShare: true)
    controller.hide(id: "arrow-1")
    try require(controller.activeIDs.count == 6 && controller.panel(for: "arrow-1") == nil)
    controller.clear()
    try require(controller.activeIDs.isEmpty && controller.activePanels.isEmpty && controller.currentScene == nil)

    controller.render(decoded, on: screenFrame, targetWindowID: nil, invisibleOnShare: true)
    try require(controller.invisibleOnShare)
    try require(!controller.activePanels.isEmpty)
    for panel in controller.activePanels {
      try require(panel.sharingType == .none)
    }
    controller.clear()

    // 3. Pure Vision coordinate conversion & anchor selection math (no live ScreenCaptureKit required)
    let container = CGRect(x: 100, y: 50, width: 1000, height: 800)
    let bottomLeftVN = CGRect(x: 0.0, y: 0.0, width: 0.25, height: 0.25)
    let convertedBL = VisionAnchors.visionNormalizedToTopLeft(bottomLeftVN, in: container)
    try require(abs(convertedBL.minX - 100) < 0.001)
    try require(abs(convertedBL.minY - 650) < 0.001)
    try require(abs(convertedBL.width - 250) < 0.001)
    try require(abs(convertedBL.height - 200) < 0.001)

    let topRightVN = CGRect(x: 0.5, y: 0.75, width: 0.5, height: 0.25)
    let convertedTR = VisionAnchors.visionNormalizedToTopLeft(
      topRightVN, in: CGRect(x: 0, y: 0, width: 1440, height: 900))
    try require(abs(convertedTR.minX - 720) < 0.001)
    try require(abs(convertedTR.minY - 0) < 0.001)
    try require(abs(convertedTR.width - 720) < 0.001)
    try require(abs(convertedTR.height - 225) < 0.001)

    // Secondary display to the left of primary (negative X)
    let secondary = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
    let centerVN = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
    let convertedSec = VisionAnchors.visionNormalizedToTopLeft(centerVN, in: secondary)
    try require(abs(convertedSec.minX - (-1440)) < 0.001)
    try require(abs(convertedSec.minY - 270) < 0.001)
    try require(abs(convertedSec.width - 960) < 0.001)
    try require(abs(convertedSec.height - 540) < 0.001)

    let ptTop = VisionAnchors.visionNormalizedPointToTopLeft(
      CGPoint(x: 0.5, y: 1.0), in: container)
    try require(abs(ptTop.x - 600) < 0.001 && abs(ptTop.y - 50) < 0.001)
    let ptBottom = VisionAnchors.visionNormalizedPointToTopLeft(
      CGPoint(x: 0.5, y: 0.0), in: container)
    try require(abs(ptBottom.x - 600) < 0.001 && abs(ptBottom.y - 850) < 0.001)

    // Top-left Quartz <-> AppKit bottom-left round trip
    let sampleTL = CGRect(x: 240, y: 120, width: 320, height: 180)
    let appKit = VisionAnchors.topLeftToAppKit(sampleTL, primaryDisplayMaxY: 900)
    try require(abs(appKit.minY - 600) < 0.001)
    let backToTL = VisionAnchors.appKitToTopLeft(appKit, primaryDisplayMaxY: 900)
    try require(backToTL.equalTo(sampleTL))

    // Face selection: speakerIndex == nil -> largest; speakerIndex == 0 -> leftmost
    let faces = [
      CGRect(x: 520, y: 100, width: 220, height: 220),
      CGRect(x: 120, y: 140, width: 140, height: 140),
      CGRect(x: 840, y: 110, width: 160, height: 160),
    ]
    try require(VisionAnchors.selectFace(from: faces, speakerIndex: nil) == faces[0])
    try require(VisionAnchors.selectFace(from: faces, speakerIndex: 0) == faces[1])
    try require(VisionAnchors.selectFace(from: faces, speakerIndex: 1) == faces[0])
    try require(VisionAnchors.selectFace(from: faces, speakerIndex: 2) == faces[2])
    try require(VisionAnchors.selectFace(from: faces, speakerIndex: 3) == nil)

    // Text anchor matching: exact match prioritized, case/diacritic insensitive, ordered top-to-bottom
    let readings = [
      Reading(text: "Export all files", box: CGRect(x: 100, y: 40, width: 160, height: 22)),
      Reading(text: "Éxport", box: CGRect(x: 300, y: 80, width: 80, height: 22)),
      Reading(text: "Export PDF", box: CGRect(x: 100, y: 120, width: 120, height: 22)),
    ]
    try require(VisionAnchors.matchTextAnchor(query: "export", in: readings, occurrence: 0) == readings[1].box)
    try require(VisionAnchors.matchTextAnchor(query: "export", in: readings, occurrence: 1) == readings[0].box)
    try require(VisionAnchors.matchTextAnchor(query: "export", in: readings, occurrence: 2) == readings[2].box)
    try require(VisionAnchors.matchTextAnchor(query: "pdf", in: readings, occurrence: 0) == readings[2].box)
    try require(VisionAnchors.matchTextAnchor(query: "nonexistent", in: readings, occurrence: 0) == nil)
    // The tax page, 23 December: one date in two paragraphs, and the arrow went to the wrong one.
    let dates = [
      Reading(text: "You must still pay the tax you owe by 11:59pm on 31 January 2027 or", box: CGRect(x: 734, y: 415, width: 126, height: 18)),
      Reading(text: "by 11:59pm on 31 January 2027 or", box: CGRect(x: 686, y: 775, width: 122, height: 18)),
    ]
    let online = CGRect(x: 600, y: 760, width: 280, height: 40)
    try require(VisionAnchors.matchTextAnchor(query: "31 January 2027", in: dates) == dates[0].box)
    try require(VisionAnchors.matchTextAnchor(query: "31 January 2027", in: dates, near: online) == dates[1].box)
    try require(VisionAnchors.matchTextAnchor(query: "31 January 2027", in: dates, occurrence: 1, near: CGRect(x: 600, y: 400, width: 280, height: 40)) == dates[0].box)
    // The button, not the sentence above it, and one place is that place wherever it was seen.
    try require(VisionAnchors.matchTextAnchor(query: "export", in: readings, near: CGRect(x: 290, y: 60, width: 60, height: 20)) == readings[1].box)
    try require(VisionAnchors.matchTextAnchor(query: "pdf", in: readings, near: CGRect(x: 900, y: 800, width: 10, height: 10)) == readings[2].box)

    // 4. Sprint 5: .sketch + .hand Codable round-trip, OverlayColor, and strict validation
    let sketchJSON = #"""
      {
        "version": 1,
        "sceneId": "spatial-sketch-1",
        "ttlMs": 15000,
        "primitives": [
          {
            "kind": "sketch",
            "id": "sk-hand",
            "anchor": {
              "kind": "hand",
              "landmark": "indexTip",
              "handIndex": 0,
              "fallbackRect": { "x": 0.4, "y": 0.3, "width": 0.14, "height": 0.14 },
              "placement": "top"
            },
            "width": 160,
            "height": 160,
            "motion": "bounce",
            "caption": "Perched sketch",
            "strokes": [
              {
                "type": "path",
                "points": [[18, 72], [32, 38], [50, 26], [68, 38], [82, 72]],
                "smooth": true,
                "closed": true,
                "color": "brown",
                "fill": "cream",
                "strokeWidth": 3.5
              },
              { "type": "circle", "cx": 50, "cy": 50, "r": 22, "color": "#FF8800", "fill": "#fff4d2", "strokeWidth": 2.5 },
              { "type": "ellipse", "cx": 30, "cy": 38, "rx": 10, "ry": 15, "rotation": -18, "color": "gold", "fill": "amber" },
              { "type": "arc", "cx": 50, "cy": 58, "r": 11, "startAngle": 20, "endAngle": 160, "color": "coral", "strokeWidth": 3 },
              { "type": "dot", "cx": 42, "cy": 46, "r": 3.5, "color": "black" },
              { "type": "text", "x": 50, "y": 90, "text": "Hi!", "size": 14, "color": "white" }
            ]
          },
          {
            "kind": "sketch",
            "id": "sk-static",
            "anchor": { "kind": "screen", "placement": "center" },
            "strokes": [
              { "type": "dot", "cx": 50, "cy": 50, "color": "teal" }
            ]
          }
        ]
      }
      """#
    let decodedSketch = try OverlayScene.decode(from: sketchJSON)
    try require(decodedSketch.primitives.count == 2)
    guard case let .sketch(skHand) = decodedSketch.primitives[0],
      case let .sketch(skStatic) = decodedSketch.primitives[1]
    else { throw Stop.bridge }
    try require(skHand.strokes.count == 6)
    try require(skHand.motion == .bounce)
    try require(skHand.trackLive == true)
    try require(skStatic.trackLive == false)
    try require(skStatic.width == 150 && skStatic.height == 150 && skStatic.motion == .draw)

    let reEncodedSketch = try JSONEncoder().encode(decodedSketch)
    try require(try OverlayScene.decode(from: reEncodedSketch) == decodedSketch)

    // OverlayColor hex parsing check
    let orange = try OverlayColor("#FF8800").nsColor.usingColorSpace(.sRGB)!
    try require(abs(orange.redComponent - 1.0) < 0.01)
    try require(abs(orange.greenComponent - (136.0 / 255.0)) < 0.01)
    try require(abs(orange.blueComponent - 0.0) < 0.01)
    try require((try? OverlayColor("#fff")) == nil)
    try require((try? OverlayColor("magenta")) == nil)

    let badSketchPayloads = [
      #"{"version":1,"primitives":[{"kind":"sketch","id":"s","anchor":{"kind":"hand","landmark":"elbow"},"strokes":[{"type":"dot","cx":50,"cy":50}]}]}"#,
      #"{"version":1,"primitives":[{"kind":"sketch","id":"s","anchor":{"kind":"hand","handIndex":4},"strokes":[{"type":"dot","cx":50,"cy":50}]}]}"#,
      #"{"version":1,"primitives":[{"kind":"sketch","id":"s","anchor":{"kind":"hand","extra":1},"strokes":[{"type":"dot","cx":50,"cy":50}]}]}"#,
      #"{"version":1,"primitives":[{"kind":"sketch","id":"s","anchor":{"kind":"screen","placement":"center"},"strokes":[]}]}"#,
      ##"{"version":1,"primitives":[{"kind":"sketch","id":"s","anchor":{"kind":"screen","placement":"center"},"strokes":[{"type":"dot","cx":50,"cy":50,"color":"#123"}]}]}"##,
      #"{"version":1,"primitives":[{"kind":"sketch","id":"s","anchor":{"kind":"screen","placement":"center"},"strokes":[{"type":"circle","cx":105,"cy":50,"r":10}]}]}"#,
      #"{"version":1,"primitives":[{"kind":"sketch","id":"s","anchor":{"kind":"screen","placement":"center"},"strokes":[{"type":"text","x":50,"y":50,"text":"javascript:alert(1)"}]}]}"#,
    ]
    for bad in badSketchPayloads {
      try require((try? OverlayScene.decode(from: bad)) == nil)
    }

    // 5. VisionAnchors.selectHand & .hand anchor resolution (injected + fallbackRect)
    let handLowLeft = HandAnchorDetection(
      point: CGPoint(x: 240, y: 420),
      bounds: CGRect(x: 226, y: 406, width: 28, height: 28),
      landmark: .anyTip, confidence: 0.90)
    let handHighCenter = HandAnchorDetection(
      point: CGPoint(x: 620, y: 180),
      bounds: CGRect(x: 606, y: 166, width: 28, height: 28),
      landmark: .anyTip, confidence: 0.85)
    let handHighRight = HandAnchorDetection(
      point: CGPoint(x: 920, y: 181),
      bounds: CGRect(x: 906, y: 167, width: 28, height: 28),
      landmark: .indexTip, confidence: 0.96)
    let hands = [handLowLeft, handHighCenter, handHighRight]

    // handIndex == nil: smallest Y (within 2pt tie broken by highest confidence -> handHighRight)
    try require(VisionAnchors.selectHand(from: hands, handIndex: nil) == handHighRight)
    // Clearly highest fingertip wins regardless of confidence
    let handHighest = HandAnchorDetection(
      point: CGPoint(x: 500, y: 110),
      bounds: CGRect(x: 486, y: 96, width: 28, height: 28),
      landmark: .anyTip, confidence: 0.60)
    try require(VisionAnchors.selectHand(from: hands + [handHighest], handIndex: nil) == handHighest)
    // handIndex != nil sorts left-to-right
    try require(VisionAnchors.selectHand(from: hands, handIndex: 0) == handLowLeft)
    try require(VisionAnchors.selectHand(from: hands, handIndex: 1) == handHighCenter)
    try require(VisionAnchors.selectHand(from: hands, handIndex: 2) == handHighRight)
    try require(VisionAnchors.selectHand(from: hands, handIndex: 3) == nil)

    // .hand resolution via injectedHands vs fallbackRect against targetWindowBounds
    let winBox = CGRect(x: 100, y: 100, width: 1000, height: 600)
    let handCtx = AnchorResolutionContext(
      screenFrame: screenFrame, targetWindowBounds: winBox, injectedHands: [handHighRight])
    let resolvedHand = VisionAnchors.resolveSync(
      .hand(landmark: .indexTip, handIndex: 0, fallbackRect: nil, placement: .top), in: handCtx)
    try require(resolvedHand?.point == handHighRight.point && resolvedHand?.source == .hand)

    let fallbackHandCtx = AnchorResolutionContext(
      screenFrame: screenFrame, targetWindowBounds: winBox, injectedHands: nil)
    let fbRect = try OverlayRect(x: 0.4, y: 0.3, width: 0.1, height: 0.1)
    let resolvedFallback = VisionAnchors.resolveSync(
      .hand(landmark: .anyTip, handIndex: nil, fallbackRect: fbRect, placement: .top),
      in: fallbackHandCtx)
    try require(resolvedFallback != nil)
    try require(abs(resolvedFallback!.rect.minX - 500) < 0.01)
    try require(abs(resolvedFallback!.rect.minY - 280) < 0.01)

    // 6. OverlayController mounts .sketch (click-through, invisibleOnShare, visible bitmap, reduceMotion)
    func countOpaquePixels(in view: NSView) throws -> Int {
      view.layoutSubtreeIfNeeded()
      guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
        throw Stop.screen
      }
      view.cacheDisplay(in: view.bounds, to: rep)
      var painted = 0
      let stepX = max(1, rep.pixelsWide / 80)
      let stepY = max(1, rep.pixelsHigh / 80)
      for y in stride(from: 0, to: rep.pixelsHigh, by: stepY) {
        for x in stride(from: 0, to: rep.pixelsWide, by: stepX) {
          if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.1 {
            painted += 1
          }
        }
      }
      return painted
    }

    controller.render(decodedSketch, context: handCtx, invisibleOnShare: true)
    try require(controller.activeIDs.count == 2)
    guard let sketchPanel = controller.panel(for: "sk-hand"),
      let sketchView = sketchPanel.contentView as? SketchOverlayView
    else { throw Stop.noTarget }
    try require(sketchPanel.ignoresMouseEvents == true)
    try require(sketchPanel.sharingType == .none)
    try require(try countOpaquePixels(in: sketchView) > 20)
    controller.setInvisibleOnShare(false)
    try require(controller.panel(for: "sk-hand")?.sharingType == .readOnly)
    controller.clear()

    // SketchOverlayView reduceMotion = true -> 0 active animations & visible bitmap;
    // reduceMotion = false across all 5 motions -> activeAnimationCount > 0
    let staticSketchView = SketchOverlayView(skHand, reduceMotion: true)
    try require(staticSketchView.activeAnimationCount == 0)
    try require(try countOpaquePixels(in: staticSketchView) > 20)

    for motion in SketchMotion.allCases {
      let sample = SketchOverlay(
        id: "m-\(motion.rawValue)",
        anchor: .screen(placement: .center),
        width: 120, height: 120,
        strokes: skHand.strokes,
        motion: motion,
        caption: "Motion \(motion.rawValue)")
      let animated = SketchOverlayView(sample, reduceMotion: false)
      try require(animated.activeAnimationCount > 0)
    }

    // 7. OverlayController.smoothRect accuracy
    let prevR = CGRect(x: 100, y: 200, width: 40, height: 40)
    let nextR = CGRect(x: 160, y: 240, width: 60, height: 80)
    let midR = OverlayController.smoothRect(previous: prevR, target: nextR, alpha: 0.5)
    try require(abs(midR.minX - 130) < 0.001 && abs(midR.minY - 220) < 0.001)
    try require(abs(midR.width - 50) < 0.001 && abs(midR.height - 60) < 0.001)
    try require(OverlayController.smoothRect(previous: prevR, target: nextR, alpha: 0.0) == prevR)
    try require(OverlayController.smoothRect(previous: prevR, target: nextR, alpha: 1.0) == nextR)
    try require(OverlayController.smoothRect(previous: prevR, target: nextR, alpha: 2.5) == nextR)

    // 8. The arrow and the highlight draw themselves once, then stay still.
    func endless(_ layer: CALayer?) -> Bool {
      guard let layer else { return false }
      let own = (layer.animationKeys() ?? []).contains {
        (layer.animation(forKey: $0)?.repeatCount ?? 0) > 1
      }
      return own || endless(layer.mask) || (layer.sublayers ?? []).contains(where: endless)
    }
    let penScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    func arrowPlan(
      _ from: CGRect, _ to: CGRect, _ label: String?, curvature: Double = 0.22
    ) -> ArrowOverlayView.Plan {
      ArrowOverlayView.plan(
        from: from, start: CGPoint(x: from.midX, y: from.midY), to: to,
        end: CGPoint(x: to.midX, y: to.midY), curvature: curvature, label: label, width: 5,
        within: penScreen)
    }
    let shareButton = CGRect(x: 900, y: 100, width: 80, height: 30)
    let plainPlan = arrowPlan(CGRect(x: 599, y: 399, width: 2, height: 2), shareButton, "Here")
    let arrowFrame = CGRect(origin: .zero, size: plainPlan.bounds.size)
    let localPlan = plainPlan.moved(dx: -plainPlan.bounds.minX, dy: -plainPlan.bounds.minY)
    let arrowAnim = ArrowOverlayView(
      frame: arrowFrame, plan: localPlan, width: 5, accent: nil, label: "Here", animate: true)
    try require(arrowAnim.nudges && arrowAnim.activeAnimationCount > 0)
    try require(!endless(arrowAnim.layer))
    let arrowStatic = ArrowOverlayView(
      frame: arrowFrame, plan: localPlan, width: 5, accent: nil, label: "Here", animate: false)
    try require(!arrowStatic.nudges && arrowStatic.activeAnimationCount == 0)
    try require(try countOpaquePixels(in: arrowStatic) > 10)

    // The words never sit on the arrow, and the arrow stops before it covers its target.
    let things = [
      CGRect(x: 599, y: 399, width: 2, height: 2), CGRect(x: 40, y: 60, width: 120, height: 30),
      CGRect(x: 1420, y: 880, width: 2, height: 2), CGRect(x: 920, y: 130, width: 2, height: 2),
    ]
    for from in things {
      for label in [nil, "Here", "Send this one to everyone who is coming on Saturday"] {
        for curvature in [-0.6, 0.0, 0.22, 0.9] {
          let plan = arrowPlan(from, shareButton, label, curvature: curvature)
          try require(plan.line.count > 1 && penScreen.contains(plan.bounds))
          let ink = Pen.Stroke(points: plan.line, width: 5).ribbon.boundingBoxOfPath
          try require(!ink.isNull && plan.line.allSatisfy { !shareButton.contains($0) })
          if let tag = plan.tag {
            try require(penScreen.contains(tag))
            try require(plan.line.allSatisfy { !tag.contains($0) })
          }
          try require((plan.tag == nil) == (label == nil))
        }
      }
    }
    // The hardest places: the middle of the screen, its corners, and starts right beside the target.
    for target in [
      CGRect(x: 690, y: 440, width: 60, height: 20), CGRect(x: 2, y: 2, width: 50, height: 24),
      CGRect(x: 1386, y: 872, width: 50, height: 24), CGRect(x: 700, y: 4, width: 40, height: 20),
    ] {
      let spots = [
        CGRect(x: target.midX - 1, y: target.midY - 1, width: 2, height: 2),
        CGRect(x: target.maxX + 1, y: target.midY, width: 2, height: 2),
        CGRect(x: target.midX, y: target.maxY + 6, width: 2, height: 2),
        CGRect(x: 200, y: 300, width: 90, height: 40), CGRect(x: 1200, y: 460, width: 90, height: 40),
      ]
      for from in spots {
        for curvature in [-0.6, 0.0, 0.22, 0.9] {
          let plan = arrowPlan(from, target, "This is the one to press", curvature: curvature)
          guard let tag = plan.tag else { throw Stop.model }
          let clear = (plan.line + plan.head).allSatisfy { !tag.contains($0) }
          try require(penScreen.contains(tag) && plan.line.count > 1)
          guard clear else {
            print("arrow under its words:", from, target, curvature)
            throw Stop.model
          }
        }
      }
    }

    // Words beside a swipe stay on the screen, also at its very top and bottom.
    for y: CGFloat in [0, 440, 896] {
      let spot = HighlightOverlayView.spot(
        for: "Read this first", shape: .band, about: CGRect(x: 100, y: y, width: 200, height: 4),
        within: penScreen)
      try require(penScreen.contains(spot))
    }

    // A very long answer ends in dots instead of running off the screen.
    let endlessText = (1...100).map { "\($0)" }.joined(separator: "\n")
    let tall = FloatingBubbleView(
      BubbleOverlay(id: "t", text: endlessText, anchor: .screen(placement: .center)))
    try require(tall.frame.height < 640 && tall.frame.height > 300)
    let short = FloatingBubbleView(
      BubbleOverlay(id: "s", text: "Yes\nNo", anchor: .screen(placement: .center)))
    try require(short.frame.height < 90)

    // Sixteen long lines still fit on a small laptop.
    let many = (0..<16).map {
      OverlayChecklistItem(id: "\($0)", label: String(repeating: "Buy balloons ", count: 9), done: $0 < 3)
    }
    let long = ChecklistHUDView(
      ChecklistOverlay(id: "k", items: many, anchor: .screen(placement: .center)), onToggle: { _ in })
    try require(long.frame.height < 600)

    // A bubble that follows a face stays with it when new words arrive.
    let tracking = OverlayController(presentOnScreen: false)
    tracking.render(
      try OverlayScene.decode(
        from: #"{"version":1,"primitives":[{"kind":"bubble","id":"b","text":"Hej","anchor":{"kind":"face","fallbackRect":{"x":0.15,"y":0.2,"width":0.07,"height":0.1}}}]}"#),
      on: penScreen)
    guard tracking.panel(for: "b") != nil else { throw Stop.model }
    for _ in 0..<12 {
      tracking.follow("b", to: CGRect(x: 900, y: 500, width: 100, height: 100), within: penScreen)
    }
    let followed = tracking.panel(for: "b")!.frame
    try require(abs(followed.midX - 950) < 60)
    try require(tracking.updateBubble(id: "b", text: "Hej hej"))
    try require(abs(tracking.panel(for: "b")!.frame.midX - followed.midX) < 30)
    // Something that has gone does not come back because a picture was still being read.
    tracking.hide(id: "b", wipe: false)
    tracking.follow("b", to: CGRect(x: 100, y: 100, width: 50, height: 50), within: penScreen)
    try require(tracking.activeIDs.isEmpty)

    let hlAnim = HighlightOverlayView(
      frame: CGRect(x: 0, y: 0, width: 200, height: 120),
      targetRect: CGRect(x: 20, y: 36, width: 160, height: 64),
      shape: .circle, strokeWidth: 2.5, accent: .green, label: "Target", animate: true)
    try require(hlAnim.activeAnimationCount > 0 && !endless(hlAnim.layer))
    let hlStatic = HighlightOverlayView(
      frame: CGRect(x: 0, y: 0, width: 200, height: 120),
      targetRect: CGRect(x: 20, y: 36, width: 160, height: 64),
      shape: .roundedRect, strokeWidth: 2.5, accent: .green, label: "Target", animate: false)
    try require(hlStatic.activeAnimationCount == 0)
    try require(try countOpaquePixels(in: hlStatic) > 10)

    // A loop goes all the way around, and stays on the screen when its target is at the edge.
    for target in [
      CGRect(x: 300, y: 300, width: 60, height: 20), CGRect(x: 300, y: 300, width: 460, height: 22),
      CGRect(x: 300, y: 300, width: 200, height: 180),
    ] {
      let loop = Pen.loop(around: target)
      try require(loop.allSatisfy { !target.contains($0) })
      let ring = CGMutablePath()
      ring.addLines(between: loop)
      for corner in [
        CGPoint(x: target.minX, y: target.minY), CGPoint(x: target.maxX, y: target.minY),
        CGPoint(x: target.minX, y: target.maxY), CGPoint(x: target.maxX, y: target.maxY),
      ] {
        try require(ring.contains(corner))
      }
    }
    let corner = CGRect(x: 1400, y: 4, width: 40, height: 20)
    try require(Pen.loop(around: corner, within: penScreen).allSatisfy(penScreen.contains))

    // Cards read from the top down: original above translation, title above body, first item first.
    func labels(_ view: NSView) -> [NSTextField] {
      view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? labels($0) }
        .filter { !$0.isHidden && !$0.stringValue.isEmpty }
    }
    func label(_ text: String, in view: NSView) throws -> (field: NSTextField, box: CGRect) {
      guard let field = labels(view).first(where: { $0.stringValue == text }) else {
        throw Stop.noTarget
      }
      return (field, view.convert(field.bounds, from: field))
    }
    let anywhere = OverlayAnchor.screen(placement: .center)
    let talk = FloatingBubbleView(
      BubbleOverlay(
        id: "talk", text: "Oh, how fun! Can we bring the dog?",
        sourceText: "Åh, vad roligt! Kan vi ta med oss hunden?", anchor: anywhere))
    let step = CalloutCardView(
      CalloutOverlay(
        id: "step", step: 2, title: "Then share it", body: "Everyone on the list gets a link.",
        anchor: anywhere))
    let list = ChecklistHUDView(
      ChecklistOverlay(
        id: "list", title: "Party plan",
        items: [
          OverlayChecklistItem(id: "a", label: "Send the invites", done: true),
          OverlayChecklistItem(
            id: "b", label: "Order the cake from the bakery on the corner before Thursday", done: false),
          OverlayChecklistItem(id: "c", label: "Buy balloons", done: false),
        ], anchor: anywhere)
    ) { _ in }
    try require(talk.isFlipped && step.paper.isFlipped && list.isFlipped)
    let order: [(NSView, [String])] = [
      (talk, ["Åh, vad roligt! Kan vi ta med oss hunden?", "Oh, how fun! Can we bring the dog?"]),
      (step.paper, ["Then share it", "Everyone on the list gets a link."]),
      (
        list,
        [
          "Party plan", "Send the invites",
          "Order the cake from the bakery on the corner before Thursday", "Buy balloons",
        ]
      ),
    ]
    for (view, texts) in order {
      var bottom: CGFloat = -1
      for text in texts {
        let found = try label(text, in: view)
        try require(found.box.minY >= bottom - 0.5)
        bottom = found.box.maxY
        // Every word has room: the label is as big as its own cell asks for, inside the card.
        let need = found.field.cell!.cellSize(
          forBounds: CGRect(x: 0, y: 0, width: found.box.width, height: 10_000))
        try require(need.height <= found.box.height + 0.5 && need.width <= found.box.width + 0.5)
        try require(view.bounds.insetBy(dx: 4, dy: 4).contains(found.box))
      }
    }
    // Every length of message fits, not only the short ones.
    for count in [1, 5, 9, 14, 30, 90] {
      let text = Array(repeating: "balloons", count: count).joined(separator: " ")
      let card = FloatingBubbleView(BubbleOverlay(id: "fit", text: text, anchor: anywhere))
      let found = try label(text, in: card)
      let need = found.field.cell!.cellSize(
        forBounds: CGRect(x: 0, y: 0, width: found.box.width, height: 10_000))
      try require(need.height <= found.box.height + 0.5 && card.bounds.contains(found.box))
    }

    // A tail points at what the card is about, and only from right beside it.
    let words = CGRect(x: 400, y: 300, width: 200, height: 30)
    let below = CGRect(x: 420, y: 342, width: 240, height: 60)
    try require(PaperTail(card: below, about: words)?.side == .top)
    try require(PaperTail(card: below.offsetBy(dx: 0, dy: -114), about: words)?.side == .bottom)
    try require(PaperTail(card: below.offsetBy(dx: 0, dy: 300), about: words) == nil)
    try require(PaperTail(card: words, about: words) == nil)
    controller.render(
      OverlayScene(primitives: [
        .bubble(
          BubbleOverlay(
            id: "tail", text: "Yes",
            anchor: .screen(
              rect: try OverlayRect(x: 400, y: 300, width: 200, height: 30, units: .absolute),
              placement: .bottom)))
      ]), context: context, invisibleOnShare: false)
    guard let tailed = controller.panel(for: "tail")?.contentView as? FloatingBubbleView else {
      throw Stop.noTarget
    }
    try require(tailed.tail?.side == .top && tailed.card.minY == PaperTail.depth)
    controller.clear()

    // Wiping belongs to the picture only. The overlay itself is gone at once.
    let wiping = HighlightOverlayView(
      frame: CGRect(x: 0, y: 0, width: 200, height: 120),
      targetRect: CGRect(x: 40, y: 40, width: 100, height: 40), shape: .circle, strokeWidth: 2.5,
      accent: nil, label: nil, animate: false)
    try require(wiping.wipeInk() > 0 && wiping.activeAnimationCount > 0)

    // 9. SketchOverlayView live layer orientation check: a top-half stroke (cy=15) rendered via
    //    CoreAnimation (`sketchView.layer!.render(in:)`) must render right-side up in the EXACT
    //    same vertical half as a reference flipped-NSView's `refView.layer!.render(in:)` top-half
    //    draw (catches double-flip where `motionContainer.isGeometryFlipped = true` inverts all
    //    strokes and text vertically on live windows!).
    final class TopHalfFlippedRefView: NSView {
      override var isFlipped: Bool { true }
      override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 1, green: 0.3, blue: 0.2, alpha: 1).setFill()
        NSBezierPath(ovalIn: CGRect(x: 42, y: 12, width: 36, height: 24)).fill()
      }
    }
    let topHalfSketch = SketchOverlay(
      id: "orient-top",
      anchor: .screen(placement: .center),
      width: 120, height: 120,
      strokes: [
        .circle(
          cx: 50, cy: 15, r: 10,
          color: try OverlayColor("coral"),
          fill: try OverlayColor("coral"),
          strokeWidth: 3)
      ],
      motion: .draw,
      caption: nil)
    let orientView = SketchOverlayView(topHalfSketch, reduceMotion: true)
    orientView.layoutSubtreeIfNeeded()
    try require(orientView.isFlipped)
    try require(orientView.layer?.isGeometryFlipped == true)
    // No sublayer may double-flip geometry on top of the already-flipped root layer
    let sublayers = orientView.layer?.sublayers ?? []
    try require(!sublayers.isEmpty)
    for sub in sublayers {
      try require(!sub.isGeometryFlipped)
      try require(sub.contentsAreFlipped())
    }

    func averagePaintedRowFromLayer(_ view: NSView) throws -> Double {
      let rw = Int(view.bounds.width)
      let rh = Int(view.bounds.height)
      guard
        let rep = NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: rw, pixelsHigh: rh,
          bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
          colorSpaceName: .calibratedRGB, bytesPerRow: rw * 4, bitsPerPixel: 32),
        let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext,
        let layer = view.layer
      else { throw Stop.screen }
      layer.render(in: ctx)
      var sumY = 0.0
      var count = 0.0
      for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
          if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.2 {
            sumY += Double(y)
            count += 1
          }
        }
      }
      guard count > 10 else { throw Stop.screen }
      return sumY / count
    }

    let refView = TopHalfFlippedRefView(frame: orientView.bounds)
    refView.wantsLayer = true
    refView.display()
    let refLayerRatio = (try averagePaintedRowFromLayer(refView)) / Double(refView.bounds.height)
    let sketchLayerRatio =
      (try averagePaintedRowFromLayer(orientView)) / Double(orientView.bounds.height)
    try require((refLayerRatio > 0.5) == (sketchLayerRatio > 0.5))
    try require(abs(refLayerRatio - sketchLayerRatio) < 0.15)

    // 10. Privacy regression: VisionAnchors.resolve must skip Vision detection on frames marked
    //     `isPrivateOrExcluded: true` or belonging to user `Preferences.shared.excludedBundleIDs`,
    //     while still resolving identical text on a safe non-private frame.
    let ocrW = 320
    let ocrH = 120
    guard
      let ocrRep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: ocrW, pixelsHigh: ocrH,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .calibratedRGB, bytesPerRow: ocrW * 4, bitsPerPixel: 32),
      let ocrGfx = NSGraphicsContext(bitmapImageRep: ocrRep)
    else { throw Stop.screen }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ocrGfx
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: ocrW, height: ocrH).fill()
    ("PRIVATETEXT" as NSString).draw(
      at: NSPoint(x: 24, y: 40),
      withAttributes: [
        .font: NSFont.boldSystemFont(ofSize: 36),
        .foregroundColor: NSColor.black,
      ])
    NSGraphicsContext.restoreGraphicsState()
    guard let ocrImage = ocrRep.cgImage else { throw Stop.screen }
    let ocrBounds = CGRect(x: 0, y: 0, width: ocrW, height: ocrH)

    let privateFrame = Frame(
      pixels: ocrImage, bounds: ocrBounds, display: CGMainDisplayID(),
      protectedBackground: false, windowID: 9001,
      bundleID: "com.apple.Safari", windowTitle: "Private Browsing",
      isPrivateOrExcluded: true)
    let privateCtx = AnchorResolutionContext(
      screenFrame: screenFrame, targetWindowBounds: ocrBounds, frame: privateFrame)
    let privateTextResolved = await VisionAnchors.resolve(
      .text(query: "PRIVATETEXT", occurrence: 0, fallbackRect: nil, placement: nil),
      in: privateCtx)
    try require(privateTextResolved == nil)
    let privateHandResolved = await VisionAnchors.resolve(
      .hand(landmark: .anyTip, handIndex: nil, fallbackRect: nil, placement: .top),
      in: privateCtx)
    try require(privateHandResolved == nil)

    let customExcludedID = "com.example.sprint5.excluded-overlay"
    let savedCustomExcluded = Preferences.shared.customExcludedBundleIDs
    Preferences.shared.setCustomExcludedBundleIDs(savedCustomExcluded + [customExcludedID])
    defer { Preferences.shared.setCustomExcludedBundleIDs(savedCustomExcluded) }

    let excludedBundleFrame = Frame(
      pixels: ocrImage, bounds: ocrBounds, display: CGMainDisplayID(),
      protectedBackground: false, windowID: 9002,
      bundleID: customExcludedID, windowTitle: "Secrets",
      isPrivateOrExcluded: false)
    let excludedBundleCtx = AnchorResolutionContext(
      screenFrame: screenFrame, targetWindowBounds: ocrBounds, frame: excludedBundleFrame)
    let excludedResolved = await VisionAnchors.resolve(
      .text(query: "PRIVATETEXT", occurrence: 0, fallbackRect: nil, placement: nil),
      in: excludedBundleCtx)
    try require(excludedResolved == nil)

    let safeFrame = Frame(
      pixels: ocrImage, bounds: ocrBounds, display: CGMainDisplayID(),
      protectedBackground: false, windowID: 9003,
      bundleID: "com.apple.Notes", windowTitle: "Scratchpad",
      isPrivateOrExcluded: false)
    let safeCtx = AnchorResolutionContext(
      screenFrame: screenFrame, targetWindowBounds: ocrBounds, frame: safeFrame)
    let safeResolved = await VisionAnchors.resolve(
      .text(query: "PRIVATETEXT", occurrence: 0, fallbackRect: nil, placement: nil),
      in: safeCtx)
    try require(safeResolved != nil && safeResolved?.source == .text)
    // While somebody types a password, or the Mac is locked, nothing is read.
    secretTyping = true
    let lockedResolved = await VisionAnchors.resolve(
      .text(query: "PRIVATETEXT", occurrence: 0, fallbackRect: nil, placement: nil),
      in: safeCtx)
    secretTyping = false
    try require(lockedResolved == nil)

    try await drawsWhereTheAppIs()
    try doodleChecks()
    try await labelChecks()
    try await privateControlChecks()
    try await doodleMomentChecks()
    print("OverlayScene Codable, OverlayController, Sketch, Hand, and VisionAnchors checks passed.")
  }

  /// Two screens. Saga's bar was on the left one when the request began, and the app came forward
  /// on the right one, which starts a little higher.
  /// No note covers another one, whatever is asked for and wherever it is.
  @MainActor private static func notesStayApart() throws {
    func check(_ overlay: OverlayController, _ screen: CGRect, _ about: String) throws {
      let papers = overlay.papers
      for (i, a) in papers.enumerated() {
        guard screen.insetBy(dx: -1, dy: -1).contains(a.box) else {
          print("off the screen:", about, a, screen)
          throw Stop.model
        }
        for b in papers.dropFirst(i + 1) where OverlaySeats.covers(a.box, b.box) {
          print("on top of each other:", about, a, b)
          throw Stop.model
        }
        for (id, body) in overlay.characters where OverlaySeats.covers(a.box, body) {
          print("a note on a character:", about, a, id, body)
          throw Stop.model
        }
      }
    }

    // The three notes of the electricity map, as they were filmed on 23 December.
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let map = OverlayController(presentOnScreen: false)
    func note(_ n: Int, _ title: String, _ body: String, _ at: CGRect) throws -> OverlayPrimitive {
      .callout(
        CalloutOverlay(
          id: "c\(n)", step: n, title: title, body: body,
          anchor: .screen(
            rect: try OverlayRect(
              x: at.minX, y: at.minY, width: at.width, height: at.height, units: .absolute),
            point: nil, placement: nil)))
    }
    let words = CGRect(x: 132, y: 688, width: 545, height: 24)
    let world = CGRect(x: 130, y: 750, width: 870, height: 200)
    let sweden = CGRect(x: 1125, y: 772, width: 60, height: 16)
    let three = [
      try note(1, "What this shows", "“This map shows renewables’ share of electricity generation in 2025—not their share of all energy use.”", words),
      try note(2, "The main point", "“The share varies a lot: the darkest countries generate a larger proportion of their electricity from renewables.”", world),
      try note(3, "Examples and caveat", "“Sweden is at 71.2% and the EU at 47.7%. A high share doesn’t tell us how much electricity a country produces overall.”", sweden),
    ]
    map.render(OverlayScene(sceneId: nil, primitives: three), on: laptop)
    try require(map.papers.count == 3)
    try check(map, laptop, "electricity map")
    // They still belong to their own spot: the last one stays beside Sweden and off it.
    guard let last = map.papers.last?.box else { throw Stop.model }
    try require(!OverlaySeats.covers(last, sweden) && hypot(last.midX - sweden.midX, last.midY - sweden.midY) < 420)

    // Notes added later, words that grow, and an answer that opens: still never on top.
    map.render(
      OverlayScene(
        sceneId: nil, replace: false,
        primitives: [
          .bubble(BubbleOverlay(id: "b", text: "One", anchor: .screen(rect: try OverlayRect(x: 1125, y: 772, width: 60, height: 16, units: .absolute), point: nil, placement: .right)))
        ]), on: laptop)
    try require(map.papers.count == 4)
    try check(map, laptop, "one more")
    for length in stride(from: 40, through: 1000, by: 120) {
      try require(map.updateBubble(id: "b", text: String(repeating: "word ", count: length / 5)))
      try check(map, laptop, "growing to \(length)")
    }
    let answer = CGRect(x: 580, y: 0, width: 360, height: 150)
    map.makeRoom(for: answer)
    try require(map.papers.allSatisfy { !OverlaySeats.covers($0.box, answer) })
    map.inTheWay = { [answer] }
    map.render(
      OverlayScene(sceneId: nil, primitives: [try note(1, "Up here", "Beside the clock", CGRect(x: 700, y: 20, width: 90, height: 20))]),
      on: laptop)
    try require(map.papers.count == 1 && !OverlaySeats.covers(map.papers[0].box, answer))
    map.clear(wipe: false)

    // One circle and one note: beside each other, wherever the model wanted the card.
    func pair(_ ring: CGRect, _ hint: CGRect) throws -> (ring: CGRect, card: CGRect) {
      let overlay = OverlayController(presentOnScreen: false)
      let circle = HighlightOverlay(
        id: "h1",
        target: .screen(
          rect: try OverlayRect(x: ring.minX, y: ring.minY, width: ring.width, height: ring.height, units: .absolute),
          point: nil, placement: nil), shape: .circle)
      overlay.render(
        OverlayScene(sceneId: nil, primitives: [.highlight(circle), try note(1, "Accountant as advisor", "Likely yes, if they need to know for the Purpose and are bound by confidentiality obligations at least as protective as this agreement.", hint)]),
        on: laptop)
      guard let card = overlay.papers.first(where: { $0.id == "c1" })?.box else { throw Stop.model }
      try check(overlay, laptop, "circle and note")
      overlay.clear(wipe: false)
      return (ring.insetBy(dx: -12, dy: -12), card)
    }
    let words2 = CGRect(x: 330, y: 345, width: 530, height: 24)
    for hint in [
      CGRect(x: 1180, y: 230, width: 300, height: 140), CGRect(x: 983, y: 640, width: 450, height: 160),
      CGRect(x: 710, y: 330, width: 380, height: 120), CGRect(x: 340, y: 340, width: 500, height: 40),
      CGRect(x: 20, y: 330, width: 200, height: 80), CGRect(x: 400, y: 700, width: 300, height: 100),
    ] {
      let (ring, card) = try pair(words2, hint)
      let away = hypot(
        max(0, card.minX - ring.maxX, ring.minX - card.maxX),
        max(0, card.minY - ring.maxY, ring.minY - card.maxY))
      guard !OverlaySeats.covers(ring, card), away <= 160 else {
        print("a note away from its circle:", ring, card, hint)
        throw Stop.model
      }
    }
    // A circle right across the page still isn't covered by its own note.
    let across = try pair(CGRect(x: 30, y: 400, width: 1450, height: 40), CGRect(x: 600, y: 390, width: 300, height: 60))
    try require(!OverlaySeats.covers(across.ring, across.card))

    // A note that follows a hand past another note goes around it.
    let moving = OverlayController(presentOnScreen: false)
    moving.render(
      try OverlayScene.decode(
        from: #"{"version":1,"primitives":[{"kind":"sticky","id":"s","title":"Stay","body":"I do not move","anchor":{"kind":"screen","rect":{"x":0.5,"y":0.4,"width":0.05,"height":0.05}}},{"kind":"bubble","id":"b","text":"Hej hej","anchor":{"kind":"face","fallbackRect":{"x":0.1,"y":0.4,"width":0.07,"height":0.1}}}]}"#),
      on: laptop)
    try require(moving.papers.count == 2)
    for x in stride(from: 100.0, through: 1400, by: 60) {
      moving.follow("b", to: CGRect(x: x, y: 380, width: 90, height: 90), within: laptop)
      try check(moving, laptop, "following to \(x)")
    }
    moving.clear(wipe: false)

    // Every kind of note, all over, on small and big screens. The same mix each time it runs.
    var seed: UInt64 = 20_261_223
    func random(_ range: ClosedRange<Double>) -> Double {
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return range.lowerBound + Double(seed >> 33) / Double(UInt32.max >> 1) * (range.upperBound - range.lowerBound)
    }
    let texts = ["Yes", "Read this first", "The share varies a lot between countries", String(repeating: "A long note about one thing. ", count: 8)]
    let screens = [CGRect(x: 0, y: 0, width: 1280, height: 800), laptop, CGRect(x: 0, y: -1080, width: 1920, height: 1080)]
    for round in 0..<60 {
      let screen = screens[round % screens.count]
      let count = [2, 3, 5, 8, 12, 24][round % 6]
      // Half of the rounds put everything in one small corner of the page.
      let tight = round % 2 == 0
      let cx = random(0.05...0.7)
      let cy = random(0.05...0.7)
      let primitives = try (0..<count).map { i -> OverlayPrimitive in
        let spot = try OverlayRect(
          x: tight ? cx + random(0...0.12) : random(0...0.9), y: tight ? cy + random(0...0.12) : random(0...0.9),
          width: random(0.01...0.09), height: random(0.01...0.06), units: .normalized)
        let sides: [OverlayPlacement?] = [nil, .right, .left, .top, .bottom, .center]
        let anchor = OverlayAnchor.screen(rect: spot, point: nil, placement: sides[Int(random(0...5.99))])
        let text = texts[Int(random(0...3.99))]
        switch Int(random(0...6.99)) {
        case 0: return .bubble(BubbleOverlay(id: "n\(i)", text: text, anchor: anchor))
        case 1: return .highlight(HighlightOverlay(id: "n\(i)", target: anchor, shape: .circle, label: String(text.prefix(120))))
        case 2:
          return .arrow(
            ArrowOverlay(
              id: "n\(i)", from: .screen(rect: nil, point: try OverlayPoint(x: random(0...1), y: random(0...1), units: .normalized), placement: nil),
              to: anchor, label: String(text.prefix(120))))
        case 3: return .sticky(StickyOverlay(id: "n\(i)", title: "Note", body: text, anchor: anchor))
        default: return .callout(CalloutOverlay(id: "n\(i)", step: i + 1, title: "Step", body: text, anchor: anchor))
        }
      }
      let overlay = OverlayController(presentOnScreen: false)
      overlay.render(OverlayScene(sceneId: nil, primitives: primitives), on: screen)
      try check(overlay, screen, "round \(round) with \(count)")
      // With a few notes there is always room, so nothing may be left out.
      if count <= 5 { try require(overlay.papers.count == count) }
      overlay.clear(wipe: false)
    }

    try withDoodles { book in
      let page = OverlayController(presentOnScreen: false)
      func at(_ box: CGRect) throws -> OverlayAnchor {
        .screen(
          rect: try OverlayRect(x: box.minX, y: box.minY, width: box.width, height: box.height, units: .absolute),
          point: nil, placement: nil)
      }
      func guest(_ name: DoodleName, _ box: CGRect, size: Double = 120) throws -> OverlayPrimitive {
        .sketch(SketchOverlay(id: "guest", anchor: try at(box), width: size, height: size, name: name))
      }
      // A character and 1, 3 or 8 notes about the same thing, in the middle and in the corners.
      let things = [
        CGRect(x: 700, y: 480, width: 80, height: 30), CGRect(x: 14, y: 60, width: 80, height: 30),
        CGRect(x: 1420, y: 930, width: 80, height: 30), CGRect(x: 330, y: 345, width: 530, height: 24),
        CGRect(x: 500, y: 300, width: 420, height: 300),
      ]
      for name in book.names.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
        for (i, thing) in things.enumerated() {
          for count in [1, 3, 8] {
            let notes = try (1...count).map { try note($0, "Step \($0)", texts[$0 % texts.count], thing) }
            let someone = try guest(name, thing)
            for primitives in [[someone] + notes, notes + [someone]] {
              page.render(OverlayScene(sceneId: nil, primitives: primitives), on: laptop)
              try check(page, laptop, "\(name) on thing \(i) with \(count)")
              guard page.papers.count == count, let body = page.characters["guest"],
                let panel = page.panel(for: "guest")
              else {
                print("something is missing:", name, i, count, page.papers.count)
                throw Stop.model
              }
              // It stays where it touches the thing: what the notes keep free is what is drawn.
              try require(flip(panel.frame).insetBy(dx: DoodleView.padding, dy: DoodleView.padding).insetBy(dx: -1, dy: -1).contains(body))
            }
          }
        }
      }
      // Eyes on a whole slide: notes about what is on it still go on it.
      let slide = CGRect(x: 100, y: 80, width: 1312, height: 822)
      page.render(OverlayScene(sceneId: nil, primitives: [try guest(.eyes, slide), try note(1, "Here", "Yes", things[0])]), on: laptop)
      try require(page.papers.count == 1 && page.characters.isEmpty && slide.contains(page.papers[0].box))
      // It comes when there is a note already: the older note goes. A note that comes later goes round it.
      page.render(OverlayScene(sceneId: nil, primitives: [try note(1, "First", "Yes", things[0])]), on: laptop)
      let first = page.papers[0].box
      let under = CGRect(x: first.minX, y: first.maxY + 4, width: 80, height: 30)
      page.render(OverlayScene(sceneId: nil, replace: false, primitives: [try guest(.cat, under)]), on: laptop)
      try require(page.papers.isEmpty && page.characters.count == 1)
      page.render(OverlayScene(sceneId: nil, replace: false, primitives: [try note(2, "Later", "Yes", under)]), on: laptop)
      try require(page.papers.count == 1 && page.characters.count == 1)
      try check(page, laptop, "a later note")
      page.clear(wipe: false)
      try require(page.characters.isEmpty)

      // One that sits on a head waits out of sight while that is under a note.
      let hand = OverlayController(presentOnScreen: false)
      hand.render(
        try OverlayScene.decode(
          from: #"{"version":1,"primitives":[{"kind":"sticky","id":"s","title":"Stay","body":"I do not move","anchor":{"kind":"screen","rect":{"x":0.5,"y":0.4,"width":0.05,"height":0.05}}},{"kind":"sketch","id":"guest","name":"frog","anchor":{"kind":"face","placement":"top","fallbackRect":{"x":0.05,"y":0.5,"width":0.07,"height":0.1}}}]}"#),
        on: laptop)
      guard let panel = hand.panel(for: "guest"), let sticky = hand.papers.first?.box else { throw Stop.model }
      var waited = 0
      for x in stride(from: 60.0, through: 1400, by: 50) {
        hand.follow("guest", to: CGRect(x: x, y: sticky.midY + 60, width: 90, height: 90), within: laptop)
        try check(hand, laptop, "a character following to \(x)")
        try require((panel.alphaValue == 0) == hand.characters.isEmpty)
        waited += panel.alphaValue == 0 ? 1 : 0
      }
      try require(waited > 0 && panel.alphaValue > 0 && hand.papers.count == 1)
      hand.clear(wipe: false)
    }

    // A screen with no room at all says so instead of covering something.
    try require(OverlaySeats.seat(CGRect(x: 10, y: 10, width: 200, height: 100), taken: [laptop], within: laptop) == nil)
    let gapLeft = [CGRect(x: 0, y: 0, width: 1512, height: 860)]
    let squeezed = OverlaySeats.seat(CGRect(x: 40, y: 40, width: 200, height: 100), taken: gapLeft, within: laptop)
    try require(squeezed != nil && !OverlaySeats.covers(squeezed!, gapLeft[0]))
  }

  @MainActor private static func drawsWhereTheAppIs() async throws {
    let left = (
      frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
      usable: CGRect(x: 0, y: 38, width: 1512, height: 944)
    )
    let right = (
      frame: CGRect(x: 1512, y: -98, width: 1920, height: 1080),
      usable: CGRect(x: 1512, y: -73, width: 1920, height: 1055)
    )
    let slack = CGRect(x: 1700, y: 0, width: 1400, height: 900)
    func stage(_ box: CGRect?) -> CGRect {
      VisionAnchors.stage(for: box, screens: [left, right], otherwise: left.usable)
    }
    try require(stage(slack) == right.usable)
    try require(stage(CGRect(x: 1400, y: 100, width: 1000, height: 600)) == right.usable)
    try require(stage(CGRect(x: 100, y: 100, width: 1500, height: 600)) == left.usable)
    // Nothing to go by: it stays where the request began.
    try require(stage(nil) == left.usable)
    try require(stage(CGRect(x: 9000, y: 9000, width: 400, height: 400)) == left.usable)
    // The screens this Mac really has.
    for screen in VisionAnchors.screens {
      let window = screen.frame.insetBy(dx: 200, dy: 200)
      try require(
        VisionAnchors.stage(for: window, screens: VisionAnchors.screens, otherwise: .zero)
          == screen.usable)
    }

    let spot = #"{"x":0.9,"y":0.05,"width":0.04,"height":0.04}"#
    let scene = try OverlayScene.decode(
      from: """
        {"version":1,"ttlMs":15000,"primitives":[
        {"kind":"highlight","id":"ring","target":{"kind":"window","rect":\(spot)},"shape":"circle","label":"Huddle"},
        {"kind":"callout","id":"card","step":1,"title":"Start a huddle","body":"Click the headphones.","anchor":{"kind":"window","rect":\(spot)}},
        {"kind":"highlight","id":"seen","target":{"kind":"screen","rect":\(spot)},"shape":"circle"},
        {"kind":"highlight","id":"guess","target":{"kind":"control","label":"No such button","fallbackRect":\(spot)},"shape":"circle"},
        {"kind":"sticky","id":"note","title":"Tip","body":"It rings nobody.","anchor":{"kind":"screen","placement":"topRight"}}]}
        """)
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    func middle(_ id: String) throws -> CGPoint {
      guard let panel = controller.panel(for: id) else { throw Stop.noTarget }
      let box = flip(panel.frame)
      try require(right.frame.contains(box))
      return CGPoint(x: box.midX, y: box.midY)
    }
    func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 12 }
    // The picture showed only the window.
    await controller.renderResolved(
      scene, on: stage(slack), targetWindowBounds: slack, picture: slack)
    try require(controller.activeIDs.count == 5)
    let button = CGPoint(x: slack.minX + 0.92 * slack.width, y: slack.minY + 0.07 * slack.height)
    _ = try (middle("ring"), middle("card"), middle("note"))
    try require(near(try middle("seen"), button) && near(try middle("guess"), button))
    // The picture showed the whole right screen, menu bar included.
    await controller.renderResolved(
      scene, on: stage(right.frame), targetWindowBounds: slack, picture: right.frame)
    let place = CGPoint(
      x: right.frame.minX + 0.92 * right.frame.width, y: right.frame.minY + 0.07 * right.frame.height)
    try require(near(try middle("seen"), place) && near(try middle("guess"), place))
  }

  /// The ready-made drawings: the same names on both sides, a seat beside the thing they are about,
  /// one small move and then still.
  @MainActor static func doodleChecks() throws {
    try placementChecks()
    try withDoodles { try doodleChecks($0) }
    try flightChecks()
  }

  @MainActor private static func doodleChecks(_ book: DoodleBook) throws {
    let file = try Data(contentsOf: URL(fileURLWithPath: "Resources/saga_doodles.json"))
    let face = try Data(contentsOf: URL(fileURLWithPath: "Resources/saga_face.json"))
    try require(Set(book.names.keys) == Set(DoodleName.allCases).subtracting([.pet]))
    // A damaged or old file shows nothing, never half a drawing.
    try require(DoodleBook(file.dropLast(40), face: face) == nil)
    try require(DoodleBook(Data("{}".utf8), face: face) == nil)
    try require(DoodleBook(file, face: Data("{}".utf8)) == nil)

    func scene(_ name: String, _ anchor: String, _ more: String = "") -> String {
      #"{"version":1,"primitives":[{"kind":"sketch","id":"d","anchor":\#(anchor),"name":"\#(name)"\#(more)}]}"#
    }
    let area = #"{"kind":"window"}"#
    DoodleBook.shared = nil
    try require((try? OverlayScene.decode(from: scene("cat", area))) == nil)
    DoodleBook.shared = book

    let rex = #","pet":{"kind":"dog","coat":"black","marks":"white","pattern":"patches","ears":"up","called":"Rex"}"#
    for bad in [
      scene("Cat", area), scene("unicorn", area), scene("cat", area, #","strokes":[]"#),
      scene("cat", area, #","strokes":[{"type":"dot","cx":50,"cy":50}]"#),
      scene("cat", area, #","width":20"#), scene("cat", area, rex),
      // Saga hasn't met this pet, and a pet is a cat or a dog in one of four colours.
      scene("pet", area), scene("pet", area, #","pet":{"kind":"fish","coat":"white"}"#),
      scene("pet", area, #","pet":{"kind":"cat","coat":"pink"}"#),
      scene("pet", area, #","pet":{"kind":"cat","coat":"white","photo":"x"}"#),
    ] { try require((try? OverlayScene.decode(from: bad)) == nil) }

    let screen = CGRect(x: 0, y: 38, width: 1512, height: 944)
    let window = CGRect(x: 200, y: 260, width: 1000, height: 600)
    let hand = HandAnchorDetection(
      point: CGPoint(x: 700, y: 500), bounds: CGRect(x: 686, y: 486, width: 28, height: 28),
      landmark: .indexTip, confidence: 0.9)
    let context = AnchorResolutionContext(
      screenFrame: screen, targetWindowBounds: window, injectedHands: [hand])
    let controller = OverlayController(presentOnScreen: false)
    defer { controller.clear(wipe: false) }
    func box(_ json: String, _ context: AnchorResolutionContext, hidden: Bool = false) throws
      -> (CGRect, DoodleView)
    {
      let scene = try OverlayScene.decode(from: json)
      try require(try OverlayScene.decode(from: JSONEncoder().encode(scene)) == scene)
      controller.render(scene, context: context, invisibleOnShare: hidden)
      guard let panel = controller.panel(for: "d"), let view = panel.contentView as? DoodleView
      else { throw Stop.noTarget }
      try require(panel.ignoresMouseEvents)
      try require(panel.sharingType == (hidden ? .none : .readOnly))
      return (flip(panel.frame), view)
    }
    let fallback = #""fallbackRect":{"x":0.4,"y":0.5,"width":0.1,"height":0.05}"#
    let thing = CGRect(x: 600, y: 560, width: 100, height: 30)
    let places: [(String, CGRect?)] = [
      (area, nil), (#"{"kind":"screen","placement":"center"}"#, nil),
      (#"{"kind":"window","rect":{"x":0.4,"y":0.5,"width":0.1,"height":0.05}}"#, thing),
      (#"{"kind":"control","label":"No such button",\#(fallback)}"#, thing),
      (#"{"kind":"text","query":"No such word",\#(fallback)}"#, thing),
      (#"{"kind":"face",\#(fallback)}"#, thing),
      (#"{"kind":"hand","landmark":"indexTip"}"#, hand.bounds),
    ]
    // The first time it comes with its looks. After that the name is enough.
    _ = try box(scene("pet", area, rex), context)
    try require(DoodlePet.saved?.called == "Rex" && DoodlePet.saved?.ears == .up)
    try require(DoodlePet.hint(for: "Draw rex on the button") == "Rex, a dog")
    try require(DoodlePet.hint(for: "What is the weather?") == "a dog")
    for name in DoodleName.allCases {
      guard let doodle = book.drawing(name, pet: .saved) else { throw Stop.noTarget }
      for (anchor, target) in places {
        let (frame, view) = try box(scene(name.rawValue, anchor), context, hidden: true)
        try require(try inked(view) > (name == .eyes ? 60 : 200))
        if name == .eyes {
          // On the thing itself, with the same room on both sides, so it stays there when it moves.
          guard let target else { continue }
          try require(abs(frame.midX - target.midX) < 1 && abs(frame.midY - target.midY) < 1)
          continue
        }
        try require(screen.contains(frame) && view.bounds.width == OverlayLimits.doodleSize + 24)
        guard var target else { continue }
        if anchor.contains("face") { target = DoodleView.head(around: target) }
        if name == .hand, anchor.contains("hand") {
          // A high five lies on the hand.
          try require(abs(frame.midX - 700) < 1 && abs(frame.midY - 500) < 1)
          continue
        }
        // It touches what it is about and leaves it readable.
        var near = frame.insetBy(dx: DoodleView.padding, dy: DoodleView.padding)
        // Under the lowest line there is nothing.
        let low = doodle.parts.flatMap(\.lines).flatMap(\.points).map(\.y).max() ?? 100
        near.size.height *= min(1, low / 100)
        let covered = near.intersection(target)
        let much = covered.isNull ? 0 : covered.width * covered.height / (target.width * target.height)
        guard much < 0.72 else { fatalError("\(name) covers \(much) of \(target) from \(frame)") }
        try require(near.insetBy(dx: -16, dy: -16).intersects(target))
      }
      // Less motion: all there at once, and nothing moves.
      let wraps = name == .eyes ? (size: CGSize(width: 100, height: 30), above: CGFloat(200)) : nil
      for still in [true, false] {
        let view = DoodleView(
          doodle, size: 120, style: DoodleStyle(wraps: wraps), face: book.face, reduceMotion: still)
        view.arrive(after: 0.5)
        try require((view.activeAnimationCount == 0) == still)
        try require((view.eyes?.at.count ?? 2) == 2 && (view.eyes == nil) == (name == .hand))
      }
    }

    // The mouse faces the button from either side, and moves over when there is no room.
    func button(_ x: CGFloat, _ y: CGFloat = 500) -> String {
      #"{"kind":"screen","rect":{"x":\#(x),"y":\#(y),"width":80,"height":30,"units":"absolute"}}"#
    }
    let roomy = try box(scene("mouse", button(700)), context).0
    let tight = try box(scene("mouse", button(20)), context).0
    try require(roomy.maxX < 712 && tight.minX > 88)
    func mouse(_ mirrored: Bool) -> DoodleView {
      DoodleView(
        book.names[.mouse]!, size: 120, style: DoodleStyle(mirrored: mirrored), face: book.face,
        reduceMotion: true)
    }
    let left = try inkedMiddle(mouse(false))
    let right = try inkedMiddle(mouse(true))
    try require(abs(left + right - 144) < 3 && abs(left - right) > 3)
    // Its eyes look at the button from either side as well.
    try require(mouse(false).eyes!.gaze.x > 0.5 && mouse(true).eyes!.gaze.x < -0.5)
    // The cat sits on the window's edge, and in its corner when nothing fits above it.
    let on = try box(scene("cat", area), context).0
    try require(abs(on.maxY - window.minY) < 24 && on.minY < window.minY - 80)
    let tall = AnchorResolutionContext(
      screenFrame: screen, targetWindowBounds: CGRect(x: 200, y: 40, width: 1000, height: 900))
    let corner = try box(scene("cat", area), tall).0
    try require(corner.maxX <= 1200 && corner.minX > 1000 && corner.maxY <= 940)
    // The other cat looks over an edge: the top one, or the bottom one of a tall window.
    let peek = try box(scene("peek", area), context).0
    let low = try box(scene("peek", area), tall).0
    try require(peek.minY < window.minY - 60 && peek.maxY > window.minY && peek.maxY < window.minY + 44)
    try require(low.minY < 940 - 60 && low.maxY > 940 && low.maxY < 940 + 44)
    // At the top of the screen the eyes hang under a small button, where they can be seen.
    let high = try box(scene("eyes", button(700, 40)), context)
    let usual = try box(scene("eyes", button(700)), context)
    try require(high.0.minY + high.1.eyes!.at[0].y > 74 && usual.0.minY + usual.1.eyes!.at[0].y < 500)
    // Words go over its head there, not between the cat and the window.
    let said = try box(scene("cat", area, #","caption":"This one is new""#), context)
    guard let tag = said.1.subviews.first(where: { $0 is PaperTag }) else { throw Stop.noTarget }
    try require(tag.frame.midY < said.1.bounds.midY - 40 && said.1.bounds.contains(tag.frame))
    try require(abs(said.0.maxY - on.maxY) < 2)

    // Laughing and closed eyes open again, and turn yellow, while Saga sees the screen.
    let frog = DoodleView(book.names[.frog]!, size: 120, face: book.face, reduceMotion: true)
    let laughing = try inkSpots(frog, navy: true).count
    frog.amber = true
    try require(try inkSpots(frog, navy: true).count != laughing)

    // Dressed for the day.
    let hats = [(12, 1), (12, 26), (12, 27), (12, 31), (1, 1), (1, 2), (6, 1)].map {
      book.hat(on: doodleDay($0.0, $0.1)).map { $0.parts[0].lines.count }
    }
    let (santa, party) = (book.santa.parts[0].lines.count, book.party.parts[0].lines.count)
    try require(santa != party && hats == [santa, santa, nil, party, party, nil, nil])
    let bare = try inked(try box(scene("cat", area), context).1)
    DoodleBook.today = { doodleDay(12, 24) }
    try require(try inked(try box(scene("cat", area), context).1) != bare)
    DoodleBook.today = { doodleDay(6, 1) }

    // Paw prints lead to the thing, left and right, and stop just before it.
    let walk = #"{"primitives":[{"kind":"arrow","id":"d","from":\#(button(300, 800)),"to":\#(button(900, 400)),"style":"paws"}]}"#
    let way = try OverlayScene.decode(from: walk)
    try require(try OverlayScene.decode(from: JSONEncoder().encode(way)) == way)
    try require((try? OverlayScene.decode(from: walk.replacingOccurrences(of: "paws", with: "hoofs"))) == nil)
    controller.render(way, context: context)
    guard let trail = controller.panel(for: "d")?.contentView as? ArrowOverlayView else { throw Stop.noTarget }
    try require(trail.prints.count > 12 && trail.strokes.isEmpty && !trail.nudges)
    let line = (0...60).map { CGPoint(x: CGFloat($0) * 5, y: 50) }
    let spots = PawPrints.spots(along: line)
    try require(zip(spots, spots.dropFirst()).allSatisfy { $0.at.x < $1.at.x && ($0.at.y - 50) * ($1.at.y - 50) < 0 })
    try require(spots.last!.at.x <= 300 && spots.last!.at.x > 285 && spots.first!.at.x >= -1)
    try require(PawPrints.spots(along: [.zero, CGPoint(x: 20, y: 0)]).count == 2)
    let far = PawPrints.spots(along: [.zero, CGPoint(x: 5000, y: 0)])
    try require(far.count == PawPrints.most && far[0].at.x < 20 && far.last!.at.x > 4980)
    // Eyes on something bigger than the screen stay on the screen.
    let huge = #"{"kind":"screen","rect":{"x":-4000,"y":-4000,"width":9000,"height":9000,"units":"absolute"}}"#
    try require(try box(scene("eyes", huge), context).0.width < screen.width + 200)

    // A note about the same thing, or about something beside it, never covers the character.
    for name in ["mouse", "cat", "peek", "dog"] {
      let at = button(700)
      let (alone, _) = try box(scene(name, at), context)
      let drawn = alone.insetBy(dx: DoodleView.padding + 3, dy: DoodleView.padding + 3)
      for spot in [at, button(700, 420), button(600), button(640, 440)] {
        let note = #"{"kind":"callout","id":"n","step":1,"title":"Send it","body":"Then you are done.","anchor":\#(spot)}"#
        let one = #"{"kind":"sketch","id":"d","name":"\#(name)","anchor":\#(at)}"#
        for both in [[one, note], [note, one]] {
          let scene = try OverlayScene.decode(from: #"{"primitives":[\#(both.joined(separator: ","))]}"#)
          controller.render(scene, context: context, invisibleOnShare: false)
          guard let card = controller.papers.first(where: { $0.id == "n" })?.box else { throw Stop.noTarget }
          guard !OverlaySeats.covers(card, drawn) else {
            fatalError("A note at \(card) covers the \(name) at \(drawn)")
          }
        }
      }
    }
  }

  /// Saga has one pair of eyes: in the notch, or on a character, and always home in the end.
  @MainActor private static func flightChecks() throws {
    try withDoodles { book in
      let face = NotchFaceView(book.face, frame: CGRect(x: 0, y: 0, width: 260, height: 38))
      face.place(.around(width: 260, notchHeight: 38, ear: 40, showsMouth: true), animated: false)
      func seen() -> [Float] { (face.layer?.sublayers ?? []).prefix(3).map(\.opacity) }
      try require(seen() == [1, 1, 1])
      face.eyesAway = true
      // The mouth stays where it was. A small face in one ear leaves as a whole.
      try require(seen() == [0, 0, 1])
      face.place(.whole(at: CGPoint(x: 200, y: 19), scale: 0.3), animated: false)
      try require(seen() == [0, 0, 0])
      face.eyesAway = false
      try require(seen() == [1, 1, 1] && face.eyesOnScreen() == nil)

      let flight = EyeFlight()
      let place = CGRect(x: 300, y: 300, width: 144, height: 144)
      let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
      func view(_ name: DoodleName) -> DoodleView {
        DoodleView(book.names[name]!, size: 120, face: book.face, reduceMotion: false)
      }
      let (cat, dog) = (view(.cat), view(.dog))
      // Without a face in the notch, or with less motion, a character has eyes of its own.
      try require(flight.leave(for: cat, in: place, on: screen, hidden: true) == 0 && flight.guest == nil)
      flight.face = { face }
      flight.still = { true }
      try require(flight.leave(for: cat, in: place, on: screen, hidden: true) == 0 && !face.eyesAway)
      try require(flight.leave(for: view(.hand), in: place, on: screen, hidden: true) == 0)
      flight.still = { false }
      flight.amber = true
      let long = flight.leave(for: cat, in: place, on: screen, hidden: true)
      try require(long > 0.3 && long < 1 && face.eyesAway && flight.guest === cat && cat.amber)
      // The second character can't have them too, and can't send them home.
      try require(flight.leave(for: dog, in: place, on: screen, hidden: true) == 0 && !dog.amber)
      flight.back(from: dog, in: place, hop: true, hidden: true)
      try require(flight.guest === cat && face.eyesAway)
      flight.amber = false
      try require(!cat.amber)
      flight.back(from: cat, in: place, hop: false, hidden: true)
      try require(flight.guest == nil && !face.eyesAway)
      // One leaves and the next one comes: the eyes go straight across.
      try require(flight.leave(for: dog, in: place, on: screen, hidden: true) > 0.3)
      flight.back(from: dog, in: place, hop: true, hidden: true)
      try require(flight.guest == nil && face.eyesAway)
      try require(flight.leave(for: cat, in: place, on: screen, hidden: true) > 0.3)
      flight.back(from: cat, in: place, hop: false, hidden: true)
      try require(!face.eyesAway)
    }
  }

  @MainActor private static func picture(of view: NSView) throws -> NSBitmapImageRep {
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Stop.screen }
    view.cacheDisplay(in: view.bounds, to: rep)
    return rep
  }

  @MainActor private static func inkSpots(_ view: NSView, navy: Bool = false) throws -> [CGPoint] {
    let rep = try picture(of: view)
    let scale = CGFloat(rep.pixelsWide) / view.bounds.width
    return stride(from: 0, to: rep.pixelsHigh, by: 3).flatMap { y in
      stride(from: 0, to: rep.pixelsWide, by: 3).compactMap { x in
        guard let color = rep.colorAt(x: x, y: y), color.alphaComponent > 0.5,
          !navy || color.redComponent < 0.2 && color.blueComponent < 0.35
        else { return nil }
        return CGPoint(x: CGFloat(x) / scale, y: CGFloat(y) / scale)
      }
    }
  }

  @MainActor private static func inked(_ view: NSView) throws -> Int { try inkSpots(view).count }

  @MainActor private static func inkedMiddle(_ view: NSView) throws -> CGFloat {
    let spots = try inkSpots(view)
    return spots.reduce(0) { $0 + $1.x } / CGFloat(max(1, spots.count))
  }
}

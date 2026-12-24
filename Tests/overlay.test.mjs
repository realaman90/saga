import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
	DOODLE_NAMES,
	DOODLE_SIZE,
	DOODLE_STAYS_MS,
	MAX_CHECKLIST_ITEMS,
	MAX_OVERLAY_BUBBLE_TEXT_LENGTH,
	MAX_OVERLAY_JSON_BYTES,
	MAX_OVERLAY_PRIMITIVES,
	MAX_SKETCH_PATH_POINTS,
	MAX_SKETCH_SIZE,
	MAX_SKETCH_STROKES,
	MIN_SKETCH_SIZE,
	OVERLAY_NAMED_COLORS,
	OVERLAY_SCHEMA_VERSION,
	besideWhenAsked,
	isSafeOverlayText,
	mergeOverlayUpdate,
	overlayRules,
	parseOverlayPatch,
	parseOverlayScene,
	parseOverlaySceneJSON,
	safeParseOverlayScene,
} from "../Engine/overlay.ts";

function fullSceneFixture() {
	return {
		version: 1,
		sceneId: "demo-scene-1",
		replace: true,
		ttlMs: 15000,
		primitives: [
			{
				kind: "bubble",
				id: "bubble-translate",
				text: "Welcome to the architecture review.",
				sourceText: "आर्किटेक्चर रिव्यू में आपका स्वागत है।",
				anchor: {
					kind: "face",
					speakerIndex: 0,
					fallbackRect: { x: 0.1, y: 0.1, width: 0.2, height: 0.25 },
					placement: "bottom",
				},
				streaming: true,
				maxWidth: 420,
				accent: "teal",
				opacity: 0.96,
			},
			{
				kind: "spotlight",
				id: "spot-main",
				target: {
					kind: "screen",
					rect: { x: 0.2, y: 0.25, width: 0.4, height: 0.3, units: "normalized" },
				},
				padding: 12,
				cornerRadius: 16,
				scrimOpacity: 0.5,
				label: "Active panel",
				accent: "blue",
			},
			{
				kind: "callout",
				id: "callout-step1",
				step: 1,
				title: "Open Export Menu",
				body: "Choose PDF or PNG before sharing.",
				anchor: {
					kind: "control",
					label: "Export",
					role: "AXButton",
					identifier: "export-btn",
					fallbackRect: { x: 800, y: 120, width: 110, height: 32, units: "absolute" },
					placement: "right",
				},
				accent: "amber",
			},
			{
				kind: "arrow",
				id: "arrow-cue",
				from: {
					kind: "screen",
					point: { x: 0.25, y: 0.2, units: "normalized" },
				},
				to: {
					kind: "text",
					query: "Submit",
					occurrence: 0,
					fallbackRect: { x: 0.6, y: 0.7, width: 0.12, height: 0.05 },
				},
				curvature: 0.3,
				strokeWidth: 4,
				label: "Click here",
				accent: "coral",
			},
			{
				kind: "highlight",
				id: "hl-band",
				target: {
					kind: "screen",
					rect: { x: 100, y: 200, width: 320, height: 28, units: "absolute" },
				},
				shape: "band",
				padding: 4,
				strokeWidth: 2,
				label: "Key row",
				accent: "green",
			},
			{
				kind: "checklist",
				id: "hud-steps",
				title: "Launch Steps",
				items: [
					{ id: "c1", label: "Verify build", done: true },
					{ id: "c2", label: "Share screen safely", done: false },
				],
				anchor: { kind: "screen", placement: "topRight" },
				interactive: true,
				accent: "blue",
			},
			{
				kind: "sticky",
				id: "sticky-note",
				title: "Talking Point",
				body: "Mention Q3 latency drop from 420ms to 110ms.",
				windowId: 4242,
				anchor: { kind: "window", windowId: 4242, placement: "topRight" },
				accent: "purple",
			},
		],
	};
}

test("parses a complete cross-platform OverlayScene covering all 7 primitives and 5 anchor kinds", () => {
	const raw = fullSceneFixture();
	const scene = parseOverlayScene(raw);
	assert.equal(scene.version, OVERLAY_SCHEMA_VERSION);
	assert.equal(scene.sceneId, "demo-scene-1");
	assert.equal(scene.replace, true);
	assert.equal(scene.primitives.length, 7);

	const kinds = scene.primitives.map((p) => p.kind);
	assert.deepEqual(kinds, [
		"bubble",
		"spotlight",
		"callout",
		"arrow",
		"highlight",
		"checklist",
		"sticky",
	]);

	// JSON string parsing round-trip matches structured parsing.
	const fromJSON = parseOverlaySceneJSON(JSON.stringify(scene));
	assert.deepEqual(fromJSON, scene);
});

test("fills schema defaults cleanly for minimal primitives and absolute/normalized coordinates", () => {
	const scene = parseOverlayScene({
		primitives: [
			{
				kind: "bubble",
				id: "b1",
				text: "Streaming...",
				anchor: { kind: "face" },
			},
			{
				kind: "highlight",
				id: "h1",
				target: {
					kind: "window",
					rect: { x: 0.05, y: 0.1, width: 0.9, height: 0.8 },
				},
				shape: "circle",
			},
			{
				kind: "arrow",
				id: "a1",
				from: { kind: "screen", point: { x: -400, y: 120, units: "absolute" } },
				to: { kind: "window", point: { x: 0.5, y: 0.5 } },
			},
			{
				kind: "sticky",
				id: "s1",
				body: "Pinned reminder",
			},
		],
	});

	assert.equal(scene.version, 1);
	assert.equal(scene.replace, true);
	const bubble = scene.primitives[0];
	assert.equal(bubble.kind, "bubble");
	assert.equal(bubble.streaming, false);
	assert.equal(bubble.maxWidth, 360);

	const hl = scene.primitives[1];
	assert.equal(hl.kind, "highlight");
	assert.equal(hl.shape, "circle");
	assert.equal(hl.padding, 6);
	assert.equal(hl.strokeWidth, 2.5);
	assert.equal(hl.target.kind, "window");
	assert.equal(hl.target.rect?.units, "normalized");

	const arrow = scene.primitives[2];
	assert.equal(arrow.kind, "arrow");
	assert.equal(arrow.curvature, 0.22);
	assert.equal(arrow.strokeWidth, 3.5);
});

test("rejects malformed schemas, unknown fields, duplicate IDs, and primitive caps", () => {
	// Wrong schema version
	assert.throws(() => parseOverlayScene({ version: 2, primitives: [] }));

	// Unknown top-level key (.strict())
	assert.throws(() => parseOverlayScene({ primitives: [], extra: true }));

	// Unknown primitive key (.strict())
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "sticky",
					id: "s1",
					body: "ok",
					injected: "nope",
				},
			],
		}),
	);

	// Duplicate primitive IDs
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{ kind: "sticky", id: "dup", body: "one" },
				{ kind: "sticky", id: "dup", body: "two" },
			],
		}),
	);

	// Primitive cap: MAX_OVERLAY_PRIMITIVES passes, +1 rejects
	const atCap = Array.from({ length: MAX_OVERLAY_PRIMITIVES }, (_, i) => ({
		kind: "sticky",
		id: `note-${i}`,
		body: `Item ${i}`,
	}));
	assert.equal(parseOverlayScene({ primitives: atCap }).primitives.length, MAX_OVERLAY_PRIMITIVES);
	assert.throws(() =>
		parseOverlayScene({
			primitives: [...atCap, { kind: "sticky", id: "note-overflow", body: "too many" }],
		}),
	);

	// Checklist empty, duplicate item IDs, and exceeding MAX_CHECKLIST_ITEMS
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "checklist",
					id: "chk-empty",
					items: [],
					anchor: { kind: "screen", placement: "topRight" },
				},
			],
		}),
	);
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "checklist",
					id: "chk-dup",
					items: [
						{ id: "a", label: "First", done: false },
						{ id: "a", label: "Second", done: true },
					],
					anchor: { kind: "screen", placement: "topRight" },
				},
			],
		}),
	);
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "checklist",
					id: "chk-over",
					items: Array.from({ length: MAX_CHECKLIST_ITEMS + 1 }, (_, i) => ({
						id: `item-${i}`,
						label: `Task ${i}`,
						done: false,
					})),
					anchor: { kind: "screen", placement: "topRight" },
				},
			],
		}),
	);
});

test("rejects non-finite, out-of-bounds geometry, invalid anchors, and unsafe/oversized text", () => {
	// Non-finite coordinates
	for (const badNum of [Number.NaN, Number.POSITIVE_INFINITY, Number.NEGATIVE_INFINITY]) {
		assert.equal(
			safeParseOverlayScene({
				primitives: [
					{
						kind: "spotlight",
						id: "sp-bad",
						target: {
							kind: "screen",
							rect: { x: badNum, y: 0.1, width: 0.2, height: 0.2 },
						},
					},
				],
			}).success,
			false,
		);
	}

	// Normalized rect overflowing [0..1]
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "spotlight",
					id: "sp-overflow",
					target: {
						kind: "screen",
						rect: { x: 0.7, y: 0.2, width: 0.5, height: 0.3 },
					},
				},
			],
		}),
	);

	// Absolute rect out of bounds or non-positive
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "highlight",
					id: "hl-oob",
					target: {
						kind: "screen",
						rect: { x: 20000, y: 10, width: 100, height: 40, units: "absolute" },
					},
				},
			],
		}),
	);

	// Invalid anchors (screen without rect/point/placement; control without any selector)
	assert.throws(() =>
		parseOverlayScene({
			primitives: [{ kind: "bubble", id: "b-bad", text: "Hi", anchor: { kind: "screen" } }],
		}),
	);
	assert.throws(() =>
		parseOverlayScene({
			primitives: [{ kind: "bubble", id: "b-ctrl", text: "Hi", anchor: { kind: "control" } }],
		}),
	);

	// Invalid IDs (path traversal / whitespace)
	assert.throws(() =>
		parseOverlayScene({
			primitives: [{ kind: "sticky", id: "../evil", body: "hello" }],
		}),
	);

	// Unsafe text (control chars, bidi override, javascript:, leaked API keys)
	assert.equal(isSafeOverlayText("नमस्ते — हिंदी में अनुवाद", true), true);
	assert.equal(isSafeOverlayText("hello\u0000world", true), false);
	assert.equal(isSafeOverlayText("spoof\u202Etext", false), false);
	assert.equal(isSafeOverlayText("javascript:alert(1)", true), false);
	assert.equal(isSafeOverlayText("key sk-proj1234567890abcdef", true), false);

	for (const unsafe of [
		"bad\u0007bell",
		"bidi\u202Eoverride",
		"javascript:void(0)",
		"token ghp_1234567890abcdefghij",
		"x".repeat(MAX_OVERLAY_BUBBLE_TEXT_LENGTH + 1),
	]) {
		assert.throws(() =>
			parseOverlayScene({
				primitives: [
					{
						kind: "bubble",
						id: "b-unsafe",
						text: unsafe,
						anchor: { kind: "screen", placement: "bottom" },
					},
				],
			}),
		);
	}

	// Oversized raw JSON rejected before parsing
	assert.throws(() => parseOverlaySceneJSON(" ".repeat(MAX_OVERLAY_JSON_BYTES + 1)), RangeError);
	assert.throws(() => parseOverlaySceneJSON(""), RangeError);
});

test("mergeOverlayUpdate streams bubble updates, toggles checklist items, upserts, removes, and enforces invariants", () => {
	const initial = parseOverlayScene({
		sceneId: "live-session",
		primitives: [
			{
				kind: "bubble",
				id: "b-live",
				text: "Hello",
				sourceText: "नमस्ते",
				anchor: { kind: "face", speakerIndex: 0 },
				streaming: true,
			},
			{
				kind: "checklist",
				id: "chk-1",
				title: "Steps",
				items: [
					{ id: "s1", label: "First step", done: false },
					{ id: "s2", label: "Second step", done: false },
				],
				anchor: { kind: "screen", placement: "topRight" },
			},
			{
				kind: "sticky",
				id: "st-1",
				body: "Old note",
			},
		],
	});

	// 1) Stream chunk append + checklist toggle + upsert + remove without mutating original
	const patch = parseOverlayPatch({
		bubbleUpdates: [
			{
				id: "b-live",
				appendText: " everyone, let's begin.",
				appendSourceText: " सब लोग, चलिए शुरू करते हैं।",
				streaming: false,
			},
		],
		checklistUpdates: [{ id: "chk-1", itemId: "s1", done: true }],
		removeIds: ["st-1"],
		upsert: [
			{
				kind: "callout",
				id: "c-new",
				step: 1,
				title: "Look here",
				anchor: { kind: "screen", placement: "center" },
			},
		],
	});

	const updated = mergeOverlayUpdate(initial, patch);
	// Original untouched
	assert.equal(initial.primitives[0].kind === "bubble" && initial.primitives[0].text, "Hello");
	assert.equal(initial.primitives.length, 3);

	const bubble = updated.primitives.find((p) => p.id === "b-live");
	assert.equal(bubble?.kind, "bubble");
	assert.equal(bubble.text, "Hello everyone, let's begin.");
	assert.equal(bubble.sourceText, "नमस्ते सब लोग, चलिए शुरू करते हैं।");
	assert.equal(bubble.streaming, false);

	const checklist = updated.primitives.find((p) => p.id === "chk-1");
	assert.equal(checklist?.kind, "checklist");
	assert.equal(checklist.items[0].done, true);
	assert.equal(checklist.items[1].done, false);

	assert.equal(updated.primitives.some((p) => p.id === "st-1"), false);
	assert.equal(updated.primitives.some((p) => p.id === "c-new"), true);

	// 2) Direct bubble replacement + clearAll with fresh upsert
	const replaced = mergeOverlayUpdate(updated, {
		bubbleUpdates: [{ id: "b-live", text: "Replaced cleanly." }],
	});
	const replacedBubble = replaced.primitives.find((p) => p.id === "b-live");
	assert.equal(replacedBubble?.kind === "bubble" && replacedBubble.text, "Replaced cleanly.");

	const cleared = mergeOverlayUpdate(replaced, {
		clearAll: true,
		upsert: [{ kind: "sticky", id: "fresh", body: "Clean slate" }],
	});
	assert.deepEqual(
		cleared.primitives.map((p) => p.id),
		["fresh"],
	);

	// 3) Streaming invariant violations fail closed
	assert.throws(() =>
		mergeOverlayUpdate(initial, {
			bubbleUpdates: [{ id: "missing", appendText: "x" }],
		}),
	);
	assert.throws(() =>
		mergeOverlayUpdate(initial, {
			bubbleUpdates: [{ id: "chk-1", appendText: "wrong kind" }],
		}),
	);
	assert.throws(() =>
		mergeOverlayUpdate(initial, {
			bubbleUpdates: [{ id: "b-live", text: "a", appendText: "b" }],
		}),
	);
	assert.throws(() =>
		mergeOverlayUpdate(initial, {
			bubbleUpdates: [
				{ id: "b-live", appendText: "a".repeat(MAX_OVERLAY_BUBBLE_TEXT_LENGTH) },
			],
		}),
	);
	assert.throws(() =>
		mergeOverlayUpdate(initial, {
			checklistUpdates: [{ id: "chk-1", itemId: "nope", done: true }],
		}),
	);
	assert.throws(() =>
		mergeOverlayUpdate(initial, {
			upsert: Array.from({ length: MAX_OVERLAY_PRIMITIVES }, (_, i) => ({
				kind: "sticky",
				id: `extra-${i}`,
				body: "overflow",
			})),
		}),
	);
});

test("hand anchor supports all 8 landmarks, defaults, handIndex, fallbackRect, and rejects invalid/unknown keys", () => {
	const landmarks = [
		"anyTip",
		"indexTip",
		"thumbTip",
		"middleTip",
		"ringTip",
		"littleTip",
		"palm",
		"wrist",
	];
	for (const landmark of landmarks) {
		const scene = parseOverlayScene({
			primitives: [
				{
					kind: "callout",
					id: `c-${landmark}`,
					step: 1,
					title: "Hand target",
					anchor: {
						kind: "hand",
						landmark,
						handIndex: 0,
						fallbackRect: { x: 0.4, y: 0.3, width: 0.12, height: 0.12 },
						placement: "top",
					},
				},
			],
		});
		const p = scene.primitives[0];
		assert.equal(p.kind, "callout");
		assert.equal(p.anchor.kind, "hand");
		assert.equal(p.anchor.landmark, landmark);
		assert.equal(p.anchor.handIndex, 0);
	}

	// Default landmark is anyTip
	const defaulted = parseOverlayScene({
		primitives: [
			{
				kind: "bubble",
				id: "b-hand",
				text: "Perched here",
				anchor: { kind: "hand" },
			},
		],
	});
	const b = defaulted.primitives[0];
	assert.equal(b.kind === "bubble" && b.anchor.kind === "hand" && b.anchor.landmark, "anyTip");

	// Reject invalid landmark, out-of-range handIndex, unknown keys
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{ kind: "bubble", id: "b1", text: "x", anchor: { kind: "hand", landmark: "elbow" } },
			],
		}),
	);
	for (const badIdx of [-1, 4, 1.5]) {
		assert.throws(() =>
			parseOverlayScene({
				primitives: [
					{ kind: "bubble", id: "b1", text: "x", anchor: { kind: "hand", handIndex: badIdx } },
				],
			}),
		);
	}
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{ kind: "bubble", id: "b1", text: "x", anchor: { kind: "hand", extraKey: true } },
			],
		}),
	);
});

test("sketch primitive supports all 6 strokes, all 5 motions, named + #RRGGBB colors, trackLive defaults, and strict bounds", () => {
	const motions = ["draw", "bounce", "wiggle", "sparkle", "pulse"];
	for (const motion of motions) {
		const scene = parseOverlayScene({
			primitives: [
				{
					kind: "sketch",
					id: `sk-${motion}`,
					anchor: {
						kind: "hand",
						landmark: "indexTip",
						fallbackRect: { x: 0.42, y: 0.32, width: 0.14, height: 0.14 },
					},
					width: 180,
					height: 160,
					motion,
					caption: "Animated sketch",
					strokes: [
						{
							type: "path",
							points: [
								[15, 70],
								[30, 40],
								[50, 30],
								[70, 40],
								[85, 70],
							],
							smooth: true,
							closed: true,
							color: "brown",
							fill: "cream",
							strokeWidth: 3.5,
						},
						{ type: "circle", cx: 50, cy: 50, r: 22, color: "#FF8800", fill: "#fff4d2", strokeWidth: 2.5 },
						{ type: "ellipse", cx: 32, cy: 36, rx: 10, ry: 16, rotation: -20, color: "gold", fill: "amber" },
						{ type: "arc", cx: 50, cy: 58, r: 10, startAngle: 20, endAngle: 160, color: "coral", strokeWidth: 3 },
						{ type: "dot", cx: 42, cy: 48, r: 3.5, color: "black" },
						{ type: "text", x: 50, y: 92, text: "Hi!", size: 14, color: "white" },
					],
				},
			],
		});
		const sk = scene.primitives[0];
		assert.equal(sk.kind, "sketch");
		assert.equal(sk.motion, motion);
		assert.equal(sk.strokes.length, 6);
		assert.equal(sk.trackLive, true); // defaults true for hand
	}

	// Verify all named colors accepted & defaults for non-hand/face anchor
	const namedScene = parseOverlayScene({
		primitives: [
			{
				kind: "sketch",
				id: "sk-colors",
				anchor: { kind: "screen", placement: "center" },
				strokes: OVERLAY_NAMED_COLORS.map((color, i) => ({
					type: "dot",
					cx: 10 + i * 6,
					cy: 50,
					color,
				})),
			},
		],
	});
	const skColors = namedScene.primitives[0];
	assert.equal(skColors.kind, "sketch");
	assert.equal(skColors.width, 150);
	assert.equal(skColors.height, 150);
	assert.equal(skColors.motion, "draw");
	assert.equal(skColors.trackLive, false); // defaults false for screen

	// Face anchor defaults trackLive to true; explicit trackLive: false respected
	const faceSketch = parseOverlayScene({
		primitives: [
			{
				kind: "sketch",
				id: "sk-face-1",
				anchor: { kind: "face" },
				strokes: [{ type: "dot", cx: 50, cy: 50 }],
			},
			{
				kind: "sketch",
				id: "sk-face-2",
				anchor: { kind: "face" },
				trackLive: false,
				strokes: [{ type: "dot", cx: 50, cy: 50 }],
			},
		],
	});
	assert.equal(faceSketch.primitives[0].kind === "sketch" && faceSketch.primitives[0].trackLive, true);
	assert.equal(faceSketch.primitives[1].kind === "sketch" && faceSketch.primitives[1].trackLive, false);

	// Reject invalid colors
	for (const badColor of ["#fff", "#12345678", "#GGGGGG", "rgb(1,2,3)", "magenta", ""]) {
		assert.throws(() =>
			parseOverlayScene({
				primitives: [
					{
						kind: "sketch",
						id: "sk-bad-color",
						anchor: { kind: "screen", placement: "center" },
						strokes: [{ type: "dot", cx: 50, cy: 50, color: badColor }],
					},
				],
			}),
		);
	}

	// Reject > MAX_SKETCH_STROKES, empty strokes, > MAX_SKETCH_PATH_POINTS, <2 points, out-of-bounds coords/sizes, unsafe text
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "sketch",
					id: "sk-empty",
					anchor: { kind: "screen", placement: "center" },
					strokes: [],
				},
			],
		}),
	);
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "sketch",
					id: "sk-many",
					anchor: { kind: "screen", placement: "center" },
					strokes: Array.from({ length: MAX_SKETCH_STROKES + 1 }, () => ({
						type: "dot",
						cx: 50,
						cy: 50,
					})),
				},
			],
		}),
	);
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "sketch",
					id: "sk-pts",
					anchor: { kind: "screen", placement: "center" },
					strokes: [
						{
							type: "path",
							points: Array.from({ length: MAX_SKETCH_PATH_POINTS + 1 }, (_, i) => [i, i]),
						},
					],
				},
			],
		}),
	);
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "sketch",
					id: "sk-oob",
					anchor: { kind: "screen", placement: "center" },
					strokes: [{ type: "circle", cx: 105, cy: 50, r: 10 }],
				},
			],
		}),
	);
	assert.throws(() =>
		parseOverlayScene({
			primitives: [
				{
					kind: "sketch",
					id: "sk-unsafe",
					anchor: { kind: "screen", placement: "center" },
					strokes: [{ type: "text", x: 50, y: 50, text: "javascript:alert(1)" }],
				},
			],
		}),
	);
});

test("a doodle that is too small or too large is made to fit, and a long sentence is still found", () => {
	const scene = parseOverlayScene({
		primitives: [
			{
				kind: "sketch",
				id: "moustache",
				anchor: { kind: "screen", placement: "center" },
				width: 22,
				height: MAX_SKETCH_SIZE + 1,
				strokes: [{ type: "text", x: 50, y: 50, text: "Hi", size: 5 }],
			},
			{
				kind: "highlight",
				id: "line",
				target: { kind: "text", query: "word ".repeat(40).trim() },
			},
		],
	});
	const [doodle, line] = scene.primitives;
	assert.equal(doodle.width, MIN_SKETCH_SIZE);
	assert.equal(doodle.height, MAX_SKETCH_SIZE);
	assert.equal(doodle.strokes[0].size, 8);
	assert.ok(line.target.query.length <= 140 && line.target.query.endsWith("word"));
	for (const width of [0, -5, Number.NaN, "wide"])
		assert.throws(() =>
			parseOverlayScene({
				primitives: [
					{
						kind: "sketch",
						id: "none",
						anchor: { kind: "screen", placement: "center" },
						width,
						strokes: [{ type: "dot", cx: 50, cy: 50 }],
					},
				],
			}),
		);
});

test("overlayRules is exported and documents sketch, hand, fallbackRect, and overlayRender", () => {
	assert.equal(typeof overlayRules, "string");
	assert.ok(overlayRules.includes("sketch"));
	assert.ok(overlayRules.includes("hand"));
	assert.ok(overlayRules.includes("fallbackRect"));
	assert.ok(overlayRules.includes("overlayRender"));
	assert.ok(overlayRules.includes("canvas"));
});

test("point follows what the user points at, once per scene, with safe defaults", () => {
	const scene = (primitives) => safeParseOverlayScene({ version: 1, primitives });
	const point = { kind: "point", id: "p1", ask: "Translate to English" };
	const parsed = scene([point]);
	assert.equal(parsed.success, true);
	assert.deepEqual(parsed.data.primitives[0], { ...point, source: "auto", follow: true });
	assert.equal(scene([{ ...point, source: "finger", follow: false }]).success, true);
	for (const bad of [
		{ ...point, ask: "" },
		{ ...point, ask: "x".repeat(201) },
		{ ...point, ask: "two\nlines" },
		{ ...point, source: "eyes" },
		{ ...point, anchor: { kind: "screen", placement: "top" } },
	]) {
		assert.equal(scene([bad]).success, false);
	}
	assert.equal(scene([point, { ...point, id: "p2" }]).success, false);
	assert.ok(overlayRules.includes('"kind":"point"'));
	assert.ok(overlayRules.includes("Leave accent out"));
});

test("next to her means beside her, whatever seat the model picked", () => {
	const box = { x: 0.4, y: 0.3, width: 0.2, height: 0.1 };
	const seat = (text, anchor = {}, name = "cat") =>
		besideWhenAsked(text, parseOverlayScene({
			primitives: [{ kind: "sketch", id: "s1", name, anchor: { kind: "face", ...(anchor.kind === "window" ? {} : { fallbackRect: box }), ...anchor } }],
		})).primitives[0].anchor.placement;
	for (const text of [
		"Put a cute cat next to her", "a cat beside him please", "Draw a cat by her side", "Setz eine Katze neben sie",
		"Dessine un chat à côté d’elle", "Pon un gato al lado de ella", "उसके बगल में एक बिल्ली बनाओ",
	])
		for (const placement of [undefined, "top", "bottom", "center"]) assert.equal(seat(text, { placement }), "left", text);
	assert.equal(seat("Put a cat to the right of her"), "right");
	assert.equal(seat("Put a cat right next to her"), "left");
	// A side the model named stays, and so does everything that isn't about standing next to something.
	assert.equal(seat("Put a cat next to her", { placement: "right" }), "right");
	for (const text of ["Put a cat on her head", "Give her a cat", "Besides that, draw a cat", "Put a cat on her head, next to the hat"]) {
		assert.equal(seat(text), undefined, text);
		assert.equal(seat(text, { placement: "top" }), "top", text);
	}
	assert.equal(seat("next to it", { kind: "text", query: "Total" }), "left");
	assert.equal(seat("next to it", { kind: "window", rect: box }), "left");
	// A high five, eyes and a peeking cat have a place of their own, and a whole window has no side.
	for (const name of ["hand", "eyes", "peek"]) assert.equal(seat("next to her", {}, name), undefined);
	assert.equal(seat("next to it", { kind: "window" }), undefined);
	// Notes find their own place.
	const note = parseOverlayScene({ primitives: [{ kind: "callout", id: "c", step: 1, title: "Here", anchor: { kind: "face", fallbackRect: box } }] });
	assert.deepEqual(besideWhenAsked("next to her", note), note);
});

test("a sketch can name a ready-made drawing instead of bringing strokes", () => {
	const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), "utf8");
	const { names: book, extras } = JSON.parse(read("Resources/saga_doodles.json"));
	const swift = /enum DoodleName[^{]*\{([^}]*)\}/u.exec(read("Sources/Saga/Doodles.swift"))[1];
	const names = [...DOODLE_NAMES].sort();
	// Someone's own pet is put together from two drawings of its own.
	assert.deepEqual([...Object.keys(book), "pet"].sort(), names);
	assert.deepEqual(Object.keys(extras).sort(), ["party", "paw", "petCat", "petDog", "santa"]);
	assert.deepEqual(swift.replaceAll("case", " ").match(/\w+/gu).sort(), names);

	const sketch = (more) =>
		safeParseOverlayScene({ primitives: [{ kind: "sketch", id: "s1", ...more }] });
	const box = { x: 0.4, y: 0.3, width: 0.2, height: 0.1 };
	const anchors = [
		{ kind: "window", rect: box },
		{ kind: "screen", placement: "bottomRight" },
		{ kind: "control", label: "Send" },
		{ kind: "text", query: "Total", fallbackRect: box },
		{ kind: "hand", landmark: "indexTip", fallbackRect: box },
		{ kind: "face", fallbackRect: box },
	];
	for (const name of DOODLE_NAMES) {
		for (const anchor of anchors) {
			const parsed = sketch({ name, anchor });
			assert.equal(parsed.success, true);
			const [one] = parsed.data.primitives;
			assert.deepEqual([one.name, one.strokes, one.width, one.height], [name, undefined, DOODLE_SIZE, DOODLE_SIZE]);
			assert.equal(one.trackLive, anchor.kind === "hand" || anchor.kind === "face");
			// It goes home by itself.
			assert.equal(one.ttlMs, DOODLE_STAYS_MS);
			// What the Mac gets can be read again.
			assert.equal(safeParseOverlayScene(JSON.parse(JSON.stringify(parsed.data))).success, true);
		}
		assert.ok(overlayRules.includes(`${name} `));
	}
	const anchor = anchors[0];
	const strokes = [{ type: "dot", cx: 50, cy: 50 }];
	assert.equal(sketch({ name: "cat", anchor, width: 200, height: 200 }).data.primitives[0].width, 200);
	assert.equal(sketch({ name: "cat", anchor, width: 20 }).data.primitives[0].width, MIN_SKETCH_SIZE);
	assert.equal(sketch({ anchor, strokes }).data.primitives[0].width, 150);
	assert.equal(sketch({ anchor, strokes }).data.primitives[0].ttlMs, undefined);
	assert.equal(sketch({ name: "cat", anchor, ttlMs: 60_000 }).data.primitives[0].ttlMs, 60_000);
	const bella = { called: "Bella", kind: "dog", coat: "golden", marks: "white", pattern: "patches", ears: "down" };
	assert.deepEqual(sketch({ name: "pet", anchor, pet: bella }).data.primitives[0].pet, bella);
	for (const bad of [
		{ anchor },
		{ anchor, name: "cat", strokes },
		{ anchor, name: "cat", strokes: [] },
		{ anchor, name: "Cat" },
		{ anchor, name: "unicorn" },
		{ anchor, name: "" },
		{ anchor, name: "cat", pet: bella },
		{ anchor, strokes, pet: bella },
		{ anchor, name: "pet", pet: { ...bella, coat: "pink" } },
		{ anchor, name: "pet", pet: { ...bella, kind: "fish" } },
		{ anchor, name: "pet", pet: { ...bella, photo: "x" } },
	]) {
		assert.equal(sketch(bad).success, false);
	}
	// This text goes out with every request.
	const added = /Ready-made drawings.*?ask them to open one\./u.exec(overlayRules)[0];
	assert.ok(added.length < 1550, `${added.length} letters`);
	// "Next to her" has to arrive as a side, and no example may put a character on someone's chin.
	assert.ok(added.includes('"left" or "right" for next to or beside it, "top" for on it'));
	assert.ok(!/"kind":"face"[^}]*"placement"/u.test(overlayRules));

	const arrow = (more) =>
		safeParseOverlayScene({ primitives: [{ kind: "arrow", id: "a1", from: anchor, to: anchors[2], ...more }] });
	assert.equal(arrow({}).data.primitives[0].style, "line");
	assert.equal(arrow({ style: "paws" }).data.primitives[0].style, "paws");
	assert.equal(arrow({ style: "hoofs" }).success, false);

	// Nothing is cut off at the edge of its box, and everything ends where it is drawn.
	const { petCat, petDog } = extras;
	for (const [name, drawing] of Object.entries({ ...book, petCat, petDog })) {
		assert.ok(drawing.feet > 50 && drawing.feet <= 100);
		// Saga's own two eyes, once in every character.
		const eyes = drawing.parts.flatMap((p) => p.eyes ?? []);
		assert.equal(eyes.length, name === "hand" ? 0 : 1);
		for (const { at, look, mood } of eyes) {
			assert.equal(at.length, 2);
			assert.ok(look.every((v) => Math.abs(v) <= 1) && ["joy", "shut", undefined].includes(mood));
		}
		for (const { lines, move, pin, eyes: own } of drawing.parts) {
			for (const line of pin ? [] : lines) {
				const [x, y, rx, ry] = line.oval ?? [];
				const points = line.oval
					? [[x - rx, y - ry], [x + rx, y + ry]]
					: line.path.split(" ").map((w) => w.replace("!", "").split(",").map(Number));
				assert.ok(
					points.flat().every((v) => v >= -4 && v <= 104),
					`${name} leaves its box: ${JSON.stringify(line)}`,
				);
			}
			for (const key of ["turn", "x", "y"]) if (move?.[key]) assert.equal(move[key].at(-1) % 360, 0);
			for (const key of ["wide", "tall", "seen"]) if (move?.[key]) assert.equal(move[key].at(-1), 1);
			// The eyes land where they are drawn, so nothing jumps when the move begins.
			if (own) for (const key of ["turn", "x", "y"]) if (move?.[key]) assert.equal(move[key][0], 0);
			assert.equal(move?.loop ?? false, name === "snail" && Boolean(move));
		}
	}
});

test("a note without a number gets its place in the scene, and keeps it when it changes", () => {
	const anchor = { kind: "text", query: "31 January 2027", fallbackRect: { x: 0.4, y: 0.8, width: 0.2, height: 0.03 } };
	const scene = parseOverlayScene({
		version: 1,
		primitives: [
			{ kind: "highlight", id: "h1", target: anchor, shape: "circle" },
			{ kind: "callout", id: "c1", title: "Generally, yes", anchor },
			{ kind: "callout", id: "c2", title: "But", anchor },
			{ kind: "callout", id: "c3", step: 7, title: "Its own number", anchor },
		],
	});
	assert.deepEqual(scene.primitives.map((p) => p.step), [undefined, 1, 2, 7]);
	const next = mergeOverlayUpdate(scene, {
		upsert: [
			{ kind: "callout", id: "c2", title: "Changed", anchor },
			{ kind: "callout", id: "c4", title: "New", anchor },
		],
	});
	assert.deepEqual(next.primitives.map((p) => p.step), [undefined, 1, 2, 7, 4]);
	assert.equal(safeParseOverlayScene({ version: 1, primitives: [{ kind: "callout", id: "c", step: 0, title: "No", anchor }] }).success, false);
	assert.ok(overlayRules.includes("An anchor is the thing a note is about"));
});

import { z } from "zod";

export const OVERLAY_SCHEMA_VERSION = 1 as const;
export const MAX_OVERLAY_PRIMITIVES = 24;
export const MAX_CHECKLIST_ITEMS = 16;
export const MAX_OVERLAY_ID_LENGTH = 64;
export const MAX_OVERLAY_SHORT_TEXT_LENGTH = 140;
export const MAX_OVERLAY_LABEL_LENGTH = 180;
export const MAX_OVERLAY_CALLOUT_BODY_LENGTH = 600;
export const MAX_OVERLAY_STICKY_BODY_LENGTH = 1200;
export const MAX_OVERLAY_BUBBLE_TEXT_LENGTH = 2000;
export const MAX_OVERLAY_JSON_BYTES = 131_072;
export const MIN_OVERLAY_TTL_MS = 500;
export const MAX_OVERLAY_TTL_MS = 300_000;
export const MAX_OVERLAY_ABS_COORD = 16_384;
export const MAX_WINDOW_ID = 4_294_967_295;
export const MAX_SKETCH_STROKES = 48;
export const MAX_SKETCH_PATH_POINTS = 32;
export const MIN_SKETCH_SIZE = 40;
export const MAX_SKETCH_SIZE = 640;
export const MAX_SKETCH_TEXT_LENGTH = 40;
export const DOODLE_SIZE = 120;
/** A character goes home by itself, also when nobody said how long it stays. */
export const DOODLE_STAYS_MS = 12_000;
export const MAX_POINT_ASK_LENGTH = 200;

// Block C0/C1 control characters and Unicode bidi override / invisible spoof controls
// while permitting valid multilingual text (Devanagari/Indic ZWJ/ZWNJ, CJK, RTL, emoji).
const DISALLOWED_SINGLE_LINE_CHARS =
	/[\u0000-\u001F\u007F-\u009F\u202A-\u202E\u2066-\u2069]/u;
const DISALLOWED_MULTI_LINE_CHARS =
	/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F-\u009F\u202A-\u202E\u2066-\u2069]/u;
const DISALLOWED_URI_SCHEMES = /\b(?:javascript|data|file):/iu;
const SENSITIVE_TOKEN_PATTERN =
	/(?:sk[-_]|gh[pousr]_|akia|xox[bp]-|eyj|bearer\s+)[a-z0-9._-]{10,}/iu;

export function isSafeOverlayText(value: string, allowNewlines = false): boolean {
	if (typeof value !== "string") return false;
	const disallowed = allowNewlines
		? DISALLOWED_MULTI_LINE_CHARS
		: DISALLOWED_SINGLE_LINE_CHARS;
	if (disallowed.test(value)) return false;
	const normalized = value.normalize("NFKC");
	if (DISALLOWED_URI_SCHEMES.test(normalized)) return false;
	if (SENSITIVE_TOKEN_PATTERN.test(normalized)) return false;
	return true;
}

const finiteNumber = () =>
	z.number().refine((n) => Number.isFinite(n), "Expected a finite number");

export const OverlayIdSchema = z
	.string()
	.min(1)
	.max(MAX_OVERLAY_ID_LENGTH)
	.regex(
		/^[A-Za-z0-9][A-Za-z0-9._:-]{0,63}$/,
		"Overlay ID must be an ASCII identifier (1..64 chars)",
	);

const singleLineText = (maxLen: number) =>
	z
		.string()
		.trim()
		.min(1)
		.max(maxLen)
		.refine((v) => isSafeOverlayText(v, false), "Unsafe or malformed overlay text");

const multiLineText = (maxLen: number) =>
	z
		.string()
		.trim()
		.min(1)
		.max(maxLen)
		.refine((v) => isSafeOverlayText(v, true), "Unsafe or malformed overlay text");

const streamingFragmentText = (maxLen: number) =>
	z
		.string()
		.min(1)
		.max(maxLen)
		.refine(
			(v) => v.trim().length > 0 && isSafeOverlayText(v, true),
			"Unsafe or malformed overlay text",
		);

const ttlMsSchema = finiteNumber()
	.int()
	.min(MIN_OVERLAY_TTL_MS)
	.max(MAX_OVERLAY_TTL_MS);

const opacitySchema = finiteNumber().min(0.05).max(1);

const windowIdSchema = finiteNumber().int().min(1).max(MAX_WINDOW_ID);

export const OverlayUnitsSchema = z.enum(["normalized", "absolute"]);
export type OverlayUnits = z.infer<typeof OverlayUnitsSchema>;

export const OverlayAccentSchema = z.enum([
	"blue",
	"teal",
	"green",
	"amber",
	"coral",
	"purple",
	"neutral",
]);
export type OverlayAccent = z.infer<typeof OverlayAccentSchema>;

export const OVERLAY_NAMED_COLORS = [
	"white",
	"black",
	"blue",
	"teal",
	"green",
	"amber",
	"coral",
	"purple",
	"pink",
	"brown",
	"gold",
	"cream",
	"neutral",
] as const;
export const OverlayNamedColorSchema = z.enum(OVERLAY_NAMED_COLORS);
export type OverlayNamedColor = z.infer<typeof OverlayNamedColorSchema>;

const OVERLAY_HEX_COLOR_REGEX = /^#[0-9A-Fa-f]{6}$/;
export const OverlayColorSchema = z.union([
	OverlayNamedColorSchema,
	z.string().regex(OVERLAY_HEX_COLOR_REGEX, "Hex color must be 6-digit #RRGGBB"),
]);
export type OverlayColor = z.infer<typeof OverlayColorSchema>;

export const OverlayHandLandmarkSchema = z.enum([
	"anyTip",
	"indexTip",
	"thumbTip",
	"middleTip",
	"ringTip",
	"littleTip",
	"palm",
	"wrist",
]);
export type OverlayHandLandmark = z.infer<typeof OverlayHandLandmarkSchema>;

export const OverlayPlacementSchema = z.enum([
	"top",
	"bottom",
	"left",
	"right",
	"center",
	"topLeft",
	"topRight",
	"bottomLeft",
	"bottomRight",
]);
export type OverlayPlacement = z.infer<typeof OverlayPlacementSchema>;

export const OverlayPointSchema = z
	.object({
		x: finiteNumber(),
		y: finiteNumber(),
		units: OverlayUnitsSchema.default("normalized"),
	})
	.strict()
	.superRefine((pt, ctx) => {
		if (pt.units === "normalized") {
			if (pt.x < 0 || pt.x > 1 || pt.y < 0 || pt.y > 1) {
				ctx.addIssue({
					code: "custom",
					message: "Normalized point coordinates must lie within [0, 1]",
				});
			}
		} else if (
			pt.x < -MAX_OVERLAY_ABS_COORD ||
			pt.x > MAX_OVERLAY_ABS_COORD ||
			pt.y < -MAX_OVERLAY_ABS_COORD ||
			pt.y > MAX_OVERLAY_ABS_COORD
		) {
			ctx.addIssue({
				code: "custom",
				message: `Absolute point coordinates must lie within [-${MAX_OVERLAY_ABS_COORD}, ${MAX_OVERLAY_ABS_COORD}]`,
			});
		}
	});
export type OverlayPoint = z.infer<typeof OverlayPointSchema>;

export const OverlayRectSchema = z
	.object({
		x: finiteNumber(),
		y: finiteNumber(),
		width: finiteNumber(),
		height: finiteNumber(),
		units: OverlayUnitsSchema.default("normalized"),
	})
	.strict()
	.superRefine((rect, ctx) => {
		if (rect.units === "normalized") {
			const eps = 1e-6;
			if (
				rect.x < 0 ||
				rect.x > 1 ||
				rect.y < 0 ||
				rect.y > 1 ||
				rect.width <= 0 ||
				rect.width > 1 ||
				rect.height <= 0 ||
				rect.height > 1 ||
				rect.x + rect.width > 1 + eps ||
				rect.y + rect.height > 1 + eps
			) {
				ctx.addIssue({
					code: "custom",
					message: "Normalized rect must lie within [0, 1] with positive size",
				});
			}
		} else if (
			rect.x < -MAX_OVERLAY_ABS_COORD ||
			rect.x > MAX_OVERLAY_ABS_COORD ||
			rect.y < -MAX_OVERLAY_ABS_COORD ||
			rect.y > MAX_OVERLAY_ABS_COORD ||
			rect.width <= 0 ||
			rect.width > MAX_OVERLAY_ABS_COORD ||
			rect.height <= 0 ||
			rect.height > MAX_OVERLAY_ABS_COORD
		) {
			ctx.addIssue({
				code: "custom",
				message: `Absolute rect must lie within [-${MAX_OVERLAY_ABS_COORD}, ${MAX_OVERLAY_ABS_COORD}] with positive size`,
			});
		}
	});
export type OverlayRect = z.infer<typeof OverlayRectSchema>;

const ScreenAnchorSchema = z
	.object({
		kind: z.literal("screen"),
		rect: OverlayRectSchema.optional(),
		point: OverlayPointSchema.optional(),
		placement: OverlayPlacementSchema.optional(),
	})
	.strict()
	.superRefine((anchor, ctx) => {
		if (!anchor.rect && !anchor.point && !anchor.placement) {
			ctx.addIssue({
				code: "custom",
				message: "Screen anchor requires rect, point, or placement",
			});
		}
	});

const WindowAnchorSchema = z
	.object({
		kind: z.literal("window"),
		windowId: windowIdSchema.optional(),
		rect: OverlayRectSchema.optional(),
		point: OverlayPointSchema.optional(),
		placement: OverlayPlacementSchema.optional(),
	})
	.strict();

const FaceAnchorSchema = z
	.object({
		kind: z.literal("face"),
		speakerIndex: finiteNumber().int().min(0).max(15).optional(),
		fallbackRect: OverlayRectSchema.optional(),
		placement: OverlayPlacementSchema.optional(),
	})
	.strict();

const TextAnchorSchema = z
	.object({
		kind: z.literal("text"),
		// The start of a long sentence is enough to find it on the screen.
		query: z.preprocess(
			(words) => typeof words === "string" && words.length > MAX_OVERLAY_SHORT_TEXT_LENGTH
				? words.slice(0, MAX_OVERLAY_SHORT_TEXT_LENGTH).replace(/\s+\S*$/u, "") : words,
			singleLineText(MAX_OVERLAY_SHORT_TEXT_LENGTH)),
		occurrence: finiteNumber().int().min(0).max(15).optional(),
		fallbackRect: OverlayRectSchema.optional(),
		placement: OverlayPlacementSchema.optional(),
	})
	.strict();

const ControlAnchorSchema = z
	.object({
		kind: z.literal("control"),
		label: singleLineText(MAX_OVERLAY_SHORT_TEXT_LENGTH).optional(),
		role: singleLineText(64).optional(),
		identifier: singleLineText(128).optional(),
		fallbackRect: OverlayRectSchema.optional(),
		placement: OverlayPlacementSchema.optional(),
	})
	.strict()
	.superRefine((anchor, ctx) => {
		if (!anchor.label && !anchor.role && !anchor.identifier && !anchor.fallbackRect) {
			ctx.addIssue({
				code: "custom",
				message: "Control anchor requires label, role, identifier, or fallbackRect",
			});
		}
	});

const HandAnchorSchema = z
	.object({
		kind: z.literal("hand"),
		landmark: OverlayHandLandmarkSchema.default("anyTip"),
		handIndex: finiteNumber().int().min(0).max(3).optional(),
		fallbackRect: OverlayRectSchema.optional(),
		placement: OverlayPlacementSchema.optional(),
	})
	.strict();

export const OverlayAnchorSchema = z.discriminatedUnion("kind", [
	ScreenAnchorSchema,
	WindowAnchorSchema,
	FaceAnchorSchema,
	TextAnchorSchema,
	ControlAnchorSchema,
	HandAnchorSchema,
]);
export type OverlayAnchor = z.infer<typeof OverlayAnchorSchema>;

const basePrimitiveFields = {
	id: OverlayIdSchema,
	accent: OverlayAccentSchema.optional(),
	opacity: opacitySchema.optional(),
	ttlMs: ttlMsSchema.optional(),
};

export const BubbleOverlaySchema = z
	.object({
		kind: z.literal("bubble"),
		...basePrimitiveFields,
		text: multiLineText(MAX_OVERLAY_BUBBLE_TEXT_LENGTH),
		sourceText: multiLineText(MAX_OVERLAY_BUBBLE_TEXT_LENGTH).optional(),
		anchor: OverlayAnchorSchema,
		streaming: z.boolean().default(false),
		maxWidth: finiteNumber().min(160).max(640).default(360),
	})
	.strict();
export type BubbleOverlay = z.infer<typeof BubbleOverlaySchema>;

export const SpotlightOverlaySchema = z
	.object({
		kind: z.literal("spotlight"),
		...basePrimitiveFields,
		target: OverlayAnchorSchema,
		padding: finiteNumber().min(0).max(64).default(10),
		cornerRadius: finiteNumber().min(0).max(48).default(14),
		scrimOpacity: finiteNumber().min(0.1).max(0.85).default(0.48),
		label: singleLineText(MAX_OVERLAY_SHORT_TEXT_LENGTH).optional(),
	})
	.strict();
export type SpotlightOverlay = z.infer<typeof SpotlightOverlaySchema>;

export const CalloutOverlaySchema = z
	.object({
		kind: z.literal("callout"),
		...basePrimitiveFields,
		/** Left out, it is the note's place in the scene. */
		step: finiteNumber().int().min(1).max(99).optional(),
		title: singleLineText(MAX_OVERLAY_SHORT_TEXT_LENGTH),
		body: multiLineText(MAX_OVERLAY_CALLOUT_BODY_LENGTH).optional(),
		anchor: OverlayAnchorSchema,
	})
	.strict();
export type CalloutOverlay = z.infer<typeof CalloutOverlaySchema> & { step: number };

export const ArrowOverlaySchema = z
	.object({
		kind: z.literal("arrow"),
		...basePrimitiveFields,
		from: OverlayAnchorSchema,
		to: OverlayAnchorSchema,
		curvature: finiteNumber().min(-1).max(1).default(0.22),
		strokeWidth: finiteNumber().min(1.5).max(10).default(3.5),
		/** One line, or little paw prints. */
		style: z.enum(["line", "paws"]).default("line"),
		label: singleLineText(80).optional(),
	})
	.strict();
export type ArrowOverlay = z.infer<typeof ArrowOverlaySchema>;

export const OverlayHighlightShapeSchema = z.enum(["band", "circle", "roundedRect"]);
export type OverlayHighlightShape = z.infer<typeof OverlayHighlightShapeSchema>;

export const HighlightOverlaySchema = z
	.object({
		kind: z.literal("highlight"),
		...basePrimitiveFields,
		target: OverlayAnchorSchema,
		shape: OverlayHighlightShapeSchema.default("roundedRect"),
		padding: finiteNumber().min(0).max(48).default(6),
		strokeWidth: finiteNumber().min(0).max(8).default(2.5),
		label: singleLineText(80).optional(),
	})
	.strict();
export type HighlightOverlay = z.infer<typeof HighlightOverlaySchema>;

export const ChecklistItemSchema = z
	.object({
		id: OverlayIdSchema,
		label: singleLineText(MAX_OVERLAY_LABEL_LENGTH),
		done: z.boolean(),
	})
	.strict();
export type ChecklistItem = z.infer<typeof ChecklistItemSchema>;

export const ChecklistOverlaySchema = z
	.object({
		kind: z.literal("checklist"),
		...basePrimitiveFields,
		title: singleLineText(MAX_OVERLAY_SHORT_TEXT_LENGTH).optional(),
		items: z
			.array(ChecklistItemSchema)
			.min(1)
			.max(MAX_CHECKLIST_ITEMS)
			.refine(
				(items) => new Set(items.map((item) => item.id)).size === items.length,
				"Checklist item IDs must be unique",
			),
		anchor: OverlayAnchorSchema,
		interactive: z.boolean().default(true),
	})
	.strict();
export type ChecklistOverlay = z.infer<typeof ChecklistOverlaySchema>;

export const StickyOverlaySchema = z
	.object({
		kind: z.literal("sticky"),
		...basePrimitiveFields,
		title: singleLineText(MAX_OVERLAY_SHORT_TEXT_LENGTH).optional(),
		body: multiLineText(MAX_OVERLAY_STICKY_BODY_LENGTH),
		windowId: windowIdSchema.optional(),
		anchor: OverlayAnchorSchema.optional(),
	})
	.strict();
export type StickyOverlay = z.infer<typeof StickyOverlaySchema>;

/**
 * Ready-made drawings a sketch can name instead of bringing strokes, and what each is for. The
 * drawings are in Resources/saga_doodles.json. DoodleName in Sources/Saga/Doodles.swift has the
 * same names.
 */
export const DOODLES = {
	mouse: "points at what to click",
	cat: "sits on what to look at",
	dog: "brings what was found",
	owl: "explains",
	octopus: "has many things to do",
	snail: "waits for something slow",
	bird: "a message went out",
	frog: "all done",
	elephant: "will remember it",
	hedgehog: "careful",
	cup: "time for a break",
	fox: "all quiet",
	hand: "high five",
	peek: "a cat peeks over the edge",
	eyes: "gives one button or picture eyes, arms and legs",
	pet: "their own cat or dog",
} as const;
export type DoodleName = keyof typeof DOODLES;
export const DOODLE_NAMES = Object.keys(DOODLES) as [DoodleName, ...DoodleName[]];

/** Someone's own cat or dog, as a photo on the screen shows it. DoodlePet in Doodles.swift is the same. */
const coat = z.enum(["white", "golden", "ginger", "black"]);
export const DoodlePetSchema = z
	.object({
		called: singleLineText(40).optional(),
		kind: z.enum(["cat", "dog"]),
		coat,
		marks: coat.optional(),
		pattern: z.enum(["plain", "patches", "stripes"]).optional(),
		ears: z.enum(["up", "down"]).optional(),
	})
	.strict();
export type DoodlePet = z.infer<typeof DoodlePetSchema>;

const sketchCoord = finiteNumber().min(0).max(100);
// A moustache on a face can be tiny. Making it fit costs nothing, asking again costs seconds.
const fitted = (low: number, high: number) =>
	finiteNumber().min(1).transform((size) => Math.min(high, Math.max(low, size)));
const sketchPointPair = z.tuple([sketchCoord, sketchCoord]);

export const SketchMotionSchema = z.enum(["draw", "bounce", "wiggle", "sparkle", "pulse"]);
export type SketchMotion = z.infer<typeof SketchMotionSchema>;

export const SketchPathStrokeSchema = z
	.object({
		type: z.literal("path"),
		points: z.array(sketchPointPair).min(2).max(MAX_SKETCH_PATH_POINTS),
		smooth: z.boolean().default(true),
		closed: z.boolean().default(false),
		color: OverlayColorSchema.optional(),
		fill: OverlayColorSchema.optional(),
		strokeWidth: finiteNumber().min(0).max(12).default(3),
	})
	.strict();

export const SketchCircleStrokeSchema = z
	.object({
		type: z.literal("circle"),
		cx: sketchCoord,
		cy: sketchCoord,
		r: finiteNumber().min(0.5).max(50),
		color: OverlayColorSchema.optional(),
		fill: OverlayColorSchema.optional(),
		strokeWidth: finiteNumber().min(0).max(12).default(3),
	})
	.strict();

export const SketchEllipseStrokeSchema = z
	.object({
		type: z.literal("ellipse"),
		cx: sketchCoord,
		cy: sketchCoord,
		rx: finiteNumber().min(0.5).max(50),
		ry: finiteNumber().min(0.5).max(50),
		rotation: finiteNumber().min(-360).max(360).default(0),
		color: OverlayColorSchema.optional(),
		fill: OverlayColorSchema.optional(),
		strokeWidth: finiteNumber().min(0).max(12).default(3),
	})
	.strict();

export const SketchArcStrokeSchema = z
	.object({
		type: z.literal("arc"),
		cx: sketchCoord,
		cy: sketchCoord,
		r: finiteNumber().min(0.5).max(50),
		startAngle: finiteNumber().min(-360).max(360),
		endAngle: finiteNumber().min(-360).max(360),
		color: OverlayColorSchema.optional(),
		strokeWidth: finiteNumber().min(1).max(12).default(3),
	})
	.strict();

export const SketchDotStrokeSchema = z
	.object({
		type: z.literal("dot"),
		cx: sketchCoord,
		cy: sketchCoord,
		r: finiteNumber().min(1).max(16).default(3.5),
		color: OverlayColorSchema.optional(),
	})
	.strict();

export const SketchTextStrokeSchema = z
	.object({
		type: z.literal("text"),
		x: sketchCoord,
		y: sketchCoord,
		text: singleLineText(MAX_SKETCH_TEXT_LENGTH),
		size: fitted(8, 40).default(14),
		color: OverlayColorSchema.optional(),
	})
	.strict();

export const SketchStrokeSchema = z.discriminatedUnion("type", [
	SketchPathStrokeSchema,
	SketchCircleStrokeSchema,
	SketchEllipseStrokeSchema,
	SketchArcStrokeSchema,
	SketchDotStrokeSchema,
	SketchTextStrokeSchema,
]);
export type SketchStroke = z.infer<typeof SketchStrokeSchema>;

export const SketchOverlaySchema = z
	.object({
		kind: z.literal("sketch"),
		...basePrimitiveFields,
		anchor: OverlayAnchorSchema,
		width: fitted(MIN_SKETCH_SIZE, MAX_SKETCH_SIZE).optional(),
		height: fitted(MIN_SKETCH_SIZE, MAX_SKETCH_SIZE).optional(),
		name: z.enum(DOODLE_NAMES).optional(),
		pet: DoodlePetSchema.optional(),
		strokes: z.array(SketchStrokeSchema).min(1).max(MAX_SKETCH_STROKES).optional(),
		motion: SketchMotionSchema.default("draw"),
		caption: singleLineText(80).optional(),
		trackLive: z.boolean().optional(),
	})
	.strict()
	.refine((s) => (s.name === undefined) !== (s.strokes === undefined), {
		message: "A sketch needs either a ready-made name or its own strokes, not both",
	})
	.refine((s) => s.pet === undefined || s.name === "pet", {
		message: 'pet says what their own cat or dog looks like, so it needs "name":"pet"',
	});
export type SketchOverlay = Omit<
	z.infer<typeof SketchOverlaySchema>,
	"trackLive" | "width" | "height"
> & {
	trackLive: boolean;
	width: number;
	height: number;
};

/** Follows what is pointed at, circles it and answers `ask` beside it. */
export const PointOverlaySchema = z
	.object({
		kind: z.literal("point"),
		...basePrimitiveFields,
		ask: singleLineText(MAX_POINT_ASK_LENGTH),
		source: z.enum(["auto", "mouse", "finger"]).default("auto"),
		follow: z.boolean().default(true),
	})
	.strict();
export type PointOverlay = z.infer<typeof PointOverlaySchema>;

export const OverlayPrimitiveSchema = z.discriminatedUnion("kind", [
	BubbleOverlaySchema,
	SpotlightOverlaySchema,
	CalloutOverlaySchema,
	ArrowOverlaySchema,
	HighlightOverlaySchema,
	ChecklistOverlaySchema,
	StickyOverlaySchema,
	SketchOverlaySchema,
	PointOverlaySchema,
]);
type RawOverlayPrimitive = z.infer<typeof OverlayPrimitiveSchema>;
export type OverlayPrimitive =
	| Exclude<RawOverlayPrimitive, { kind: "sketch" | "callout" }>
	| CalloutOverlay
	| SketchOverlay;

/** `noteAt` is the number a note gets when it came without one: its place in the scene. */
function normalizePrimitive(p: RawOverlayPrimitive, noteAt: number): OverlayPrimitive {
	if (p.kind === "callout") return { ...p, step: p.step ?? Math.min(99, noteAt) };
	if (p.kind === "sketch") {
		const usual = p.name ? DOODLE_SIZE : 150;
		return {
			...p,
			width: p.width ?? usual,
			height: p.height ?? usual,
			...(p.name && { ttlMs: p.ttlMs ?? DOODLE_STAYS_MS }),
			trackLive: p.trackLive ?? (p.anchor.kind === "hand" || p.anchor.kind === "face"),
		};
	}
	return p;
}

const RawOverlaySceneSchema = z
	.object({
		version: z.literal(OVERLAY_SCHEMA_VERSION).default(OVERLAY_SCHEMA_VERSION),
		sceneId: OverlayIdSchema.optional(),
		replace: z.boolean().default(true),
		ttlMs: ttlMsSchema.optional(),
		primitives: z
			.array(OverlayPrimitiveSchema)
			.max(MAX_OVERLAY_PRIMITIVES)
			.refine(
				(list) => new Set(list.map((p) => p.id)).size === list.length,
				"Primitive IDs in an OverlayScene must be unique",
			)
			.refine(
				(list) => list.filter((p) => p.kind === "point").length <= 1,
				"An OverlayScene can hold only one point",
			),
	})
	.strict();

export const OverlaySceneSchema = RawOverlaySceneSchema.transform((scene) => ({
	...scene,
	primitives: scene.primitives.map((p, i, all) =>
		normalizePrimitive(p, 1 + all.slice(0, i).filter((q) => q.kind === "callout").length),
	),
}));
export type OverlayScene = z.infer<typeof OverlaySceneSchema>;
export type OverlaySceneInput = z.input<typeof RawOverlaySceneSchema>;

export const overlayRules = [
	'Use {"op":"canvas"} + {"op":"gesture"} ONLY when editing inside a real drawing app (Excalidraw, Figma, Freeform).',
	'To draw, sketch, doodle, point an arrow, circle/highlight, spotlight, or place a floating bubble/callout/checklist/sticky directly ON THE SCREEN (including over a camera/video feed, finger, hand, face, slide, or any non-drawing app), NEVER call canvas — call {"op":"observe"} first if no image is visible yet, then emit {"op":"overlayRender","finish":true,"overlayScene":{"version":1,"ttlMs":15000,"primitives":[...]}} directly.',
	'Overlay primitives (max 24, unique id):',
	'sketch: {"kind":"sketch","id":"s1","anchor":<anchor>,"width":150,"height":150,"motion":"draw|bounce|wiggle|sparkle|pulse","caption":"optional","strokes":[...]}. Strokes live in 0..100 local top-left canvas: path {"type":"path","points":[[x,y],...],"smooth":true,"closed":false,"color":"...","fill":"...","strokeWidth":3}, circle {"type":"circle","cx":50,"cy":50,"r":20,"color":"...","fill":"..."}, ellipse {"type":"ellipse","cx":50,"cy":50,"rx":25,"ry":15,"rotation":0,"color":"...","fill":"..."}, arc {"type":"arc","cx":50,"cy":50,"r":18,"startAngle":20,"endAngle":160,"color":"..."}, dot {"type":"dot","cx":42,"cy":44,"r":3.5,"color":"black"}, text {"type":"text","x":50,"y":88,"text":"Hi","size":14,"color":"white"}. Colors: white, black, blue, teal, green, amber, coral, purple, pink, brown, gold, cream, neutral, or #RRGGBB.',
	`Ready-made drawings look better than your own and need no strokes: {"kind":"sketch","id":"s1","anchor":<anchor>,"name":"cat"}. Names: ${Object.entries(DOODLES).map(([name, job]) => `${name} ${job}`).join(", ")}. Use one when they ask for it by name, or alone when its job fits, and one at a time. Leave out size: it finds its own seat beside the anchor. Set "placement" only when they say where: "left" or "right" for next to or beside it, "top" for on it. When the data has "pet", Saga knows their pet and "name":"pet" is enough. Otherwise look at its photo on the screen and add "pet":{"called":"Bella","kind":"cat|dog","coat":"white|golden|ginger|black","marks":"white|golden|ginger|black","pattern":"plain|patches|stripes","ears":"up|down"}. No photo there: ask them to open one.`,
	'Other primitives: arrow {"kind":"arrow","id":"a1","from":<anchor>,"to":<anchor>,"curvature":0.22,"label":"..."} ("style":"paws" makes it paw prints that show the way), highlight {"kind":"highlight","id":"h1","target":<anchor>,"shape":"band|circle|roundedRect","label":"..."}, spotlight {"kind":"spotlight","id":"sp1","target":<anchor>,"label":"..."}, callout {"kind":"callout","id":"c1","step":1,"title":"...","body":"...","anchor":<anchor>}, bubble {"kind":"bubble","id":"b1","text":"...","sourceText":"optional","anchor":<anchor>,"streaming":false}, checklist {"kind":"checklist","id":"ck1","title":"...","items":[{"id":"i1","label":"...","done":false}],"anchor":<anchor>}, sticky {"kind":"sticky","id":"st1","title":"...","body":"...","anchor":<anchor>}.',
	'point {"kind":"point","id":"p1","ask":"Translate to English","source":"auto","follow":true} is for "translate what I point at", "explain whatever I point to", "read this menu with me": Saga itself follows the mouse, or a finger held up in a video in the front window, circles each word they stop on (or several they draw a circle around) and answers "ask" beside it. Emit it at once as the only primitive, without ttlMs and without observing first. "ask" is the whole wish in the user\'s own language and names the target language of a translation. Use follow:false when they ask once about the thing under their mouse or finger ("what is this?", "what does this say?", "translate this"). source is "mouse" or "finger" only when they name one. It stops with Esc or {"op":"overlayClear","finish":true}. Never use text, control or screen anchors to guess what they point at.',
	'Leave accent out unless the user asks for a colour: everything is drawn with one coral pen.',
	'Anchors: hand {"kind":"hand","landmark":"anyTip|indexTip|thumbTip|middleTip|ringTip|littleTip|palm|wrist","handIndex":0,"placement":"top","fallbackRect":{"x":0.4,"y":0.3,"width":0.15,"height":0.15}}, face {"kind":"face","speakerIndex":0,"fallbackRect":{...}}, text {"kind":"text","query":"...","fallbackRect":{...}}, window {"kind":"window","rect":{"x":0.2,"y":0.2,"width":0.3,"height":0.3}}, screen {"kind":"screen","rect":{...}|"point":{"x":0.5,"y":0.5}|"placement":"topRight"}, control {"kind":"control","label":"...","fallbackRect":{...}}. ALWAYS include normalized 0..1 fallbackRect on hand, face, and text anchors from the visible image: when the words are on the screen twice, it says which ones. An anchor is the thing a note is about, never the empty spot where the note should go; Saga finds the place beside it.',
	'Update live streaming bubbles with {"op":"overlayUpdateBubble","bubbleUpdate":{"id":"...","text":"..."|"appendText":"...","streaming":false}}, or dismiss overlays with {"op":"overlayClear","finish":true,"target":"optional id"}.',
].join(" ");

export const BubbleStreamingUpdateSchema = z
	.object({
		id: OverlayIdSchema,
		text: multiLineText(MAX_OVERLAY_BUBBLE_TEXT_LENGTH).optional(),
		appendText: streamingFragmentText(MAX_OVERLAY_BUBBLE_TEXT_LENGTH).optional(),
		sourceText: multiLineText(MAX_OVERLAY_BUBBLE_TEXT_LENGTH).optional(),
		appendSourceText: streamingFragmentText(MAX_OVERLAY_BUBBLE_TEXT_LENGTH).optional(),
		streaming: z.boolean().optional(),
	})
	.strict()
	.superRefine((u, ctx) => {
		if (u.text !== undefined && u.appendText !== undefined) {
			ctx.addIssue({
				code: "custom",
				message: "Specify either text or appendText in a bubble update, not both",
			});
		}
		if (u.sourceText !== undefined && u.appendSourceText !== undefined) {
			ctx.addIssue({
				code: "custom",
				message: "Specify either sourceText or appendSourceText in a bubble update, not both",
			});
		}
		if (
			u.text === undefined &&
			u.appendText === undefined &&
			u.sourceText === undefined &&
			u.appendSourceText === undefined &&
			u.streaming === undefined
		) {
			ctx.addIssue({
				code: "custom",
				message: "Bubble update must modify at least one field",
			});
		}
	});
export type BubbleStreamingUpdate = z.infer<typeof BubbleStreamingUpdateSchema>;

export const ChecklistItemUpdateSchema = z
	.object({
		id: OverlayIdSchema,
		itemId: OverlayIdSchema,
		done: z.boolean(),
	})
	.strict();
export type ChecklistItemUpdate = z.infer<typeof ChecklistItemUpdateSchema>;

export const OverlayPatchSchema = z
	.object({
		sceneId: OverlayIdSchema.optional(),
		ttlMs: ttlMsSchema.optional(),
		clearAll: z.boolean().optional(),
		removeIds: z.array(OverlayIdSchema).max(MAX_OVERLAY_PRIMITIVES).optional(),
		upsert: z
			.array(OverlayPrimitiveSchema)
			.max(MAX_OVERLAY_PRIMITIVES)
			.refine(
				(list) => new Set(list.map((p) => p.id)).size === list.length,
				"Duplicate primitive IDs in patch upsert",
			)
			.optional(),
		bubbleUpdates: z
			.array(BubbleStreamingUpdateSchema)
			.max(MAX_OVERLAY_PRIMITIVES)
			.optional(),
		checklistUpdates: z
			.array(ChecklistItemUpdateSchema)
			.max(MAX_CHECKLIST_ITEMS * 2)
			.optional(),
	})
	.strict();
export type OverlayPatch = z.infer<typeof OverlayPatchSchema>;
export type OverlayPatchInput = z.input<typeof OverlayPatchSchema>;

export function parseOverlayScene(raw: unknown): OverlayScene {
	return OverlaySceneSchema.parse(raw);
}

export function safeParseOverlayScene(raw: unknown) {
	return OverlaySceneSchema.safeParse(raw);
}

export function parseOverlaySceneJSON(json: string): OverlayScene {
	if (typeof json !== "string") {
		throw new TypeError("OverlayScene JSON must be a string");
	}
	const byteLength =
		typeof TextEncoder === "function"
			? new TextEncoder().encode(json).byteLength
			: unescape(encodeURIComponent(json)).length;
	if (byteLength === 0 || byteLength > MAX_OVERLAY_JSON_BYTES) {
		throw new RangeError(
			`OverlayScene JSON byte length must be within 1..${MAX_OVERLAY_JSON_BYTES}`,
		);
	}
	const parsed: unknown = JSON.parse(json);
	return OverlaySceneSchema.parse(parsed);
}

const beside =
	/(?<!\p{L})(?:next to|(?:beside|alongside|neben|bredvid)(?!\p{L})|by (?:his|her|their|its|my|the) side|(?:to the|on (?:his|her|their|its|the)) (?:left|right)(?: side)? of|on (?:his|her|their|its) (?:left|right)|à côté d|al lado d|junto a(?!\p{L}))|के (?:बगल|पास)/iu;
const onTop = /(?<!\p{L})on (?:top of )?(?:his|her|their|its|the|my) (?:head|hair|hat)(?!\p{L})/iu;

/**
 * "Next to her" is beside her. A model leaves the side out or picks "top", and then a cat sat on
 * her head. These drawings have a place of their own: a high five, eyes and a peeking cat.
 */
export function besideWhenAsked(text: string, scene: OverlayScene): OverlayScene {
	const asked = text.match(beside)?.[0];
	if (!asked || onTop.test(text)) return scene;
	const side = /right/iu.test(asked) ? "right" : "left";
	return {
		...scene,
		primitives: scene.primitives.map((p) => {
			if (p.kind !== "sketch" || !p.name || p.name === "hand" || p.name === "eyes" || p.name === "peek") return p;
			const { anchor } = p;
			if (anchor.placement === "left" || anchor.placement === "right") return p;
			// A whole screen or window has no side to stand on.
			if ((anchor.kind === "screen" || anchor.kind === "window") && !anchor.rect && !anchor.point) return p;
			return { ...p, anchor: { ...anchor, placement: side } };
		}),
	};
}

/** Saga can only draw a pet it has met. */
export function needsPet(scene: OverlayScene): boolean {
	return scene.primitives.some((p) => p.kind === "sketch" && p.name === "pet" && !p.pet);
}

export function parseOverlayPatch(raw: unknown): OverlayPatch {
	return OverlayPatchSchema.parse(raw);
}

export function mergeOverlayUpdate(
	scene: OverlayScene | OverlaySceneInput,
	patch: OverlayPatch | OverlayPatchInput | unknown,
): OverlayScene {
	const current = OverlaySceneSchema.parse(scene);
	const update = OverlayPatchSchema.parse(patch);

	let nextPrimitives: OverlayPrimitive[] = update.clearAll
		? []
		: current.primitives.map((p) =>
				p.kind === "checklist"
					? { ...p, items: p.items.map((item) => ({ ...item })) }
					: { ...p },
			);

	if (update.removeIds && update.removeIds.length > 0) {
		const removeSet = new Set(update.removeIds);
		nextPrimitives = nextPrimitives.filter((p) => !removeSet.has(p.id));
	}

	if (update.upsert && update.upsert.length > 0) {
		for (const rawIncoming of update.upsert) {
			const idx = nextPrimitives.findIndex((p) => p.id === rawIncoming.id);
			const old = nextPrimitives[idx];
			const incoming = normalizePrimitive(
				rawIncoming,
				old?.kind === "callout"
					? old.step
					: 1 + nextPrimitives.filter((p) => p.kind === "callout").length,
			);
			if (idx >= 0) {
				nextPrimitives[idx] = incoming;
			} else {
				nextPrimitives.push(incoming);
			}
		}
	}

	if (update.bubbleUpdates && update.bubbleUpdates.length > 0) {
		for (const delta of update.bubbleUpdates) {
			const idx = nextPrimitives.findIndex((p) => p.id === delta.id);
			if (idx < 0) {
				throw new Error(`Bubble update references unknown primitive id "${delta.id}"`);
			}
			const existing = nextPrimitives[idx];
			if (existing.kind !== "bubble") {
				throw new Error(`Primitive "${delta.id}" is "${existing.kind}", not "bubble"`);
			}
			const nextText =
				delta.text !== undefined
					? delta.text
					: delta.appendText !== undefined
						? existing.text + delta.appendText
						: existing.text;
			const nextSourceText =
				delta.sourceText !== undefined
					? delta.sourceText
					: delta.appendSourceText !== undefined
						? (existing.sourceText ?? "") + delta.appendSourceText
						: existing.sourceText;

			const mergedBubble: BubbleOverlay = BubbleOverlaySchema.parse({
				...existing,
				text: nextText,
				...(nextSourceText !== undefined ? { sourceText: nextSourceText } : {}),
				streaming: delta.streaming !== undefined ? delta.streaming : existing.streaming,
			});
			nextPrimitives[idx] = mergedBubble;
		}
	}

	if (update.checklistUpdates && update.checklistUpdates.length > 0) {
		for (const toggle of update.checklistUpdates) {
			const idx = nextPrimitives.findIndex((p) => p.id === toggle.id);
			if (idx < 0) {
				throw new Error(`Checklist update references unknown primitive id "${toggle.id}"`);
			}
			const existing = nextPrimitives[idx];
			if (existing.kind !== "checklist") {
				throw new Error(`Primitive "${toggle.id}" is "${existing.kind}", not "checklist"`);
			}
			let foundItem = false;
			const updatedItems = existing.items.map((item) => {
				if (item.id === toggle.itemId) {
					foundItem = true;
					return { ...item, done: toggle.done };
				}
				return item;
			});
			if (!foundItem) {
				throw new Error(
					`Checklist "${toggle.id}" does not contain item "${toggle.itemId}"`,
				);
			}
			nextPrimitives[idx] = ChecklistOverlaySchema.parse({
				...existing,
				items: updatedItems,
			});
		}
	}

	return OverlaySceneSchema.parse({
		version: OVERLAY_SCHEMA_VERSION,
		...(update.sceneId !== undefined
			? { sceneId: update.sceneId }
			: current.sceneId !== undefined
				? { sceneId: current.sceneId }
				: {}),
		replace: current.replace,
		...(update.ttlMs !== undefined
			? { ttlMs: update.ttlMs }
			: current.ttlMs !== undefined
				? { ttlMs: current.ttlMs }
				: {}),
		primitives: nextPrimitives,
	});
}

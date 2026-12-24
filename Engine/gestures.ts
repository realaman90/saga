import { z } from "zod";
import { Halt, safe } from "./safety.js";

// A gesture may only consume text the model prepared from the user's
// request before seeing any page. A site cannot turn a screenshot into input.
const caption = z
	.string()
	.trim()
	.min(1)
	.max(44)
	// Everyday punctuation belongs in a diagram: "Valid?", "50% off", "Don't retry". The Mac types a
	// label only into a text field it has checked. "@" and a leading "/" open menus in some editors.
	.regex(/^[\p{L}\p{M}\p{N}"'“”‘’«»¿¡($€£₹][\p{L}\p{M}\p{N} +()&,/:–—\-._\[\]<>|?!%'"“”‘’«»¿¡$€£₹#*=;…→←]*$/u)
	.refine((value) => safe(value));
export const captionHint = 'a text label must be one line of at most 44 characters with letters, numbers and everyday punctuation (no line breaks, emoji, "@" or backslash), and never a password or code. Change that label and send the step again';
export const captions = z
	.array(caption)
	.max(16)
	.refine((a) => new Set(a).size === a.length);
const point = z.tuple([
	z.number().int().min(0).max(1000),
	z.number().int().min(0).max(1000),
]);
export const gesture = z
	.object({
		start: point,
		end: point.optional(),
		equalSides: z.boolean().optional(),
		text: caption.optional(),
	})
	.strict()
	.refine(
		({ end, text, start, equalSides }) =>
			(!equalSides || (end && end[0] !== start[0] && end[1] !== start[1])) &&
			!(end && text) &&
			(!end || Math.hypot(end[0] - start[0], end[1] - start[1]) >= 15),
	);
const coord = z.number().int().min(0).max(1000);
export const draftView = z
	.object({
		tools: z
			.array(
				z
					.string()
					.trim()
					.min(1)
					.max(60)
					.refine((t) => safe(t)),
			)
			.min(1),
		captions,
		width: z.number().int().positive().max(16384),
		height: z.number().int().positive().max(16384),
		occupied: z.tuple([coord, coord, coord, coord]).optional(),
		freeBand: z.string().trim().min(1).max(80).refine((s) => safe(s)).optional(),
	})
	.strict();

const draftToolAliases: Record<string, string[]> = {
	circle: ["ellipse"],
	oval: ["ellipse"],
	box: ["rectangle"],
	square: ["rectangle"],
	rect: ["rectangle"],
	pen: ["draw", "freedraw"],
	pencil: ["draw", "freedraw"],
	freehand: ["draw", "freedraw"],
	label: ["text"],
	pointer: ["selection"],
	select: ["selection"],
	hand: ["hand", "pan"],
	pan: ["pan", "hand"],
};

export function resolveDraftTool(
	target: string,
	tools: string[],
	openCanvas = false,
): string | undefined {
	if (tools.includes(target)) return target;
	const lower = target.trim().toLowerCase();
	if (!lower) return undefined;
	const exactCI = tools.find((t) => t.toLowerCase() === lower);
	if (exactCI) return exactCI;
	if (!openCanvas) return undefined;
	const aliases = draftToolAliases[lower];
	if (aliases) {
		for (const alias of aliases) {
			const hit = tools.find((t) => t.toLowerCase() === alias);
			if (hit) return hit;
		}
	}
	const candidates = [lower, ...(aliases ?? [])];
	const matches = tools.filter((t) => {
		const tl = t.toLowerCase();
		return candidates.some((c) => tl.startsWith(`${c} `) || tl.startsWith(`${c}(`));
	});
	return matches.length === 1 ? matches[0] : undefined;
}

export function checkGesture(
	target: string,
	value: z.infer<typeof gesture> | undefined,
	approved: string[] | undefined,
	view: z.infer<typeof draftView> | undefined,
	openCanvas = false,
) {
	if (!value) throw new Halt("blocked", "gesture requires a gesture object with start (and end or text)");
	if (!approved || !view) throw new Halt("blocked", "gesture requires binding the canvas first with {\"op\":\"canvas\"}");
	const resolved = resolveDraftTool(target, view.tools, openCanvas);
	if (!resolved) {
		throw new Halt(
			"blocked",
			`tool not found; pick one exact name from draft.tools: ${view.tools.join(", ")}`,
		);
	}
	if (
		new Set(view.tools).size !== view.tools.length ||
		view.captions.length !== approved.length ||
		!approved.every((s, i) => s === view.captions[i]) ||
		(value.text !== undefined && !openCanvas && !approved.includes(value.text))
	)
		throw new Halt("blocked", "gesture caption or draft state mismatch");
	return { target: resolved, data: JSON.stringify(value) };
}

export const gestureInstructions = [
	'To draw shapes, diagrams, flowcharts or architecture in a web canvas (like Excalidraw), start with {"op":"canvas"} if currentSite or recentTurns is already on the editor, or {"op":"canvas","target":"brand.tld"} to open it. This binds the open canvas and returns its tools for both shapes and text labels. Works with sharing off. Selecting a tool or marking the screen does not draw.',
	'Only for a brand-new isolated draft on a site that is not yet open, you may also use site search with visitOnly:false and captions (up to 16 short public labels). After arrival observe.',
].join(" ");

export const draftRules = [
	'For a requested shape or arrow, act with {"op":"gesture","target":"exact name from draft.tools","gesture":{"start":[300,300],"end":[700,700],"equalSides":true}}. The Mac selects the tool and drags. Use the ellipse tool for a circle, rectangle for boxes, arrow for connections. Set equalSides:true for circles and squares only. Coordinates 0–1000 span the central 60% of the page, from top left. Plan clear non-overlapping layout coordinates (e.g. for 4 boxes left-to-right: x ranges 30–210, 280–460, 530–710, 780–960 with arrows between box edges and labels centered inside each box).',
	'If draft.occupied is present, existing ink already sits at [x1,y1,x2,y2]. Unless the user asked to edit or clear it, NEVER draw on top of existing work: if draft.freeBand is "full", first move to an empty area yourself using any available navigation tool in draft.tools (for example dragging with a hand/pan tool) or scrolling/zooming out — do not draw shapes yet and do not ask the user to pan; draw only after the canvas has open space (or place new work strictly inside draft.freeBand when it is not "full"). Only return {"op":"stop","target":"..."} if no safe way to make room works.',
	'To finish multi-shape diagrams quickly, you may queue up to 4 clear non-overlapping follow-up gestures in nextActions (each with op:"gesture", target, and gesture); the queue stops automatically if any step needs recovery. Each changed gesture means the Mac detected a change there. Check the latest view when provided. Continue with the next requested mark or return {"op":"done"} when complete. Never redraw a completed mark. Use {"op":"stop","target":"brief reason"} if blocked. Never save or share.',
].join(" ");

export const captionRules = [
	'To place text labels on the canvas, choose the text tool from draft.tools and send {"op":"gesture","target":"exact text tool name","gesture":{"start":[x,y],"text":"Short label"}} (omit end). Place start near the center of the target box or open space. Keep labels short and non-sensitive.',
].join(" ");

import { z } from "zod";
import { advisory } from "./computer.js";
import { Halt } from "./safety.js";

// A request bounds which local effects may be offered. It never picks an
// app, a button, a position, a path or a keyboard shortcut for the planner.
const zoom = z.enum(["zoomIn", "zoomOut"]);
export type Zoom = z.infer<typeof zoom>;
export type ViewRequest = { direction?: Zoom; capture: boolean };
const diagram = /\b(?:diagram|drawing|canvas|flow[ -]?chart|chart|graph|sketch|board|mind[ -]?map|figure|illustration|whiteboard)\b/iu;

// Separate the current action from politeness, speech fillers and reminders
// about existing files. Leave intent and the offered control to the models.
const lead = /^(?:(?:saga|hey|hey saga|um|uh|yeah|so|now|ok(?:ay)?|please|just|maybe|kindly|go ahead and|(?:can|could|will|would) you(?: mind)?|i (?:want|need|would like) you to|i['’]d like you to)[, .!?]+)+/iu;
const quoteOrReport = /["“”]|(?:^|\s)['‘]|[’'](?:\s|$)|\b(?:said|asked|say|read|type|write|remember|example|whether|if|instead|describe|what|why|where|before|cannot|can['’]?t|didn['’]?t|shouldn['’]?t|wouldn['’]?t|failed|isn['’]?t)\b/iu;
const unrelated = /\b(?:find|buy|delete|move|replace|remove|trash|post|publish|upload|mail|send|paste|share|attach|clipboard|copy|overwrite|download|record|print|email|all windows|entire screen)\b/iu;
const otherScope = /\b(?:full screen|whole window|entire window|folder|downloads|pictures|file named|named|called|documents|link|private|incognito|background|another|other|existing|earlier|previous|yesterday|last night|already|instead|jpe?g|pdf|svg|webp)\b|[/\\]/iu;
const captureCommand = /^(?:(?:take|taking|save|saving|grab|make|create|i want|i need|i['’]d like) (?:me )?(?:(?:a|one|new|quick|cropped) )*(?:screen[ -]?shot|screen capture)|screen[ -]?shot(?:ting)?|screen captur(?:e|ing)|captur(?:e|ing)|snap(?: a)? (?:picture|photo|shot|image))\b/iu;

export function viewRequest(text: string): ViewRequest | undefined {
	const line = text.normalize("NFKC").trim().replace(/\s+/gu, " ");
	if (advisory(line) || quoteOrReport.test(line) || unrelated.test(line)) return;
	const command = line.replace(lead, "");
	const change = /^(?:zoom(?:ing)? (?:(?:it|this|that|(?:the|this|that|my) (?:diagram|drawing|canvas|page|chart|view)) )?(in|out)|(?:decrease|reduce|lower|increase|raise) (?:the )?zoom)\b/iu.exec(command);
	const direction = !change ? undefined :
		(change[1]?.toLowerCase() === "out" || /^(?:decrease|reduce|lower)/iu.test(command)) ? "zoomOut" : "zoomIn";
	const shot = /\b(?:screen[ -]?shot(?:ting)?|screen captur(?:e|ing)|captur(?:e|ing)|snap(?: a)? (?:picture|photo|shot|image))\b/iu.test(command);
	// A second effect needs its own directive. "Zoom out of a screenshot"
	// must never create a file.
	const clauses = direction ? command.split(/\b(?:and|then|also)\b|[,;.]/iu).slice(1) : [command];
	const capture = clauses.some(part => {
		const clause = part.trim().replace(lead, "");
		if (!diagram.test(clause) || otherScope.test(line)) return false;
		if (/^sav(?:e|ing)\b.*\bas (?:a )?png\b/iu.test(clause) && !shot) return true;
		return captureCommand.test(clause);
	});
	if (!direction && !capture || shot && !capture) return;
	if (direction && (/\d\s*(?:%|percent|times|steps|x\b)|\b(?:twice|three times|fit to|reset|until)\b/iu.test(line) ||
		/\bzoom(?:ing)? (?:in|out)\b/iu.test(command.slice(change![0].length)))) return;
	return { direction, capture };
}

const offered = z.object({
	id: z.string().regex(/^zoom-[12]$/),
	label: z.enum(["Zoom in", "Zoom out"]),
	source: z.enum(["document", "menu"]),
}).strict();
const map = z.object({
	turn:z.literal(1), result:z.literal("observed"), controls:z.tuple([]),
	zoomControls:z.array(offered).min(1).max(2),
}).strict();
export type ZoomSelection = {
	direction: Zoom;
	controls: z.infer<typeof offered>[];
};
export const zoomLabel = (op:Zoom) => op === "zoomOut" ? "Zoom out" : "Zoom in";
export function zoomSelection(value:unknown, direction:Zoom): ZoomSelection {
	const snapshot = map.safeParse(value);
	if (!snapshot.success) throw new Halt("zoom-control");
	const controls = snapshot.data.zoomControls;
	if (!controls.some(c => c.label === zoomLabel(direction)) ||
		new Set(controls.map(c => c.id)).size !== controls.length ||
		new Set(controls.map(c => c.label)).size !== controls.length ||
		new Set(controls.map(c => c.source)).size !== 1)
		throw new Halt("zoom-control");
	return { controls, direction };
}
export function zoomTarget(selection:ZoomSelection, target:string) {
	const match = selection.controls.find(item=>item.id === target || item.label === target);
	if (!match || match.label !== zoomLabel(selection.direction)) throw new Halt("zoom-control");
	return match.id;
}
const scaleProof = z.object({
	turn:z.literal(2), result:z.literal("changed"), controls:z.tuple([]),
	zoomed:z.object({
		op:zoom, id:offered.shape.id, evidence:z.enum(["percentage","scale"]),
	}).strict(),
}).strict();
export function checkZoom(value:unknown, direction:Zoom, id:string) {
	const proof = scaleProof.safeParse(value);
	if (!proof.success || proof.data.zoomed.op !== direction || proof.data.zoomed.id !== id)
		throw new Halt("zoom-unverified");
}
const saved = z.object({
	turn:z.union([z.literal(1),z.literal(3)]), result:z.literal("saved"), controls:z.tuple([]),
	capture:z.object({
		scope:z.literal("diagram"), format:z.literal("png"), destination:z.literal("desktop"),
		verified:z.literal(true),
	}).strict(),
}).strict();
export function checkCapture(value:unknown, turn:number) {
	const proof = saved.safeParse(value);
	if (!proof.success || proof.data.turn !== turn) throw new Halt("diagram-save");
}

export const viewRules = [
	'You are Saga on Mac. Choose the operation the user wants now. Return exactly one JSON object. Start without a screen image. The Mac can inspect local controls, change the view, and save a visible diagram with screen sharing off.',
	'For one small zoom change choose {"op":"zoomOut"} or {"op":"zoomIn"} directly. The Mac will offer real controls to choose from. Do not select a shortcut, resize a window or click a guess.',
	'To take a screenshot of the visible diagram use {"op":"screenshot","target":"diagram"}. This saves a local PNG on the Desktop. Never give a file name or coordinates. When asked for both, zoom first. You can request the screenshot after zoom is verified.',
	'For an unclear request use {"op":"stop","target":"short question"}. For quoted, incidental or undirected speech use {"op":"quiet"}. Never claim success on your own.',
].join(" ");
export const zoomRules = [
	'Choose the offered control for the requested zoom direction. Check the user’s request and the controls yourself. A suggestion can be wrong.',
	'Return only {"op":"press","target":"exact offered id"} or {"op":"stop"} when there is no suitable control.',
].join(" ");

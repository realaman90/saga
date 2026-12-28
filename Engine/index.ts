import {
	LiveRequest,
	type SagaFrame,
	runLive,
	hintedControl,
	firstLook,
	finishedStep,
	lastPress,
	planningRules,
	taskData,
} from "./planner.js";
import { zoomLabel, zoomRules, viewRules } from "./view.js";
import { plainLinks, risky, safe, Halt } from "./safety.js";
import { workbook } from "./workbook.js";
import { menuRules } from "./browsing.js";
import { choiceRules } from "./buttons.js";
import { openingFirst } from "./conversation.js";
import { heard as asWritten, instantly, lesson, refused, soundsLike } from "./instant.js";
import { places } from "./places.js";
import { parseOverlaySceneJSON, mergeOverlayUpdate } from "./overlay.js";

export { workbook, parseOverlaySceneJSON, mergeOverlayUpdate };

// Before a task: what the words plainly want, without a model. After it: what to remember about them.
// The apps keep what was learned and only pass it on. An empty answer means nothing.
const quietly = (json: string, work: (input: never) => unknown) => {
	try {
		const result = work(JSON.parse(json) as never);
		return result === undefined ? "" : JSON.stringify(result);
	} catch { return ""; }
};
export const instant = (json: string) => quietly(json, instantly);
export const learn = (json: string) => quietly(json, lesson);
export const unwanted = (text: string) => refused(text);
/** What a listener heard, with the addresses in it as they are written. */
export const heard = (json: string) => quietly(json, (said: { text: string; apps?: string[]; os?: string }) => asWritten(said.text, said.apps, said.os, openingFirst));
/** The well-known websites an address may have been, when the listener got it wrong. */
export const slips = (text: string) => { const said = plainLinks(text); return JSON.stringify(soundsLike(said, openingFirst(said))); };
/** Well-known names a listener may hear. The same for everybody, and nothing from this computer. */
export const names = () => JSON.stringify(["open", ...places.map(([host, [name]]) => name.includes(" com") || host.split(".")[0].length < 4 && !/^[a-z]{4,}/u.test(name) ? host : /^(?:claude\.ai|linear\.app|lichess\.org)$/u.test(host) ? host : name)]);

// An unresolved hint may be part of a visible label ("Tools" in
// "More tools") or a native role. Share only words that already occur
// in the offers. An approximate match is advice, never a click.
function reviewOptions(view: NonNullable<SagaFrame["view"]>, hint: string | undefined, request: string) {
	const tokens = (s: string) => s.normalize("NFKC").toLowerCase().match(/[\p{L}\p{N}]+/gu) ?? [];
	if (!view.navigation && !view.buttons) return;
	const candidates = [
		...(view.navigation ?? []).filter(c => !c.selected && !c.expanded &&
			c.role !== "destination" && c.role !== "choice"),
		...(view.buttons ?? []).filter(b => !b.review && ["select", "reveal"].includes(b.effect)),
	].filter(c => !risky(c.label));
	const items = [...new Map(candidates.map(item => [item.label, item])).values()];
	const options = items.map((item, i) => ({
		key: "c" + i, description: item.role + " · " + item.label,
	}));
	if (!items.length || items.length > 25 ||
		options.some(o => o.description.length > 100)) return;
	// With no prediction on an explicit inspection, an overlapping UI
	// phrase is enough to ask for a suggestion. The hint is constructed
	// from offered words, never from unobserved parts of the request.
	const visible = new Set(items.flatMap(item => tokens(item.label)));
	const matches = new Set(tokens(request).filter(word => word.length >= 4 && visible.has(word)));
	const target = hint ? tokens(hint).join(" ") : matches.size === 1 ? [...matches][0] : "";
	if (!target || risky(target) || target.length > 48 ||
		view.controls.some(key => tokens(key).join(" ") === target)) return;
	if (!options.some(o => (" " + tokens(o.description).join(" ") + " ").includes(" " + target + " "))) return;
	return { items, options, target };
}

// Each task gets a fresh JavaScriptCore context. There are no sockets, shell,
// filesystem, credentials or application handles in this environment.
type Event = Record<string, unknown>;
let outgoing: Event | undefined;
let expecting: ((value: unknown) => void) | undefined;
let started = false;
function ask(message: Event) {
	if (outgoing || expecting) throw new Halt("blocked");
	outgoing = message;
	return new Promise<unknown>((resolve) => {
		expecting = resolve;
	});
}

function planned(value: unknown) {
	if (value && typeof value === "object" && !Array.isArray(value)) {
		const record = value as Record<string, unknown>;
		if (record.fast === true && typeof record.output === "string" && record.output.length <= 65536) {
			return { output: record.output.trim(), fast: true };
		}
	}
	if (typeof value !== "string" || value.length > 65536) throw new Halt("invalid-instruction", "output must be a JSON string");
	const output = value.trim().replace(/^```(?:json)?\s*([\s\S]*?)\s*```$/i, "$1");
	return { output, fast: false };
}

export function start(json: string) {
	if (started) throw new Error("duplicate start");
	started = true;
	const { quick, guidance, ...raw } = JSON.parse(json);
	const parsed = LiveRequest.safeParse(raw);
	if (!parsed.success) {
		outgoing = { type: "result", status: "unsafe-request" };
		return;
	}
	const request = parsed.data;
	const guided = quick === true && guidance === true;
	void runLive(request, {
		decision: quick === true,
		windowGuidance: guided && request.sharing === "display",
		async plan(frame, menu, selection) {
			const { view, hint } = frame;
			if (selection === "button") {
				// No second image, guessed caption, or fast match. This choice
				// still goes through the normal policy and native verification.
				return planned(await ask({
					type: "plan", system: choiceRules,
					data: JSON.stringify({ request: frame.goal.text, buttons: view?.buttons, pressed: lastPress(frame) }),
				}));
			}
			// Active guidance replaces the old predicted-label shortcut for this
			// observation. The task model still receives the current controls.
			// A names-only list (including a named conversation) has no
			// general actions to compare. Keep its narrow label match.
			const offers = !!(view?.draft?.tools.length || view?.buttons?.length || view?.inputs?.length ||
				view?.scrollAreas?.length || view?.navigation?.some(item =>
					item.role !== "destination" && item.role !== "choice"));
			const paired = guided && frame.quick && !selection && !menu &&
				!request.memoryWrite && (!view || offers);
			const advise = paired && offers && !(view?.draft && view.result === "changed") && !finishedStep(frame);
			let suggestion: string | undefined;
			if (selection && selection !== "zoomed" && frame.quick && selection.controls.length > 1) {
				const options = selection.controls.map(({label}, i) => ({key:"c" + i, description:label}));
				const answer = await ask({type:"decide", review:true, target:zoomLabel(selection.direction).toLowerCase(), options});
				suggestion = selection.controls[options.findIndex(o => o.key === answer)]?.label;
			} else if (menu && frame.quick) {
				// The helper gets only a fixed role and observed menu labels. The
				// full model needs to choose an offered item even on a strong match.
				const options = menu.map(({ label }, i) => ({ key: "c" + i, description: label }));
				const choice = await ask({ type: "decide", review: true, target: "private window", options });
				suggestion = menu[options.findIndex(o => o.key === choice)]?.label;
			} else if (!paired && frame.quick && view && !view.draft && (hint || frame.history.at(-1)?.op === "inspectUI")) {
				const target = hint ? hintedControl(request, view, hint) : undefined;
				if (target) {
					const options = view.controls
						.filter((label) => !risky(label))
						// Keep the exact choice when the UI exposes more
						// entries than a decision provider accepts.
						.filter((label, index, list) => list.length <= 25 ||
							index < 24 || label === target)
						.map((label, index) => ({ key: "c" + index, description: label }));
					const choice = await ask({ type: "decide", target, options });
					if (options.find((o) => o.key === choice)?.description === target) {
						return {
							output: JSON.stringify({ op: "click", target }),
							fast: true,
						};
					}
				} else {
					const review = reviewOptions(view, hint, frame.goal.text);
					if (review) {
						const choice = await ask({
							type: "decide", review: true, target: review.target, options: review.options,
						});
						const index = review.options.findIndex(o => o.key === choice);
						suggestion = review.items[index]?.label;
					}
				}
			}
			if (selection) {
				const output = await ask({
					type:"plan", system: selection === "zoomed" ? viewRules : zoomRules,
					data: JSON.stringify(selection === "zoomed"
						? {request:frame.goal.text, verified:"Zoom finished. Choose the requested capture now."}
						: {request:frame.goal.text, controls:selection.controls, suggestedControl:suggestion}),
				});
				return planned(output);
			}
			const canFastStep = advise && !view?.modal && !view?.recovery && !frame.feedback && !frame.steeringUpdate;
			const initialImage =
				!view && request.sharing === "display" && request.recoverable && request.isolated
					? request.image
					: undefined;
			const result = await ask({
				type: "plan",
				system: menu ? menuRules : planningRules(frame, paired),
				firstLook: paired && !initialImage ? firstLook(frame) : undefined,
				...(advise ? { advise: true } : {}),
				...(canFastStep ? { fastStep: true } : {}),
				data: menu ? JSON.stringify({ commands: menu, suggestedControl: suggestion }) : taskData(frame, suggestion),
				compacted: frame.progress?.earlierSteps,
				image: menu ? undefined : (view?.image ?? initialImage),
			});
			return planned(result);
		},
		step: (order) => ask({ type: "step", ...order }),
	}).then(
		(value) => {
			outgoing = value;
		},
		(error) => {
			outgoing = {
				type: "result",
				status: error instanceof Halt ? error.status : "bridge",
				...(request.recoverable && error instanceof Halt && error.detail
					? { detail: error.detail }
					: {}),
			};
		},
	);
}

export function take() {
	if (!outgoing) return "";
	const event = outgoing;
	outgoing = undefined;
	if (event.type === "step") {
		return JSON.stringify(
			Object.fromEntries(
				Object.entries(event).map(([name, value]) => [name, String(value)]),
			),
		);
	}
	return JSON.stringify(event);
}
export function supply(json: string) {
	const next = expecting;
	if (!next || outgoing) throw new Error("unexpected receipt");
	expecting = undefined;
	next(JSON.parse(json));
}
export function permitted(text: string) {
	return safe(text);
}

import { z } from "zod";
import { arrangeRules, deskRules } from "./desk.js";
import { levelRules } from "./level.js";
import { Halt } from "./safety.js";

// Saga's rules were written on a Mac, and the Mac app doesn't send any of this. On another system
// the app says once which one it is. Inside the engine nothing changes: words and key names are
// put right on the way out to the model and the app, and back again on the way in.
export const Platform = z.object({
	os: z.enum(["macos", "windows", "linux"]),
	/** What Saga can't do on this system yet. The model doesn't hear of it, and asking for it is refused. */
	cannot: z.array(z.enum(["level", "arrange"])).max(2).optional(),
}).strict();
export type Platform = z.infer<typeof Platform>;

let here: Platform = { os: "macos" };
export function runsOn(platform: Platform) {
	here = platform;
}
export const onMac = () => here.os === "macos";

const missing = {
	level: { rules: [levelRules], why: "changing the sound or the brightness" },
	arrange: { rules: [arrangeRules, deskRules], why: "placing windows" },
};

const words: [RegExp, string][] = [
	[/ \(also Command-M\)/gu, ""],
	[/\bFor Command-M or minimizing\b/gu, "For minimizing"],
	[/\bin Numbers or Excel\b/gu, "in the spreadsheet app"],
	[/\bCommand\+/gu, "Ctrl+"],
	[/\bOption\+/gu, "Alt+"],
	[/\bSafari\b/gu, "Firefox"],
	[/\bMac\b/gu, "computer"],
];

/** What Saga itself tells the model. Never used on what the person said or what is on the screen. */
export function tell(text: string) {
	if (onMac()) return text;
	for (const what of here.cannot ?? [])
		for (const rule of missing[what].rules) text = text.replaceAll(rule, "");
	text = text.replaceAll("You are Saga on Mac.", `You are Saga on ${here.os === "windows" ? "Windows" : "Linux"}.`);
	for (const [from, to] of words) text = text.replace(from, to);
	return text;
}

/** The same for a sentence that can quote the screen. A quoted name stays, a quoted key is a key. */
function tellAround(text: string) {
	return text.split(/("[^"]*"|“[^”]*”)/u).map((part, i) =>
		i % 2 && !/^["“](?:(?:Command|Option|Control|Shift)\+)+\w+["”]$/u.test(part) ? part : tell(part)).join("");
}

const macKeys = (chord: string) =>
	chord.replace(/\b(?:ctrl|control)(?=\+)/giu, "Command").replace(/\balt(?=\+)/giu, "Option");
const theirKeys = (chord: string) =>
	chord.replace(/\bCommand(?=\+)/giu, "Ctrl").replace(/\bOption(?=\+)/giu, "Alt");

/** "Press Ctrl L" is the same wish as "press Command L" on a Mac. */
export function saidKeys(text: string) {
	return onMac() ? text : text.replace(/\b(?:ctrl|control)\b/giu, "command");
}

/** Keys that are never Saga's: they quit, change the window in front, lock the screen, or open a terminal. In any order. */
function reserved(chord: string) {
	const keys = chord.toLowerCase().split("+").map((key) => key.trim());
	const key = keys.at(-1) ?? "";
	const held = (name: string) => keys.slice(0, -1).includes(name);
	return held("command") && (held("option") || ["q", "escape"].includes(key)) || held("option") && ["tab", "escape", "space"].includes(key);
}

/** Changes key names only where a step or a receipt says that it is about keys. */
function eachChord(value: unknown, change: (chord: string) => string): unknown {
	if (Array.isArray(value)) return value.map((item) => eachChord(item, change));
	if (!value || typeof value !== "object") return value;
	const record = value as Record<string, unknown>;
	const keys = record.op === "key" || record.op === "shortcut";
	return Object.fromEntries(Object.entries(record).map(([name, item]) => [
		name, keys && name === "target" && typeof item === "string" ? change(item) : eachChord(item, change),
	]));
}

/** What goes out: to the model, or to the app as a step. */
export function outward<T extends Record<string, unknown>>(message: T): T {
	if (onMac()) return message;
	if (message.type === "step") return eachChord(message, theirKeys) as T;
	if (message.type !== "plan") return message;
	const data = eachChord(JSON.parse(String(message.data)), theirKeys) as Record<string, unknown>;
	if (typeof data.feedback === "string") data.feedback = tellAround(data.feedback);
	return { ...message, system: tell(String(message.system)), data: JSON.stringify(data) };
}

/** A receipt from the app. */
export function inward(value: unknown) {
	return onMac() ? value : eachChord(value, macKeys);
}

/** What the model answered, once it is read and found to be a proper step. */
export function answered<T extends { op: string; target?: string; nextActions?: { op: string; target?: string }[] }>(order: T): T {
	if (onMac()) return order;
	const ours = eachChord(order, macKeys) as T;
	for (const step of [ours, ...ours.nextActions ?? []]) {
		const cannot = here.cannot?.find((what) => what === step.op);
		if (cannot) throw new Halt("invalid-instruction", `${missing[cannot].why} isn't possible on this computer yet. Do it another way, or say so with stop`);
		if ((step.op === "key" || step.op === "shortcut") && reserved(step.target ?? ""))
			throw new Halt("invalid-instruction", `"${theirKeys(step.target ?? "")}" belongs to the system. Do it another way, or say so with stop`);
	}
	return ours;
}

import { z } from "zod";
import { arrangeRules, deskRules } from "./desk.js";
import { levelRules } from "./level.js";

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

const macKeys = (chord: string) =>
	chord.replace(/\b(?:ctrl|control)(?=\+)/giu, "Command").replace(/\balt(?=\+)/giu, "Option");
const theirKeys = (chord: string) =>
	chord.replace(/\bCommand(?=\+)/gu, "Ctrl").replace(/\bOption(?=\+)/gu, "Alt");

/** "Press Ctrl L" is the same wish as "press Command L" on a Mac. */
export function saidKeys(text: string) {
	return onMac() ? text : text.replace(/\b(?:ctrl|control)\b/giu, "command");
}

// Together with Ctrl and Alt a key locks the screen, ends the session, opens a terminal or writes
// another letter, and never does so on every computer alike.
const reserved = /^(?:Command\+Option\+|Option\+Command\+|Command\+Shift\+Escape$|Shift\+Command\+Escape$)/iu;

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
	if (typeof data.feedback === "string") data.feedback = tell(data.feedback);
	return { ...message, system: tell(String(message.system)), data: JSON.stringify(data) };
}

/** A receipt from the app. */
export function inward(value: unknown) {
	return onMac() ? value : eachChord(value, macKeys);
}

// A refused answer holds no step at all, so nothing that overlooks the reason can carry it out.
const refuse = (why: string) => ({ output: '{"op":"refused"}', refused: why });

/** The model's answer stays text here, so the engine still sees every key of it, also a doubled one. */
export function answered(output: string): { output: string; refused?: string } {
	if (onMac()) return { output };
	for (const what of here.cannot ?? [])
		if (new RegExp(`"op"\\s*:\\s*"${what}"`, "u").test(output))
			return refuse(`${missing[what].why} isn't possible on this computer yet. Do it another way, or say so with stop`);
	let belongs: string | undefined;
	const mac = output.replace(/("target"\s*:\s*")((?:(?:ctrl|control|alt|shift|command|option)\+)+[a-z0-9]{1,8})(?=")/giu,
		(_, start: string, chord: string) => {
			const keys = macKeys(chord);
			if (reserved.test(keys)) belongs = chord;
			return start + keys;
		});
	return belongs ? refuse(`${belongs} belongs to the system. Do it another way, or say so with stop`) : { output: mac };
}

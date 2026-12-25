import { z } from "zod";
import { saidKeys } from "./platform.js";
import { Halt, risky, safe } from "./safety.js";

// The model supplies one operation, never a sequence of events. An offer
// belongs to one native observation. It conveys no coordinates or AX handles.
export const windowOps = [
	"minimize",
	"restore",
	"fullScreen",
	"exitFullScreen",
] as const;
export const inputOps = [
	"moveMouse",
	"click",
	"doubleClick",
	"rightClick",
	"drag",
	"shortcut",
	"append",
] as const;
type WindowOp = (typeof windowOps)[number];
type InputOp = (typeof inputOps)[number];
export const windowOp = (op: string): op is WindowOp =>
	windowOps.some((item) => item === op);
export const inputOp = (op: string): op is InputOp =>
	inputOps.some((item) => item === op);

const name = z
	.string()
	.trim()
	.min(1)
	.max(100)
	.refine((v) => safe(v));
const effect = z.enum([
	"pointer",
	"focus",
	"selection",
	"menu",
	"expanded",
	"collapsed",
	"checked",
	"unchecked",
	"value",
	"appended",
	"minimized",
	"restored",
	"full-screen",
	"windowed",
]);
export const inputOffer = z
	.object({
		op: z.enum(inputOps),
		target: name,
		effect,
	})
	.strict();
type Offer = z.infer<typeof inputOffer>;
export const proof = z
	.object({
		op: z.enum([...windowOps, ...inputOps]),
		target: name.or(z.literal("")),
		effect,
		other: z
			.string()
			.regex(/^(?:100|[1-9]?\d)$/)
			.optional(),
	})
	.strict();
export type Proof = z.infer<typeof proof>;

const allowedEffects: Record<InputOp, readonly string[]> = {
	moveMouse: ["pointer"],
	click: ["focus", "selection", "expanded", "collapsed", "checked", "unchecked", "value"],
	doubleClick: ["selection"],
	rightClick: ["menu"],
	drag: ["value"],
	shortcut: ["focus", "selection", "expanded", "value"],
	append: ["appended"],
};
const windowEffects = {
	minimize: "minimized",
	restore: "restored",
	fullScreen: "full-screen",
	exitFullScreen: "windowed",
} as const;
const windowIntent = {
	minimize:
		/\b(?:minimi[sz]e|miniaturi[sz]e|collapse (?:the |this )?window)\b|(?:\b(?:cmd|command)\b|⌘)(?: +plus +|[ +\-]*)m\b/iu,
	restore: /\b(?:restore|unminimi[sz]e|deminiaturi[sz]e)\b/iu,
	fullScreen: /\bfull[ -]?screen\b/iu,
	exitFullScreen: /\b(?:exit|leave|quit|disable|end|off|out of|windowed)\b/iu,
};
const negative =
	/\b(?:not|never|avoid|except|unless|without|instead of|don['’]?t|do not|how (?:to|can i|do i|would i|should i)|tell me how|what (?:is|does)|explain|tutorial)\b/iu;
const withoutDraft = (text: string) =>
	/\b(?:append|insert|type|write|add)\b/iu.test(text)
		? text.replace(/["“][^"“”]+["”]/gu, "")
		: text;
// Keep the object intact when a spoken verb surrounds it. The model
// still chooses the operation and the Mac must resolve the exact window.
function returnWording(text: string) {
	return text
		.replace(/\b(?:put|bring|get) ([\p{L}\p{M}\p{N} .+&’'()_-]{1,80}?) back\b/iu, "restore $1")
		.replace(/\b(?:put|bring) back\b/iu, "restore");
}
export const advisory = (text: string) =>
	negative.test(withoutDraft(text)) ||
	/^(?:(?:can|could) you )?(?:check if|check whether|see if|tell|show me how|is|are|why|when|where|what|how)\b/iu.test(
		text,
	);

// "What's the best move? Play it" asks and then tells. Only a request with nothing to do in it keeps
// Saga's hands off. "How do I open it and save it" stays one question.
export const telling =
	/^(?:(?:and|then|now|just|also|but|so|please|ok|okay|yes|hey|saga|can you|could you|would you|will you|let['’]?s|let us|go ahead|go ahead and|try|try to|help me|help me to|i want to|i want you to|i need to|i need you to|i['’]?d like to|i['’]?d like you to)[, ]+)*(?:play|make|click|press|tap|open|launch|visit|move|start|begin|go|select|choose|pick|type|write|enter|put|add|draw|scroll|drag|close|turn|raise|lower|increase|decrease|reduce|boost|dim|brighten|switch|set|use|search|find(?! out)|resign|accept|decline|take|capture|castle|promote|undo|redo|save|copy|paste|create|clear|delete|remove|send|reply|mute|unmute|pause|resume|stop|continue|skip|do (?:it|that|this|the|so)|log|sign|fill|join|leave|zoom|rename|sort|filter|tick|toggle|minimi[sz]e|maximi[sz]e)\b/iu;
// "What does this button do, raise the volume?" asks from beginning to end.
const oneQuestion = (sentence: string) => /\?\s*$/u.test(sentence) && advisory(sentence) &&
	!/\b(?:then|and|but|so|please|just|can you|could you|would you|will you)\b/iu.test(sentence);
export function onlyAsks(text: string) {
	// "Not so loud please" asks for something, like "quieter" does.
	if (!advisory(text) || /^(?:please,? )?not (?:so|that|too|as) (?:loud|quiet|bright|dark)\b/iu.test(text.trim())) return false;
	return !withoutDraft(text).split(/(?<=[.?!;])\s+/u).filter(sentence => !oneQuestion(sentence))
		.flatMap(sentence => sentence.split(/[.?!;:]+\s*/u)).some(sentence =>
		// "How do I select this, then send it" asks about both. "Then do it for me" doesn't.
		(/\b(?:how|why|where (?:do|can|should|would|to))\b/iu.test(sentence)
			? sentence.split(/\bthen\b(?=.*\b(?:do (?:it|that|this|so)|for me)\b)/iu)
			: sentence.split(/\s*\bthen\b\s*/iu)).some(part =>
			(/\b(?:how|where|why)\b/iu.test(part) ? [part]
				// "Don't type anything and press Return": the no goes for both.
				: /\b(?:don['’]?t|do not|never|avoid)\b/iu.test(part) ? part.split(/,\s*|\s+\b(?:but|(?:and|so) (?:just|instead|only))\b\s+/iu)
				: part.split(/,\s*|\s+\b(?:and|but|so)\b\s+/iu))
				.some(clause => telling.test(clause.trim()))));
}

export function requestedWindow(text: string): WindowOp | undefined {
	text = withoutDraft(text);
	if (advisory(text)) return;
	if (windowIntent.minimize.test(text)) return "minimize";
	if (windowIntent.restore.test(returnWording(text))) return "restore";
	if (windowIntent.fullScreen.test(text))
		return windowIntent.exitFullScreen.test(text)
			? "exitFullScreen"
			: "fullScreen";
}

export function named(text: string, value: string) {
	const use = value.toLowerCase();
	const inText = text.toLowerCase();
	if (!use || use !== use.normalize("NFKC")) return false;
	for (
		let start = inText.indexOf(use);
		start >= 0;
		start = inText.indexOf(use, start + 1)
	) {
		if (
			!/[^\s"'“‘(]/u.test(inText[start - 1] ?? "") &&
			!/[^\s"'”’).,!?]/u.test(inText[start + use.length] ?? "")
		)
			return true;
	}
	return false;
}

// Require the named application to be the one that made the offer. An
// instruction inside a document cannot redirect a command to another app.
export function checkRecipient(
	text: string,
	foreground?: string,
	field?: string,
) {
	const command = withoutDraft(text).trim();
	const prefix =
		/^(?:please )?(?:in|inside|within|on) (?:the )?([^,]+?)(?: app| window)?,/iu.exec(
			command,
		);
	const suffix =
		/\b(?:in|inside|within) (?:the )?([\p{L}\p{M}\p{N}_.+&’'() -]+?)(?: app| window)?(?: please)?[.!?,]*$/iu.exec(
			command,
		) ??
		/\bon (?:the )?([\p{L}\p{M}\p{N}_.+&’'() -]+?)(?: app| window)?(?: please)?[.!?,]*$/iu.exec(
			command,
		);
	for (const match of [prefix, suffix]) {
		if (!match) continue;
		const recipient = match[1].toLowerCase();
		if (
			/^(?:this|current|active|foreground|focused)(?: window| app| field)?$/u.test(
				recipient,
			) ||
			recipient === foreground?.toLowerCase()
		)
			continue;
		// In "type … in Draft" or "click on Title", the final name
		// can designate the exact local control. Resolve it at selection.
		if (
			match === suffix &&
			(command !== text.trim() || /^on /iu.test(match[0])) &&
			(field === undefined || recipient === field.toLowerCase())
		)
			continue;
		throw new Halt("blocked");
	}
}

// An exact, local application match can join words split by dictation.
// Never use phonetic similarity, a substring or a previous model answer
// as authority to switch apps or change a window.
export const appKey = (name: string) => name.toLowerCase().replace(/ /gu, "");
export function appLabel(label: string, expected: string) {
	if (appKey(label) === appKey(expected)) return true;
	const bare = label.replace(/^the /iu, "").replace(/ (?:app|application|window)$/iu, "");
	return appKey(bare) === appKey(expected);
}

export function authorizeWindow(
	text: string,
	op: WindowOp,
	target: string,
): Proof {
	if (
		negative.test(text) ||
		withoutDraft(text) !== text ||
		/\b(?:all|every|both|other windows|workspace|trash|backup|deleted|defaults|session|version|file|tab|undo)\b/iu.test(
			text,
		)
	)
		throw new Halt("window-scope");
	if (requestedWindow(text) !== op) throw new Halt("window-request");
	if (target && (!named(text, target) || risky(target))) throw new Halt("app-target");
	if (op === "minimize" && windowIntent.restore.test(returnWording(text)))
		throw new Halt("window-scope");
	// A model cannot silently drop a named target and operate on whatever
	// happens to be in front. Keep current-window references unambiguous.
	const request = op === "restore" ? returnWording(text) : text;
	const rest = (
		target ? request.toLowerCase().replace(target.toLowerCase(), " ") : request
	)
		.replace(/\b(?:i (?:want|need|would like)(?: you)? to|can you|could you|would you|will you|go ahead and)\b/giu, " ")
		.replace(/^(?:(?:yes|yeah|hey|um|uh|okay|ok|saga|please)[, ]+)+/iu, "")
		.replace(/\b(?:exit|leave) full[ -]?screen(?: mode)?(?:,)? (?:and |then |and then )(?=minimi[sz]e\b)/iu, " ")
		.replace(windowIntent.minimize, " ")
		.replace(windowIntent.restore, " ")
		.replace(windowIntent.fullScreen, " ")
		.replace(windowIntent.exitFullScreen, " ")
		.replace(
			/\b(?:saga|please|can|could|would|will|you|now|my|me|for|this|the|that|a|an|in|to|on|of|it|its|s|current|active|front|frontmost|focused|foreground|app|application|window|screen|press|use|go|put|make|take|switch|enter|mode|back|into|from|again|down|minimi[sz]ed)\b/giu,
			"",
		);
	if (/[\p{L}\p{N}]/u.test(rest)) throw new Halt("window-request");
	return { op, target, effect: windowEffects[op] };
}

const inputIntent: Record<InputOp, RegExp> = {
	moveMouse: /\b(?:move|hover|point|cursor|pointer|mouse)\b/iu,
	click:
		/\b(?:click|press|focus|select|open|toggle|expand|collapse|show|hide|choose|check|uncheck)\b/iu,
	rightClick: /\b(?:right[ -]?click|context(?:ual)? menu|secondary click)\b/iu,
	doubleClick: /\b(?:double[ -]?click|select (?:a |the )?word)\b/iu,
	drag: /\b(?:drag|slide|adjust|move|set)\b/iu,
	shortcut:
		/\b(?:cmd|command|control|ctrl|alt|option|shift|tab|arrow|shortcut|press|select|find|search|navigate|focus|show|hide|toggle|move|go to|next|previous)\b|[⌘⇧⌥⌃←→↑↓]/iu,
	append: /\b(?:append|insert|type|write|add)\b/iu,
};

// These obligations constrain completion. They never pick a control, app or
// key for the model. An observed or focused window proves no input occurred.
export function requiredInputs(request: string): Set<InputOp> {
	const text = withoutDraft(request);
	const required = new Set<InputOp>();
	if (advisory(text)) return required;
	if (
		text !== request &&
		/\b(?:append|insert|type|write|add)\b/iu.test(text) &&
		/\b(?:in|into|to|field|editor|draft)\b/iu.test(text)
	)
		required.add("append");
	if (inputIntent.rightClick.test(text)) required.add("rightClick");
	if (inputIntent.doubleClick.test(text)) required.add("doubleClick");
	if (
		/\bclick\b/iu.test(text) &&
		!required.has("rightClick") &&
		!required.has("doubleClick") &&
		!/\b(?:link|article|webpage|website|site|browser|page)\b/iu.test(text)
	)
		required.add("click");
	if (/\b(?:drag|slide|adjust|move|set)\b.*\d\s*(?:%|percent\b)/iu.test(text))
		required.add("drag");
	if (/\b(?:move (?:the |my )?(?:mouse|pointer|cursor)|hover)\b/iu.test(text))
		required.add("moveMouse");
	if (
		/\b(?:cmd|command|ctrl|control|shift|option|alt)[ +\-]+(?:[a-z0-9]|tab|left|right|up|down)\b|[⌘⇧⌥⌃]|\b(?:press (?:the )?(?:tab|(?:left|right|up|down)(?: arrow)?)|select all|next field|previous field)\b/iu.test(
			text,
		)
	)
		required.add("shortcut");
	return required;
}

// A spoken toggle can be a click even when the user never says "click".
// Count it towards completion only once the Mac offers the named toggle.
export function requestedToggle(text: string, offer: Offer) {
	const command = withoutDraft(text);
	return offer.op === "click" && (offer.effect === "checked" || offer.effect === "unchecked") &&
		inputIntent.click.test(command) && named(command, offer.target) && !advisory(command);
}

export function checkInputFocus(text: string, app: string) {
	const command = withoutDraft(text);
	if (
		negative.test(command) ||
		risky(app) ||
		!named(command, app) ||
		!/\b(?:in|on|inside|within|open|focus|activate|switch to)\b/iu.test(command)
	)
		throw new Halt("blocked");
	checkRecipient(command, app, "");
}

function checkShortcut(text: string, target: string, effect: string) {
	const words = saidKeys(text)
		.toLowerCase()
		.replace(/⌘/gu, " command ")
		.replace(/⇧/gu, " shift ")
		.replace(/⌥/gu, " option ")
		.replace(/⌃/gu, " control ")
		.replace(/\bcmd\b/gu, "command")
		.replace(/←/gu, " left ")
		.replace(/→/gu, " right ")
		.replace(/↑/gu, " up ")
		.replace(/↓/gu, " down ")
		.replace(/\bctrl\b/gu, "control")
		.replace(/\balt\b/gu, "option")
		.replace(/\b(command|control|option|shift) +plus\b/gu, "$1")
		.split(/[^a-z0-9]+/u)
		.filter(Boolean);
	const keys = target.toLowerCase().split("+");
	const modifiers = ["command", "shift", "control", "option"];
	const exact = words.some((word, i) => {
		if (word !== keys.at(-1)) return false;
		let first = i;
		while (first && modifiers.includes(words[first - 1])) first--;
		const pressed = words.slice(first, i);
		return (
			pressed.length === keys.length - 1 &&
			keys.slice(0, -1).every((part) => pressed.includes(part))
		);
	});
	const implicit =
		!words.some((w) => modifiers.includes(w)) &&
		!/\b(?:click|drag|type|insert|append|write)\b/iu.test(text);
	const navigation =
		/^(?:(?:Command|Option)\+)?(?:Shift\+)?(?:Left|Right|Up|Down)$/u.test(
			target,
		);
	if (navigation && effect === "selection" && exact) return;
	if (
		target === "Command+A" &&
		effect === "selection" &&
		(exact || (implicit && /\bselect all\b/iu.test(text)))
	)
		return;
	if (
		/^(?:Shift\+)?Tab$/u.test(target) &&
		effect === "focus" &&
		(exact ||
			(implicit &&
				(target === "Tab" ? /\bnext field\b/iu : /\bprevious field\b/iu).test(
					text,
				)))
	)
		return;
	// Other chords must also resolve to one enabled menu command and its
	// specific expected effect in the foreground application.
	if (
		/^Command\+(?:Control\+)?(?:Option\+)?(?:Shift\+)?[A-Z0-9]$/u.test(
			target,
		) &&
		!/\+[QWHXSVOZPNCAM]$/u.test(target) &&
		((effect === "focus" &&
			(exact || (implicit && /\b(?:find|search)\b/iu.test(text)))) ||
			(effect === "expanded" &&
				(exact || (implicit && /\b(?:show|hide)\b/iu.test(text)))))
	)
		return;
	throw new Halt("blocked");
}

// This is a second boundary after the Mac's per-view eligibility checks.
// In particular an untrusted label cannot supply a key, text, or drag amount.
export function authorizeInput(
	text: string,
	op: InputOp,
	target: string,
	other: string,
	options: Offer[] | undefined,
): Proof {
	const command = withoutDraft(text);
	if (advisory(command) || !inputIntent[op].test(command) || risky(target))
		throw new Halt("blocked");
	const matches = options?.filter(
		(item) => item.op === op && item.target === target,
	);
	if (!matches || matches.length !== 1) throw new Halt("input-unavailable");
	const bound = matches[0];
	if (!allowedEffects[op].includes(bound.effect)) throw new Halt("blocked");
	if (op === "shortcut") {
		checkShortcut(command, target, bound.effect);
	} else if (!named(command, target)) {
		throw new Halt("blocked");
	}
	if (
		op === "click" &&
		(inputIntent.rightClick.test(text) || inputIntent.doubleClick.test(text))
	)
		throw new Halt("blocked");
	if (op === "drag") {
		const amounts = [
			...text.matchAll(/(?:^|\s)(100|[1-9]?\d)\s*(?:%|percent\b)/giu),
		];
		if (amounts.length !== 1 || amounts[0][1] !== other)
			throw new Halt("blocked");
		return { ...bound, other };
	}
	if (op === "append") {
		const quoted = [...text.matchAll(/["“]([^"“”\r\n]{1,300})["”]/gu)];
		if (quoted.length !== 1 || !safe(quoted[0][1])) throw new Halt("blocked");
	}
	if (other) throw new Halt("blocked");
	return bound;
}

export const computerRules = [
	'Use focus for a named app, preferring macApp.name. For the current window or a named running app use minimize (also Command-M), restore, fullScreen or exitFullScreen directly.',
	'Use inspect for mouse and keyboard options. Choose the exact op and target from inputs for moveMouse, click, doubleClick, rightClick, shortcut, drag (percent in other) or append (quoted draft). Use finish:true on the final input to finish on verification. Never invent keys, text or coordinates.',
].join(" ");

import { z } from "zod";
import type { Desk } from "./desk.js";

// The sound and the brightness of the Mac itself, set directly and not through a menu or a slider.
// A step says exactly what should happen, and the Mac says how it is afterwards.
export const level = z.object({
	of: z.enum(["volume", "brightness"]),
	percent: z.number().int().min(0).max(100).optional(),
	muted: z.literal(true).optional(),
	// It can only be set with the buttons on the device.
	fixed: z.literal(true).optional(),
	// A screen that stayed as it was: the one they are on, or another.
	others: z.enum(["here", "elsewhere"]).optional(),
}).strict().refine((v) => (v.percent === undefined) === !!v.fixed);

// Models write these in a few natural ways. Gives the words the Mac knows, or nothing.
export function levelWish(kind: string, said: string): { of: string; wish: string } | undefined {
	const of = /^(?:system |mac )?(?:volume|sound|audio|speakers?)$/iu.test(kind) ? "volume"
		: /^(?:(?:screen|display) ?)?brightness$|^(?:screen|display)$/iu.test(kind) ? "brightness" : undefined;
	if (!of) return;
	const text = said.toLowerCase().replace(/\s*(?:%|percent)$/u, "").trim();
	if (!text || text === "read") return { of, wish: "read" };
	if (of === "volume" && /^(?:mute|muted|off)$/u.test(text)) return { of, wish: "mute" };
	if (of === "volume" && /^(?:unmute|unmuted|on)$/u.test(text)) return { of, wish: "unmute" };
	const named: Record<string, number> = { max: 100, maximum: 100, full: 100, half: 50, min: 0, minimum: 0 };
	if (Object.hasOwn(named, text)) return { of, wish: `set:${named[text]}` };
	const step = /^(\+|-|−|up|down|louder|quieter|brighter|darker|dimmer)\s*(?:by\s*)?(\d{1,3})?$/u.exec(text);
	if (step) {
		const amount = Number(step[2] ?? 15);
		if (amount < 1 || amount > 100 || !step[2] && /^[+\-−]$/u.test(step[1])) return;
		return { of, wish: `by:${/^(?:\+|up|louder|brighter)$/u.test(step[1]) ? "" : "-"}${amount}` };
	}
	return /^\d{1,3}$/u.test(text) && Number(text) <= 100 ? { of, wish: `set:${Number(text)}` } : undefined;
}

// "Maximize the brightness" and "minimize the volume" are not about a window.
const ofTheMac = /\b(?:minimi[sz]e|maximi[sz]e|restore|bring back|full)\s+(?:the |my |its )?(?:(?:screen|display|mac['’]?s?) )?(?:volume|sound|audio|brightness)\b|\bbring\s+(?:the |my )?(?:(?:screen|display) )?(?:volume|sound|audio|brightness)\s+(?:right )?back\b/iu;
export const meansLevel = (text: string) => ofTheMac.test(text);

// Another screen only matters when they are on it or speak of it.
const ofScreens = /\b(?:monitors?|external|other|second|both|all|every|screens|displays)\b|skärmarna|andra|extern|alla|båda|näytöt|toinen|toisen|ulkoi|molem|kaikki|skærme|anden|ekstern|begge|alle|écrans|autre|deux|tous|pantallas|otra|ambas|todas|दोनों|दूसरी|बाहरी|सभी|सब/iu;
const oneScreen = /\b(?:this|that) (?:screen|display|monitor)\b.*\bonly\b|\bjust (?:the|my|this|that) (?:\p{L}+ )?(?:screen|display|monitor)\b|\b(?:external|main|primary|second|other|left|right|laptop|built-?in)(?:['’]s)? (?:[\p{L}]+ )?(?:screen|display|monitor|one)\b|\bon the (?:left|right)\b|\bonly (?:the|my|this|that)\b|andra skärm|extern|toinen|toisen|ulkoi|anden skærm|autre écran|otra pantalla|दूसरी|बाहरी/iu;
const everyScreen = /\b(?:both|every)\b|\ball (?:of )?(?:the |my )?(?:\p{L}+ )?(?:screens|displays|monitors)\b|\ball of them\b|båda|alla|molem|kaikki|begge|alle|deux|tous|ambas|todas|दोनों|सभी/iu;
export const leftOut = (now: z.infer<typeof level>, text: string) =>
	now.others === "here" || !!now.others && ofScreens.test(text);

// Words for the sound and for the light, in the languages Saga speaks.
const sound = /\b(?:volume|sounds?|audio|loud(?:er)?|quiet(?:er)?|(?:un)?muted?|silen(?:ce|t)|noise|noisy|speakers?|hear|hurts?|ears?)\b|volym|ljud|högre|lägre|högt|tyst|höra|ään|hilj|kovem|kuul|lyd|skru|stille|støj|høj|\bson\b|bruit|\bfort\b|silenc|muet|entend|volumen|sonido|ruido|alto|oigo|आवाज़|आवाज|वॉल्यूम|म्यूट|शोर|सुना/iu;
const light = /\b(?:bright(?:er|en|ness)?|dim(?:mer)?|dark(?:er|en)?|glare|glaring|blinding)\b|ljusstyrk|ljusare|mörk|kirk|pimeä|tumm|lysstyrk|lysere|mørk|lumin|sombre|foncé|brillo|oscur|más clar|चमक|अंधेरा|ब्राइट|रोशनी/iu;
const eyes = /\b(?:screens?|displays?|monitors?|light|eyes)\b|skärm|ögon|näyt|silm|skærm|øjne|écran|yeux|pantalla|ojos|स्क्रीन|आँख/iu;
// These have a control of their own.
const elsewhere = /\b(?:mic|microphone|call|meeting|zoom|facetime|teams|discord|slack|whatsapp|notifications?|alerts?|tab|video|song|player|podcast|youtube|spotify|music app|netflix|chat|conversation|thread|(?:un)?mute me|myself)\b|mikrofon|samtal|möte|notis|mikrofoni|puhelu|ilmoituks|opkald|møde|notifikation|\bmicro\b|appel|réunion|micrófono|llamada|reunión|notificacion|माइक|कॉल|मीटिंग|सूचना/iu;
const inPicture = /\b(?:photos?|pictures?|images?|video|slides?|theme|mode|text|colou?rs?|background)\b|\bfoto|\bbild|\bläge|\bkuva|\btila\b|billede|tilstand|\bimage|\bthème|\bimagen|\btema\b|फ़?ोटो|तस्वीर|मोड/iu;
const beforeCall = /\b(?:for|before|during|after) (?:an?|my|our) (?:\p{L}+ )?(?:call|meeting)\b/giu;
export const bothLevels = (text: string) => sound.test(text) && light.test(text);

// "A bit more" goes on with what was asked before. "Open Notes" doesn’t.
const followsUp = /\b(?:more|less|again|bit|little|up|down|back|higher|lower|further|enough|too|same|undo|normal|it|that)\b|\b(?:mer|mindre|igen|lite|tillbaka|upp|ner)\b|enemmän|vähemmän|takaisin|lisää|\b(?:mere|lidt|tilbage|op|ned)\b|\b(?:plus|moins|encore|más|menos|otra vez)\b|थोड़ा|और|कम|ज़्यादा|वापस/iu;

// "Don’t mute it, just turn it down": what they rule out is never done.
const ruledOut = /\b(?:don['’]?t|do not|never|avoid|without)\s+(?:mut|silenc|turn|chang|touch|adjust|rais|lower|increas|decreas|reduc|dim|brighten|set|mak|mess)[^,.;!?]*?(?=$|[,.;!?]|\s(?:but|just|instead|only)\b)/giu;
export function levelRefused(of: string, wish: string, text: string) {
	const no = (text.match(ruledOut) ?? []).join(" ");
	if (!no) return false;
	const rest = text.replace(ruledOut, " ");
	const silent = /\bmut|\bsilen/iu;
	if ((wish === "mute" || of === "volume" && wish === "set:0") && silent.test(no) && !silent.test(rest)) return true;
	const [words, others] = of === "volume" ? [sound, light] : [light, sound];
	if (!words.test(no)) return false;
	// "Don’t raise the volume, lower it" still wants the volume changed, only the other way.
	if (!words.test(rest) && (others.test(rest) || !/\b(?:it|this|that|them|lower|raise|up|down)\b/iu.test(rest))) return true;
	const more = /\b(?:rais|increas|louder|brighte|up\b)/iu;
	const less = /\b(?:lower|decreas|reduc|dim|quieter|darke|down\b)/iu;
	const way = wish.startsWith("by:-") ? less : wish.startsWith("by:") ? more : undefined;
	return !!way && way.test(no) && !way.test(rest);
}

// "Bring it down to 30 percent", and the step says 40.
const tens = ["ten", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"];
export function otherNumber(of: string, wish: string, text: string) {
	if (!wish.startsWith("set:")) return;
	// "The volume to 20% and the brightness to 80%": each has its own.
	const [mine, others] = of === "volume" ? [sound, light] : [light, sound];
	const own = text.split(/[,;]|\.\s|\b(?:and|but|then|och|ja|og|et|y)\b|और/iu).filter((part) => mine.test(part) && !others.test(part));
	const said = [...numbers(own.join("; "))].length ? numbers(own.join("; ")) : numbers(text);
	const set = Number(wish.slice(4));
	if (said.length && !said.includes(set))
		return `they said ${[...new Set(said)].join(" and ")}, and this sets ${set}. Use the number they said. Only if ${set} is right, give the same step again`;
}
function numbers(text: string) {
	const plain = text.toLowerCase().replace(/[०-९]/gu, (digit) => String(digit.charCodeAt(0) - 0x966));
	const said = [...plain.matchAll(/(?<![\d.,:])(\d{1,3})(?![\d:]|[.,]\d)\s*(?:%|percent|procent|prosent|pour ?cent|por ?ciento|प्रतिशत|परसेंट)|(?<!\p{L})(?:to|at|till|på|til|à|al?)\s+(\d{1,3})(?![\d:%]|[.,]\d)/gu)]
		.map((found) => Number(found[1] ?? found[2]));
	for (const found of plain.matchAll(/\b(ten|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[ -](one|two|three|four|five|six|seven|eight|nine))?\s+(?:percent|per cent|%)/gu))
		said.push((tens.indexOf(found[1]) + 1) * 10 + (found[2] ? ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"].indexOf(found[2]) + 1 : 0));
	return said;
}

// "Turn it down", and the step makes it louder. "Too loud" and "too bright" ask for less.
const toLess = /\b(?:lower|decreas\w*|reduc\w*|dim\w*|quieter|softer|darke\w*|down|less)\b|\b(?:too|not (?:so|that|too|as)) (?:loud|noisy|bright|high)\b|sänk|minska|dämpa|tystare|mörkare|laske|vähennä|hiljem|himmen|tummem|skru ned|sænk|dæmp|lavere|mørkere|baisse|diminu|moins|baja|baje|reduc|menos|कम|धीम/iu;
const toMore = /\b(?:rais\w*|increas\w*|louder|brighte\w*|up|more|higher)\b|\b(?:too|not (?:so|that|too|as)) (?:quiet|soft|dark|dim|low)\b|höj|öka|högre|ljusare|nosta|lisää|kovem|kirkkaam|skru op|hæv|højere|lysere|monte|augment|\bplus\b|sube|aumenta|\bmás\b|बढ़ा|ज़्यादा|तेज़/iu;
export function otherWay(of: string, wish: string, text: string) {
	if (!wish.startsWith("by:")) return;
	const [mine, others] = of === "volume" ? [sound, light] : [light, sound];
	const rest = text.replace(ruledOut, " ");
	const own = rest.split(/[,;]|\.\s|\b(?:and|but|then|och|ja|og|et|y)\b|और/iu).filter((part) => !(others.test(part) && !mine.test(part))).join("; ");
	const less = toLess.test(own), more = toMore.test(own.replace(/\btoo (?:loud|noisy|bright|high)\b/giu, " "));
	if (less !== more && less !== wish.startsWith("by:-"))
		return `they ask for ${less ? "less" : "more"}, and this makes it ${less ? "more" : "less"}. Only if that is right, give the same step again`;
}

// "Set it to 20% but keep it muted."
const muted = /\b(?:keep|leave|stays?)\b[^.;!?]*\b(?:muted?|silent)\b|\b(?:don['’]?t|do not|without)\s+unmut/iu;
// "Unmute my speakers and keep my mic muted" is about two things.
export const staysMuted = (text: string) => text.split(/[,;]|\.\s|\b(?:and|but|then)\b/iu).some((part) => muted.test(part) && !elsewhere.test(part));

// One question before the whole Mac gets louder, quieter or darker because of something else.
export function levelDoubt(of: string, text: string, before: string,
	about: { placed: boolean; screens?: Desk["screens"]; screen?: number }) {
	const meant = (words: string) => of === "volume" ? sound.test(words) : light.test(words) || eyes.test(words);
	if (!meant(text) && !(followsUp.test(text) && meant(before)))
		return "nothing in the request sounds like the sound or the brightness of the Mac. If it does ask for that, give the same step again. Otherwise do what it asks";
	// "Too loud for a call, turn it down" is about the Mac, "turn the call down" isn’t.
	if (of === "volume")
		return about.placed || elsewhere.test(/\bmut/iu.test(text) ? text : text.replace(beforeCall, " "))
			? "this changes the sound of the whole Mac. A microphone, a call, a tab or one app has its own control, so use that one. Only if the whole Mac is meant, give the same step again" : undefined;
	if (inPicture.test(text))
		return "this changes the light of the screen itself. A picture, a video, a color or dark mode has its own control, so use that one. Only if the screen is meant, give the same step again";
	const every = everyScreen.test(text);
	const one = !every && (oneScreen.test(text) || !!about.screens && /\bmonitor\b|\b(?:laptop|macbook)\b/iu.test(text));
	if (!about.screens)
		return one
			? "this changes every screen that can be changed, and one alone can’t be picked here. Tell them that with stop. Only if every screen is fine, give the same step again" : undefined;
	if (about.screens.length < 2) return;
	if (!about.screen)
		return one
			? 'this changes every screen that can be changed. If they mean one of them, add "screen" with its id from desk. Otherwise give the same step again' : undefined;
	if (every) return "they mean more than one screen, so leave screen out. Only if they mean this one alone, give the same step again";
	const fits = about.screens.filter((s) => /\bexternal\b|extern|ulkoi|बाहरी/iu.test(text) ? s.kind === "external"
		: /\b(?:built-?in|laptop)\b/iu.test(text) ? s.kind === "built-in"
		: /\b(?:main|primary)\b/iu.test(text) ? s.place === "main"
		: /\bother (?:screen|display|monitor|one)\b|andra skärm|toinen|toisen|anden skærm|autre écran|otra pantalla|दूसरी/iu.test(text) ? !s.current
		: /\b(?:this|current) (?:screen|display|monitor)\b/iu.test(text) ? !!s.current : true);
	if (fits.length && !fits.some((s) => s.id === about.screen))
		return `that isn’t the screen they mean. By what they say it is ${fits.map((s) => s.id).join(" or ")}. Only if you are sure, give the same step again`;
}

export const levelRules =
	'You can change the sound and the brightness of this Mac directly, so never say you can’t and never look for a menu, a slider or a key for it: {"op":"level","target":"volume","other":"+15","finish":true}. target is volume or brightness. other is +15 or -15 for more or less (about 8 for a little, 30 for a lot), the number they say without a sign for exactly that many percent, mute or unmute for the sound, or read to see how it is now. For the brightness of only one of several screens add "screen" with its id from desk. If only one video, song, call or microphone is meant, use its own control. Afterwards level says how it is. "fixed" means it can only be set with the buttons on the device, and "others" that the screen they are on ("here") or another one ("elsewhere") stayed as it was. If they meant that one, tell them with stop.';

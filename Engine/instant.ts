import { z } from "zod";
import { fold } from "./guard-words.js";
import { lines, phrases, type Written } from "./phrases.js";
import { folders, places, translated } from "./places.js";
import { looksLikeKey, memorable, risky, safe } from "./safety.js";

// "Could you pull up YouTube for me" needs no model: somebody wants one thing opened, whatever way they
// say it. A request counts only when every single word of it is understood in one language. One word
// that isn't, and the model decides as before. So "don't open YouTube" and "open YouTube and play
// jazz" never count, and no list of forbidden words is needed for that.
//
// What the model did for a wording that isn't here can be learned, once the app has seen that it
// worked: "whisk me to Amazon" works right away the next time. After "whisk me to Netflix" it works for
// every name. One sentence isn't enough for that, or "Amazon shoes" would teach "Netflix shoes".

/** "‹youtube›" is one word after all addresses are taken out. */
const words = (text: string): string[] => fold(text).match(/\*|[\p{L}\p{M}\p{N}]+/gu) ?? [];
const plain = (text: string) => words(text).join(" ");
const all = (text: string) => lines(fold(text)).map(phrase => (phrase.match(/[*×÷∆]|[\p{L}\p{M}\p{N}]+/gu) ?? []).join(" "));
const joined = (text: string) => words(text).join("");

/** Prepared the first time somebody asks for something, because most tasks never need it. */
const once = <T>(make: () => T) => { let made: { it: T } | undefined; return () => (made ??= { it: make() }).it; };

type Tongue = {
	/** Says nothing about what is wanted. Can stand anywhere. */
	lead: string[][];
	/** The same without "over there", which can say what is to be copied. */
	calm: string[][];
	/** Right before or after the name. */
	before: string[][]; after: string[][];
	/** The name is a website, an app or a folder. */
	web: Set<string>; app: Set<string>; folder: Set<string>;
	open: Set<string>;
	/** Too weak for a name that is an ordinary word: "show me the preview". */
	weak: Set<string>;
	/** Back to something that is open already. A website would be opened again, at its front page. */
	apps: Set<string>;
	/** "Gmail, can you bring that up": stands for the name. */
	it: Set<string>;
	keys: Map<string, string>;
	/** "A bit", for scrolling and zooming. */
	some: string[][];
	/** Small words that can stand in any order around one of these. */
	loose: Set<string>; anywhere: string[][];
	ends: (readonly [string, string[]])[];
};

/** "I opened YouTube" and "YouTube is open" only tell something. */
const states = once(() => new Set(all("opened, loaded, started, launched, öppen, öppet, öppnar, startar, auki, esiin, esille, esillä, päälle, näkyviin, åben, åbent, åbner, åbnet, ouvert, ouverte, ouvres, lances, abierto, abierta, abres, abierta")));
const somewhere = once(() => new Set(all("there, here, over, där, här, hit, dit, siellä, täällä, siihen, tähän, tuohon, tuossa, tässä, der, her, là, ici, ahí, allí, acá, aquí, yahan, yaha, idhar, wahan, udhar, यहाँ, यहां, यहीं, इधर, वहाँ, सामने, saamne, samne")));
const longest = (phrases: string[]) => [...new Set(phrases)].map(phrase => phrase.split(" ")).sort((a, b) => b.length - a.length);
function tongue(t: Written): Tongue {
	const [web, app, folder] = [all(t.web), all(t.app), all(t.folder)];
	const loose = new Set(all(t.loose)), lead = longest(all(t.lead));
	const keys = new Map(Object.entries(t.keys).flatMap(([key, said]) => all(said).map(phrase => [phrase, key] as const)));
	// The "la" of "la page" looks like the "là" that says nothing, and is taken out of what was said.
	const small = new Set(lead.filter(phrase => phrase.length === 1).map(phrase => phrase[0]));
	for (const [phrase, key] of [...keys]) {
		const less = phrase.split(" ").filter(word => !small.has(word));
		if (less.length > 1 && !keys.has(less.join(" "))) keys.set(less.join(" "), key);
	}
	return {
		lead, calm: lead.filter(phrase => !phrase.some(word => somewhere().has(word))), before: longest(all(t.before)), after: longest([...web, ...app, ...folder]),
		web: new Set(web), app: new Set(app), folder: new Set(folder),
		open: new Set(all(t.open)), weak: new Set(all(t.weak ?? "")), apps: new Set(all(t.apps ?? "")), it: new Set(all(t.it)),
		keys,
		some: longest(all(t.some)),
		loose, anywhere: longest(all(t.open)).map(phrase => phrase.filter(word => word !== "*")).filter(phrase => phrase.length > 1 || !loose.has(phrase[0]) && !states().has(phrase[0])),
		ends: Object.entries(t.ends ?? {}).map(([sign, forms]) => [sign, longest(all(forms)).map(form => " " + form.join(" "))] as const),
	};
}

const tongues = once(() => Object.fromEntries(Object.entries(phrases()).map(([name, said]) => [name, tongue(said)])));

// "Would you mind pulling up YouTube".
const ing: Record<string, string> = Object.fromEntries(lines("open, launch, start, load, pull, bring, fire, boot, get, pop, put, take, go, head, hop, jump, switch, show, visit, run, throw, have, navigate, move")
	.map(verb => [verb.replace(/e$/u, "").replace(/^(get|put|run|hop|pop)$/u, (one) => one + one.at(-1)) + "ing", verb]));

// Finnish ties the case to the name: "YouTubeen", "WhatsAppin", "Google Mapsista".
const cases = once(() => new Set(lines("n, in, en, iin, een, seen, hin, hun, un, a, ta, ia, ssa, issa, sta, ista, lla, illa, lle, ille, lta, ilta, ksi, iksi, t, it").map(plain)));

/** Ordinary words. "Show me the preview" and "Home." aren't about an app. */
const ordinary = once(() => new Set(all("home, desktop, pictures, download, preview, find my, tips, tv, books, clock, shortcuts, numbers, pages, keynote, stocks, news, weather, music, mail, messages, photos, maps, contacts, notes, calendar, reminders, calculator, camera, chess, word, teams, edge, access, stickies, dictionary, journal, games, store, app store, settings, files, paint, videos, video, phone, terminal, console, screenshot, linear, medium, wire, signal, things, bear, craft, arc, drafts, steam, zoom, meet, slides, sheets, docs, drive, translate, tori, marca, areena, disney, uber, google, guardian, apps, launchpad, freeform, image capture, magnifier, passwords, voice memos, podcasts")));

const App = z.object({ do: z.literal("app"), name: z.string().min(1).max(64) }).strict();
const Site = z.object({ do: z.literal("site"), host: z.string().regex(/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.){1,4}[a-z]{2,24}$/u).max(100) }).strict();
const Folder = z.object({ do: z.literal("folder"), name: z.enum(["downloads", "documents", "desktop", "pictures"]) }).strict();
export const Action = z.discriminatedUnion("do", [
	App, Site, Folder,
	z.object({ do: z.literal("key"), name: z.enum(["scrollDown", "scrollUp", "undo", "redo", "copy", "paste", "selectAll", "newTab", "closeTab", "reload", "zoomIn", "zoomOut", "resetZoom", "back", "forward"]) }).strict(),
]);
export type Action = z.infer<typeof Action>;
/** What can be done for words that were learned: nothing that changes something. */
const Kept = z.discriminatedUnion("do", [
	App, Site, Folder,
	z.object({ do: z.literal("key"), name: z.enum(["scrollDown", "scrollUp", "newTab", "reload", "zoomIn", "zoomOut", "back", "forward"]) }).strict(),
]);
/** Keys for a page in a browser. In Xcode, the ones for "reload" run the program. */
const ofPage = new Set(["back", "forward", "reload", "newTab", "closeTab"]);
const suits = (action: Action, browser: boolean) => action.do !== "key" || browser || !ofPage.has(action.name);

/** A wording that worked before. In `say`, * is the name and *~ a name with a Finnish case. */
export const Learned = z.discriminatedUnion("kind", [
	/** "whisk me to *" opens whatever is named there. It is only made once that has worked for two names. */
	z.object({ kind: z.literal("way"), say: z.string().min(3).max(80) }).strict(),
	/** "Klarna" is klarna.com. */
	z.object({ kind: z.literal("name"), say: z.string().min(2).max(60), action: Site }).strict(),
	/** The whole sentence. One that doesn't say the name can mean something else tomorrow, so it has to
	 * end the same way twice. After the first time the apps only keep it until they end. */
	z.object({ kind: z.literal("line"), say: z.string().min(3).max(80), action: Kept, times: z.number().int().min(1).max(2) }).strict(),
]);
export type Learned = z.infer<typeof Learned>;

const Asked = z.object({
	text: z.string().min(1).max(200),
	/** The apps that are there, by their full names. */
	apps: z.array(z.string().max(100)).max(2000).default([]),
	/** Saga just asked something back, so a name alone is the answer to that. */
	asked: z.boolean().default(false),
	/** What Saga did last. "Undo that" is about it, and only for some of it these are the right keys. */
	before: z.string().optional(),
	/** A browser is in front, and "go back" means its page. */
	browser: z.boolean().default(false),
	/** "mac" unless the app says otherwise. */
	os: z.string().max(20).default("mac"),
	/** Written by hand. Then an address is what it says, and otherwise a listener may have misheard it. */
	typed: z.boolean().default(false),
	learned: z.array(z.unknown()).max(1000).default([]),
});

/** `only`: counts when they say that it is a website. */
type Known = { action: Action; ordinary: boolean; only?: "website" };
type Names = Map<string, Known>;

function appNames(apps: string[], os: string): Names {
	const names: Names = new Map();
	const twice = new Set<string>();
	const add = (said: string, name: string, plainWord: boolean, over = false) => {
		const key = joined(said);
		if (!key) return;
		const old = names.get(key);
		if (old && old.action.do === "app" && old.action.name !== name && !over) twice.add(key);
		if (!old) names.set(key, { action: { do: "app", name }, ordinary: plainWord || ordinary().has(plain(said)) });
	};
	const list = [...new Set(apps)].filter(app => app.length <= 64 && joined(app));
	for (const app of list) add(app, app, false);
	// "Chrome" is Google Chrome, and "Photoshop" is Adobe Photoshop 2026, as long as there is only one.
	const short: Names = new Map(), shortTwice = new Set<string>();
	for (const app of list) {
		const less = app.replace(/^(?:google|microsoft|adobe|mozilla|apple) /iu, "").replace(/ (?:20\d\d|\d{1,2}(?:\.\d+)*)$/u, "").replace(/\.us$/u, "");
		const key = joined(less);
		if (less === app || !key || names.has(key)) continue;
		if (short.has(key)) shortTwice.add(key);
		short.set(key, { action: { do: "app", name: app }, ordinary: ordinary().has(plain(less)) });
	}
	// The Mac's own. Elsewhere a "Music" is somebody else's.
	if (os === "mac") for (const app of lines("Music, TV, Maps, Notes, Mail, Podcasts, Calendar, Photos, News, Books"))
		if (list.includes(app) && !names.has(joined("Apple " + app))) add("Apple " + app, app, false);
	if (list.includes("Visual Studio Code")) for (const said of ["vs code", "vscode"]) add(said, "Visual Studio Code", false);
	for (const [app, others] of translated) if (list.includes(app)) for (const said of others) add(said, app, true, true);
	for (const key of twice) names.delete(key);
	for (const [key, known] of short) if (!shortTwice.has(key) && !names.has(key)) names.set(key, known);
	return names;
}

const siteNames = once((): Names => new Map(places.flatMap(([host, names]) => [...names, host].map(name =>
	[joined(name), { action: { do: "site", host } as Action, ordinary: ordinary().has(plain(name)) }] as const))));
/** "The chess website" is chess.com, and "chess" alone isn't. */
const siteBrands = once((): Names => new Map(places.flatMap(([host]) => {
	const [name, ...end] = host.split(".");
	return end.length === 1 && name.length > 2 && !siteNames().has(name) ? [[name, { action: { do: "site", host }, ordinary: true, only: "website" }] as const] : [];
})));
const folderNames = once((): Names => new Map(folders.flatMap(([name, said]) => said.map(one =>
	[joined(one), { action: { do: "folder", name } as Action, ordinary: ordinary().has(name) || ordinary().has(plain(one)) }] as const))));

// Endings that are a website and hardly ever a file. "Logo.ai" and "read.me" are files.
const ending = "com|org|net|se|fi|dk|no|fr|es|de|it|nl|uk|eu|in|io|tv|co|edu|gov|us|ca|au";
/** The well-known ones have the ending they have: claude.ai, linear.app. */
const odd = places.map(([host]) => host).filter(host => !new RegExp(`\\.(?:${ending})$`, "u").test(host)).map(host => host.replaceAll(".", "\\.")).join("|");
const address = new RegExp(`(?<![\\p{L}\\p{N}.@/_-])(?:https?://)?(?:www\\.)?(${odd}|(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.){1,3}(?:${ending}))/?(?=\\s|[,!?;.]+(?:\\s|$)|$)`, "giu");
export const listed = (host: string) => places.some(([one]) => host === one || host.endsWith("." + one));

// What a listener does to an address. "Hey, open chess.com" comes back as "Hey, OpenChess.com.", and
// that is another website. "Linear dot app" stays as it was said.
const spoken = `${ending}|app|ai|dev|gg|so|me|xyz|shop|tech`;
const dotted = new RegExp(`((?:[\\p{L}\\p{M}\\p{N}-]+ ){1,4})(?:dot|punkt|piste|punktum|point|punto|डॉट) (${spoken}|कॉम)(?![\\p{L}\\p{M}\\p{N}])`, "giu");
const dots = /^(?:dot|punkt|piste|punktum|point|punto|डॉट)$/iu;
const glued = /^((?:(?:hey|hi|hello|ok|okay|k|saga|please|so|uh|um|can you|could you|would you)[,.]? +)*)(hey|okay|ok|k)?(open|launch|visit|goto|öppna|avaa|åbn|ouvre|abre)(?=[\p{L}\p{N}])(\S+)(.*)$/isu;
const anyAddress = new RegExp(`(?<![\\p{L}\\p{N}.@/_-])(?:https?://)?(?:www\\.)?((?:[a-z0-9-]+\\.){1,3}(?:${spoken}))(?=[\\s,!?;]|[.](?:\\s|$)|$)`, "giu");
const wellKnown = (host: string) => places.some(([one]) => one === host);
/** What somebody said, with the well-known names in it as they are written. Only for what a listener
 * heard, and only when they open it. An address nobody knows stays as it is, and the model decides:
 * "OpenSSH.com" isn't ssh.com. `asked` finds what they want to open, in English. */
export function heard(text: string, apps: string[] = [], os = "mac", asked = (_: string) => "") {
	if (text.length > 200) return text;
	const line = asSaid(text, apps, os);
	// "Type the words chess dot com" is written the way it was said.
	return line === text || wanted(line, asked(line)) || instantly({ text: line, apps, os, typed: true }) ? line : text;
}
function asSaid(text: string, apps: string[], os: string) {
	const line = text.replace(dotted, (whole, before: string, end: string) => {
		const said = before.trim().split(" "), last = end === "कॉम" ? "com" : end.toLowerCase();
		for (let size = said.length; size > 0; size--) {
			const host = said.slice(-size).map(word => dots.test(word) ? "." : word.toLowerCase()).join("") + "." + last;
			if (wellKnown(host) && !dots.test(said[said.length - size - 1] ?? "")) return [...said.slice(0, -size), host].join(" ");
		}
		return whole;
	});
	const found = glued.exec(line);
	if (!found) return line;
	const [, before, hey, verb, name, rest] = found, is = addressOf(name);
	if (is ? !wellKnown(is)
		: ![appNames(apps, os), siteNames(), folderNames()].some(names => names.has(joined(name)) || names.has(joined(name + (/^ \S+/u.exec(rest)?.[0] ?? "")))) || appNames(apps, os).has(joined(verb + name))) return line;
	return before + (hey ? hey[0].toUpperCase() + hey.slice(1).toLowerCase() + ", " + verb.toLowerCase() : before ? verb.toLowerCase() : verb) + " " + name + rest;
}

/** The address they want to open, as the listener wrote it. `asked` is what they want to open, in
 * English. The other languages are looked at here. In "Openklarna.com" the verb may be a part of it. */
export function wanted(text: string, asked = ""): { host: string; glued?: true } | undefined {
	const all = [...text.matchAll(anyAddress)], host = all[0]?.[1].toLowerCase();
	if (all.length !== 1 || !host) return;
	const [, , , , name = "", rest = ""] = glued.exec(text) ?? [], inside = addressOf(name);
	if (inside && over.test(rest)) return { host: inside, glued: true };
	const first = asked.toLowerCase().replace(/^(?:(?:the|a|my) )?(?:(?:web ?site|site|page|app) )?(?:www\.)?/u, "");
	if (first.startsWith(host) && over.test(first.slice(host.length))) return { host };
	const plainly = instantly({ text: text.replace(anyAddress, "example.com"), typed: true })?.action;
	return plainly?.do === "site" && plainly.host === "example.com" ? { host } : undefined;
}
const addressOf = (name: string) => /^(?:www\.)?((?:[a-z0-9-]+\.)+[a-z]{2,24})[.,!?;]*$/iu.exec(name)?.[1].toLowerCase();
/** What may follow it. "Chest.com in this document" is about something else. */
const over = /^(?:[.!?]*\s*$|[.!?;]\s|,?\s+(?:please|now|for me|thanks|thank you|and|then)(?![\p{L}\p{N}]))/iu;

/** The well-known websites that sound like an address nobody knows: chess.com for "chest.com". The
 * model is told, and it decides. "Chess.net" is another website and no slip. */
export function soundsLike(text: string, asked = "") {
	const said = wanted(text, asked)?.host;
	if (!said || listed(said)) return [];
	const [end, name, ...front] = said.split(".").reverse();
	return places.flatMap(([host]) => {
		// "Docs.googel.com" was Google Docs, and not Gmail.
		const [last, own, ...before] = host.split(".").reverse();
		if (last !== end || own.length < 4 || before.join() !== front.join()) return [];
		const far = distance(name, own);
		return far === 1 || far === 2 && Math.min(own.length, name.length) > 4 && bones(own) === bones(name) ? [{ host, far }] : [];
	}).sort((a, b) => a.far - b.far).slice(0, 3).map(({ host }) => host);
}
/** Without its vowels: "chase" is close to "chess", and "clana" isn't to "canva". */
const bones = (name: string) => name.replace(/[aeiouy]/gu, "").replace(/(.)\1+/gu, "$1");
function distance(one: string, other: string) {
	let row = Array.from({ length: other.length + 1 }, (_, i) => i);
	for (let i = 1; i <= one.length; i++) {
		const next = [i];
		for (let j = 1; j <= other.length; j++) next[j] = Math.min(row[j] + 1, next[j - 1] + 1, row[j - 1] + Number(one[i - 1] !== other[j - 1]));
		row = next;
	}
	return row[other.length];
}

type Heard = {
	/** The words around the name, with * where the name was. */
	rest: string[]; known: Known; cased: boolean; name: string;
};

/** Every way to find one name in what was said. Longer names go first: Google Maps before Google. */
function* namesIn(said: string[], sources: Names[], literal: string | undefined, place?: Known): Generator<Heard> {
	if (literal) {
		const at = said.indexOf("*");
		if (at >= 0 && said.indexOf("*", at + 1) < 0)
			yield { rest: said, known: place ?? { action: { do: "site", host: literal }, ordinary: false }, cased: false, name: literal };
		return;
	}
	for (let size = Math.min(5, said.length); size > 0; size--)
		for (let at = 0; at + size <= said.length; at++) {
			const name = said.slice(at, at + size).join("");
			const rest = [...said.slice(0, at), "*", ...said.slice(at + size)];
			for (const source of sources) {
				const known = source.get(name);
				if (known) yield { rest, known, cased: false, name: said.slice(at, at + size).join(" ") };
			}
			for (let cut = name.length - 1; cut >= 4 && cut >= name.length - 4; cut--) {
				if (!cases().has(name.slice(cut))) continue;
				for (const source of sources) {
					const known = source.get(name.slice(0, cut));
					if (known) yield { rest, known, cased: true, name: name.slice(0, cut) };
				}
			}
		}
}

/** "undo kar do" is also "undo ×", for all that is said with the verb "do". */
function* endings(line: string, t: Tongue) {
	yield line;
	for (const [sign, forms] of t.ends)
		for (const form of forms) if (line.endsWith(form)) yield line.slice(0, -form.length) + " " + sign;
}
const starts = (words: string[], at: number, phrase: string[]) => phrase.every((word, i) => words[at + i] === word);
/** Takes out the words that say nothing about what is wanted. */
function without(said: string[], phrases: string[][]) {
	const left: string[] = [];
	for (let at = 0; at < said.length;) {
		const found = said[at] === "*" ? undefined : phrases.find(phrase => starts(said, at, phrase));
		if (found) at += found.length;
		else left.push(said[at++]);
	}
	return left;
}

type Wants = "website" | "app" | "folder" | undefined;
/** The words around the name, down to what is to be done with it. */
function core(rest: string[], t: Tongue) {
	let wants: Wants;
	let changed = true;
	while (changed) {
		changed = false;
		const at = rest.indexOf("*");
		const after = t.after.find(phrase => starts(rest, at + 1, phrase));
		if (after) {
			const said = after.join(" ");
			wants ??= t.web.has(said) ? "website" : t.folder.has(said) ? "folder" : "app";
			rest = [...rest.slice(0, at + 1), ...rest.slice(at + 1 + after.length)];
			changed = true;
			continue;
		}
		const before = t.before.find(phrase => phrase.length <= at && starts(rest, at - phrase.length, phrase));
		if (before) {
			for (const [set, what] of [[t.web, "website"], [t.app, "app"], [t.folder, "folder"]] as const)
				if (before.some(word => set.has(word))) wants ??= what;
			// "Open up my notes": "up" is still a part of what is to be done.
			const kept = before[0] === "up" || before[0] === "upp" || before[0] === "op" ? [before[0]] : [];
			rest = [...rest.slice(0, at - before.length), ...kept, ...rest.slice(at)];
			changed = true;
		}
	}
	return { rest, wants };
}

/** "Gmail, can you bring that up": the name goes where "that" is. */
function* placed(said: string[], t: Tongue) {
	yield said;
	if (said[0] !== "*") return;
	for (let at = 1; at < said.length; at++)
		for (const size of [2, 1]) {
			if (at + size > said.length || !t.it.has(said.slice(at, at + size).join(" "))) continue;
			// "Let's go there" is "go to".
			const there = said[at] === "there" && said[at - 1] !== "to" ? ["to", "*"] : ["*"];
			const [first, last] = [said.slice(1, at), said.slice(at + size)];
			yield [...first, ...there, ...last];
			// "Tu peux me l'ouvrir."
			if (last.length) yield [...first, ...last, "*"];
		}
}

/** All ways to read the words around a name, with and without the ones that mostly say nothing. */
function* readings(all: string[], t: Tongue) {
	const seen = new Set<string>();
	const fewer = without(all, t.lead);
	for (const said of fewer.length < all.length ? [...placed(fewer, t), ...placed(all, t)] : placed(all, t))
		for (const first of [without(said, t.lead), said]) {
			const { rest, wants } = core(first, t);
			// An article can stand between two words that say nothing.
			for (const reading of [rest, without(rest, t.lead)]) {
				for (const line of endings(reading.join(" "), t)) {
					if (seen.has(line)) continue;
					seen.add(line);
					yield { line, wants };
				}
			}
		}
}

/** "Gmail, you open that for me once": a way to say it, and around it nothing but small words. */
function loosely(all: string[], t: Tongue) {
	const said = without(all, t.lead).filter(word => word !== "*");
	let line = ` ${said.join(" ")} `;
	for (const [sign, forms] of t.ends) for (const form of forms) line = line.replace(form + " ", ` ${sign} `);
	const left = line.trim().split(" ").filter(word => !t.loose.has(word));
	// Most sentences have a word that isn't small and isn't in any phrase.
	if (left.length > 3) return false;
	const heard = line.trim().split(" ");
	return t.anywhere.some(phrase => left.every(word => phrase.includes(word)) && phrase.every(word => heard.includes(word)));
}

/** The kind of thing they say it is, wherever they say it: "the website for *", "* in the app". */
function kindIn(said: string[], t: Tongue): Wants {
	for (const word of said) {
		const wants = t.app.has(word) ? "app" : t.folder.has(word) ? "folder" : t.web.has(word) ? "website" : undefined;
		if (wants) return wants;
	}
}

function fits(known: Known, wants: Wants) {
	const is = known.action.do;
	// Who asks for the app doesn't mean the website. The model knows what to say when it isn't there.
	return !wants ? !known.only : wants === "website" ? is === "site" : is === wants;
}

/** "Open YouTube, then open it again" is two things. */
const thens = once(() => new Set(all("then, afterwards, sen, sedan, därefter, sitten, derefter, bagefter, puis, ensuite, luego, después, phir, fir, फिर")));
/** "I can open YouTube" is no wish. */
const tells = once(() => longest(all("i can, i could, i can t, we can, jag kan, vi kan, jag kunde, jeg kan, vi kan, jeg kunne, minä voin, mä voin, main khol sakta, main khol sakti")));
function opens(heard: Heard, asked: boolean): boolean {
	const { known, cased } = heard;
	const name = heard.rest.indexOf("*");
	if (heard.rest.some((word, at) => at > name && at < heard.rest.length - 1 && thens().has(word)) || tells().some(phrase => starts(heard.rest, 0, phrase))) return false;
	for (const [tongue, t] of Object.entries(tongues())) {
		if (cased && tongue !== "fi") continue;
		let said = heard.rest, other = false;
		if (tongue === "en") said = said.map((word, at) => Object.hasOwn(ing, word) && ["mind", "about"].includes(said[at - 1]) ? ing[word] : word);
		// "Kaivapa" is only a friendlier "kaiva".
		if (tongue === "fi") said = said.map(word => word.length > 5 ? word.replace(/(?<=[aeiouy])p?pa$/u, "") : word);
		for (const { line, wants } of readings(said, t)) {
			if (!fits(known, wants)) { other = true; continue; }
			if (t.open.has(line)) return true;
			if (t.apps.has(line) && known.action.do === "app") return true;
			if (t.weak.has(line) && (!known.ordinary || wants) && !(line === "*" && asked)) return true;
		}
		if (!other && fits(known, kindIn(said, t)) && loosely(said, t)) return true;
	}
	return false;
}

const suited = (heard: Heard) => Object.values(tongues()).every(t => fits(heard.known, kindIn(heard.rest, t)));

/** "Can I undo that?" and "Is it possible to paste here?" are questions, and "I'll just close this tab" tells what
 * somebody does. For opening something they are wishes. */
const wonders = once(() => longest(all(`can i, could i, may i, am i, i can, i could, we can, can we, could we, should i, should we, do i, do we, must i, i ll, i will, we ll, i m going to, i am going to, i have to, i gotta, let me, lemme, is it possible, would it be possible, is it ok, is it okay, is it safe, is it fine, what about, what if, what happens,
	kan jag, får jag, skulle jag, jag kan, jag ska, kan vi, skulle vi, ska vi, ska jag, bör jag, måste jag, måste vi, låt mig, lad mig, kan man, får man, går det, skulle det gå, är det möjligt, är det ok, kan jeg, må jeg, kunne jeg, ku jeg, jeg kan, jeg skal, kan vi, kunne vi, ku vi, skal vi, skal jeg, bør jeg, ka jeg, ka vi, må man, er det muligt, var det muligt, er det ok, går det an, ville det være muligt,
	voinko, voisinko, voinks, voimmeko, voisimmeko, voidaanko, voitaisko, voitaisiinko, saanko, saanks, saisinko, saisinks, saisko, saiskohan, pitäisikö, pitäiskö, pitääkö, täytyykö, kannattaako, minä voin, mä voin, voiko, voiks, saako, onnistuuko, onnistuisko, onnistuisiko, onko mahdollista, puis je, pourrais je, je peux, je pourrais, je vais, est ce que je, est ce possible, est il possible, est ce que c est possible, est ce qu il serait possible, serait il possible, c est possible, ce serait possible, ça serait possible, on peut, on pourrait, peut on, pourrait on, dois je, est ce qu on, faut il,
	puedo, voy a, podemos, podríamos, debo, debería, me toca, nos toca, se puede, se podría, es posible, será posible, sería posible, kya main, kya mai, kya hum, kya ham, main, sakta hu, sakta hoon, sakti hu, sakti hoon, क्या मैं, क्या हम, मैं, सकता हूँ, सकती हूँ`)));
/** "Could you undo that?" asks Saga. A question that doesn't can be about anything. */
const you = once(() => longest(all(`you, could ya, can ya, would ya, will ya, du, ni, dig, voitko, voisitko, voitsä, voisitsä, voisiks, voisiksä, viitsitkö, viitsisitkö, viittitkö, viittisitkö, saatko, saisitko, laitatko, haluatko, sinä, sä, sie, tu, vous, toi,
	puedes, podrías, podés, puede, podría, podrás, pudieras, quieres, querés, te, usted, vos, cierras, cerrás, copias, copiás, pegas, pegás, deshaces, deshacés, rehaces, rehacés, seleccionas, seleccionás, recargas, recargás, actualizas, actualizás, vuelves, volvés, regresas, regresás, aap, tum, आप, तुम, तू`)));
/** "The first tab" is another one, although "first, close this tab" says nothing more than "close this tab". */
const order = once(() => new Set(all("first, next, right, först, først, ensin, abord, primero, pehle, पहले")));
/** Can stand in the middle, too: "sæt det lige ind". */
const soft = once(() => [...longest(all("just, lige, bare, bara, gärna, vaan, vain, juste, nomás, um, uh, eh, öh, øh, euh")), ...polite()]);
/** In Hindi it can come before the verb: "पेस्ट नहीं करना" and "नहीं पेस्ट करना". */
const hardly = once(() => new Set(all("nahi, nahin, nahee, mat, नहीं, मत")));
/** "Go back a minute" is about a film. */
const amounts = once(() => new Set(all(`minute, minutes, min, second, seconds, sec, secs, moment, bit, little, tad, while, minut, minuter, sekund, sekunder, stund, bit, lite, minutter, øjeblik, lidt, minuutti, minuutin, sekunti, sekunnin, hetki, hetken, vähän,
	secondes, seconde, peu, instant, minuto, minutos, segundo, segundos, momento, poco, rato, thoda, thodi, थोड़ा, थोड़ी, मिनट, सेकंड`)));
/** These change something, or leave a page with something in it. */
const careful = new Set(["undo", "redo", "copy", "paste", "selectAll", "closeTab", "reload", "back", "forward"]);
const within = (said: string[], phrase: string[]) => said.some((_, at) => starts(said, at, phrase));
function plainly(key: string, said: string[], text: string) {
	if (said.some(word => hardly().has(word)) && (key !== "undo" || said.some(word => /^(?:karna|karni|karne|करना|करनी|करने)$/u.test(word)))) return false;
	if (/^(?:back|forward)$/u.test(key) && said.some((word, at) => amounts().has(word) && !/^(?:snabbt|kvickt|fort)$/u.test(said[at + 1] ?? ""))) return false;
	return !wonders().some(phrase => within(said, phrase)) && (!/[?？]/u.test(text) || you().some(phrase => within(said, phrase)) || said.some(word => /.(?:tko|tkö|tsä)$/u.test(word)))
		&& !said.some((word, at) => order().has(word) && (at > 0 || /^(?:pehle|पहले)$/u.test(word)) && !(word === "right" && (["now", "away", "quick", "here", "there"].includes(said[at + 1]) || said[at - 1] === "all")));
}
function pressed(said: string[], text: string, browser: boolean): Action | undefined {
	const key = keyIn(said);
	if (!key || careful.has(key) && !plainly(key, said, text)) return;
	const action: Action = { do: "key", name: key as "undo" };
	return suits(action, browser) ? action : undefined;
}
/** Takes these words away only before and after what is said. */
function around(said: string[], phrases: string[][]) {
	let [from, to] = [0, said.length];
	for (;;) {
		const first = phrases.find(phrase => phrase.length < to - from && starts(said, from, phrase));
		if (first) { from += first.length; continue; }
		const last = phrases.find(phrase => phrase.length < to - from && starts(said, to - phrase.length, phrase));
		if (!last) return said.slice(from, to);
		to -= last.length;
	}
}
function keyIn(said: string[]): string | undefined {
	// "Down" and "back" alone are heard by mistake too easily.
	if (said.length === 1 && alone().has(said[0])) return;
	// "Oh wait, no, undo that."
	let sorry = 0;
	while (sorry < said.length - 1 && startles().has(said[sorry])) sorry++;
	// "No, deshaz eso" takes something back, and "no deshagas eso" is the opposite.
	const after = sorry && !(said[sorry - 1] === "no" && /^(?:des|re)ha(?:gas?|gan|cer|cerlo)$/u.test(said[sorry])) ? said.slice(sorry) : undefined;
	for (const t of Object.values(tongues())) {
		const first = (tried: string[][]) => {
			for (const words of tried) for (const line of endings(words.join(" "), t)) if (t.keys.has(line)) return t.keys.get(line);
		};
		// In the middle of a wish for more than scrolling, a small word can say which one is meant.
		const exact = (said: string[]) => first([said, around(said, t.calm), around(without(said, soft()), t.calm)]);
		const sure = exact(said);
		if (sure) return sure;
		if (after && exact(after) === "undo") return "undo";
		const key = first([without(said, t.calm)]);
		if (key && !careful.has(key)) return key;
		// Only these can be done a bit more.
		const less = without(said, t.some), much = without(without(said, t.calm), t.some);
		const moved = first([less, much, without(less, t.calm), without(much, t.calm)]);
		if (moved && /^(?:scroll|zoom)/u.test(moved)) return moved;
	}
}
const alone = once(() => new Set(all("down, up, ned, neråt, nedåt, uppåt, alas, ylös, baja, sube, abajo, arriba, remonte, descends, neeche, niche, upar, oopar, नीचे, ऊपर, scroll, scrolla, scrolle, forward, frem, back, copie, copia, colle, pega, zoome, acerca, aleja, regresa, retour, adelante, framåt, nedad, opad")));

function readable(text: string, wide = false) {
	if (/["“”«»\n\r\\]/u.test(text)) return;
	let literal: string | undefined, count = 0;
	const bare = text.replace(wide ? anyAddress : address, (_, host: string) => { literal = host.toLowerCase(); count++; return " * "; });
	if (!safe(bare) || literal && !safe(literal)) return;
	// "linkedin.com/me" and "you.tube" are places of their own, and not LinkedIn and YouTube.
	if (/[\p{L}\p{N}][./:][\p{L}\p{N}]/u.test(bare)) return;
	if (count > 1 || /[@*]/u.test(count ? bare.replace(" * ", " ") : bare) || !count && bare.includes("*")) return;
	const said = words(bare);
	if (!said.length || said.length > 16) return;
	return { said, literal };
}
const parsed = (list: unknown[]) => list.flatMap(one => {
	const entry = Learned.safeParse(one);
	return entry.success && (entry.data.kind !== "name" || mayMean(entry.data.say, entry.data.action.host)) ? [entry.data] : [];
});

/** What the request plainly wants, or nothing. Then the model decides. */
export function instantly(input: z.input<typeof Asked>): { action: Action; learned?: string } | undefined {
	const request = Asked.safeParse(input);
	if (!request.success) return;
	const { text, apps, asked, browser, os } = request.data;
	const read = readable(text), other = read ? undefined : readable(text, true);
	if (!read && !other?.literal) return;
	const { said, literal } = (read ?? other)!;
	const line = said.join(" ");
	if (!literal) {
		const key = pressed(said, text, browser);
		if (key) return about(key, request.data) ? { action: key } : undefined;
	}
	const learned = parsed(request.data.learned);
	const apart = appNames(apps, os);
	const taught: Names = new Map(learned.flatMap(one => one.kind === "name" ? [[joined(one.say), { action: one.action as Action, ordinary: true }] as const] : []));
	// "Open chest.com" was hardly about chest.com, so for a website the model decides. One it opened
	// before is there right away, by all of its names.
	const { typed } = request.data;
	const slip = literal && !typed && !listed(literal) ? learned.find(one => one.kind === "name" && one.say === literal) : undefined;
	// "Cloud.ai" only counts when it is known what it was.
	if (!read && !slip) return;
	const place: Known | undefined = slip?.kind === "name" ? { action: slip.action, ordinary: false } : undefined;
	const been = new Set(learned.flatMap(one => one.kind === "name" ? [one.action.host] : []));
	// An app that is there comes before the website of the same name.
	for (const heard of namesIn(said, [apart, folderNames(), siteNames(), taught, siteBrands()], literal, place)) {
		if (heard.known.action.do === "site" && !typed && !been.has(heard.known.action.host)) continue;
		if (heard.known.action.do === "app" && !apps.includes(heard.known.action.name)) continue;
		if (opens(heard, asked)) {
			// "No, not that" is about the name that led there, and about no other one.
			const by = learned.find(one => one.kind === "name" && one.say === (literal ?? plain(heard.name)) && same(one.action, heard.known.action))?.say;
			return { action: heard.known.action, ...(by ? { learned: by } : {}) };
		}
		const way = learned.find(one => one.kind === "way" && one.say === wayOf(heard));
		if (way && suited(heard)) return { action: heard.known.action, learned: way.say };
	}
	const known = learned.find(one => one.kind === "line" && one.times > 1 && [line, bareLine(said)].includes(one.say));
	if (known?.kind !== "line" || !suits(known.action, browser) || known.action.do === "app" && !apps.includes(known.action.name)) return;
	return { action: known.action, learned: known.say };
}

/** "Open Notes" and then "no, undo that" isn't about what they wrote in Notes. */
function about(action: Action, { before, ...request }: z.output<typeof Asked>): boolean {
	if (before === undefined || action.do !== "key" || action.name !== "undo" && action.name !== "redo") return true;
	const last = instantly({ ...request, text: before })?.action;
	return last?.do === "key" && ["undo", "redo", "paste"].includes(last.name);
}

/** A sentence without its politeness, in every language. */
function bareLine(said: string[]) {
	return without(said, polite()).join(" ");
}
// Only what is said around a wish. "Me" and "it" can be a part of the wish itself.
const polite = once(() => longest(all("please, pls, hey, hi, hello, ok, okay, saga, thanks, thank you, for me, can you, could you, would you, now, um, uh, so, snälla, tack, hej, kan du, åt mig, nu, kiitos, hei, voisitko, voitko, minulle, mulle, nyt, kan du lige, for mig, s il te plait, s il vous plait, stp, merci, tu peux, peux tu, por favor, porfa, gracias, hola, oye, puedes, me puedes, zara, jara, bhai, yaar, mere liye, kya aap, ज़रा, प्लीज़, कृपया, भाई, यार, मेरे लिए, क्या आप")));

const owned = once(() => new Set(all("the, my, our, min, mina, mitt, mun, minun, mine, mit, mon, ma, mes, le, la, l, les, el, los, las, mi, mis, mera, meri, mere, apna, apni, मेरा, मेरी, मेरे, अपना, अपनी")));
/** The words around a name, the way they are kept and looked for. */
function wayOf(heard: Heard) {
	const rest = bareLine(heard.rest).split(" ");
	const at = rest.indexOf("*");
	if (owned().has(rest[at - 1])) rest.splice(at - 1, 1);
	return rest.map(word => word === "*" && heard.cased ? "*~" : word).join(" ");
}

// Words of a wish for more than opening, and words that need what was said before. Whatever the model did
// about those is no rule for the next time.
const more = once(() => new Set(all(`and, then, after, before, also, while, until, if, but, or, not, don, dont, never, no, without, instead, except, close, quit, exit, hide,
	what, why, how, who, where, when, which, whose, is, are, was, were, did, does, do, has, should,
	search, find, play, watch, buy, order, book, read, listen, write, type, send, post, reply, message, messages, email, emails, call, make, create, add, delete, remove, pay, check, look, click, press, tell, ask, say, jobs, job, video, videos, song, songs, music, news, profile, account, settings, inbox, playlist, channel, friends, page, tab, window, first, last, second, other, same, another, new, latest, old, private, incognito,
	it, that, this, these, those, them, there, one,
	safari, chrome, chromium, firefox, edge, brave, opera, vivaldi, arc, duckduckgo, orion, zen, dia, comet, atlas, librewolf, waterfox, tor, helium, selaimessa,
	och, sen, sedan, men, eller, inte, aldrig, utan, stäng, vad, varför, hur, vem, var, när, vilken, är, sök, hitta, spela, titta, köp, beställ, läs, lyssna, skriv, skicka, ring, skapa, ta bort, klicka, tryck, jobb, låt, musik, nyheter, profil, konto, inställningar, det, den, där, här, ny, nya, privat,
	ja, sitten, mutta, tai, ei, älä, en, sulje, mitä, miksi, miten, kuka, missä, milloin, mikä, onko, etsi, hae, soita, katso, osta, tilaa, lue, kuuntele, kirjoita, lähetä, luo, poista, klikkaa, paina, uutiset, tili, asetukset, se, sen, tuo, uusi, yksityinen,
	og, derefter, eller, ikke, luk, hvad, hvorfor, hvordan, hvem, hvor, hvornår, søg, spil, køb, bestil, læs, lyt, slet, klik, tryk, nyheder, indstillinger, ny, nyt,
	et, puis, ensuite, mais, ou, pas, ne, jamais, sans, ferme, quoi, pourquoi, comment, qui, où, quand, quel, quelle, est, cherche, trouve, joue, achète, commande, lis, écoute, écris, envoie, appelle, crée, supprime, clique, appuie, vidéo, vidéos, musique, actualités, compte, réglages, ça, nouveau, nouvelle, privé,
	luego, después, pero, nunca, sin, cierra, qué, por qué, cómo, quién, dónde, cuándo, cuál, busca, encuentra, reproduce, compra, pide, lee, escucha, escribe, envía, manda, llama, crea, borra, elimina, pulsa, videos, música, noticias, cuenta, ajustes, eso, esto, nuevo, nueva, privado,
	aur, phir, fir, lekin, ya, mat, nahi, nahin, band, kyu, kyun, kaise, kaun, kahan, kab, kaunsa, dhundo, dhoondo, bajao, dekho, kharido, padho, suno, likho, bhejo, banao, hatao, dabao, gaana, gaane, khabar, ye, yeh, wo, woh, naya, nayi,
	और, फिर, लेकिन, या, मत, नहीं, बंद, क्यों, कैसे, कौन, कहाँ, कब, कौनसा, ढूंढो, खोजो, बजाओ, देखो, खरीदो, पढ़ो, लिखो, भेजो, बनाओ, हटाओ, दबाओ, गाना, गाने, खबर, ये, यह, वो, वह, नया, नई`)));
/** What comes after these is what it is about: "Notes for my results". Right before the name they only lead there. */
const abouts = once(() => new Set(all("for, about, with, from, by, of, regarding, för, om, med, från, av, for, fra, af, pour, avec, sur, chez, para, con, sobre, desde")));
/** "Scroll all the way down": the model scrolled once, and that isn't it. */
const far = once(() => new Set(all(`all, way, end, bottom, top, start, beginning, whole, entire, completely, fully, everything, hela, vägen, helt, slutet, botten, toppen, början, allra, ihan, kokonaan, loppuun, alkuun, asti, pohjalle, hele, vejen, bunden, enden, slutningen, starten, tout, toute, jusqu, jusque, complètement, fin, début, haut, bas,
	todo, toda, hasta, final, fondo, principio, inicio, completamente, poora, pura, bilkul, ant, aakhir, akhir, sabse, पूरा, बिल्कुल, अंत, आखिर, सबसे`)));
const mine = once(() => new Set(all("my, our, his, her, their, your, min, mitt, mina, vår, vårt, våra, hans, hennes, deras, mun, minun, meidän, hänen, mit, mine, vores, hendes, deres, mon, ma, mes, notre, nos, son, sa, ses, leur, mi, mis, nuestro, nuestra, su, sus, mera, meri, mere, hamara, apna, apni, uska, uski, मेरा, मेरी, मेरे, हमारा, अपना, अपनी, उसका, उसकी")));
const inside = once(() => new Set(all("in, on, inside, i, på, inde, inne, dans, sur, en")));
/** Says nothing by itself, in one of the languages. */
const small = (word: string) => word === "back" || Object.values(tongues()).some(t => t.loose.has(word) || t.open.has(`* ${word}`) || t.open.has(`${word} *`));
/** In Finnish and Hindi the verb comes after the name. */
const late = (word: string) => Object.entries(tongues()).every(([tongue, t]) => t.loose.has(word) ? ["fi", "hi"].includes(tongue) : true)
	&& ["fi", "hi"].some(tongue => tongues()[tongue].loose.has(word));
/** After a word nobody knows, these say that it brings something: "whisk me to", "trolla fram". "Cancer to Notes" doesn't. */
const brings = once(() => new Set(all("me, us, up, out, over, mig, oss, upp, fram, över, mulle, meille, minut, meidät, esiin, esille, auki, os, op, frem, moi, nous, nos, mujhe, hame, humein, मुझे, हमें")));
/** What the words around a name are. "HIV in Notes" and "Notes credit card" are about something of theirs, and
 * that is nobody's business later. "Whisk me to Notes" leads there. "Summon Notes" can be both, so another
 * name has to come after the same word before it counts, and until then it isn't written down. */
function kindOf(way: string[]): "theirs" | "either" | "leads" {
	const at = way.findIndex(word => word.startsWith("*"));
	const [before, after] = [way.slice(0, at), way.slice(at + 1)];
	const [said, then] = [before, after].map(words => words.filter(word => !small(word)));
	// "Anna's Notes".
	if (way.some(word => mine().has(word)) || before.length > 1 && before.at(-1) === "s" || said.length + then.length > 2 || said.length && (then.length || after.some(late) || inside().has(before.at(-1) ?? ""))) return "theirs";
	if (then.length) return after.some(late) ? "either" : "theirs";
	const linked = small(before.at(-1) ?? "");
	return !said.length || said.length === 1 && linked && before.some(word => brings().has(word)) ? "leads" : said.length > 1 && !linked ? "theirs" : "either";
}
const learnable = (rest: string[]) => rest.every((word, at) => word.startsWith("*") || !more().has(word) && !/^\p{N}+$/u.test(word)
	&& !(abouts().has(word) && at < rest.length - 1 && !rest[at + 1].startsWith("*")));

const Done = Asked.omit({ asked: true, browser: true }).extend({ action: Action });
/** The countries a shop has its own address in: amazon.se, amazon.co.uk. Not the endings that anybody buys for
 * a name, such as github.io. */
const abroad = /\.(?:(?:co|com)\.)?(?:ae|ar|at|au|be|bg|br|ca|ch|cl|cn|cz|de|dk|ee|eg|es|fi|fr|gr|hk|hr|hu|id|ie|il|in|it|jp|ke|kr|lt|lv|mx|my|ng|nl|no|nz|ph|pl|pt|ro|sa|se|sg|si|sk|th|tr|tw|ua|uk|us|vn|za)$/u;
/** Endings that anybody gets for a name in a minute. "PayPal" is no paypal.shop, unless they say the ending. */
const anybodys = /\.(?:shop|store|xyz|top|online|site|website|club|vip|icu|click|link|live|info|biz|buzz|fun|space|cfd|sbs|cyou|bond|zip|mov|tk|ml|ga|cf|gq)$/u;
/** GitHub is github.com. It is no git-hub.com and no github.shop, whatever the model opened. */
function belongs(host: string, usual: string) {
	if (host === usual) return true;
	// Google Docs isn't Gmail.
	if (wellKnown(host)) return false;
	return ownSite(host) === ownSite(usual) || ownName(host) === ownName(usual) && abroad.test(host);
}
/** Whether this name may stand for that website from now on. */
function mayMean(name: string, host: string) {
	if (host.split(".").some(looksLikeKey)) return false;
	// The hyphens and dots of an address make it another one.
	if (name.includes(".")) return !listed(name) || belongs(host, name);
	const usual = (siteNames().get(joined(name)) ?? siteBrands().get(joined(name)))?.action;
	return usual?.do === "site" ? belongs(host, usual.host) : !anybodys.test(host);
}

/** What to keep after the model did this one thing for the request and the app saw that it worked. An
 * entry with the same `kind` and `say` as an old one takes its place. `drop`: what isn't needed any more. */
type Lesson = { keep: Learned[]; drop: { kind: "line"; say: string }[] };
export function lesson(input: z.input<typeof Done>): Lesson {
	const nothing = { keep: [], drop: [] };
	const done = Done.safeParse(input);
	if (!done.success) return nothing;
	const { text, apps, os } = done.data;
	const read = readable(text) ?? readable(text, true), kept = Kept.safeParse(done.data.action);
	if (!read || !kept.success || risky(text) || !memorable(text) || instantly({ ...done.data, browser: true })) return nothing;
	const action = kept.data, { said, literal } = read;
	const line = bareLine(said), around = line.split(" ");
	const old = parsed(done.data.learned);
	// A key in an address is nobody's business later.
	if (action.do === "site" && action.host.split(".").some(looksLikeKey) || literal?.split(".").some(looksLikeKey)) return nothing;
	// Git-hub.com isn't what "open GitHub" is, and chess-login.com isn't "the chess website".
	const usual = action.do === "site" ? instantly({ text, apps, os, typed: true })?.action : undefined;
	if (action.do === "site" && usual?.do === "site" && listed(usual.host) && !belongs(action.host, usual.host)) return nothing;
	const whole = (times?: 1 | 2): Learned[] => {
		if (literal || around.length < 2 || around.length > 8 || line.length > 80 || !learnable(around)) return [];
		const again = old.some(one => one.kind === "line" && one.say === line && same(one.action, action));
		return [{ kind: "line", say: line, action, times: times ?? (again ? 2 : 1) }];
	};
	if (action.do === "key") return around.some(word => far().has(word)) ? nothing : { ...nothing, keep: whole() };
	const there = appNames(apps, os), sources = [there, siteNames(), folderNames()], brand = brandOf(action);
	for (const heard of namesIn(said, [...sources, brand], literal)) {
		// "Whisk me to GitHub" doesn't lead to a lookalike either.
		if (action.do === "site" && !literal && !mayMean(plain(heard.name), action.host)) return nothing;
		const strange = !!literal && !listed(literal);
		if (literal ? action.do !== "site" || !strange && action.host !== literal && !action.host.endsWith("." + literal)
			: !same(heard.known.action, action)) continue;
		// "Chest.com" was chess.com, and will be the next time. But alice.github.io isn't what github.io is.
		if (action.do === "site" && strange && action.host.endsWith("." + literal)) return nothing;
		// The hyphens and dots of an address make it another one.
		const name = literal ?? plain(heard.name);
		const taught: Learned[] = action.do === "site" && !old.some(one => one.kind === "name" && one.say === name && one.action.host === action.host)
			? [{ kind: "name", say: name, action }] : [];
		// "Open Klarna": only the name was new.
		if (opens({ ...heard, known: { ...heard.known, ordinary: false } }, false)) return { ...nothing, keep: taught };
		const say = wayOf(heard), rest = say.split(" ").filter(word => !word.startsWith("*"));
		if (!rest.length) return { ...nothing, keep: taught };
		const way = say.split(" "), kind = kindOf(way);
		// "In Orion" is a place to open it in, and "app" has to be one the next time, too.
		if (!learnable(way) || kind === "theirs" || !suited(heard) || rest.some(word => there.has(word))) return nothing;
		// The same words around another name, that worked before.
		const before = old.flatMap(one => one.kind === "line" && !same(one.action, action)
			&& [...namesIn(words(one.say), [...sources, brandOf(one.action)], undefined)].some(other => same(other.known.action, one.action) && wayOf(other) === say) ? [one] : []);
		// So many words, or so short ones, are hardly only a way to open something.
		const odd = rest.length > 4 || say.length > 80 || rest.every(word => word.length < 3);
		if (odd || !before.length) return { ...nothing, keep: [...taught, ...whole(odd || kind === "either" ? 1 : 2)] };
		return {
			keep: [...taught, { kind: "way", say }],
			drop: before.map(({ kind, say }) => ({ kind, say })),
		};
	}
	// The name isn't in it: "the pink bank".
	return around.some(word => mine().has(word)) ? nothing : { ...nothing, keep: whole() };
}
const same = (one: Action, other: Action) => one.do === other.do && called(one) === called(other);
const called = (action: Action) => action.do === "site" ? action.host : action.name;
/** "Klarna" for klarna.com, and "board leaf" for boardleaf.com. */
function brandOf(action: Action): Names {
	if (action.do !== "site") return new Map();
	const own = joined(ownName(action.host)), known = { action, ordinary: true };
	return new Map(own.length > 1 ? [[own, known], [joined(action.host.replaceAll(".", " dot ")), known]] : []);
}
/** "Klarna.com" of www.klarna.com, and "bbc.co.uk" of news.bbc.co.uk. */
function ownSite(host: string) {
	const parts = host.split(".");
	return parts.slice(parts.length > 2 && /^(?:co|com|org|net|ac|gov|edu)$/u.test(parts.at(-2) ?? "") ? -3 : -2).join(".");
}
/** "Klarna" of klarna.com, and "bbc" of bbc.co.uk. */
const ownName = (host: string) => ownSite(host).split(".")[0];

const refusals = once(() => all(`no, nope, no no, not that, not that one, wrong, wrong one, that s wrong, that s not it, that s not what i meant, that s not right, i didn t mean that, i didn t say that, undo, undo that, stop,
	nej, inte det, inte den, fel, det var fel, inte så, ångra, sluta, ei, ei se, ei tuota, väärä, väärin, ei noin, lopeta, ikke det, ikke den, forkert, det var forkert, fortryd, non, pas ça, pas celui là, c est pas ça, ce n est pas ça, mauvais, arrête, eso no, ese no, mal, no era eso, no es eso, incorrecto, para,
	nahi, nahin, galat, ye nahi, yeh nahi, wo nahi, woh nahi, ruko, नहीं, गलत, ये नहीं, यह नहीं, वो नहीं, रुको`));
/** Said right before "undo that". */
const startles = once(() => new Set(all(`no, nope, nah, oops, whoops, oh, ah, uh, ugh, hang, on, wait, hold, damn, shit, sorry, actually, nej, nä, nää, oj, hoppsan, vänta, fan, åh, äh, ei, eiku, eikun, hups, oho, hei, odota, tota, ej, næ, hov, ups, vent, øh, åh, non, oups, attends, mince, euh, zut,
	uy, ay, ups, espera, esperá, nahi, nahin, are, arey, arre, yaar, ruko, नहीं, अरे, यार, रुको, ओह`)));
/** The next thing somebody says when Saga learned something wrong. */
export function refused(text: string) {
	const line = plain(text);
	return refusals().some(phrase => line === phrase || line.startsWith(phrase + " "));
}

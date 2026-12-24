import { z } from "zod";
import { safe } from "./safety.js";

// Which apps are open on which screen. Names only, never what a window is called or shows.
const appName = z.string().trim().min(1).max(64).refine((s) => safe(s));
const list = z
	.object({
		screens: z.array(z.object({
			id: z.number().int().min(1).max(8),
			kind: z.enum(["built-in", "external"]),
			place: z.enum(["main", "above", "below", "left", "right"]),
			current: z.literal(true).optional(),
		}).strict()).min(1).max(8),
		windows: z.array(z.object({
			app: appName,
			screen: z.number().int().min(1).max(8),
			state: z.enum(["front", "visible", "covered"]),
		}).strict()).max(16),
	})
	.strict()
	.refine(({ screens, windows }) => {
		const ids = new Set(screens.map((s) => s.id));
		return ids.size === screens.length && windows.every((w) => ids.has(w.screen));
	});
export type Desk = z.infer<typeof list>;
// An app with an odd name is left out. Without a usable list Saga works as if there was none.
export const desk = z.preprocess((value) => {
	const windows = (value as { windows?: unknown } | null | undefined)?.windows;
	return Array.isArray(windows)
		? { ...(value as object), windows: windows.filter((w) => appName.safeParse(w?.app).success) } : value;
}, list.optional()).catch(undefined);

export const spots = [
	"left", "right", "top", "bottom",
	"topLeft", "topRight", "bottomLeft", "bottomRight",
	"leftThird", "middleThird", "rightThird", "leftTwoThirds", "rightTwoThirds",
	"full", "center",
] as const;
const spot = z.enum(spots);

// Models write these in a few natural ways.
const said: Record<string, (typeof spots)[number]> = {
	lefthalf: "left", righthalf: "right", tophalf: "top", bottomhalf: "bottom",
	upperleft: "topLeft", upperright: "topRight", lowerleft: "bottomLeft", lowerright: "bottomRight",
	centerthird: "middleThird", middle: "center", centre: "center", maximize: "full", fill: "full",
};
const plainSpot = (value: unknown) => {
	if (typeof value !== "string") return value;
	const key = value.toLowerCase().replace(/[^a-z]/gu, "");
	return spots.find((s) => s.toLowerCase() === key) ?? said[key] ?? value;
};
export const placements = z.array(z.object({
	app: z.string().trim().max(64).default(""),
	spot: z.preprocess(plainSpot, spot),
	screen: z.number().int().min(1).max(8).optional(),
}).strict()).min(1).max(8);
export type Placements = z.infer<typeof placements>;

// What the Mac measured afterwards. Some windows can't get as small as asked.
export const placed = z.array(z.object({
	// Without the screen shared, only what the request itself named comes back.
	app: appName.optional(),
	spot: spot.optional(),
	screen: z.number().int().min(1).max(8).optional(),
	state: z.enum(["placed", "larger", "stayed"]),
}).strict()).min(1).max(40);

const key = (name: string) => name.normalize("NFKC").toLowerCase().replace(/ /gu, "");
export const sameApp = (a: string | undefined, b: string) => !!a && key(a) === key(b);
export const onDesk = (d: Desk | undefined, app: string) =>
	!!d?.windows.some((w) => key(w.app) === key(app));

/** The screen of an app's window, as far as the list says. The second time an app is named means its next one. */
export const screenOf = (d: Desk | undefined, app: string, nth = 0) =>
	d?.windows.filter((w) => app ? key(w.app) === key(app) : w.state === "front")[nth]?.screen;

// Words about windows and places, in the languages Saga speaks. Without one of them a request is
// probably about something else, so the model is asked once whether it really means the windows.
const aboutWindows = /\b(?:windows?|tile|tiling|arrange|side|next to|beside|left|right|top|bottom|half|halves|quarters?|thirds?|corners?|screens?|monitors?|displays?|desktop|layout|split|snap|swap|move|maximi[sz]e|full|cent(?:er|re)|middle|bigger|smaller|larger|wider)\b|fönst|vänster|höger|halv|skärm|bildskärm|flytta|bredvid|sida vid sida|mitten|hörn|ikkun|vasem|oike|puoli|näyt|siirr|vierek|keske|nurk|vindue|venstre|højre|skærm|flyt|ved siden|midten|hjørne|fenêtre|gauche|droite|moitié|écran|déplace|côte|côté|milieu|dans le coin|ventana|izquierda|derecha|mitad|pantalla|mueve|mover|lado|centro|esquina|विंडो|विन्डो|खिड़की|बाएँ|बाएं|बायीं|बाईं|बाएं|दाएँ|दाएं|दायीं|दाईं|ओर|तरफ|आधे|आधी|स्क्रीन|बगल|बीच|कोने/iu;
// "This window" is one, also when it is to be tiled. All of them takes a word that says so.
const oneWindow = /\b(?:this|that|the (?:front|current|active)|current|my (?:current|front)) (?:one\b|window\b(?!s))|\b(?:det här|den här|detta|aktuella) fönstret|\b(?:tämä|tämän|nykyinen) ikkuna|\b(?:dette|det her|det aktuelle) vindue\b|\b(?:cette|la) fenêtre\b|\b(?:esta|la) ventana\b|(?:यह|इस|ये) (?:विंडो|विन्डो|खिड़की)/iu;
const allWindows = /\b(?:windows|everything|all)\b|fönstren|ikkunat|vinduer|fenêtres|ventanas|सभी|सब|सारी|सारे/iu;
const everyWindow = /\b(?:windows|everything|tile|tiling|side by side|layout|desktop|(?:clean up|clear up|tidy|sort|arrange|organi[sz]e)\b.{0,24}\bscreens?)\b|fönstren|(?:alla|mina|öppna) .{0,16}fönster|sida vid sida|ikkunat|vinduer|(?:toutes|tous|mes|les) .{0,16}fenêtres|côte à côte|ventanas|lado a lado|(?:सभी|सब|सारी|सारे|मेरी|दोनों).{0,16}(?:विंडो|विन्डो|खिड़क)/iu;
// "Center this window but don't resize it" says what to do. "How do I center a window" asks.
const placing = /(?:^|[,.;!]\s*|\b(?:and|then|please|you|just|now)\s+)(?:tile|cent(?:er|re)|arrange|split|snap|fit|place|put|move|lay|line|resize|fill|swap|make)\b/iu;
const asking = /\b(?:how|why|what|where|explain)\b/iu;
const butNot = /\b(?:but|without|don['’]?t|do not|never)\b/iu;
export const placesWindows = (text: string) => {
	const wish = text.split(butNot)[0];
	return placing.test(wish) && !asking.test(text) && aboutWindows.test(wish);
};
// Moving everything takes a word for moving as well: "read my screen" has none.
const moving = /\b(?:til(?:e|ing)|arrange|organi[sz]e|tidy|clean up|clear up|sort|side by side|next to|lay|line|spread|fit|grid|put|place|move|split|snap|show)\b|lägg|ordna|ställ|placera|flytta|fördela|bredvid|städa|järjest|aset|laita|siirr|vierek|læg|ordn|anbring|flyt|ved siden|range|dispose|organise|place|mets|mettre|aligne|côte|organiza|ordena|coloca|pon\b|acomoda|mueve|distribuye|al lado|लगा|रख|सजा|व्यवस्थित|जमा|बगल/iu;
// More is asked for than moving windows, so that isn't the end of it.
const goesOn = /\b(?:then|after that|afterwards|and (?:type|write|open|search|find|play|click|press|send|start|turn|read|tell|show|summari[sz]e|reply|answer))\b|\bsedan\b|därefter|\boch (?:skriv|öppna|sök)|\bsitten\b|\bja (?:kirjoita|avaa)|derefter|\bog (?:skriv|åbn)|\bpuis\b|ensuite|\bet (?:écris|ouvre)|\bluego\b|después|\by (?:escribe|abre)|फिर|उसके बाद|और .*(?:लिख|खोल)/iu;
export const wantsMore = (text: string) => goesOn.test(text);
export const meansWindows = (text: string, all: boolean) =>
	all
		? everyWindow.test(text) && moving.test(text) && (!oneWindow.test(text) || allWindows.test(text))
		: aboutWindows.test(text);

const escaped = (name: string) => name.replace(/[.*+?^${}()|[\]\\]/gu, "\\$&");
/** The open apps that a request names as the place to do it: "in Notes", "i Notes", "Notes में". */
export const placesNamed = (d: Desk | undefined, text: string) => [...new Set(d?.windows.map((w) => w.app) ?? [])]
	.filter((app) => new RegExp(
		`(?:^|[^\\p{L}\\p{N}])(?:in|into|inside|within|on|onto|to|open|from|focus|activate|use|using|show|launch|start|öppna|använd|avaa|åbn|brug|ouvre|utilise|abre|usa|i|på|till|til|fra|från|dans|sur|à|en|a|de)\\s+(?:the\\s+|my\\s+)?["“']?${escaped(app)}(?![\\p{L}\\p{N}])|(?:^|[^\\p{L}\\p{N}])${escaped(app)}["”']?\\s+(?:में|पर|app\\b|window\\b)`,
		"iu").test(text));

export const arrangeRules =
	'To place windows use {"op":"arrange","windows":[{"app":"Safari","spot":"left"},{"app":"Notes","spot":"right","screen":2}],"finish":true}. Give all of them in one step. Spots are left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight, leftThird, middleThird, rightThird, leftTwoThirds, rightTwoThirds, full and center. An empty app is the current window. The same app twice means its next window. Leave screen out to stay on the same screen. To tile everything that is open use {"op":"arrange","target":"all","finish":true}. Leave finish out when the request asks for more. Afterwards placed says how it went. If one "stayed" where it was, say so with stop. "larger" means the app doesn’t get that small, so it can lie over another one. To go on in one of the windows, focus its app first.';

export const deskRules =
	'desk lists the screens and the open windows, front to back, by app name only. A first image shows just the front window. When the request is about something that is not in it, such as another app, another screen or everything that is open, use {"op":"observe","target":"screens"} to see all screens at once before you answer or say that you can’t see it. That image is only for looking: to work in one of those windows, focus its app first.';

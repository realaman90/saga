// Saga's words in every language. The English text in the code is the key.
//
//   node Scripts/words.mjs collect   compile, and list every text the code uses in en.lproj
//   node Scripts/words.mjs check     compile, and say what a language is missing. Changes nothing
//
// To add a language: copy en.lproj, translate the right side, and add its code to LANGUAGES.
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(fileURLToPath(import.meta.url), "../..");
export const LANGUAGES = ["da", "es", "fi", "fr", "hi", "sv"];
export const TABLES = ["Localizable", "InfoPlist"];
export const file = (language, table = "Localizable") => join(root, "Resources", `${language}.lproj`, `${table}.strings`);

const plain = (text) => text.replace(/\\(n|t|"|\\)/g, (_, c) => ({ n: "\n", t: "\t" })[c] ?? c);
const quoted = (text) => `"${text.replace(/[\\"]/g, "\\$&").replaceAll("\n", "\\n").replaceAll("\t", "\\t")}"`;

/** Every line of a .strings file, as key → { text, note }. Anything it doesn't know is an error. */
export function read(path) {
	const found = new Map();
	const line = /\s*(?:\/\*((?:(?!\*\/)[^])*)\*\/)?\s*"((?:[^"\\]|\\[nt"\\])*)"\s*=\s*"((?:[^"\\]|\\[nt"\\])*)"\s*;/y;
	const source = readFileSync(path, "utf8");
	while (source.slice(line.lastIndex).trim()) {
		const at = line.lastIndex, match = line.exec(source);
		if (!match) throw new Error(`${path}: can’t read after “${source.slice(at, at + 80).trim()}”`);
		const key = plain(match[2]);
		if (found.has(key)) throw new Error(`${path}: twice: ${key}`);
		found.set(key, { text: plain(match[3]), note: match[1]?.trim() });
	}
	return found;
}

export function write(path, words) {
	const lines = [...words].sort(([a], [b]) => (a.toLowerCase() < b.toLowerCase() ? -1 : a.toLowerCase() > b.toLowerCase() ? 1 : a < b ? -1 : 1));
	writeFileSync(path, lines.map(([key, { text, note }]) => `${note ? `/* ${note} */\n` : ""}${quoted(key)} = ${quoted(text)};\n`).join(""));
}

/** The places for names and numbers. A translation may swap them, as %2$@ and %1$@, but then every one of
 * them needs its number: Apple doesn't say what a mix of both does. */
export function places(text) {
	const found = [...text.matchAll(/%(?:(\d+)\$)?(l{0,2}[diu]|@|\.?\d*l?f|%|[a-z])/gi)].filter(([, , kind]) => kind !== "%");
	// A length or a width, as in %02d and %*s, isn't something Saga writes, so it can only be a slip.
	const strange = text.replace(/%(?:\d+\$)?(?:l{0,2}[diu]|@|\.?\d*l?f|%)/gi, "").match(/%[\w*.]*/);
	if (strange) return `strange: ${strange[0]}`;
	const numbered = found.filter(([, at]) => at).length;
	if (numbered && numbered < found.length) return "numbered and not numbered";
	return found.map(([, at, kind], index) => `${at ?? index + 1}:${kind}`).sort().join(" ");
}

/** What is wrong with a language, one line each. */
export function problems(language, table = "Localizable") {
	const english = read(file("en", table));
	if (!existsSync(file(language, table))) return [`${language}: no ${table}.strings`];
	const words = read(file(language, table)), wrong = [];
	for (const [key, { text }] of english) {
		const said = words.get(key)?.text;
		if (said === undefined) wrong.push(`${language}: missing: ${key}`);
		else if (!said.trim() !== !text.trim()) wrong.push(`${language}: empty: ${key}`);
		else if (places(said) !== places(text)) wrong.push(`${language}: other places for names or numbers: ${key} → ${said}`);
	}
	for (const key of words.keys()) if (!english.has(key)) wrong.push(`${language}: not used any more: ${key}`);
	return wrong;
}

/** Every text in the code, found by Apple's compiler. */
function used() {
	const out = mkdtempSync(join(tmpdir(), "saga-words-"));
	try {
		const sources = readdirSync(join(root, "Sources/Saga")).filter((name) => name.endsWith(".swift")).map((name) => join(root, "Sources/Saga", name));
		const arch = process.arch === "arm64" ? "arm64" : "x86_64";
		execFileSync("xcrun", ["swiftc", "-c", "-swift-version", "5", "-enable-bare-slash-regex", "-parse-as-library", "-target", `${arch}-apple-macos14.0`,
			"-module-cache-path", join(root, ".build/cache"), "-emit-localized-strings", "-emit-localized-strings-path", out, ...sources], { cwd: out, stdio: ["ignore", "ignore", "inherit"] });
		const keys = new Set();
		for (const name of readdirSync(out).filter((name) => name.endsWith(".stringsdata"))) {
			for (const { key } of JSON.parse(readFileSync(join(out, name), "utf8")).tables?.Localizable ?? []) keys.add(key);
		}
		// Nothing to translate in an empty text, or in one that is only a name or a number.
		return new Set([...keys].filter((key) => /[\p{L}“]/u.test(key.replace(/%(\d+\$)?(l{0,2}[diu]|@)/g, ""))));
	} finally {
		rmSync(out, { recursive: true });
	}
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
	const keys = used(), english = existsSync(file("en")) ? read(file("en")) : new Map();
	const wrong = [];
	if (process.argv[2] === "collect") {
		write(file("en"), new Map([...keys].map((key) => [key, { text: key, note: english.get(key)?.note }])));
		console.log(`${keys.size} texts.`);
	} else {
		for (const key of keys) if (!english.has(key)) wrong.push(`en: not listed. Run collect: ${key}`);
		for (const key of english.keys()) if (!keys.has(key)) wrong.push(`en: not used any more. Run collect: ${key}`);
	}
	for (const table of TABLES) for (const language of LANGUAGES) wrong.push(...problems(language, table));
	if (wrong.length) console.log(wrong.join("\n"));
	else console.log("Every text is there in every language.");
	if (process.argv[2] !== "collect" && wrong.length) process.exit(1);
}

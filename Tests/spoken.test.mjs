import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { build } from "esbuild";

const built = await build({
	stdin: { contents: 'export * from "./memory.ts"; export * from "./spoken.ts";', resolveDir: new URL("../Engine", import.meta.url).pathname },
	bundle: true, format: "esm", write: false,
});
const { quotedPreference, remembers, saysYes, writing } = await import(`data:text/javascript;base64,${Buffer.from(built.outputFiles[0].text).toString("base64")}`);

const app = readFileSync(new URL("../Sources/Saga/Spoken.swift", import.meta.url), "utf8");
const engine = readFileSync(new URL("../Engine/spoken.ts", import.meta.url), "utf8");
const words = (text) => [...text.matchAll(/"([^"\n]+)"/g)].map(([, word]) => word);
const between = (text, from, to) => text.slice(text.indexOf(from), text.indexOf(to, text.indexOf(from)));

test("the app and the engine know the same words", () => {
	const yes = words(between(app, "private static let yes", "private static let no")).filter((word) => !/^(?:da|es|fi|fr|hi|sv)$/.test(word));
	assert.deepEqual(words(between(engine, "const yes", "];")), yes);
	const tongues = words(between(app, "private static let tongues", "private static let politely")).filter((word) => !/^(?:da|es|fi|fr|hi|sv)$/.test(word));
	assert.deepEqual(words(between(engine, "const tongues", "].map(")), tongues);
});

test("a yes in any language Saga speaks opens the site it offered", () => {
	for (const said of ["Ja", "ja tack!", "Joo.", "Oui, vas-y !", "D'accord", "¡Sí!", "हाँ", "हाँ, कर दो", "theek hai"]) assert.ok(saysYes(said), said);
	for (const said of ["Ja, men en annan", "Nej", "No", "", "?", "Oui mais non", "नहीं", "है", "हूँ", "ही"]) assert.ok(!saysYes(said), said);
});

test("something to remember is heard in every language", () => {
	for (const [said, topic] of [
		["Kom ihåg att jag använder Paper för skisser", "skisser"],
		["Husk, at jeg bruger Paper til skitser", "skitser"],
		["Retiens que j’utilise Paper pour les croquis", "croquis"],
		["याद रखो कि मैं स्केच के लिए Paper इस्तेमाल करूँ", "स्केच"],
		["Recuerda que uso Paper para los bocetos", "bocetos"],
		["Muista, että käytän luonnoksiin ohjelmaa Paper", "luonnoksiin"],
	]) {
		assert.ok(remembers(said) && writing(said), said);
		assert.ok(quotedPreference(said, topic, "Paper"), said);
	}
	for (const said of [
		"Kom ihåg vad jag sa", "Muista mitä sanoin", "Husk hvad jeg sagde", "Retiens ce que j’ai dit", "Recuerda dónde está",
		"Kom ihåg att jag inte använder Paper", "Recuerda que no uso Paper", "Retiens que mon adresse est ici", "Huske det", "Öppna Paper",
	]) assert.ok(!writing(said), said);
});

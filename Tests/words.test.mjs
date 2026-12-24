import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import test from "node:test";
import { file, LANGUAGES, places, problems, read, TABLES } from "../Scripts/words.mjs";

test("every language has every text, with room for the same names and numbers", () => {
	for (const table of TABLES) for (const language of LANGUAGES) assert.deepEqual(problems(language, table), []);
});

test("the languages in the folder are the languages in the list", () => {
	const folders = readdirSync(new URL("../Resources", import.meta.url)).filter((name) => name.endsWith(".lproj"));
	assert.deepEqual(folders.sort(), ["en", ...LANGUAGES].sort().map((language) => `${language}.lproj`));
	const menu = readFileSync(new URL("../Sources/Saga/Translated.swift", import.meta.url), "utf8").match(/static let all = (\[.*\])/)[1];
	assert.deepEqual(JSON.parse(menu), ["en", ...LANGUAGES].sort());
});

test("names and numbers may change places, but not kind or count", () => {
	assert.equal(places("%2$@ in %1$lld"), places("%lld and %@"));
	assert.notEqual(places("%lld and %@"), places("%@ and %lld"));
	assert.notEqual(places("%@"), places("%@ %@"));
	assert.equal(places("100%% sure"), "");
	assert.notEqual(places("%2$@ and %lld"), places("%lld and %@"));
	assert.notEqual(places("%lld, %@, %s"), places("%lld, %@"));
	assert.notEqual(places("%@ %02d"), places("%@"));
	assert.notEqual(places("%@ %*s"), places("%@"));
});

test("each language is written with its own letters and marks", () => {
	for (const language of LANGUAGES) {
		const words = [...read(file(language))].filter(([key]) => /\p{L}{3}.* .*\p{L}{3}/u.test(key));
		const untouched = words.filter(([key, { text }]) => key === text).map(([key]) => key);
		assert.ok(untouched.length < words.length / 40, `${language}: still English: ${untouched.slice(0, 20).join(" | ")}`);
		for (const [key, { text }] of words) {
			assert.ok(!text.includes("—"), `${language}: long dash: ${text}`);
			if (language === "hi") assert.ok(/[\u0900-\u097f]/.test(text) || key === text, text);
			if (language === "fr") assert.ok(!/[^\s\u00a0\u202f?!][?!;»]|«[^\u00a0\u202f]/.test(text.replace(/https?:\S+/g, "")), `fr: space before the mark: ${text}`);
		}
	}
});

test("macOS asks for permissions with the same reasons as in Info.plist", () => {
	const plist = readFileSync(new URL("../Resources/Info.plist", import.meta.url), "utf8");
	const asked = [...plist.matchAll(/<key>(NS\w+UsageDescription)<\/key>\s*<string>([^<]*)<\/string>/g)].map(([, key, text]) => [key, text.replaceAll("&amp;", "&")]);
	assert.deepEqual([...read(file("en", "InfoPlist"))].map(([key, { text }]) => [key, text]).sort(), asked.sort());
});

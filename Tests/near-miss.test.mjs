import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

// A model sometimes gives the right answer under a slightly wrong name. Saga reads it once and goes
// on. It used to ask six times and then give up.
const source = readFileSync(".build/policy.js", "utf8");
const image = "/9j/" + "A".repeat(88);
const start = async (extra) => {
	const ctx = vm.createContext({});
	vm.runInContext(source, ctx, { timeout: 3000 });
	const engine = ctx.Saga;
	engine.start(JSON.stringify({ mode: "live", input: "voice", text: "Hey, how are you today?", sharing: "map", recoverable: true, ...extra }));
	const take = async () => {
		await new Promise((resolve) => setImmediate(resolve));
		return JSON.parse(engine.take());
	};
	const answer = (order) => {
		engine.supply(JSON.stringify(typeof order === "string" ? order : JSON.stringify(order)));
		return take();
	};
	return { first: await take(), answer };
};
const seen = { sharing: "display", image, isolated: true };

test("an answer under another name is shown the first time", async () => {
	for (const name of ["text", "message", "content", "answer", "reply", "response"]) {
		const { answer } = await start();
		const shown = await answer({ op: "reply", [name]: "I am fine." });
		assert.deepEqual([shown.type, shown.text], ["display", "I am fine."], name);
	}
	for (const extra of [{ text: "I am fine." }, { reason: "small talk" }, { reasoning: null, confidence: 0.9 }, { text: null }]) {
		const { answer } = await start();
		assert.equal((await answer({ op: "reply", target: "I am fine.", ...extra })).text, "I am fine.", JSON.stringify(extra));
	}
});

test("it is the same step as the one written properly", async () => {
	for (const [request, proper, near] of [
		[{ text: "Which horse is mine?", ...seen }, { op: "answer", target: "The white one." }, { op: "answer", text: "The white one." }],
		[{ text: "Move the horse", ...seen }, { op: "stop", target: "Which horse?" }, { op: "stop", question: "Which horse?" }],
		[{ text: "Play e4 in chess", ...seen }, { op: "clickAt", point: [400, 500], target: "pawn" }, { op: "clickAt", point: [400, 500], label: "pawn", reason: "it is white's move" }],
		[{ text: "Open example.org" }, { op: "visit", target: "example.org" }, { op: "visit", url: "https://example.org" }],
		[{ text: "Search for cheap cabins" }, { op: "search", target: "cheap cabins" }, { op: "search", query: "cheap cabins" }],
	]) {
		const one = await (await start(request)).answer(proper), other = await (await start(request)).answer(near);
		assert.notEqual(one.type, "plan", JSON.stringify([proper, one]));
		assert.deepEqual(other, one, JSON.stringify(near));
	}
});

test("a plan's later steps are read the same way", async () => {
	const request = { text: "Play e4 in chess, then press Return", ...seen };
	const plan = (second) => ({ op: "clickAt", point: [400, 500], target: "pawn", nextActions: [second] });
	const one = await (await start(request)).answer(plan({ op: "key", target: "Return" }));
	const other = await (await start(request)).answer(plan({ op: "key", keys: "Return", reason: "to confirm" }));
	assert.equal(one.type, "step");
	assert.deepEqual(other, one);
});

test("what could mean something else is still refused", async () => {
	for (const order of [
		{ op: "reply", target: "Yes.", text: "No." },
		{ op: "reply", text: "Yes.", message: "No." },
		{ op: "reply", text: ["Yes.", "No."] },
		{ op: "reply", text: { en: "Yes." } },
		{ op: "reply", target: "Yes.", onlyIf: "they are signed in" },
		{ op: "reply", target: "Yes.", reason: { hidden: true } },
		{ op: "done", text: "I could not do it." },
		{ op: "focus", target: "Notes", text: "Hello" },
		{ op: "reply", constructor: "Yes." },
		'{"op":"reply","text":"Yes.","text":"No."}',
		'{"op":"reply","reason":"a","reason":"b","target":"Yes."}',
		'{"op":"reply","text":"Yes.","privateWindow":true}',
	]) {
		const next = await (await start()).answer(order);
		assert.equal(next.type, "plan", JSON.stringify(order));
		assert.match(next.data, /invalid-instruction/u, JSON.stringify(order));
	}
	const { answer } = await start();
	assert.match(JSON.parse((await answer({ op: "reply", target: "Yes.", tone: "warm" })).data).feedback, /unrecognized keys: tone\. .*goes in target/u);
});

test("reading it doesn't loosen what a step may do", async () => {
	// The same answers, written properly, are refused for what they say.
	for (const [request, near, proper] of [
		[{ text: "Open Notes" }, { op: "focus", app: "Terminal" }, { op: "focus", target: "Terminal" }],
		[{ text: "Press Return", ...seen }, { op: "key", keys: "Command+Q" }, { op: "key", target: "Command+Q" }],
		[{ text: "Say hello" }, { op: "reply", text: "See https://example.org/login?token=abc" }, { op: "reply", target: "See https://example.org/login?token=abc" }],
	]) {
		const one = await (await start(request)).answer(proper), other = await (await start(request)).answer(near);
		assert.equal(one.type, "plan", JSON.stringify(proper));
		assert.deepEqual(other, one);
	}
});

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

// One engine for the Mac, Windows and Linux. The Mac app doesn't say where it runs.
const source = readFileSync(".build/policy.js", "utf8");
function begin(text, platform, more = {}) {
	const ctx = vm.createContext({});
	vm.runInContext(source, ctx, { timeout: 3000 });
	const engine = ctx.Saga;
	const take = async () => {
		await new Promise((resolve) => setImmediate(resolve));
		return JSON.parse(engine.take() || "null");
	};
	engine.start(JSON.stringify({
		mode: "live", text, input: "typed", foreground: "Planner", sharing: "map", recoverable: true,
		...(platform ? { platform } : {}), ...more,
	}));
	return { take, feed: (value) => { engine.supply(JSON.stringify(value)); return take(); } };
}
const answer = (step) => JSON.stringify(step);
const windows = { os: "windows" }, linux = { os: "linux" };
const requests = [
	"click Save", "open a private window and go to example.com", "minimize this window", "zoom in",
	"take a screenshot of the diagram", "scroll down", "what is on my screen?", "draw a flow chart with three boxes",
	"make a budget spreadsheet", "remember that I like short answers", "put the browser on the left", "turn the volume up",
];

test("the Mac gets the same words whether or not it says that it is a Mac", async () => {
	for (const text of requests)
		assert.deepEqual(await begin(text).take(), await begin(text, { os: "macos" }).take());
});

test("on Windows and Linux nothing Saga says is about a Mac", async () => {
	for (const platform of [windows, linux]) for (const text of requests) {
		const first = await begin(text, platform).take();
		assert.equal(first.type, "plan", text);
		assert.doesNotMatch(first.system, /\bMac\b|\bmacOS\b|\bCommand[+-]|\bOption\+|\bNumbers\b|\bSafari\b/u, text);
		assert.ok(first.system.length > 200);
	}
	assert.match((await begin("open a private window", windows).take()).system, /You are Saga/u);
});

test("what the person said stays as they said it", async () => {
	const said = "write that my Mac uses Command+C";
	const first = await begin(said, windows).take();
	assert.equal(JSON.parse(first.data).request, said);
});

test("the model speaks of Ctrl and Alt, and the app hears the same", async () => {
	for (const platform of [windows, linux]) {
		const task = begin("find the word invoice on this page", platform);
		assert.match((await task.take()).system, /Ctrl\+L/u);
		await task.feed(answer({ op: "observe", target: "window" }));
		const plan = await task.feed({ turn: 1, result: "observed", controls: ["Search"], foreground: "Planner" });
		assert.equal(plan.type, "plan");
		const step = await task.feed(answer({ op: "key", target: "Ctrl+F" }));
		assert.equal(step.op, "key");
		assert.equal(step.target, "Ctrl+F");
	}
});

test("keys that belong to the system are never pressed", async () => {
	for (const target of [
		"Ctrl+Q", "ctrl+q", "Shift+Ctrl+Q", "Ctrl+Shift+Q", "Ctrl+Alt+Delete", "Alt+Ctrl+Delete", "Ctrl+Alt+T", "ctrl+alt+t", "Control+Alt+T", "Command+Option+T", "Ctrl+Alt+T ",
		"Ctrl+Shift+Escape", "Ctrl+Escape", "Alt+Tab", "Shift+Alt+Tab", "Alt+Space", "Alt+Escape", "Windows+L", "Super+L", "Alt+F4",
	]) {
		const task = begin("press the keys that help", windows);
		await task.take();
		await task.feed(answer({ op: "observe", target: "window" }));
		await task.feed({ turn: 1, result: "observed", controls: ["Search"], foreground: "Planner" });
		const next = await task.feed(answer({ op: "key", target }));
		assert.notEqual(next.type, "step", target);
	}
	// However it is written: with an escaped letter, or as a later step of a plan.
	for (const output of [
		String.raw`{"op":"key","target":"\u0043trl+Alt+T"}`, String.raw`{"op":"key","target":"Ctrl\u002bAlt+T"}`, '{ "op" : "key" , "target" : "Alt+Tab" }',
		answer({ op: "key", target: "Ctrl+F", nextActions: [{ op: "key", target: "Ctrl+Alt+T" }] }),
	]) {
		const task = begin("press the keys that help", linux);
		await task.take();
		await task.feed(answer({ op: "observe", target: "window" }));
		await task.feed({ turn: 1, result: "observed", controls: ["Search"], foreground: "Planner" });
		assert.notEqual((await task.feed(output)).type, "step", output);
	}
});

test("what this computer can’t do yet is not offered, and is refused with a reason", async () => {
	const able = await begin("turn the volume up", windows).take();
	assert.match(able.system, /"op":"level"/u);
	for (const [text, op, step] of [
		["turn the volume up", "level", { op: "level", target: "volume", other: "+15", finish: true }],
		["put the browser on the left", "arrange", { op: "arrange", windows: [{ app: "Planner", spot: "left" }], finish: true }],
	]) {
		const task = begin(text, { os: "linux", cannot: ["level", "arrange"] });
		assert.doesNotMatch((await task.take()).system, new RegExp(`"op":"${op}"`, "u"));
		const next = await task.feed(answer(step));
		assert.equal(next.type, "plan", JSON.stringify(next));
		assert.match(JSON.parse(next.data).feedback, /isn't possible on this computer yet/u);
	}
});

test("a system Saga doesn’t know starts nothing", async () => {
	for (const platform of [{ os: "beos" }, { os: "windows", extra: 1 }, { os: "linux", cannot: ["safety"] }, "windows"])
		assert.deepEqual(await begin("click Save", platform).take(), { type: "result", status: "unsafe-request" });
});

test("a doubled key in the model’s answer is still refused", async () => {
	const task = begin("click Save", windows);
	await task.take();
	const next = await task.feed('{"op":"observe","op":"key","target":"Ctrl+F"}');
	assert.notEqual(next.type, "step");
});

test("words that only look like keys stay as they are", async () => {
	for (const said of ["Ctrl+F", "Command+F"]) {
		const task = begin(`type ${said}`, windows);
		await task.take();
		const step = await task.feed(answer({ op: "type", target: said }));
		assert.equal(step.op, "type");
		assert.equal(step.target, said);
	}
});

test("a key name in small letters is still a key of this computer", async () => {
	for (const target of ["command+f", "ctrl+f"]) {
		const task = begin("press the keys that help", windows);
		await task.take();
		const step = await task.feed(answer({ op: "key", target }));
		assert.equal(step.op, "key", target);
		assert.equal(step.target.toLowerCase(), "ctrl+f");
	}
});

test("an offered shortcut is pressed, unless it belongs to the system", async () => {
	for (const [target, effect, allowed] of [["Ctrl+F", "focus", true], ["Ctrl+M", "focus", false], ["Ctrl+Alt+T", "focus", false], ["Shift+Ctrl+Q", "focus", false]]) {
		const task = begin(`Press ${target}`, linux);
		await task.take();
		await task.feed(answer({ op: "inspect", target: "", other: "" }));
		await task.feed({ turn: 1, result: "observed", controls: [], foreground: "Planner", inputs: [{ op: "shortcut", target, effect }] });
		const next = await task.feed(answer({ op: "shortcut", target, other: "" }));
		assert.equal(next.type === "step", allowed, `${target}: ${JSON.stringify(next).slice(0, 300)}`);
		if (allowed) assert.deepEqual([next.op, next.target], ["shortcut", target]);
	}
});

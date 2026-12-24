import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

const policy = readFileSync(".build/policy.js", "utf8");
async function conversation(text, args = {}) {
	const ctx = vm.createContext({});
	vm.runInContext(policy, ctx, { timeout: 3000 });
	const engine = ctx.Saga;
	const take = async () => {
		await new Promise((resolve) => setImmediate(resolve));
		const result = JSON.parse(engine.take());
		assert.equal(engine.take(), "");
		return result;
	};
	const feed = (msg) => {
		engine.supply(JSON.stringify(msg));
		return take();
	};
	engine.start(
		JSON.stringify({
			mode: "live",
			text,
			input: "typed",
			foreground: "Planner",
			sharing: "map",
			...args,
		}),
	);
	const first = await take();
	assert.equal(first.type, "plan");
	for (const op of args.macApp || JSON.parse(first.data).windowRequest === "restore" ? ["minimize", "restore", "fullScreen", "exitFullScreen", "focus"] : [
		"minimize",
		"restore",
		"fullScreen",
		"shortcut",
		"moveMouse",
		"rightClick",
		"inspect",
	])
		assert.ok(first.system.includes(op));
	const action = (op, target = "", other = "", extra = {}) =>
		feed(JSON.stringify({ op, target, other, ...extra }));
	const inspect = async (inputs, extra = {}) => {
		const step = await action("inspect");
		assert.equal(step.op, "inspect");
		assert.equal(step.deferScreen, "true");
		const view = await feed({
			turn: 1,
			result: "observed",
			controls: [],
			foreground: "Planner",
			inputs,
			...extra,
		});
		if (view.type === "plan") {
			assert.deepEqual(JSON.parse(view.data).inputs, inputs);
			assert.equal(view.image, undefined);
		}
		return view;
	};
	return { action, feed, inspect };
}

const changed = (turn, verified, extra = {}) => ({
	turn,
	verified,
	result: "changed",
	controls: [],
	...extra,
});

test("window state uses one model choice and the matching local state only", async () => {
	for (const [text, op, target, effect] of [
		["Please minimize Planner", "minimize", "Planner", "minimized"],
		[
			"Could you minimise the Planner window please?",
			"minimize",
			"Planner",
			"minimized",
		],
		["Minimize the current window", "minimize", "", "minimized"],
		["Press Command plus M", "minimize", "", "minimized"],
		["Minimise this window", "minimize", "", "minimized"],
		["Can you restore Planner?", "restore", "Planner", "restored"],
		["Restore it", "restore", "", "restored"],
		["Make Planner full screen", "fullScreen", "Planner", "full-screen"],
		["Exit full screen", "exitFullScreen", "", "windowed"],
		["Press Command-M", "minimize", "", "minimized"],
	]) {
		for (const sharing of ["map", "display"]) {
			const t = await conversation(text, { sharing });
			const step = await t.action(op, target);
			assert.equal(step.op, op, text);
			assert.equal(step.deferScreen, "true");
			const proof = { op, target, effect };
			const plan = await t.feed(changed(1, proof));
			if (op === "restore") {
				assert.deepEqual(plan, { type: "complete" });
				continue;
			}
			assert.equal(plan.type, "plan");
			const prompt = JSON.parse(plan.data);
			assert.deepEqual(prompt.verified, proof);
			assert.equal(prompt.foreground, undefined);
			assert.equal(plan.image, undefined);
			assert.deepEqual(await t.action("done"), { type: "complete" });
		}
	}
});
test("Command-M is a semantic window action with no loose keys or repeat", async () => {
	const t = await conversation("Press ⌘M");
	assert.equal((await t.action("shortcut", "Command+M")).op, "minimize");
	await t.feed(changed(1, { op: "minimize", target: "", effect: "minimized" }));
	assert.equal((await t.action("observe")).status, "window-request");
	const named = await conversation("Press Command-M in Planner");
	const step = await named.action("shortcut", "Cmd+M");
	assert.equal(step.op, "minimize");
	assert.equal(step.target, "Planner");
});
test("window actions cannot substitute an app, a direction, an ambient question or a scope", async () => {
	for (const [text, op, target, expected = "window-scope"] of [
		["Minimize Planner", "minimize", "", "window-request"],
		["Minimize Planner", "minimize", "Plan", "app-target"],
		["Minimize Planner", "minimize", "Reader", "app-target"],
		["Minimize Planner", "restore", "Planner", "window-request"],
		["Maximize Planner", "minimize", "Planner", "window-request"],
		["Do not minimize Planner", "minimize", "Planner"],
		["Never minimize this window", "minimize", ""],
		["How do I minimize Planner?", "minimize", "Planner"],
		["What is full screen?", "fullScreen", ""],
		["Restore a backup", "restore", ""],
		["Minimize every window", "minimize", ""],
		["Exit full screen", "fullScreen", "", "window-request"],
		["Enter full screen", "exitFullScreen", "", "window-request"],
		["Minimize Planner and Reader", "minimize", "Reader", "window-request"],
		["What is Planner doing?", "minimize", "Planner"],
		["Minimize Ｐlanner", "minimize", "Planner", "app-target"],
	]) {
		const t = await conversation(text);
		assert.equal((await t.action(op, target)).status, expected, text);
	}
});
test("an unrelated focus receipt cannot prove minimization", async () => {
	const t = await conversation("Minimize Planner");
	const start = await t.action("focus", "Planner");
	if (start.type === "result") return assert.equal(start.status, "window-request");
	await t.feed({
		turn: 1,
		result: "opened",
		controls: [],
		foreground: "Planner",
	});
	assert.equal((await t.action("done")).status, "unconfirmed");
});
test("reject missing, mismatched, image-bearing, unchanged and stale window proofs", async () => {
	const expected = { op: "minimize", target: "Planner", effect: "minimized" };
	for (const receipt of [
		changed(1, undefined),
		changed(1, { ...expected, target: "Other" }),
		changed(1, { ...expected, effect: "restored" }),
		changed(1, { ...expected, op: "restore" }),
		changed(2, expected),
		changed(1, expected, { result: "unchanged" }),
		changed(1, expected, { image: "/9j/" + "A".repeat(80) }),
		changed(1, expected, { controls: ["Other"] }),
		changed(1, expected, { inputs: [] }),
		changed(1, { ...expected, other: "42" }),
	]) {
		const t = await conversation("Minimize Planner", { sharing: "display" });
		await t.action("minimize", "Planner");
		const result = await t.feed(receipt);
		assert.ok(["unconfirmed", "stale"].includes(result.status));
	}
});
const examples = [
	["Move the pointer to Canvas", "moveMouse", "canvas", "pointer"],
	["Click Search", "click", "search", "focus"],
	["Click Preview", "click", "preview", "value"],
	["Expand Details", "click", "details", "expanded"],
	["Right-click Preview", "rightClick", "preview", "menu"],
	["Double click Draft", "doubleClick", "draft", "selection"],
	["Drag Zoom to 65%", "drag", "zoom", "value", "65"],
	["Press Command+F in Planner", "shortcut", "Command+F", "focus"],
	["Press Command plus F in Planner", "shortcut", "Command+F", "focus"],
	["Click on Search in Planner", "click", "search", "focus"],
	["Select all", "shortcut", "Command+A", "selection"],
	["Press Shift+Tab", "shortcut", "Shift+Tab", "focus"],
	["Press Option+Right", "shortcut", "Option+Right", "selection"],
	["Press Command+Option+B", "shortcut", "Command+Option+B", "expanded"],
	['Append "Sample line" to Draft', "append", "draft", "appended"],
];
test("keyboard and mouse actions require one fresh native offer and matching effect", async () => {
	for (const [text, op, target, effect, other = ""] of examples) {
		const t = await conversation(text, { sharing: "display" });
		const offer = { op, target, effect };
		await t.inspect([offer]);
		const step = await t.action(op, target, other);
		assert.equal(step.op, op, text);
		assert.equal(step.fast, "false");
		assert.equal(step.deferScreen, "true");
		assert.equal(step.other, other);
		assert.ok(!JSON.stringify(step).includes("Sample line"));
		const verified = { ...offer, ...(other ? { other } : {}) };
		const next = await t.feed(changed(2, verified));
		assert.deepEqual(JSON.parse(next.data).verified, verified);
		assert.deepEqual(await t.action("done"), { type: "complete" });
	}
});
test("wrong effects, unapproved variants and partial observations never prove mouse or keyboard actions", async () => {
	for (const [text, op, target, effect, other = ""] of examples) {
		const t = await conversation(text);
		const offer = { op, target, effect };
		await t.inspect([offer]);
		await t.action(op, target, other);
		const invalid = await t.feed(
			changed(2, {
				...offer,
				effect: effect === "pointer" ? "menu" : "pointer",
			}),
		);
		assert.equal(invalid.status, "unconfirmed", op);
	}
	for (const [text, op, target, effect, other = ""] of [
		["Click Erase", "click", "erase", "value"],
		["Double-click Draft", "click", "draft", "focus"],
		["Right click Search", "click", "search", "focus"],
		["Move the pointer to Home", "moveMouse", "home", "menu"],
		["Press Command+Q", "shortcut", "Command+Q", "focus"],
		["Press ⌘F", "shortcut", "Command+A", "selection"],
		["Press Tab", "shortcut", "Command+Return", "focus"],
		["Press Command+V", "shortcut", "Command+V", "selection"],
		["Press Command+W", "shortcut", "Command+W", "focus"],
		["Click Search", "click", "search bar", "focus"],
		["Move the mouse to Preview", "moveMouse", "preview", "pointer", "0.1,0.2"],
		["Drag Zoom to 65%", "drag", "zoom", "value", "60"],
		["Drag Zoom to 101%", "drag", "zoom", "value", "101"],
		['Append "Hi" then "There" to Draft', "append", "draft", "appended"],
		["Append an answer to Draft", "append", "draft", "appended"],
		["Please don't click Search", "click", "search", "focus"],
	]) {
		const t = await conversation(text);
		await t.inspect([{ op, target, effect }]);
		assert.equal((await t.action(op, target, other)).type, "result", text);
	}
});
test("no replay, model-authored coordinates, key sequences, or raw text payloads", async () => {
	const offer = { op: "click", target: "search", effect: "focus" };
	const t = await conversation("Click Search");
	await t.inspect([offer]);
	await t.action("click", "search");
	await t.feed(changed(2, offer));
	assert.equal((await t.action("click", "search")).type, "result");
	for (const extra of [
		{ x: 2, y: 3 },
		{ keys: ["Command", "Q"] },
		{ text: "Payload" },
		{ id: 2 },
		{ pid: 0 },
		{ repeat: 3 },
	]) {
		const p = await conversation("Click Search");
		await p.inspect([offer]);
		assert.equal(
			(await p.action("click", "search", "", extra)).status,
			"invalid-instruction",
		);
	}
	const wrong = await conversation("Press Command+F in Reader");
	assert.equal((await wrong.action("inspect")).status, "blocked");
	const duplicate = await conversation("Click Search");
	assert.equal((await duplicate.inspect([offer, offer])).status, "stale");
	const absent = await conversation("Press Command+F");
	await absent.inspect([]);
	assert.equal(
		(await absent.action("shortcut", "Command+F")).status,
		"input-unavailable",
	);
});
test("keyboard shortcuts require fresh inspection and cannot operate on newly exposed windows", async () => {
	const t = await conversation("Press Command+F");
	assert.equal(
		(await t.action("shortcut", "Command+F")).status,
		"input-unavailable",
	);
	const menu = await conversation("Right-click Preview");
	const offer = { op: "rightClick", target: "preview", effect: "menu" };
	await menu.inspect([offer]);
	await menu.action(offer.op, offer.target);
	await menu.feed(changed(2, offer));
	assert.equal((await menu.action("inspect")).status, "blocked");
});

test("a shortcut or window request cannot launch another app, resize or report focus alone", async () => {
	for (const [text, op, target, expected = "blocked"] of [
		["Please minimize Planner", "focus", "Planner", "window-request"],
		["Minimize the Planner window", "observe", "", "window-request"],
		["Press Command+Right", "right", ""],
		["Press Command+F", "focus", "Command"],
		["Press Command+F in Reader", "focus", "Planner"],
		["Double click Search", "focus", "Search"],
		["Drag Zoom to 65%", "maximize", ""],
	]) {
		const t = await conversation(text);
		assert.equal((await t.action(op, target)).status, expected, text);
	}
	const t = await conversation("Press Command+F in Reader");
	const step = await t.action("focus", "Reader");
	assert.equal(step.deferScreen, "true");
	await t.feed({
		turn: 1,
		result: "opened",
		foreground: "Reader",
		controls: [],
	});
	assert.equal((await t.action("done")).status, "unconfirmed");
});

test("focus, inspect and shortcut require fresh matching receipts across two apps", async () => {
	const t = await conversation("In Reader, press ⌘F");
	assert.equal((await t.action("focus", "Reader")).op, "focus");
	await t.feed({
		turn: 1,
		result: "opened",
		foreground: "Reader",
		controls: [],
	});
	assert.equal((await t.action("inspect")).op, "inspect");
	const find = { op: "shortcut", target: "Command+F", effect: "focus" };
	await t.feed({
		turn: 2,
		result: "observed",
		controls: [],
		inputs: [find],
		foreground: "Reader",
	});
	assert.equal((await t.action(find.op, find.target)).op, "shortcut");
	await t.feed(changed(3, find));
	assert.equal((await t.action("done")).type, "complete");
	const wrong = await conversation("In Reader, press ⌘F");
	assert.equal((await wrong.action("inspect")).status, "blocked");
});

test("different inputs can be chained only by re-observing the native window", async () => {
	const t = await conversation("Click Title then press Command+A");
	const click = { op: "click", target: "title", effect: "focus" };
	const select = { op: "shortcut", target: "Command+A", effect: "selection" };
	await t.inspect([click]);
	await t.action(click.op, click.target);
	await t.feed(changed(2, click));
	assert.equal((await t.action("inspect")).op, "inspect");
	await t.feed({
		turn: 3,
		result: "observed",
		controls: [],
		inputs: [select],
		foreground: "Planner",
	});
	assert.equal((await t.action(select.op, select.target)).op, select.op);
	await t.feed(changed(4, select));
	assert.equal((await t.action("done")).type, "complete");
	const early = await conversation("Click Title then press Command+A");
	await early.inspect([click]);
	await early.action(click.op, click.target);
	await early.feed(changed(2, click));
	assert.equal((await early.action("done")).status, "unconfirmed");
});

test("quoted text authorizes only an insertion into the named field", async () => {
	const title = { op: "click", target: "title", effect: "focus" };
	const append = { op: "append", target: "draft", effect: "appended" };
	const request = 'Type "Click Title and minimize" in Draft';
	const t = await conversation(request);
	await t.inspect([append]);
	assert.equal((await t.action("append", "draft")).op, "append");
	await t.feed(changed(2, append));
	assert.equal((await t.action("done")).type, "complete");
	const attack = await conversation(request);
	await attack.inspect([title]);
	assert.equal((await attack.action(title.op, title.target)).status, "blocked");
	const wrong = await conversation('Type "Draft" in Title');
	await wrong.inspect([append]);
	assert.equal((await wrong.action("append", "draft")).status, "blocked");
});

test("shortcut semantics and result kinds must agree in both policy and native code", async () => {
	for (const [text, target, effect] of [
		["Press Tab", "Command+A", "selection"],
		["Press Shift+Tab", "Tab", "focus"],
		["Press Command+F", "Command+F", "selection"],
		["Press Command+A", "Command+A", "focus"],
		["Click Search", "Command+F", "focus"],
		["Press Option+Left", "Command+Left", "selection"],
		["Press Shift+Right", "Shift+Right", "expanded"],
		["Press Control+Q", "Command+Q", "focus"],
		["Press Command+A", "Command+Option+A", "selection"],
	]) {
		const t = await conversation(text);
		await t.inspect([{ op: "shortcut", target, effect }]);
		assert.equal((await t.action("shortcut", target)).status, "blocked", text);
	}
	for (const [text, target, effect] of [
		["Press ⇧→", "Shift+Right", "selection"],
		["Press Ctrl+Command+B", "Command+Control+B", "expanded"],
		["Go to the previous field", "Shift+Tab", "focus"],
		["Go to the next field", "Tab", "focus"],
		["Press ⌘A", "Command+A", "selection"],
	]) {
		const t = await conversation(text);
		await t.inspect([{ op: "shortcut", target, effect }]);
		assert.equal((await t.action("shortcut", target)).op, "shortcut", text);
	}
});

test("questions and negations never authorize a control through either selection path", async () => {
	for (const text of [
		"How do I click Title?",
		"Do not click Title",
		"Why would I click Title?",
	]) {
		const t = await conversation(text);
		assert.equal((await t.action("observe")).op, "observe");
		await t.feed({
			turn: 1,
			result: "observed",
			controls: ["title"],
			foreground: "Planner",
		});
		assert.equal((await t.action("click", "title")).status, "blocked");
		const p = await conversation(text);
		await p.inspect([{ op: "click", target: "title", effect: "focus" }]);
		assert.equal((await p.action("click", "title")).status, "blocked");
	}
	const read = await conversation("Is Planner in full screen?", {
		sharing: "display",
	});
	assert.equal((await read.action("observe")).op, "observe");
	const action = await conversation("Is Planner in full screen?");
	assert.equal(
		(await action.action("fullScreen", "Planner")).status,
		"window-request",
	);
});

test("polite window requests survive dictation and use the exact named app", async () => {
	for (const [text, name, heard] of [
		["I want you to minimize the Claude app.", "Claude", "claude"],
		["Hey Saga, please minimise the Meadow application for me.", "Meadow", "meadow"],
		["Um, could you minimize Blue Bird?", "BlueBird", "blue bird"],
		["Yes, I need you to minimize the Studio app", "Studio", "studio"],
	]) {
		const t = await conversation(text, {
			input: "voice",
			macApp: { name, heard, running: true, opening: false },
		});
		const step = await t.action("minimize", heard);
		assert.equal(step.op, "minimize", text);
		assert.equal(step.target, name);
		assert.equal(step.deferScreen, "true");
		const result = await t.feed(changed(1, { op: "minimize", target: name, effect: "minimized" }));
		assert.deepEqual(result, { type: "complete" });
	}
	const bare = await conversation("I want you to minimize the Planner app.");
	assert.equal((await bare.action("minimize", "Planner")).op, "minimize");
	const misheard = await conversation("Minimize the Cloud app", { input: "voice" });
	assert.equal((await misheard.action("minimize", "Claude")).status, "app-target");
	const ambiguous = await conversation("Minimize it", { previous: "I meant to ask about Reader" });
	assert.equal((await ambiguous.action("minimize")).status, "app-target");
	const verified = await conversation("Minimize it", { previous: "Open Planner", sameWindow: true });
	assert.equal((await verified.action("minimize", "Planner")).target, "");
	const redirect = await conversation("Minimize it", { previous: "Open Planner", sameWindow: true });
	assert.equal((await redirect.action("minimize", "Reader")).status, "app-target");
	const current = await conversation("Minimize this window");
	assert.equal((await current.action("minimize", "Planner")).target, "");
	for (const text of [
		"Please do not minimize the Planner app", "Minimize Planner and Reader",
		"Minimize another window in Planner", "Tell me how to minimize Planner",
	]) {
		const t = await conversation(text);
		assert.equal((await t.action("minimize", "Planner")).type, "result");
	}
});

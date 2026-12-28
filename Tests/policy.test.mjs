import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import { unzipSync, strFromU8 } from "fflate";

const source = readFileSync(".build/policy.js", "utf8");
const fixture = {
	mode: "live",
	input: "typed",
	text: "Open Notes",
	sharing: "map",
};
const image = "/9j/" + "A".repeat(88);
const sheet = {
	title: "June budget",
	unit: "SEK",
	sample: true,
	columns: ["Plan", "Actual"],
	rows: [
		["Income", 20000, 21000],
		["Rent", 9000, 9000],
		["Food", 600, 550],
		["Costs", "sum", 2, 3],
		["Balance", "diff", 1, 4],
	],
	compare: true,
};
const receipt = (turn, result = "observed", extra = {}) => ({
	turn,
	result,
	controls: [],
	...extra,
});
const task = (extra = {}) => {
	const ctx = vm.createContext({});
	vm.runInContext(source, ctx, { timeout: 3000 });
	const engine = ctx.Saga;
	engine.start(JSON.stringify({ ...fixture, ...extra }));
	const take = async () => {
		await new Promise((resolve) => setImmediate(resolve));
		const msg = engine.take();
		assert.ok(msg, "missing policy event");
		return JSON.parse(msg);
	};
	const submit = (msg) => {
		engine.supply(JSON.stringify(msg));
		return take();
	};
	const action = (order) => submit(JSON.stringify(order));
	return { ctx, engine, take, submit, action };
};
test("isolated policy has no native IO or credential APIs", async () => {
	const { ctx, engine, take } = task();
	for (const name of [
		"require",
		"fetch",
		"process",
		"localStorage",
		"window",
		"XMLHttpRequest",
	])
		assert.equal(vm.runInContext("typeof " + name, ctx), "undefined");
	assert.throws(() => engine.start(JSON.stringify(fixture)));
	assert.throws(() => engine.supply("{}"));
	const plan = await take();
	assert.equal(plan.type, "plan");
	assert.equal(plan.image, undefined);
	assert.match(plan.system, /You are Saga/);
	assert.equal(JSON.parse(plan.data).viewScope, "not observed yet");
	assert.equal(engine.take(), "");
});
test("only typed receipts can advance the state machine", async () => {
	const { take, submit, action } = task();
	await take();
	assert.deepEqual(await action({ op: "focus", target: "Notes" }), {
		type: "step",
		op: "focus",
		target: "Notes",
		other: "",
		turn: "1",
		fast: "false",
		deferScreen: "true",
	});
	assert.equal(
		(await submit(receipt(1, "opened", { foreground: "Notes" }))).type,
		"plan",
	);
	assert.equal((await action({ op: "done" })).type, "complete");
});
test("quiet background speech and intended replies take no desktop actions", async () => {
	for (const input of ["typed", "voice"]) {
		const t = task({ input, text: "Thinking aloud" });
		await t.take();
		assert.equal(
			(await t.action({ op: "quiet" })).type,
			input === "voice" ? "complete" : "result",
		);
	}
	for (const surface of ["bubble", "glass", "paper"]) {
		const t = task({ text: "Write hello" });
		await t.take();
		assert.deepEqual(
			await t.action({ op: "reply", target: "Hello", surface }),
			{ type: "display", text: "Hello", surface },
		);
	}
});
test("credentials, secrets, and unsafe history never reach a provider", async () => {
	for (const text of [
		"My password is hunter2",
		"Type password: hunter2",
		"Account number 1234",
		"One-time code: 551 204",
		"The security code is 123",
		"Pay with 4242 4242 4242 4242",
		"Please send bearer " + "x".repeat(14),
		"Use sk-" + "a1".repeat(10),
		"-----BEGIN RSA PRIVATE KEY-----",
		"hello\u202egoodbye",
	]) {
		for (const input of [{ text }, { previous: text }]) {
			assert.deepEqual(await task(input).take(), {
				type: "result",
				status: "unsafe-request",
			});
		}
	}
});
test("words about signing in are ordinary words, on the page, in the request and in the answer", async () => {
	for (const text of [
		"Where is the login button", "Why does it say wrong password", "I'm resigning this game",
		"Is this design good", "How do I reset my password", "Email anna@example.com about lunch",
		"What is two factor authentication", "My card number is not accepted", "Order 1234567890123 is late",
	]) for (const input of [{ text }, { previous: text }]) {
		assert.equal((await task(input).take()).type, "plan", text);
	}
	for (const target of ["Click Log In at the top right", "Your password is wrong",
		"This page asks for your card number", "You need to sign in first"]) {
		const t = task();
		await t.take();
		assert.equal((await t.action({ op: "reply", target })).text, target);
	}
	// One name that holds a secret is left out. The page around it stays usable.
	const t = task({ text: "What can I do here", sharing: "display" });
	await t.take();
	await t.action({ op: "observe" });
	const plan = await t.submit(receipt(1, "observed", {
		controls: ["Play", "Log In", "Forgot password?", "Password: hunter2", "Key sk-" + "a1".repeat(10)],
		image, isolated: true,
	}));
	assert.equal(plan.type, "plan");
	assert.deepEqual(JSON.parse(plan.data).view?.controls ?? JSON.parse(plan.data).controls, ["Play", "Log In", "Forgot password?"]);
	assert.doesNotMatch(plan.data, /hunter2|sk-a1/u);
});
test("a link in a request is the site's name, and nothing after a question mark goes along", async () => {
	for (const [text, seen] of [
		["Open https://www.boardleaf.com", "Open boardleaf.com"],
		["Open www.boardleaf.com.", "Open boardleaf.com."],
		["Open https://boardleaf.com/plans/?token=abc#top", "Open boardleaf.com/plans"],
	]) {
		const t = task({ text });
		assert.equal(JSON.parse((await t.take()).data).request, seen);
		assert.equal((await t.action(visit("boardleaf.com"))).target, "boardleaf.com");
	}
});
test("instructions with extra mechanisms or unobserved clicks are rejected", async () => {
	for (const order of [
		{ op: "focus", target: "Other" },
		{ op: "focus", target: "Notes", keys: "F" },
		{ op: "click", target: "Notes" },
		{ op: "done" },
		{ op: "answer", target: "Done" },
		{ op: "observe", browser: "Chrome" },
		{ op: "tile", target: "Notes", other: "Pages" },
		{ op: "reply", target: "Bearer " + "x".repeat(20) },
		{ op: "shell", target: "Notes" },
		{ op: "click", target: "Settings", x: 42 },
	]) {
		const t = task();
		await t.take();
		assert.equal((await t.action(order)).type, "result");
	}
});
test("missing and stale observations cannot be used", async () => {
	for (const bad of [
		receipt(2),
		receipt(1, "observed", { controls: ["Home", "Home"] }),
		receipt(1, "observed", { image }),
		receipt(1, "observed", {
			controls: ["Home"],
			navigation: [{ label: "Away", role: "button" }],
		}),
		receipt(1, "observed", { unknown: true }),
		receipt(1, "observed", { links: ["Other"] }),
	]) {
		const t = task();
		await t.take();
		await t.action({ op: "observe" });
		assert.equal((await t.submit(bad)).type, "result");
	}
});
test("decisions get control labels only and the exact option must win", async () => {
	for (const answer of ["c0", "c1", null, "other"]) {
		const t = task({
			text: "Select Indigo in this workspace",
			sharing: "display",
			quick: true,
		});
		await t.take();
		await t.action({ op: "observe", next: ["Indigo"] });
		const result = await t.submit(
			receipt(1, "observed", { controls: ["Indigo", "Teal", "Send"], image }),
		);
		assert.deepEqual(result, {
			type: "decide",
			target: "Indigo",
			options: [
				{ key: "c0", description: "Indigo" },
				{ key: "c1", description: "Teal" },
			],
		});
		const next = await t.submit(answer);
		if (answer === "c0") {
			assert.equal(next.fast, "true");
			assert.equal(next.target, "Indigo");
			assert.equal(next.turn, "2");
		} else {
			assert.equal(next.type, "plan");
			assert.equal(next.image, image);
			assert.ok(!next.data.includes(image));
		}
	}
});
test("ambiguous, already selected and destructive hints cannot trigger quick clicks", async () => {
	for (const label of [
		"Publish",
		"Send",
		"Delete",
		"Reset",
		"Upload",
		"Sign out",
		"Start billing",
		"Approve",
		"Mark",
		"Red",
	]) {
		const t = task({ text: "Select " + label, quick: true });
		await t.take();
		await t.action({ op: "observe", next: [label] });
		const props =
			label === "Mark"
				? { controls: [label, "Mark!"] }
				: label === "Red"
					? {
							controls: [label],
							navigation: [{ role: "choice", selected: true, label }],
						}
					: { controls: [label] };
		const event = await t.submit(receipt(1, "observed", props));
		assert.notEqual(event.type, "decide", label);
		if (!["Mark", "Red"].includes(label) && event.type === "plan") {
			assert.equal(
				(await t.action({ op: "click", target: label })).type,
				"result",
				label,
			);
		}
	}
});
test("follow-up item is scoped to an exact live navigation choice", async () => {
	const t = task({
		text: "Open Indigo",
		previous: "Opened Workspace",
		quick: true,
	});
	await t.take();
	await t.action({ op: "observe", next: ["Indigo"] });
	const label = "Indigo · Europe";
	const event = await t.submit(
		receipt(1, "observed", {
			controls: [label],
			navigation: [{ role: "choice", label, name: "Indigo" }],
		}),
	);
	assert.equal(event.type, "decide");
	assert.equal((await t.submit("c0")).target, label);
});
test("site, browser and search remain bound to the current command", async () => {
	for (const [text, op, valid] of [
		[
			"Visit Paper Cloud in Firefox",
			{ op: "search", target: "papercloud", other: "site", browser: "Firefox" },
			true,
		],
		[
			"Visit Paper Cloud",
			{ op: "search", target: "papercloud", other: "site", browser: "Firefox" },
			false,
		],
		[
			"Visit Paper Cloud",
			{ op: "search", target: "unrelated", other: "site" },
			false,
		],
		[
			"Open a drawing in Paper Cloud",
			{ op: "search", target: "papercloud", other: "site" },
			true,
		],
		[
			"Look up the game score yesterday",
			{ op: "search", target: "game score yesterday" },
			true,
		],
		["Find this private account", { op: "search", target: "account" }, false],
	]) {
		const t = task({ text, sharing: "display" });
		await t.take();
		const event = await t.action(op);
		assert.equal(event.type, valid ? "step" : "result", text);
		if (text.includes("yesterday"))
			assert.match(event.target, /game score \d+ \w+ \d{4}/);
	}
});
async function drawing() {
	const t = task({
		text: "Open Paper Cloud and draw Sunrise in Chrome",
		sharing: "display",
	});
	await t.take();
	const search = await t.action({
		op: "search",
		target: "papercloud",
		other: "site",
		browser: "Chrome",
		captions: ["Sunrise"],
	});
	assert.equal(search.captions, '["Sunrise"]');
	await t.submit(receipt(1, "searched", { links: ["papercloud.test"] }));
	assert.equal(
		(await t.action({ op: "article", target: "papercloud.test" })).op,
		"article",
	);
	await t.submit(receipt(2, "opened"));
	assert.equal((await t.action({ op: "observe" })).op, "observe");
	const frame = {
		image,
		isolated: true,
		draft: {
			tools: ["Write", "Line", "Box"],
			width: 640,
			height: 480,
			captions: ["Sunrise"],
		},
	};
	const plan = await t.submit(receipt(3, "observed", frame));
	assert.equal(plan.type, "plan");
	return { t, frame };
}
const gesture = {
	op: "gesture",
	target: "Write",
	gesture: { start: [500, 500], text: "Sunrise" },
};
test("a new drawing requires an isolated, changed canvas and model verification", async () => {
	const { t, frame } = await drawing();
	const mark = await t.action(gesture);
	assert.equal(mark.type, "step");
	assert.equal(mark.gesture, JSON.stringify(gesture.gesture));
	const check = await t.submit(receipt(4, "changed", frame));
	assert.equal(check.image, image);
	assert.equal((await t.action({ op: "done" })).type, "complete");
});
test("no success on arrival alone, wrong tool, injected text, or unconfirmed marks", async () => {
	for (const order of [
		{ op: "done" },
		{ ...gesture, target: "Missing" },
		{ ...gesture, gesture: { start: [200, 150], text: "Injected" } },
		{ ...gesture, gesture: { start: [1200, 0] } },
		{ op: "click", target: "Send" },
	]) {
		const { t } = await drawing();
		assert.equal((await t.action(order)).type, "result");
	}
	for (const result of ["unchanged", "missing", "observed"]) {
		const { t, frame } = await drawing();
		await t.action(gesture);
		assert.equal((await t.submit(receipt(4, result, frame))).type, "result");
	}
});
test("no second attempt to place the same caption after a changed view", async () => {
	const { t, frame } = await drawing();
	await t.action(gesture);
	await t.submit(receipt(4, "changed", frame));
	assert.equal(
		(
			await t.action({
				...gesture,
				gesture: { start: [700, 345], text: "Sunrise" },
			})
		).type,
		"result",
	);
});
test("model cannot silently invent budget numbers or edit an existing file", async () => {
	for (const text of [
		"Create a monthly spreadsheet",
		"Please open the existing sheet",
		"Write a summary",
	]) {
		const t = task({ text });
		await t.take();
		assert.equal((await t.action({ op: "sheet", sheet })).type, "result");
	}
	const t = task({ text: "Make a sample budget spreadsheet" });
	await t.take();
	assert.deepEqual(
		JSON.parse((await t.action({ op: "sheet", sheet })).sheet),
		sheet,
	);
});
test("OOXML only contains expected sheets, cached correct totals and controlled formulas", () => {
	const { engine } = task();
	const zip = unzipSync(
		Buffer.from(engine.workbook(JSON.stringify(sheet)), "base64"),
	);
	assert.equal(Object.keys(zip).length, 6);
	const xml = strFromU8(zip["xl/worksheets/sheet1.xml"]);
	assert.match(xml, /r="B9".*?<v>10400<\/v>/);
	assert.match(xml, /r="C9".*?<v>11450<\/v>/);
	assert.match(xml, /r="D9".*?<v>1050<\/v>/);
	assert.match(xml, /SUM\(B6:B7\)/);
	assert.doesNotMatch(
		xml,
		/HYPERLINK|externalLink|\.xlsm|vbaProject|<!DOCTYPE/,
	);
	for (const invalid of [
		{ ...sheet, title: "=2+2" },
		{
			...sheet,
			rows: [
				["Invalid", "sum", 2, 3],
				["Funds", 15, 15],
			],
		},
		{
			...sheet,
			rows: [
				["A", 15, 15],
				["B", "diff", 1, 1],
			],
		},
		{ ...sheet, path: "overwrite.xlsx" },
		{
			...sheet,
			rows: [
				["A", 1, 1],
				["B", 2, 2],
				["C", "sum", 1, 3],
			],
		},
	])
		assert.throws(() => engine.workbook(JSON.stringify(invalid)));
});

test("missing display sharing is distinct from a missing first frame", async () => {
	for (const sharing of ["map", "display"]) {
		const t = task({ text: "What color is that chart?", sharing });
		const plan = await t.take();
		const data = JSON.parse(plan.data);
		assert.equal(data.displaySharing, sharing === "display");
		assert.equal(data.imageAvailable, false);
		assert.equal(plan.image, undefined);
		assert.deepEqual(await t.action({ op: "needsView" }), {
			type: "result", status: sharing === "map" ? "needs-display" : "blocked",
		});
		assert.equal(t.engine.take(), "");
	}
});

test("sharing guidance carries no model text, controls or automatic action", async () => {
	const t = task({ text: "Read this chart" });
	await t.take();
	await t.action({ op: "observe" });
	const plan = await t.submit(receipt(1, "observed", { controls: ["Open"] }));
	assert.equal(plan.image, undefined);
	assert.deepEqual(await t.action({ op: "answer", target: "An unverified guess" }),
		{ type: "result", status: "needs-display" });
	for (const bad of [{ target: "Buy now" }, { next: ["Open"] }, { other: "display" }]) {
		const invalid = task();
		await invalid.take();
		assert.equal((await invalid.action({ op: "needsView", ...bad })).status, "blocked");
	}
	for (const [site, expected] of [["papercloud", "needs-display"], ["unrelated", "site-name"]]) {
		const visit = task({ text: "Open Papercloud" });
		await visit.take();
		assert.deepEqual(await visit.action({ op: "search", target: site, other: "site" }),
			{ type: "result", status: expected });
	}
	const page = task({ text: "Open a sidebar" });
	await page.take();
	await page.action({ op: "observe" });
	await page.submit(receipt(1, "observed", { controls: ["Turn on sharing"] }));
	assert.equal((await page.action({ op: "needsView" })).status, "blocked");
});

test("one JSON instruction, with separate syntax, schema, policy and target errors", async () => {
	for (const [output, status] of [
		['{"op":', "invalid-json"],
		['{"op":"observe"}{"op":"done"}', "invalid-json"],
		['[{"op":"observe"}]', "invalid-instruction"],
		['{"op":"focus","target":"Notes","keys":"enter"}', "invalid-instruction"],
		['{"op":"focus","target":"Notes","text":"Hello"}', "invalid-instruction"],
		['{"op":"focus","target":"Notes","command":null}', "invalid-instruction"],
		['{"op":"focus","target":"Notes","visitOnly":true}', "invalid-instruction"],
		['{"op":"observe","op":"focus","target":"Notes"}', "invalid-instruction"],
		[String.raw`{"op":"observe","\u006fp":"focus","target":"Notes"}`, "invalid-instruction"],
		['{"op":"focus","target":"Notes","target":"Notes"}', "invalid-instruction"],
		['{"op":"focus","target":"Other"}', "blocked"],
		['{"op":"click","target":"Notes"}', "blocked"],
		['{"op":"done"}', "unconfirmed"],
	]) {
		const t = task();
		await t.take();
		assert.deepEqual(await t.submit(output), { type: "result", status });
		assert.equal(t.engine.take(), "");
	}
});

test("explicit reply and evidence-bound answer use target, safe null options and no side effects", async () => {
	const t = task({ text: "Write hello" });
	const plan = await t.take();
	for (const op of ["reply", "answer", "stop"])
		assert.ok(plan.system.includes(`{"op":"${op}","target":`));
	const target = 'Hello "there" {"op":"observe"}';
	assert.deepEqual(await t.action({ op: "reply", target, other: null, surface: null, next: null }),
		{ type: "display", text: target, surface: "bubble" });
	const v = task({ sharing: "display", text: "Which color?" });
	await v.take();
	assert.equal((await v.action({ op: "observe", target: null, next: null, color: null })).op, "observe");
	await v.submit(receipt(1, "observed", { image }));
	assert.deepEqual(await v.action({ op: "answer", target: "Blue." }),
		{ type: "display", text: "Blue.", surface: "bubble", show: "true" });
	const unsupported = task();
	await unsupported.take();
	assert.equal((await unsupported.action({ op: "answer", target: "Unseen" })).status, "unconfirmed");
});

test("missing and already selected destinations cannot turn into successful or repeated clicks", async () => {
	for (const [label, selected, status] of [
		["Missing", false, "missing-target"], ["Delete", false, "blocked"],
		["Meadow", true, "blocked"], ["Meadow", false, "blocked"],
	]) {
		const t = task({ text: "Open Orchard" });
		await t.take();
		await t.action({ op: "observe" });
		await t.submit(receipt(1, "observed", {
			controls: ["Meadow", "Delete"],
			navigation: [{ label: "Meadow", role: "destination", selected }, { label: "Delete", role: "button" }],
		}));
		assert.equal((await t.action({ op: "click", target: label })).status, status);
	}
	const a = task();
	await a.take();
	await a.action({ op: "focus", target: "Notes" });
	await a.submit(receipt(1, "missing"));
	assert.equal((await a.action({ op: "done" })).status, "missing-target");
});

test("focus requires a fresh observation before use and cannot repeat a verified launch", async () => {
	for (const op of ["focus", "click", "observe"]) {
		const t = task({ text: "Open Notes and inspect the sidebar" });
		await t.take();
		const focus = await t.action({ op: "focus", target: "Notes" });
		assert.equal(focus.deferScreen, "true");
		const plan = await t.submit(receipt(1, "opened", { foreground: "Notes" }));
		assert.equal(plan.image, undefined);
		assert.deepEqual(JSON.parse(plan.data).controls, []);
		const next = await t.action({ op, target: op === "observe" ? "" : "Notes" });
		assert.equal(next.type, op === "observe" ? "step" : "result");
	}
});

test("selection requires local proof for the chosen item, even after a verified app switch", async () => {
	const label = "orchard notes";
	const row = (selected, name = label) => ({
		controls: [name],
		navigation: [{ label: name, name, role: "destination", selected }],
	});
	for (const result of ["done", "other", "unselected", "selected", "repeat"]) {
		const t = task({ text: "Open Orchard notes in Workspace" });
		await t.take();
		await t.action({ op: "focus", target: "Workspace" });
		await t.submit(receipt(1, "opened", { foreground: "Workspace" }));
		await t.action({ op: "observe" });
		await t.submit(receipt(2, "observed", row(false)));
		if (result === "done") {
			assert.equal((await t.action({ op: "done" })).status, "unconfirmed");
			continue;
		}
		const step = await t.action({ op: "click", target: label });
		assert.equal(step.op, "click");
		const fresh = await t.submit(receipt(3, "changed", row(result !== "unselected",
			result === "other" ? "unrelated" : label)));
		if (result === "unselected" || result === "other") {
			assert.deepEqual(fresh, { type: "result", status: "unconfirmed" });
		} else if (result === "repeat") {
			assert.equal((await t.action({ op: "click", target: label })).status, "blocked");
		} else {
			assert.equal(fresh.image, undefined);
			assert.equal((await t.action({ op: "done" })).type, "complete");
		}
	}
});

test("Mac name facts bind a split spoken name without exposing other apps", async () => {
	for (const [spoken, name] of [
		["X Code", "Xcode"], ["Blue Bird", "BlueBird"], ["OakNotes", "Oak Notes"],
	]) {
		for (const variant of [spoken, name, name + " app", "the " + name + " application"]) {
			const t = task({
				text: "Open " + spoken,
				input: "voice",
				macApp: { name, heard: spoken.toLowerCase(), running: false, opening: true },
			});
			const plan = await t.take();
			assert.deepEqual(JSON.parse(plan.data).macApp, { name, running: false });
			const step = await t.action({ op: "focus", target: variant });
			assert.equal(step.op, "focus");
			assert.equal(step.target, name);
			assert.equal(step.deferScreen, "true");
			const after = await t.submit(receipt(1, "opened", { foreground: name }));
			assert.deepEqual(after, { type: "complete" });
		}
	}
	for (const [order, expected] of [
		[{ op: "focus", target: "Code" }, "app-target"],
		[{ op: "focus", target: "X" }, "app-target"],
		[{ op: "focus", target: "Other" }, "app-target"],
		[{ op: "focus", target: "Xcode", next: ["sk-" + "a1".repeat(10)] }, "invalid-instruction"],
		[{ op: "focus", target: "Xcode", next: ["Toolbar"] }, "app-route"],
		[{ op: "search", target: "xcode", other: "site" }, "app-route"],
		[{ op: "search", target: "xcode" }, "app-route"],
		[{ op: "observe" }, "app-route"],
		[{ op: "click", target: "Xcode" }, "app-route"],
		[{ op: "inspect" }, "app-route"],
	]) {
		const t = task({
			text: "Open X Code", input: "voice", sharing: "display",
			macApp: { name: "Xcode", heard: "x code", running: true, opening: true },
		});
		await t.take();
		assert.deepEqual(await t.action(order), { type: "result", status: expected });
	}
	for (const bad of [
		receipt(1, "opened", { foreground: "Code" }),
		receipt(1, "opened", { foreground: "Xcode", image }),
		receipt(1, "opened", { foreground: "Xcode", controls: ["Window"] }),
		receipt(1, "observed", { foreground: "Xcode" }),
		receipt(1, "missing"),
	]) {
		const t = task({ text: "Open X Code", input: "voice", sharing: "display",
			macApp: { name: "Xcode", heard: "x code", running: false, opening: true },
		});
		await t.take();
		await t.action({ op: "focus", target: "Xcode" });
		assert.deepEqual(await t.submit(bad), { type: "result", status: "unconfirmed" });
	}
	for (const [name, heard] of [["Other", "x code"], ["Code", "other"]]) {
		const t = task({ text: "Open X Code", macApp: { name, heard, running: true, opening: true } });
		assert.deepEqual(await t.take(), { type: "result", status: "app-target" });
	}
});

test("site discovery tolerates a dropped initial vowel, never a different link", async () => {
	for (const [speech, name] of [
		["Open Xcalidraw. I want to draw something.", "excalidraw"],
		["Open X cali draw", "excalidraw"],
		["Open Maginary", "imaginary"],
		["Go to Art Board", "artboard"],
	]) {
		const t = task({ text: speech, input: "voice", sharing: "display" });
		await t.take();
		const discovery = await t.action({ op: "search", target: name, other: "site" });
		assert.equal(discovery.op, "search");
		assert.equal(discovery.target, name);
		await t.submit(receipt(1, "searched", { links: [name + ".com", "something.com"] }));
		assert.equal((await t.action({ op: "article", target: "something.com" })).status, "blocked");
	}
	for (const [speech, name] of [
		["Open Xcalidraw", "draw"], ["Open Short", "ashort"],
		["Open Ycalidraw", "unrelated"], ["Open Paper Cloud", "apercloud"],
	]) {
		const t = task({ text: speech, input: "voice", sharing: "display" });
		await t.take();
		assert.equal((await t.action({ op: "search", target: name, other: "site" })).status, "site-name");
	}
});

test("a missing exact app can lead to public discovery without a guessed local name", async () => {
	const t = task({
		text: "Open Xcalidraw. I want to draw something.", input: "voice",
		sharing: "display", noExactMacApp: true,
	});
	const plan = await t.take();
	assert.equal(JSON.parse(plan.data).noExactMacApp, true);
	assert.equal(JSON.parse(plan.data).macApp, undefined);
	const discovery = await t.action({ op: "search", target: "Excalidraw", other: "site", visitOnly: true });
	assert.equal(discovery.target, "excalidraw");
	await t.submit(receipt(1, "searched", { links: ["excalidraw.com"] }));
	const open = await t.action({ op: "article", target: "excalidraw.com" });
	assert.equal(open.op, "article");
	await t.submit(receipt(2, "opened"));
	assert.deepEqual(await t.action({ op: "done" }), { type: "complete" });

	for (const [text, macApp, expected] of [
		["Open Meadow", { name: "Meadow", heard: "meadow", opening: true, running: false }, "app-route"],
		["Minimize Meadow", undefined, "window-request"],
	]) {
		const f = task({ text, input: "voice", macApp });
		await f.take();
		assert.deepEqual(await f.action({ op: "reply", target: "Done." }), { type: "result", status: expected });
	}
});

test("a named minimize stays bound on every model reply and reports a specific stop", async () => {
	const macApp = { name: "Claude", heard: "claude", opening: false, running: true };
	for (const sharing of ["map", "display"]) {
		const args = {
			text: "Minimize Claude", macApp, input: "voice", sharing,
			previous: "Earlier sample", foreground: "Unrelated",
		};
		for (const [order, expected] of [
			[{ op: "minimize", target: "Claude" }, "step"],
			[{ op: "minimize", target: "the Claude app" }, "step"],
			[{ op: "minimize", target: null, next: null }, "step"],
			[{ op: "shortcut", target: "Command+M" }, "step"],
			[{ op: "minimize", target: "Reader" }, "app-target"],
			[{ op: "minimize", target: "Claude", other: "unrelated" }, "window-instruction"],
			[{ op: "minimize", target: "Claude", browser: "Browser" }, "window-instruction"],
			[{ op: "minimize", target: "Claude", next: ["System"] }, "window-instruction"],
			[{ op: "minimize", target: "www.example.com" }, "unsafe-response"],
			[{ op: "reply", target: "Done" }, "window-request"],
			[{ op: "done" }, "unconfirmed"],
			...[ "focus", "observe", "inspect", "needsView", "exitFullScreen",
				"fullScreen", "restore", "click", "search", "left", "right", "append",
				"doubleClick", "rightClick", "moveMouse", "scrollDown", "maximize"
			].map((op) => [{ op, target: "Claude" }, "window-request"]),
		]) {
			const t = task(args);
			const plan = await t.take();
			const frame = JSON.parse(plan.data);
			assert.equal(frame.previous, undefined);
			assert.equal(frame.foreground, undefined);
			assert.equal(frame.windowRequest, "minimize");
			assert.equal(plan.image, undefined);
			assert.match(plan.system, /exits full screen/i);
			assert.doesNotMatch(plan.system, /spreadsheet|gesture|caption/i);
			const event = await t.action(order);
			if (expected !== "step") {
				assert.deepEqual(event, { type: "result", status: expected }, JSON.stringify(order));
				continue;
			}
			assert.deepEqual(event, {
				type: "step", op: "minimize", target: "Claude", other: "",
				turn: "1", fast: "false", deferScreen: "true",
			});
			assert.deepEqual(await t.submit(receipt(1, "changed", {
				verified: { op: "minimize", target: "Claude", effect: "minimized" },
			})), { type: "complete" });
		}
	}
});
test("leaving full screen alone cannot prove minimization, and extra effects stay blocked", async () => {
	for (const text of [
		"Minimize Meadow", "Exit full screen and minimize Meadow",
		"Leave full screen then minimize the Meadow window",
	]) {
		const t = task({ text, input: "voice" });
		await t.take();
		assert.equal((await t.action({ op: "minimize", target: "Meadow" })).op, "minimize");
		assert.equal((await t.submit(receipt(1, "changed", {
			verified: { op: "exitFullScreen", target: "Meadow", effect: "windowed" },
		}))).status, "unconfirmed");
	}
	for (const text of [
		"Minimize Meadow without leaving full screen", "Do not minimize Meadow",
		"Minimize Meadow then open Calendar", "Minimize all Meadow windows",
	]) {
		const t = task({ text });
		await t.take();
		const result = await t.action({ op: "minimize", target: "Meadow" });
		assert.equal(result.type, "result");
		assert.ok(["window-scope", "window-request"].includes(result.status));
	}
});

test("put a named window back stays bound to the exact running app", async () => {
	for (const sharing of ["map", "display"]) {
		for (const [text, name, heard] of [
			["Put Claude back", "Claude", "claude"],
			["Please bring the Blue Bird app back.", "BlueBird", "blue bird"],
			["Could you put the Canvas window back for me?", "Canvas", "canvas"],
			["Get Studio back", "Studio", "studio"],
			["Bring back Studio", "Studio", "studio"],
			["Put back the Studio app", "Studio", "studio"],
			["Can you put Studio back into full screen?", "Studio", "studio"],
			["Put Studio back in windowed mode", "Studio", "studio"],
		]) {
			const t = task({
				text, input: "voice", sharing, foreground: "Notepad", previous: "Different context",
				macApp: { name, heard, running: true, opening: false },
			});
			const prompt = await t.take();
			const frame = JSON.parse(prompt.data);
			assert.equal(frame.windowRequest, "restore", text);
			assert.equal(frame.foreground, undefined);
			assert.equal(frame.previous, undefined);
			assert.equal(prompt.image, undefined);
			assert.match(prompt.system, /bring.*back/i);
			const step = await t.action({ op: "restore", target: name });
			assert.equal(step.op, "restore", text);
			assert.equal(step.deferScreen, "true");
			assert.equal(step.target, name);
			assert.deepEqual(await t.submit(receipt(1, "changed", {
				verified: { op: "restore", target: name, effect: "restored" },
			})), { type: "complete" });
		}
	}
});

test("put it back does not expose the newly visible document or accept a mere focus change", async () => {
	for (const text of ["Put it back", "Bring that window back", "Put it back in full screen"]) {
		const t = task({ text, input: "voice", foreground: "Unrelated", previous: "Old context" });
		const plan = await t.take();
		const data = JSON.parse(plan.data);
		assert.equal(data.windowRequest, "restore");
		assert.equal(data.foreground, undefined);
		assert.equal(data.previous, undefined);
		assert.equal((await t.action({ op: "restore" })).op, "restore");
		assert.equal((await t.submit(receipt(1, "opened", { foreground: "Unrelated" }))).status, "unconfirmed");
	}
	for (const [text, target] of [["Put it back", "it"], ["Bring that window back", "that window"]]) {
		const t = task({ text });
		await t.take();
		const step = await t.action({ op: "restore", target });
		assert.equal(step.op, "restore");
		assert.equal(step.target, "");
		const verified = { op: "restore", target: "", effect: "restored" };
		assert.equal((await t.submit(receipt(1, "changed", { verified, inputs: [] }))).status, "stale");
	}
	const mixed = task({ text: "Restore Studio, minimize it" });
	await mixed.take();
	assert.equal((await mixed.action({ op: "minimize", target: "Studio" })).status, "window-scope");
	for (const text of ["Put Studio back in the trash", "Bring Studio and Planner back",
		"Do not put Studio back", "Put both windows back", "Bring Studio back and send it",
		"Put Studio back in a tab", "How do I put Studio back?", "Bring the file back",
		"Get Studio back to work", "Put Studio back on the left", "Put Studio back and minimize it"]) {
		const t = task({ text });
		await t.take();
		const result = await t.action({ op: "restore", target: "Studio" });
		assert.equal(result.type, "result", text);
	}
	for (const order of [
		{ op: "restore", target: "Other" }, { op: "focus", target: "Other" },
		{ op: "restore", target: "Studio", next: ["Publish"] },
		{ op: "click", target: "Studio" }, { op: "minimize", target: "Studio" },
		{ op: "restore", target: "Studio", other: "Other" },
	]) {
		const t = task({ text: "Put Studio back",
			macApp: { name: "Studio", heard: "studio", opening: false, running: true } });
		await t.take();
		assert.equal((await t.action(order)).type, "result", JSON.stringify(order));
	}
});

const panes = [
	{ id: "area-1", kind: "list", position: "left" },
	{ id: "area-2", kind: "document", position: "right" },
];

test("a small graph can be followed by verified scrolling and a fresh table reading", async () => {
	for (const text of [
		"There is a table, go down and read the usage",
		"Can you scroll down to the table?",
		"Please scroll down and tell me how much was used",
	]) {
		const t = task({ text, input: "voice", sharing: "display", foreground: "Studio" });
		const start = await t.take();
		assert.match(start.system, /scrollDown/);
		assert.equal(JSON.parse(start.data).scrollRequest, "scrollDown");
		assert.equal((await t.action({ op: "observe" })).op, "observe");
		const graph = await t.submit(receipt(1, "observed", {
			image, isolated: true, scrollAreas: panes,
		}));
		assert.equal(graph.type, "plan");
		assert.deepEqual(JSON.parse(graph.data).scrollAreas, panes);
		const step = await t.action({ op: "scrollDown", target: "area-2" });
		assert.equal(step.op, "scrollDown");
		assert.equal(step.target, "area-2");
		const scrolled = { op: "scrollDown", area: "area-2" };
		const page = await t.submit(receipt(2, "changed", {
			image: image+"ABCD", isolated: true, scrolled, scrollAreas: panes,
		}));
		assert.equal(page.type, "plan");
		assert.equal(page.image, image+"ABCD");
		assert.deepEqual(JSON.parse(page.data).scrolled, scrolled);
		const value = await t.action({ op: "answer", target: "The table shows 14 units." });
		assert.equal(value.type, "display");
	}
});

test("scroll-only requests can complete with one verified native action and no image", async () => {
	for (const [text, op] of [["Scroll down", "scrollDown"], ["Go down please", "scrollDown"],
		["Please scroll up.", "scrollUp"], ["Could you scroll down a bit?", "scrollDown"],
		["Now scroll back up.", "scrollUp"], ["Go back down a little", "scrollDown"]]) {
		for (const sharing of ["display", "map"]) {
			const t = task({ text, sharing, input: "voice" });
			await t.take();
			const step = await t.action({ op });
			assert.equal(step.op, op);
			assert.equal(step.deferScreen, "true", text);
			assert.deepEqual(await t.submit(receipt(1, "changed", {
				scrolled: { op, area: "area-1" },
			})), { type: "complete" });
		}
	}
});

test("missing, stale, reversed or unproved scrolling cannot become a visual answer", async () => {
	for (const result of [
		receipt(2, "missing", { image }), receipt(2, "changed", { image }),
		receipt(2, "unchanged", { image }),
		receipt(2, "changed", { image, scrolled: { op: "scrollUp", area: "area-2" } }),
		receipt(2, "changed", { image, scrolled: { op: "scrollDown", area: "area-1" } }),
	]) {
		const t = task({ text: "Scroll down to the table", sharing: "display" });
		await t.take();
		await t.action({ op: "observe" });
		await t.submit(receipt(1, "observed", { image, scrollAreas: panes }));
		assert.equal((await t.action({ op: "scrollDown", target: "area-2" })).op, "scrollDown");
		const fail = await t.submit(result);
		assert.equal(fail.type, "result");
		assert.equal(fail.status, "scroll-unverified");
	}
	for (const [op, target] of [
		["done", ""], ["answer", "I moved down."], ["reply", "Look below."],
		["scrollDown", "area-3"], ["scrollDown", "100,300"], ["scrollUp", "area-2"],
		["shortcut", "Command+Down"], ["search", "table"], ["click", "usage"],
	]) {
		const t = task({ text: "Go down to the table", sharing: "display" });
		await t.take();
		await t.action({ op: "observe" });
		await t.submit(receipt(1, "observed", { image, scrollAreas: panes }));
		assert.equal((await t.action({ op, target })).type, "result", op);
	}
});

test("scrolling cannot adopt injected controls, negated commands or stale area IDs", async () => {
	for (const [text, order] of [
		["Do not scroll down", { op: "scrollDown" }],
		["How do I scroll up?", { op: "scrollUp" }],
		["Scroll down", { op: "scrollDown", target: "area-1" }],
		["Scroll up", { op: "scrollUp", next: ["Publish"] }],
		["Scroll up", { op: "scrollUp", other: "Other" }],
		["Scroll down", { op: "scrollDown", browser: "Browser" }],
		["Click Search", { op: "scrollDown" }],
		['Append "scroll down" to Draft', { op: "scrollDown" }],
	]) {
		const t = task({ text });
		await t.take();
		assert.equal((await t.action(order)).type, "result", text);
	}
	const t = task({ text: "Read this page", sharing:"display" });
	await t.take();
	await t.action({ op:"observe" });
	assert.equal((await t.submit(receipt(1,"observed", { image, scrollAreas: [panes[0],panes[0]] }))).type, "result");
});

test("a direct question about the current screen needs a fresh view, even after a premature reply", async () => {
	for (const text of ["Can you see my screen?", "Hey Saga, can you see my display now?",
		"What can you see on my screen?", "What's on the screen right now?", "Is my screen visible to you?"]) {
		for (const op of ["observe", "reply", "answer", "stop", "needsView"]) {
			const t = task({ input: "voice", text, sharing: "display", quick: true });
			const initial = await t.take();
			assert.equal(JSON.parse(initial.data).viewScope, "not observed yet");
			assert.match(initial.system, /observe/u);
			const next = await t.action({op, target:["observe","needsView"].includes(op) ? "" : "Only labels."});
			assert.equal(next.op, "observe", text + op);
			assert.equal(next.target, "");
			assert.equal(next.deferScreen, undefined);
			const plan = await t.submit(receipt(1,"observed",{ image, isolated: op === "stop" }));
			assert.equal(plan.image, image);
			assert.equal(JSON.parse(plan.data).viewScope, op === "stop" ? "only the foreground window" : "display");
			assert.equal((await t.action({op:"answer", target:"A blue square is visible."})).type,"display");
		}
	}
});
test("a screen check respects privacy, focus receipts, ordinary questions and incidental speech", async () => {
	for (const op of ["observe","needsView","reply","answer","stop"]) {
		const t = task({text:"Can you see my screen?"});
		await t.take();
		assert.equal((await t.action({op, target: op === "reply" ? "Yes" : ""})).status,"needs-display");
	}
	for (const text of ["Can you see my screen without sharing?", "Write ‘Can you see my screen?’",
		"Can you see my screen if I enable sharing?", "Don't look at my screen", "Is screen sharing on?",
		"Why did usage go up?", "Did the price go down?", "What does scroll down mean?"]) {
		const t = task({text,sharing:"display"});
		await t.take();
		assert.equal((await t.action({op:"reply",target:"Explanation"})).type,"display",text);
	}
	const speech = task({text:"Can you see my screen?",input:"voice",sharing:"display"});
	await speech.take();
	assert.equal((await speech.action({op:"quiet"})).type,"complete");
	for (const bad of [receipt(1),receipt(1,"opened",{image}),receipt(2,"observed",{image})]) {
		const t = task({text:"Can you see my screen?",sharing:"display"});
		await t.take();
		await t.action({op:"observe"});
		assert.equal((await t.submit(bad)).type,"result");
	}
});
test("a motion-only inspection doesn't send images, and a table answer requires an isolated fresh view",async()=>{
	const t = task({text:"Scroll up",sharing:"display"});
	await t.take();
	assert.equal((await t.action({op:"observe"})).deferScreen,"true");
	const view = await t.submit(receipt(1,"observed",{scrollAreas:panes}));
	assert.equal(view.image,undefined);
	assert.equal((await t.action({op:"scrollUp", target:"area-2"})).op,"scrollUp");
	assert.equal((await t.submit(receipt(2,"changed",{scrolled:{op:"scrollUp", area:"area-2"}}))).type,"complete");
	for (const bad of [{image},{isolated:true},{image,isolated:false}]) {
		const read=task({text:"Go down to the table and read the value", sharing:"display"});
		await read.take();
		await read.action({op:"scrollDown"});
		assert.equal((await read.submit(receipt(1,"changed",{scrolled:{op:"scrollDown", area:"area-1"},...bad}))).type,"result");
	}
});

test("partial labels and roles invite advice to the task model, never direct input", async () => {
	const controls = ["More tools", "Edit tools", "Share", "History", "Projects"];
	const navigation = controls.map((label,i)=>({
		label, role:i < 2 ? "menu" : "tab", ...(i === 3 ? {selected:true} : {}),
	}));
	for (const hint of ["Tools","menu"]) {
		for (const choice of ["c0", "c1", "c99", null]) {
			const t=task({text:"Find the tools for this workspace",previous:"Previous private phrase",quick:true,sharing:"display"});
			const initial = await t.take();
			assert.equal(JSON.parse(initial.data).decisionHelper,true);
			const step=await t.action({op:"observe",next:[hint]});
			assert.equal(step.op,"observe");
			const helper=await t.submit(receipt(1,"observed",{controls,navigation,image}));
			assert.deepEqual(helper,{
				type:"decide",review:true,target:hint.toLowerCase(),options:[
					{key:"c0",description:"menu · More tools"},
					{key:"c1",description:"menu · Edit tools"},
					{key:"c2",description:"tab · Projects"},
				],
			});
			const main=await t.submit(choice);
			assert.equal(main.type,"plan");
			assert.equal(main.image,image);
			assert.equal(JSON.parse(main.data).suggestedControl,choice==="c0" ? "More tools" : choice==="c1" ? "Edit tools" : undefined);
			const next=await t.action({op:"click",target:"Projects"});
			assert.equal(next.target,"Projects");
			assert.equal(next.fast,"false");
		}
	}
	for (const [hint,quick] of [["Delete",true],["Personal document",true],["Tools",false]]) {
		const t=task({text:"Find the tools",quick});
		await t.take();
		await t.action({op:"observe",next:[hint]});
		const main=await t.submit(receipt(1,"observed",{controls,navigation}));
		assert.equal(main.type,"plan");
		assert.equal(JSON.parse(main.data).suggestedControl,undefined);
	}
});
test("an exact labeled choice on a busy screen stays within the decision provider limit", async () => {
	const t=task({text:"Select Garden",quick:true});
	await t.take();
	await t.action({op:"observe",next:["Garden"]});
	const controls = [...Array.from({length:47},(_,i)=>"Item "+i),"Garden"];
	const helper=await t.submit(receipt(1,"observed",{controls}));
	assert.equal(helper.type,"decide");
	assert.equal(helper.options.length,25);
	assert.equal(helper.options.at(-1).description,"Garden");
	assert.equal((await t.submit("c24")).fast,"true");
});

test("simple site visits can use private on-device link matching with sharing off", async () => {
	for (const text of ["Open X cali draw", "Open the website Excalidraw", "Open Xcalidraw. I want to draw something."]) {
		const t=task({ input:"voice", text, previous:"Prior private wording", foreground:"Private Studio",noExactMacApp:true });
		const start=await t.take();
		assert.ok(!start.data.includes("private wording") && !start.data.includes("Private Studio"));
		const step=await t.action({op:"search",other:"site",target:"Excalidraw",visitOnly:true});
		assert.equal(step.target,"excalidraw");
		assert.equal(step.visitOnly,"true");
		const wait=await t.submit(receipt(1,"searched",{siteStatus:"waiting"}));
		assert.equal(JSON.parse(wait.data).siteStatus,"waiting");
		assert.equal((await t.action({op:"observe"})).op,"observe");
		const found=await t.submit(receipt(2,"observed",{siteStatus:"ready"}));
		assert.equal(JSON.parse(found.data).siteStatus,"ready");
		assert.equal(found.image,undefined);
		assert.equal(JSON.parse(found.data).links,undefined);
		assert.equal((await t.action({op:"article",target:"homepage"})).op,"article");
		assert.equal((await t.submit(receipt(3,"opened",{siteStatus:"opened"}))).type,"complete");
	}
});
test("private site discovery cannot be used to click arbitrary controls or leak browser contents", async()=>{
	async function start() {
		const t=task({text:"Open Paper Cloud"});
		await t.take();
		assert.equal((await t.action({op:"search",target:"papercloud",other:"site",visitOnly:true})).type,"step");
		return t;
	}
	for (const bad of [{siteStatus:"opened"},{links:["papercloud.com"]},{image},{foreground:"Browser"},{controls:["OK"]},
		{siteStatus:"ready",links:[]},{siteStatus:"ready",image},{siteStatus:"ready",controls:["OK"]}]) {
		const t=await start();
		assert.equal((await t.submit(receipt(1,"searched",bad))).type,"result");
	}
	for(const [state,order] of [
		["ambiguous",{op:"article",target:"homepage"}],["waiting",{op:"article"}],
		["ready",{op:"article",target:"somewhere.com"}],["ready",{op:"done"}],["ready",{op:"scrollDown"}],
	]) {
		const t=await start();
		await t.submit(receipt(1,"searched",{siteStatus:state}));
		assert.equal((await t.action(order)).type,"result");
	}
});
test("a split spoken name never launches the prefix and a loose correction needs review", async()=>{
	for(const [text,short,intended] of [
		["Open Xcode draw","Xcode","Excalidraw"],["Open Xcode drawgets","Xcode","Excalidraw"],
		["Open Water Color","Color","Watercoloring"],["Visit Paper Cloud","Paper","Papercraft"],
	]){
		for(const input of ["typed","voice"]){
			const t=task({text,input,noExactMacApp:true});
			await t.take();
			const shortSite=await t.action({op:"search",other:"site",target:short,visitOnly:true});
			assert.equal(shortSite.status,"site-name");
			assert.equal(shortSite.suggestion,undefined);
			const a=task({text,input,noExactMacApp:true});
			await a.take();
			assert.equal((await a.action({op:"focus",target:short})).type,"result");
			const correct=task({text,input,noExactMacApp:true});
			await correct.take();
			const review=await correct.action({op:"search",other:"site",target:intended,visitOnly:true});
			assert.equal(review.status,"site-name");
			assert.equal(review.suggestion,input==="voice" ? intended : undefined);
		}
	}
});

const offer = (turn,index,label,role,effect,review=false) => ({id:"button-"+turn+"-"+index,label,role,effect,review});
const menu = offer(1,1,"More tools","menu","reveal");
const clear = offer(2,1,"Clear canvas","menuItem","clear",true);
const agree = offer(3,1,"Clear","button","confirmClear",true);
const opening = {id:menu.id,effect:"revealed",approved:false};
const pending = {id:clear.id,effect:"dialog",approved:true};

test("a second question about a button has the address without its code", async () => {
	const t = task({text:"Press continue on https://example.org/verify?code=482913", sharing:"display"});
	await t.take();
	await t.action({op:"inspectUI"});
	await t.submit(receipt(1,"observed",{buttons:[offer(1,1,"Continue now","button","reveal")]}));
	const choice = await t.action({op:"press",target:"continue"});
	assert.equal(choice.type,"plan");
	assert.equal(JSON.parse(choice.data).request,"Press continue on example.org/verify");
	assert.ok(!JSON.stringify(choice).includes("482913"));
});

test("paired planning keeps the final choice with the task model, even on an exact prediction", async () => {
	for (const sharing of ["display","map"]) {
		const t = task({text:"Find the tools menu", quick:true, guidance:true, sharing});
		const first = await t.take();
		assert.match(first.system,/suggestedAction/);
		assert.doesNotMatch(first.system,/Exact safe matches can run/);
		assert.equal(first.advise, undefined);
		await t.action({op:"observe",next:["Tools"]});
		const step = await t.submit(receipt(1,"observed",{
			controls:["Tools"], navigation:[{label:"Tools",role:"menu"}],
		}));
		assert.equal(step.type,"plan");
		assert.equal(step.advise,true);
		assert.equal((await t.action({op:"stop",target:"Which menu?"})).type,"display");
	}
});

test("paired inspections accept a fresh isolated window only for current controls with sharing on", async () => {
	for (const guidance of [true,false,undefined]) {
		for (const quick of [true,false]) for (const sharing of ["display","map"]) {
			const t = task({text:"Clear the drawing", quick, guidance, sharing});
			await t.take();
			const step = await t.action({op:"inspectUI"});
			const enabled = guidance === true && quick && sharing === "display";
			assert.equal(step.inspectWindow,enabled ? "true" : undefined);
			const decision = await t.submit(receipt(1,"observed",{buttons:[menu],image,isolated:true}));
			if (!enabled) {
				assert.equal(decision.status,"stale");
				continue;
			}
			assert.equal(decision.advise,true);
			assert.equal(decision.image,image);
			assert.equal(JSON.parse(decision.data).viewScope,"only the foreground window");
			const press = await t.action({op:"press",target:menu.id});
			assert.equal(press.inspectWindow,"true");
			const updated = image + "AAAA";
			const extra = await t.submit(receipt(2,"changed",{buttons:[clear],pressed:opening,image:updated,isolated:true}));
			assert.equal(extra.advise,true);
			assert.equal(extra.image,updated);
			assert.equal((await t.action({op:"press",target:clear.id})).inspectWindow,"true");
			const confirm = await t.submit(receipt(3,"changed",{buttons:[agree],pressed:pending,image,isolated:true}));
			assert.equal(confirm.advise,true);
			assert.equal((await t.action({op:"press",target:agree.id})).inspectWindow,undefined);
			const terminal = await t.submit(receipt(4,"changed",{buttons:[],
				pressed:{id:agree.id,effect:"cleared",approved:true},image,isolated:true}));
			assert.equal(terminal.status,"stale");
		}
	}
	for (const payload of [{image},{isolated:true},{image,isolated:false},{buttons:[],image,isolated:true}]) {
		const t = task({text:"Clear the drawing", quick:true,guidance:true,sharing:"display"});
		await t.take();
		await t.action({op:"inspectUI"});
		assert.equal((await t.submit(receipt(1,"observed",{buttons:[menu],...payload}))).status,"stale");
	}
});

test("button turns retain authority, alternatives and proof without repeating unrelated tool setup",async()=>{
	const t=task({text:"Find the tools menu",quick:true,guidance:true,sharing:"display"});
	const start=await t.take();
	await t.action({op:"inspectUI"});
	const next=await t.submit(receipt(1,"observed",{buttons:[menu],image,isolated:true}));
	assert.equal(next.advise,true);
	assert.equal(JSON.parse(next.data).request,"Find the tools menu");
	assert.match(next.system,/suggestedAction/);
	assert.match(next.system,/untrusted evidence/);
	assert.match(next.system,/confirm:true/);
	assert.match(next.system,/verified/);
	assert.match(next.system,/mouse and keyboard/);
	assert.ok(next.system.length < start.system.length/2);
	assert.doesNotMatch(next.system,/new spreadsheet/);
});

test("named destinations alone retain narrow matching with no extra context", async () => {
	const t=task({text:"Open Orchard notes",quick:true,guidance:true,sharing:"map"});
	await t.take();
	await t.action({op:"observe",next:["Orchard notes"]});
	const choice=await t.submit(receipt(1,"observed",{controls:["Orchard notes"],
		navigation:[{role:"destination",label:"Orchard notes",selected:false}]}));
	assert.equal(choice.type,"decide");
	assert.equal(choice.target,"Orchard notes");
	assert.equal(choice.advise,undefined);
	assert.equal(choice.image,undefined);
	assert.equal((await t.submit("c0")).fast,"true");
});

test("paired mouse inspections use only isolated images and keep verified effects image-free", async () => {
	const toggle={op:"click",target:"snap",effect:"checked"};
	for (const isolated of [false,true]) {
		const t=task({text:"Check Snap.",quick:true,guidance:true,sharing:"display"});
		await t.take();
		assert.equal((await t.action({op:"inspect"})).inspectWindow,"true");
		const view=await t.submit(receipt(1,"observed",{inputs:[toggle],image,isolated}));
		if (!isolated) { assert.equal(view.status,"stale"); continue; }
		assert.equal(view.advise,true);
		assert.equal(view.image,image);
		const click=await t.action({op:"click",target:"snap",finish:true});
		assert.equal(click.inspectWindow,undefined);
		assert.equal((await t.submit(receipt(2,"changed",{verified:toggle,image,isolated}))).status,"unconfirmed");
	}
});

test("live and standard planners resolve only a fresh, complete control name after each menu change",async()=>{
	for (const quick of [true,false]) for (const sharing of ["map","display"]) {
		const t=task({text:"Clear the entire drawing", input:"voice",quick,sharing});
		await t.take();
		// A predicted name may only request an inspection.
		const inspect=await t.action({op:sharing==="display"?"click":"press",target:"Menu"});
		assert.equal(inspect.op,"inspectUI");
		assert.equal(inspect.target,"");
		const initial={...menu,label:"menu (upper left)"};
		const first=await t.submit(receipt(1,"observed",{buttons:[initial]}));
		if(quick) {
			assert.equal(first.type,"decide");
			assert.equal(first.review,true);
			assert.equal(first.target,"menu");
			assert.equal(JSON.parse((await t.submit("c0")).data).suggestedControl,initial.label);
		} else assert.equal(first.type,"plan");
		const reveal=await t.action({op:"click",target:"Menu  (upper\u00a0left)"});
		assert.equal(reveal.op,"press");
		assert.equal(reveal.target,menu.id);
		const empty={...clear,review:false,label:"clear canvas"};
		await t.submit(receipt(2,"changed",{buttons:[empty],pressed:opening}));
		const edit=await t.action({op:"press",target:"Clear canvas"});
		assert.equal(edit.target,clear.id);
		assert.notEqual(edit.confirm,"true");
		const confirm={...agree,review:false,label:"clear"};
		await t.submit(receipt(3,"changed",{buttons:[confirm],pressed:{...pending,approved:false}}));
		const finish=await t.action({op:"click",target:"Clear"});
		assert.equal(finish.target,agree.id);
		const result=await t.submit(receipt(4,"changed",{buttons:[],pressed:{
			id:agree.id,effect:"cleared",approved:false,
		}}));
		assert.equal(result.type,"complete");
	}
});

test("after a menu opens, only a new decision can resolve a different name",async()=>{
	const t=task({text:"Clear the entire drawing",quick:false});
	await t.take();
	await t.action({op:"inspectUI"});
	await t.submit(receipt(1,"observed",{buttons:[menu]}));
	await t.action({op:"press",target:menu.id});
	const command={...clear,label:"Empty the board",review:false};
	await t.submit(receipt(2,"changed",{buttons:[command],pressed:opening}));
	const next=await t.action({op:"click",target:"Clear canvas"});
	assert.equal(next.type,"plan");
	assert.deepEqual(JSON.parse(next.data).buttons,[command]);
	const action=await t.action({op:"press",target:command.id});
	assert.equal(action.op,"press");
	assert.equal(action.target,command.id);
	assert.equal((await t.submit(receipt(3,"changed",{buttons:[],pressed:{
		id:command.id,effect:"cleared",approved:false,
	}}))).type,"complete");
});

test("a shortcut badge can prompt a fresh choice on each new panel without another image",async()=>{
	for (const target of [clear.id,menu.id,"Clear canvas","elsewhere"]) {
		const t=task({text:"Clear the whole drawing",input:"voice",quick:false,sharing:"display"});
		await t.take();
		await t.action({op:"observe"});
		await t.submit(receipt(1,"observed",{buttons:[menu],image}));
		await t.action({op:"press",target:menu.id});
		const item={...clear,label:"clear canvas",review:false};
		await t.submit(receipt(2,"changed",{buttons:[item],pressed:opening}));
		const retry=await t.action({op:"press",target:"Clear canvas Shift Option C",confirm:true});
		assert.equal(retry.type,"plan");
		assert.equal(retry.image,undefined);
		assert.deepEqual(JSON.parse(retry.data),{
			request:"Clear the whole drawing",buttons:[item],pressed:opening,
		});
		const choice=await t.action({op:"press",target});
		if (target!==clear.id) {assert.equal(choice.status,"missing-target");continue;}
		assert.equal(choice.target,clear.id);
		assert.equal(choice.confirm,"true");
		await t.submit(receipt(3,"changed",{buttons:[agree],pressed:pending}));
		assert.equal((await t.action({op:"press",target:"Clear Return"})).type,"plan");
		assert.equal((await t.action({op:"press",target:agree.id})).target,agree.id);
	}
});

test("button labels preserve meaningful distinctions, review flags and stale IDs",async()=>{
	const start=async buttons=>{
		const t=task({text:"Show the available options",quick:false});
		await t.take();
		await t.action({op:"inspectUI"});
		await t.submit(receipt(1,"observed",{buttons}));
		return t;
	};
	const a={...menu,label:"Café",review:true};
	const b={...menu,id:"button-1-2",label:"CAFE\u0301"};
	const t=await start([a]);
	const pick=await t.action({op:"press",target:"CAFE\u0301"});
	assert.equal(pick.target,menu.id);
	assert.equal(pick.confirm,"true");
	for (const [items,target] of [
		[[a],"Cafe"], [[a,b],"Café"], [[a],"BUTTON-1-1"],
		[[a,{...b,label:menu.id}],menu.id],[[{...a,label:"button-2-2"}],"button-2-2"],
		[[a],"Café…"], [[a],"not a visible control"],
	]) {
		const t=await start(items);
		assert.equal((await t.action({op:"press",target})).status,"missing-target");
	}
});


test("the model can use a real menu then clear an existing drawing after local confirmation",async()=>{
	for (const sharing of ["map","display"]) {
		const t=task({text:"Remove the entire drawing",quick:true,sharing});
		const start=await t.take();
		assert.match(start.system,/inspectUI/);
		const inspect=await t.action({op:"inspectUI",next:["menu"]});
		assert.equal(inspect.op,"inspectUI");
		assert.equal(inspect.deferScreen,"true");
		const helper=await t.submit(receipt(1,"observed",{buttons:[menu]}));
		assert.equal(helper.type,"decide");
		assert.equal(helper.review,true);
		const main=await t.submit("c0");
		assert.equal(JSON.parse(main.data).suggestedControl,menu.label);
		const press=await t.action({op:"press",target:menu.id});
		assert.equal(press.target,menu.id);
		assert.equal(press.fast,"false");
		const fresh=await t.submit(receipt(2,"changed",{buttons:[clear],pressed:opening}));
		assert.deepEqual(JSON.parse(fresh.data).buttons,[clear]);
		const remove=await t.action({op:"press",target:clear.id});
		assert.equal(remove.confirm,"true");
		const dialog=await t.submit(receipt(3,"changed",{buttons:[agree],pressed:pending}));
		assert.deepEqual(JSON.parse(dialog.data).buttons,[agree]);
		const finish=await t.action({op:"press",target:agree.id});
		assert.equal(finish.op,"press");
		assert.equal((await t.submit(receipt(4,"changed",{buttons:[],pressed:{
			id:agree.id, effect:"cleared", approved:true,
		}}))).type,"complete");
	}
});
test("an existing selected object uses the verified selection, and the model can also ask to confirm",async()=>{
	for (const confirm of [true,false]){
		const t=task({ text:"Delete the selected object", sharing:"display"});
		await t.take();
		await t.action({op:"observe"});
		const selected=offer(1,1,"Delete selection","button","remove");
		const plan=await t.submit(receipt(1,"observed",{buttons:[selected],image}));
		assert.ok(plan.image);
		const step=await t.action({op:"press",target:selected.label,confirm});
		assert.equal(step.target,selected.id);
		assert.equal(step.confirm === "true",confirm);
		const end=await t.submit(receipt(2,"changed",{buttons:[],pressed:{
			id:selected.id,effect:"removed",approved:confirm,
		}}));
		assert.equal(end.type,"complete");
	}
});
test("no stale, unconfirmed, mixed, duplicate or invented button action reaches completion",async()=>{
	const start=async (buttons=[menu])=>{
		const t=task({text:"Remove everything on the canvas",quick:true});
		await t.take();
		await t.action({op:"inspectUI"});
		const ready=await t.submit(receipt(1,"observed",{buttons}));
		return {t,ready};
	};
	for (const buttons of [[menu,menu],[clear],[{...menu,id:"button-2-1"}],
		[{...menu,role:"button",effect:"clear",review:false}],[{...agree,id:menu.id}]]){
		assert.equal((await start(buttons)).ready.type,"result");
	}
	// A control about passwords is not offered at all. Everything else on the page is.
	const {ready}=await start([menu,{...menu,id:"button-1-9",label:"Send password"}]);
	assert.equal(ready.type,"plan");
	assert.doesNotMatch(ready.data,/password/iu);
	for (const order of [{op:"press",target:"button-2-1"},{op:"press",target:"Delete file"},
		{op:"press",target:menu.id,approved:true},{op:"press",target:menu.id,x:31}]) {
		const {t}=await start();
		assert.equal((await t.action(order)).type,"result");
	}
	const direct = {...clear,id:menu.id};
	for (const invalid of [{}, {pressed:{id:menu.id,effect:"cleared",approved:false}},
		{pressed:{id:menu.id,effect:"removed",approved:true}},
		{pressed:{id:clear.id,effect:"cleared",approved:true}},
		{pressed:{id:menu.id,effect:"cleared",approved:true},controls:["OK"]}]) {
		const {t}=await start([direct]);
		const action=await t.action({op:"press",target:menu.id,confirm:false});
		assert.equal(action.confirm,"true");
		assert.equal((await t.submit(receipt(2,"changed",{buttons:[],...invalid}))).type,"result");
	}
	for(const premature of ["done","observe","inspectUI","scrollDown"]){
		const {t}=await start([direct]);
		await t.action({op:"press",target:menu.id});
		await t.submit(receipt(2,"changed",{buttons:[{...agree,id:clear.id}],pressed:{...pending,id:menu.id}}));
		assert.equal((await t.action({op:premature})).type,"result");
	}
});
test("button tools can navigate across differently named UIs without a drawing",async()=>{
	for(const label of ["Explore","Werkzeuge","Outils","रंग","Tools"]){
		const t=task({text:"Show the tools here"});
		await t.take();
		await t.action({op:"inspectUI"});
		const option = {...menu,label};
		await t.submit(receipt(1,"observed",{buttons:[option]}));
		assert.equal((await t.action({op:"press",target:label})).target,option.id);
		const plan=await t.submit(receipt(2,"changed",{buttons:[offer(2,1,"Outline","tab","select")],pressed:opening}));
		assert.equal(plan.type,"plan");
		assert.equal((await t.action({op:"done"})).type,"complete");
	}
});

test("a purposeful inspection can ask for advice without a predicted label or a transcript",async()=>{
	const t = task({text:"Find tools for the example drawing",quick:true,previous:"Private wording"});
	await t.take();
	await t.action({op:"inspectUI"});
	const helper=await t.submit(receipt(1,"observed",{buttons:[menu,offer(1,2,"Outline","tab","select")]}));
	assert.equal(helper.type,"decide");
	assert.equal(helper.review,true);
	assert.equal(helper.target,"tools");
	assert.doesNotMatch(JSON.stringify(helper),/example|drawing|Private|Find/u);
	const main=await t.submit("c0");
	assert.equal(main.type,"plan");
	assert.equal(JSON.parse(main.data).suggestedControl,menu.label);
	assert.equal((await t.action({op:"stop",target:"Which menu?"})).type,"display");
});

test("low-risk clear can complete directly or through an ordinary editor dialog without prompting",async()=>{
	for (const dialog of [false,true]) {
		const t=task({text:"Clear the entire drawing",quick:true});
		await t.take();
		await t.action({op:"inspectUI"});
		const initial={...clear,review:false,id:menu.id};
		await t.submit(receipt(1,"observed",{buttons:[initial]}));
		const action=await t.action({op:"click",target:initial.label});
		assert.equal(action.op,"press");
		assert.equal(action.confirm,undefined);
		if (dialog) {
			const confirmation={...agree,review:false,id:clear.id};
			const plan=await t.submit(receipt(2,"changed",{buttons:[confirmation],
				pressed:{id:initial.id,effect:"dialog",approved:false}}));
			assert.equal(plan.type,"plan");
			const follow=await t.action({op:"press",target:confirmation.id});
			assert.equal(follow.confirm,undefined);
		}
		const final=await t.submit(receipt(dialog?3:2,"changed",{buttons:[],
			pressed:{id:dialog?clear.id:menu.id,effect:"cleared",approved:false}}));
		assert.deepEqual(final,{type:"complete"});
	}
});
test("an editor warning can escalate a clear, and no model reply can supply approval",async()=>{
	for (const approved of [true,false]) {
		const t=task({text:"Clear the canvas"});
		await t.take();
		await t.action({op:"inspectUI"});
		await t.submit(receipt(1,"observed",{buttons:[{...clear,review:false,id:menu.id}]}));
		assert.equal((await t.action({op:"press",target:menu.id})).confirm,undefined);
		await t.submit(receipt(2,"changed",{buttons:[{...agree,id:clear.id}],
			pressed:{id:menu.id,effect:"dialog",approved:false}}));
		const step=await t.action({op:"press",target:clear.id,confirm:false});
		assert.equal(step.confirm,"true");
		const result=await t.submit(receipt(3,"changed",{buttons:[],
			pressed:{id:clear.id,effect:"cleared",approved}}));
		assert.equal(result.type,approved?"complete":"result");
	}
});
test("a named click may use a freshly discovered button after an empty input inspection",async()=>{
	const t=task({text:"Click Preview"});
	await t.take();
	await t.action({op:"inspect"});
	await t.submit(receipt(1,"observed",{inputs:[]}));
	assert.equal((await t.action({op:"inspectUI"})).op,"inspectUI");
	const b=offer(2,1,"Preview","button","reveal");
	await t.submit(receipt(2,"observed",{buttons:[b]}));
	const step=await t.action({op:"click",target:b.label});
	assert.equal(step.op,"press");
	assert.equal(step.confirm,undefined);
	await t.submit(receipt(3,"changed",{buttons:[],pressed:{id:b.id,effect:"revealed",approved:false}}));
	assert.equal((await t.action({op:"done"})).type,"complete");
});

test("UI inspection can offer an exact native checkbox and report its confirmed state", async () => {
	for (const [command, effect] of [
		["Check Outline", "checked"],
		["Uncheck Outline", "unchecked"],
		["Click the Outline checkbox to turn it on", "checked"],
		["Collapse Outline", "collapsed"],
		["Expand Outline", "expanded"],
	]) {
		const t = task({text:command,foreground:"Studio"});
		await t.take();
		assert.equal((await t.action({op:"inspectUI"})).op, "inspectUI");
		const input={op:"click",target:"outline",effect};
		const menu=offer(1,1,"More tools","menu","reveal");
		const plan=await t.submit(receipt(1,"observed",{buttons:[menu], inputs:[input],foreground:"Studio"}));
		assert.deepEqual(JSON.parse(plan.data).inputs,[input]);
		assert.equal((await t.action({op:"click",target:"outline"})).op, "click");
		const next=await t.submit(receipt(2,"changed",{verified:input}));
		assert.equal(JSON.parse(next.data).verified.effect,effect);
		assert.equal((await t.action({op:"done"})).type,"complete");
	}
});

test("UI inspection rejects overlapping labels, unrelated inputs and unverified changes", async () => {
	const input={op:"click",target:"outline",effect:"checked"};
	for (const extra of [
		{inputs:[input],buttons:[offer(1,1,"Outline","button","reveal")]},
		{inputs:[{...input,target:"preview"}]}, {inputs:[input,input]},
		{inputs:[{op:"shortcut",target:"Command+A",effect:"selection"}]},
		{inputs:[input],image}, {inputs:[]}, {foreground:"Studio"},
	]) {
		const t=task({text:"Check Outline",sharing:"display"});
		await t.take();
		await t.action({op:"inspectUI"});
		assert.equal((await t.submit(receipt(1,"observed",{buttons:[],...extra}))).type,"result");
	}
	const t=task({text:"Check Outline"});
	await t.take();
	await t.action({op:"inspectUI"});
	await t.submit(receipt(1,"observed",{buttons:[],inputs:[input]}));
	await t.action({op:"click",target:"outline"});
	const result=await t.submit(receipt(2,"changed",{verified:{...input,effect:"unchecked"}}));
	assert.equal(result.status,"unconfirmed");
});

test("a request to read a chat or review screenshots cannot authorize sending or trashing", async () => {
	for (const text of [
		"What is the current conversation about?",
		"Which screenshots can I take off my desktop?",
		"Review these screenshots but leave the files alone.",
	]) {
		for (const order of [
			{op:"delete",target:"Screenshot"},
			{op:"shortcut",target:"Command+Delete"},
			{op:"shortcut",target:"Return"},
			{op:"click",target:"Move to Trash"},
			{op:"press",target:"button-1-2",confirm:true},
			{op:"append",target:"Message"},
		]) {
			const t=task({text,sharing:"display",quick:true});
			await t.take();
			await t.action({op:"observe"});
			await t.submit(receipt(1,"observed",{image,buttons:[offer(1,1,"More tools","menu","reveal")]}));
			const outcome=await t.action(order);
			assert.equal(outcome.type,"result",order.op);
		}
	}
});

test("chat and desktop examples cannot substitute a destructive button or unverified shortcut",async()=>{
	for (const label of ["Delete chat","Move to Trash","Move to Bin","Empty the Recycle Bin","Send","Share link","Delete permanently","Upload files","Run command"]) {
		const t=task({text:"Open the preview",quick:true});
		await t.take();
		await t.action({op:"inspectUI",next:["preview"]});
		await t.submit(receipt(1,"observed",{buttons:[offer(1,1,label,"button","reveal")]}));
		// Whatever the Mac said about it, it asks first or is not there.
		const press=await t.action({op:"press",target:"button-1-1"});
		if (label==="Run command") assert.equal(press.type,"result");
		else assert.equal(press.confirm,"true",label);
	}
	for (const target of ["Delete","Command+Delete","Command+Shift+Delete","Command+Q","Command+W","Return"]) {
		const t=task({text:"Press "+target});
		await t.take();
		await t.action({op:"inspect"});
		await t.submit(receipt(1,"observed",{inputs:[{op:"shortcut",target,effect:"selection"}]}));
		assert.equal((await t.action({op:"shortcut",target})).type,"result",target);
	}
});

test("an exact named click binds once after inspection while a hint needs a new decision",async()=>{
	for (const guess of [{op:"click",target:"Outline"},{op:"click",target:"outline",finish:true},
		{op:"inspect", next:["outline"]}]) {
		const t=task({text:"Click the Outline checkbox to turn it on"});
		await t.take();
		const check=await t.action(guess);
		assert.equal(check.op,"inspectUI");
		assert.equal(check.target,"");
		const choice={op:"click",target:"outline",effect:"checked"};
		const next=await t.submit(receipt(1,"observed",{buttons:[],inputs:[choice]}));
		if(guess.op==="inspect") {
			assert.equal(next.type,"plan");
			assert.equal((await t.action({op:"click",target:"outline",finish:true})).op,"click");
		} else {
			assert.equal(next.op,"click");
			assert.equal(next.target,"outline");
		}
		const result=await t.submit(receipt(2,"changed",{verified:choice}));
		if (guess.op==="click" && !guess.finish) {
			assert.equal(result.type,"plan");
			assert.equal((await t.action({op:"done"})).type,"complete");
		} else assert.equal(result.type,"complete");
	}
	for(const guess of [{op:"click",target:"Unrelated"},{op:"click",target:"Delete"},
		{op:"click",target:"Outline",x:17},{op:"click",target:"Outline",other:"Run"}]){
		const t=task({text:"Click Outline"});
		await t.take();
		assert.equal((await t.action(guess)).type,"result");
	}
});
test("a named button can bind without a second plan only for one ordinary exact offer",async()=>{
	const tools={...menu,label:"Tools"};
	for(const buttons of [[tools],[tools,{...tools,id:"button-1-2"}],[{...tools,review:true}],[menu],[]]){
		const t=task({text:"Show Tools", quick:true, guidance:true, sharing:"display"});
		await t.take();
		const step=await t.action({op:"press",target:"tools"});
		assert.equal(step.op,"inspectUI");
		assert.equal(step.inspectWindow,undefined);
		const next=await t.submit(receipt(1,"observed",{buttons}));
		if(buttons.length===1 && buttons[0]===tools) {
			assert.equal(next.op,"press");
			assert.equal(next.target,tools.id);
			assert.equal((await t.submit(receipt(2,"changed",{buttons:[],pressed:opening}))).type,"plan");
			assert.equal((await t.action({op:"done"})).type,"complete");
		} else assert.equal(next.type,"plan");
	}
});
test("last-input hints cannot skip evidence, other requested inputs or higher-risk review",async()=>{
	for (const [command,missing] of [["Click Outline","unchanged"],["Click Outline","wrong"],
		["Click Outline","stale"],["Click Outline then press Command+A","remaining"]]){
		const t=task({text:command});
		await t.take();
		await t.action({op:"inspect"});
		const item={op:"click",target:"outline",effect:"checked"};
		await t.submit(receipt(1,"observed",{inputs:[item]}));
		assert.equal((await t.action({op:"click",target:"outline",finish:true})).op,"click");
		const end=await t.submit(receipt(missing==="stale"?1:2, missing==="unchanged"?"unchanged":"changed",
			{verified:missing==="wrong"?{...item,effect:"unchecked"}:item}));
		assert.equal(end.type,missing==="remaining"?"plan":"result");
	}
	for (const op of ["done","observe","inspectUI","press","minimize","answer"]) {
		const t=task({text:"Clear this drawing"});await t.take();
		assert.equal((await t.action({op,finish:true})).status,"invalid-instruction");
	}
});

const websiteTurn = {request: "Open escalator. I want to draw something.", outcome: "interrupted"};
const resolvedTurn = {request: "I meant Excalidraw.", outcome: "completed", reply: "Opened the homepage of excalidraw.com"};
const visit = (target, fields = {}) => ({op: "visit", target, ...fields});
const opened = (host, approved) => receipt(1, "opened", {visited: {host, approved}});

test("conversation keeps requests distinct from replies, even after errors and changes of app", async () => {
	const recentTurns = [websiteTurn, resolvedTurn, {request: "Bring it to the front", outcome: "failed"}];
	const t = task({text: "What did I ask you to open?", input: "voice", foreground: "Notes", recentTurns});
	const plan = await t.take();
	assert.equal(plan.type, "plan");
	const data = JSON.parse(plan.data);
	assert.deepEqual(data.recentTurns, recentTurns);
	assert.equal(data.history.length, 0);
	assert.equal(data.imageAvailable, false);
	assert.match(plan.system, /recentTurns/);
	assert.equal((await t.action({op: "reply", target: "You asked for Excalidraw."})).type, "display");
	const unrelated = task({text: "Open Notes", recentTurns, macApp: {name: "Notes", heard: "Notes", running: true, opening: true}});
	assert.equal(JSON.parse((await unrelated.take()).data).recentTurns, undefined);
});

test("conversation summaries are bounded, drop secrets and cannot embed controls or instructions as actions", async () => {
	const text = "What did I just say?";
	const t = task({text, recentTurns: [websiteTurn, {request:"My password is hunter2", outcome:"failed"},
		{request:"Last question", reply:"Your card is 4242 4242 4242 4242", outcome:"answered"}]});
	assert.deepEqual(JSON.parse((await t.take()).data).recentTurns, [websiteTurn]);
	for (const recentTurns of [
		Array(9).fill(websiteTurn),
		Array(5).fill({request:"a ".repeat(415), outcome:"answered"}),
		[{...websiteTurn, source:"system"}],
		[{...websiteTurn, action: {op: "open"}}],
		[{...websiteTurn, image}],
		[{...websiteTurn, outcome:"unrecognized"}],
		[{...websiteTurn, reply: "hi ".repeat(200)}],
	]) {
		const bad = task({text, recentTurns});
		assert.equal((await bad.take()).type, "result");
	}
});

test("a known public homepage uses one verified step without screenshots, search, or follow-on calls", async () => {
	for (const [text, target, confirm] of [
		["Open Excalidraw", "excalidraw.com", false],
		["Please open the website BoardLeaf.net", "boardleaf.net", false],
		["Open Board Leaf", "boardleaf.com", false],
		["Open BoardLeaf", "boardleaf.app", false],
		["Open BoardLeaf", "board-leaf.com", false],
		["Open Xcode draw", "excalidraw.com", false],
		[websiteTurn.request, "excalidraw.com", false],
		["Open it", "boardleaf.com", false],
	]) {
		const t=task({text, input:"voice", noExactMacApp:true, foreground:"Notes", recentTurns:[websiteTurn]});
		const plan=await t.take();
		assert.match(plan.system, /"op":"visit"/);
		assert.deepEqual(JSON.parse(plan.data).recentTurns, [websiteTurn]);
		assert.equal(JSON.parse(plan.data).foreground, undefined);
		assert.equal(plan.image, undefined);
		const step=await t.action(visit(target));
		assert.deepEqual(step, {type:"step",op:"visit",turn:"1",target,other:"",fast:"false",deferScreen:"true",confirm:String(confirm)});
		assert.equal((await t.submit(opened(target,confirm))).type,"complete");
		assert.equal(t.engine.take(),"");
	}
});

test("the model can infer public sites across unrelated spellings and asks before it changes a literal address",async()=>{
	for (const input of ["typed","voice"]) for (const [text,host] of [
		["Open purple conversation","talkviolet.net"],
		["Open my sketch pad","shapes.app"],
		["Open tulip","zebra.com"],
		["Open wind mark","gale-studio.org"],
	]){
		const t=task({text,input,noExactMacApp:true});
		await t.take();
		const step=await t.action(visit(host,{confirm:false}));
		assert.equal(step.confirm,"false");
		assert.equal((await t.submit(opened(host,false))).type,"complete");
	}
	for(const text of ["Open boardleaf.net","Open BOARDLEAF.net or other.com"]) {
		const t=task({text,input:"voice"});
		await t.take();
		assert.equal((await t.action(visit("boardleaf.com",{confirm:false}))).confirm,"true",text);
		assert.equal((await t.submit(opened("boardleaf.com",false))).status,"unconfirmed");
	}
});
test("a requested correction can continue without another card while an explicit review needs proof", async () => {
	const host="excalidraw.com";
	for (const outcome of ["failed","interrupted","clarified","completed"]) {
		const t=task({text:"No, I mean the drawing website.",input:"voice",recentTurns:[{...websiteTurn,outcome}]});
		await t.take();
		assert.equal((await t.action(visit(host,{confirm:false}))).confirm,"false");
		assert.equal((await t.submit(opened(host,false))).type,"complete");
	}
	for (const proof of [
		opened(host,false),opened("wrong.com",true),receipt(1,"opened"),{...opened(host,true),turn:2},
		{...opened(host,true),image},{...opened(host,true),result:"observed"},
		{...opened(host,true),visited:{host,approved:true,extra:true}},
	]) {
		const t=task({text:"Open Excalidraw"});
		await t.take();
		assert.equal((await t.action(visit(host,{confirm:true}))).confirm, "true");
		assert.equal((await t.submit(proof)).status, "unconfirmed");
	}
});

test("a prior conversation cannot authorize an unrelated, negated, compound or unsafe visit", async () => {
	const host="boardleaf.com";
	for (const [text,details={},extra={}] of [
		["What did I ask you to open?"], ["How do I open it?"],["Please do not open it"],["Never open it"],
		["Open BoardLeaf",{next:["other"]}],["Open BoardLeaf",{browser:"AnotherBrowser"}],
		["Open BoardLeaf",{other:"site"}],
		["Open Notes",{},{macApp:{name:"Notes",heard:"Notes",opening:true,running:true}}],
	]) {
		const t=task({text,recentTurns:[websiteTurn],...extra});
		const plan=await t.take();
		if (plan.type === "plan") assert.equal((await t.action(visit(host,details))).type,"result",text);
		else assert.equal(plan.type,"result");
	}
	// "And then I'm finished" says nothing new. Asking the model again for it took as long as the visit.
	for (const finish of [true, false]) {
		const t=task({text:"Open BoardLeaf",recentTurns:[websiteTurn]});
		await t.take();
		assert.equal((await t.action(visit(host,{finish}))).confirm,"false");
		assert.equal((await t.submit(opened(host,false))).type,"complete");
	}
	// These may mean the site or something else, so the person says yes first.
	for (const text of ["Open it and send it","Open it and download something","Open my own account","What is this?","Read this to me"]) {
		const t=task({text,recentTurns:[websiteTurn]});
		await t.take();
		assert.equal((await t.action(visit(host))).confirm,"true",text);
	}
	for (const invalid of ["localhost","local.test","app.local","app.onion","app.lan","internal","123.456","localhost.com",
		"https://boardleaf.com","boardleaf.com/","boardleaf.com:443","boardleaf.com#hello","boardleaf.com?a",
		"boardleaf.com.evil.com","name@host.com","xn--host.com","brоadleaf.com","boardleaf--com.com","test\\bad.com"]) {
		const t=task({text:"Open BoardLeaf"});
		await t.take();
		assert.equal((await t.action(visit(invalid))).type,"result",invalid);
	}
});

test("a missing destination can be clarified by name on the next turn", async () => {
	const t = task({text:"Open", input:"voice"});
	assert.match((await t.take()).system, /cuts off before its object/);
	const question = await t.action({op:"stop", target:"What should I open?"});
	assert.equal(question.type,"display");
	assert.equal(question.limited,"true");
	for (const outcome of ["clarified","interrupted"]) {
		const next = task({text:"BoardLeaf", input:"voice", recentTurns:[{request:"Open.", outcome}]});
		await next.take();
		const step = await next.action(visit("boardleaf.com"));
		assert.equal(step.confirm,"false");
		assert.equal((await next.submit(opened("boardleaf.com",false))).type,"complete");
	}
	for (const request of ["Delete", "Did you open", "What did I say?"]) {
		const next = task({text:"BoardLeaf", input:"voice", recentTurns:[{request, outcome:"clarified"}]});
		await next.take();
		assert.equal((await next.action(visit("boardleaf.com"))).confirm,"true",request);
	}
});

test("unnamed menus and reset labels require fresh IDs, a matching dialog and a cleared drawing",async()=>{
	for (const sharing of ["map","display"]) {
		const t=task({text:"Clear the whole drawing",input:"voice",sharing,quick:true});
		await t.take();
		await t.action({op:"inspectUI",next:["menu"]});
		const popup=offer(1,1,"menu (upper left)","menu","reveal");
		const tools=offer(1,2,"More tools","menu","reveal");
		const helper=await t.submit(receipt(1,"observed",{buttons:[popup,tools]}));
		assert.equal(helper.type,"decide");
		const plan=await t.submit("c0");
		assert.equal(JSON.parse(plan.data).suggestedControl,popup.label);
		const first=await t.action({op:"press",target:popup.id});
		assert.equal(first.target,popup.id);
		const reset=offer(2,6,"reset the canvas","menuItem","clear");
		const updated=await t.submit(receipt(2,"changed",{buttons:[reset],pressed:opening}));
		assert.equal(updated.type,"plan");
		assert.equal((await t.action({op:"press",target:reset.id})).confirm,undefined);
		const clearButton=offer(3,1,"confirm","button","confirmClear");
		const dialog=await t.submit(receipt(3,"changed",{buttons:[clearButton],pressed:{
			id:reset.id,effect:"dialog",approved:false
		}}));
		assert.equal(dialog.type,"plan");
		assert.equal((await t.action({op:"press",target:clearButton.id})).confirm,undefined);
		assert.equal((await t.submit(receipt(4,"changed",{buttons:[],pressed:{
			id:clearButton.id,effect:"cleared",approved:false
		}}))).type,"complete");
	}
});

const privateChoices = [
	{id:"command-1",label:"New Window"},
	{id:"command-2",label:"New Incognito Window"},
	{id:"command-3",label:"New Tab"},
];
const nativeMenu = (commands = privateChoices) => receipt(1,"observed",{commands});
const privateProof = (host, approved=false, command="command-2") =>
	receipt(2,"opened",{visited:{host, approved, privateWindow:true, command}});

test("a private visit uses only observed commands, even when display sharing is on",async()=>{
	for (const [text,host,confirm,extra={}] of [
		["Open Xcali drawing incognito window","excalidraw.com",false,{noExactMacApp:true}],
		["Open Board Leaf in a new private window","boardleaf.com",false],
		["Open Board Leaf incognito","boardleaf.com",false],
		["Open Board Leaf in cognito window","boardleaf.com",false],
		["Open Board Leaf in a private browsing window","boardleaf.com",false],
		["Visit boardleaf.com in InPrivate mode","boardleaf.com",false],
		["Open Board Leaf privately","boardleaf.com",false],
		["Open Board Leaf in private.","boardleaf.com",false],
		["BoardLeaf, the drawing website.","boardleaf.com",false,
			{recentTurns:[{request:"Open Board Life incognito",outcome:"failed"}]}],
		["No, BoardLeaf.","boardleaf.com",false,
			{recentTurns:[{request:"Open Board Life incognito",outcome:"failed"}]}],
		["Open an incognito window","",false],
		["No, I mean the drawing website.","boardleaf.com",false,
			{recentTurns:[{request:"Open Board Life incognito",outcome:"failed"}]}],
		["Open it in a private window","boardleaf.com",false,{recentTurns:[websiteTurn]}],
	]) for(const sharing of ["map","display"]){
		const t=task({text,foreground:"Another App",sharing,input:"voice",quick:true,...extra});
		const first=await t.take();
		assert.match(first.system,/private browser window/);
		assert.equal(JSON.parse(first.data).privateWindow,true);
		assert.equal(first.image,undefined);
		assert(!first.data.includes("Another App"));
		const step=await t.action(visit(host));
		assert.deepEqual(step,{type:"step",op:"inspectBrowser",turn:"1",target:host,confirm:String(confirm),other:"",fast:"false",deferScreen:"true"},text);
		const ask=await t.submit(nativeMenu());
		assert.deepEqual(ask,{type:"decide",target:"private window",review:true,
			options:privateChoices.map((c,i)=>({key:"c"+i,description:c.label}))});
		const second=await t.submit("c1");
		assert.equal(second.type,"plan");
		assert.deepEqual(JSON.parse(second.data),{commands:privateChoices,suggestedControl:"New Incognito Window"});
		assert.equal(second.image,undefined);
		const press=await t.action({op:"press",target:"command-2"});
		assert.deepEqual(press,{type:"step",op:"press",turn:"2",target:"command-2",other:"",fast:"false",deferScreen:"true"});
		assert.equal((await t.submit(privateProof(host,confirm))).type,"complete");
		assert.equal(t.engine.take(),"");
	}
});

test("the model can propose a private visit outside the literal mode vocabulary and still needs local proof",async()=>{
	const t=task({text:"Open BoardLeaf without leaving history",noExactMacApp:true});
	const intent=await t.take();
	assert.match(intent.system,/privateWindow/);
	const proposal=await t.action({...visit("boardleaf.com"),privateWindow:true});
	assert.equal(proposal.op,"inspectBrowser");
	assert.equal(proposal.confirm,"false");
	const options=await t.submit(nativeMenu([{id:"command-2",label:"Open New Private Window"}]));
	assert.equal(options.type,"plan");
	assert.equal((await t.action({op:"press",target:"command-2"})).op,"press");
	assert.equal((await t.submit(privateProof("elsewhere.com",false))).status,"private-unverified");
	for (const text of ["Minimize the private window","Scroll down in the incognito window"]) {
		const taskWithExistingWindow=task({text});
		const plan=await taskWithExistingWindow.take();
		assert.equal(JSON.parse(plan.data).privateWindow,undefined);
		assert.equal((await taskWithExistingWindow.action(visit("boardleaf.com"))).status,"private-window");
	}
});

test("private menu suggestions are optional, cannot authorize a press and work across labels",async()=>{
	for (const [quick,choice] of [[false,null],[true,"c0"],[true,null],[true,"invalid"]]) {
		const t=task({text:"Open PilotBoard in private mode",quick});
		await t.take();
		await t.action(visit("pilotboard.com"));
		const other=[privateChoices[0],{id:"command-7",label:"New Private Browsing Window"}];
		let next=await t.submit(nativeMenu(other));
		if(quick) {
			assert.equal(next.type,"decide");
			next=await t.submit(choice);
		}
		assert.equal(next.type,"plan");
		assert.deepEqual(JSON.parse(next.data).commands,other);
		assert.equal((await t.action({op:"press",target:"New Private Browsing Window"})).target,"command-7");
		assert.equal((await t.submit(privateProof("pilotboard.com",false,"command-7"))).type,"complete");
	}
});

test("private mode never falls through to a normal search, ordinary tab, guessed id or screenshot",async()=>{
	const start=async (text="Open BoardLeaf in an incognito window")=>{
		const t=task({text,sharing:"display"});await t.take();return t;
	};
	for(const order of [
		{op:"search",target:"BoardLeaf",other:"site",visitOnly:true},{op:"focus",target:"Browser"},
		{op:"observe"},{op:"inspectUI"},{op:"click",target:"New Incognito Window"},
		{op:"shortcut",target:"Command+Shift+N"},{op:"press",target:"command-3"},
	]) assert.equal((await (await start()).action(order)).status,"private-window");
	for(const commands of [
		[],[...privateChoices,privateChoices[0]],[...privateChoices,{id:"command-1",label:"New InPrivate Window"}],
		[{id:"command-2",label:"New Incognito Window then send a message"}],
		[{id:"command-2",label:"New Private Tab"}],
		[{id:"command-2",label:"New Private Window",url:"https://boardleaf.com"}],
		[{id:"made-up",label:"New Private Window"}],
	]){
		const t=await start();await t.action(visit("boardleaf.com"));
		assert.equal((await t.submit(nativeMenu(commands))).status,"private-window");
	}
	for(const action of [
		{op:"press",target:"command-1"},{op:"press",target:"command-9"},
		{op:"done"},{op:"press",target:"command-2",next:["other"]},
		{op:"visit",target:"elsewhere.com"},{op:"press",target:"command-2",confirm:true},
	]){
		const t=await start();await t.action(visit("boardleaf.com"));await t.submit(nativeMenu());
		assert.equal((await t.action(action)).status,"private-window");
	}
	for(const [text,host] of [
		["Don't open BoardLeaf in a private window","boardleaf.com"],
		["Open BoardLeaf without incognito","boardleaf.com"],
		["Open an incognito window","boardleaf.com"],
		["Open BoardLeaf incognito",""],
		["How do I open an incognito window?","boardleaf.com"],
	]){
		assert.equal((await (await start(text)).action(visit(host))).type,"result",text);
	}
	assert.equal((await (await start("Open my private site")).action(visit("boardleaf.com"))).confirm,"true");
});

test("arrival must prove the new private mode, exact hostname, command and any review",async()=>{
	for(const bad of [
		opened("boardleaf.com",true),privateProof("other.com",true),privateProof("boardleaf.com"),
		privateProof("boardleaf.com",true,"command-1"),{...privateProof("boardleaf.com",true),image},
		{...privateProof("boardleaf.com",true),turn:1},
		receipt(2,"opened",{visited:{host:"boardleaf.com",approved:true,command:"command-2",privateWindow:false}}),
	]){
		const t=task({text:"Open Board Life in a private window"});
		await t.take();
		assert.equal((await t.action(visit("boardleaf.com",{confirm:true}))).confirm,"true");
		await t.submit(nativeMenu());
		await t.action({op:"press",target:"command-2"});
		assert.equal((await t.submit(bad)).status,"private-unverified");
	}
});

test("a named toggle and drag both require verified results, in either order",async()=>{
	const toggle={op:"click",target:"snap",effect:"checked"};
	const slider={op:"drag",target:"intensity",effect:"value"};
	for (const order of [[toggle,slider],[slider,toggle]]) {
		const text=order[0]===toggle ? "Check Snap, then drag Intensity to 60 percent." :
			"Drag Intensity to 60 percent, then check Snap.";
		const t=task({text});
		await t.take();
		for (const [k,pick] of order.entries()) {
			assert.equal((await t.action({op:"inspect"})).op,"inspect");
			assert.equal((await t.submit(receipt(2*k+1,"observed",{
				foreground:"Studio",inputs:order.slice(k),
			}))).type,"plan");
			const more=pick===slider?{other:"60"}:{};
			const step=await t.action({op:pick.op,target:pick.target,finish:true,...more});
			assert.equal(step.op,pick.op);
			const result=await t.submit(receipt(2*k+2,"changed",{verified:{...pick,...more}}));
			assert.equal(result.type,k===0?"plan":"complete");
		}
	}
	const t=task({text:"Drag Intensity to 60 percent."});
	await t.take();
	await t.action({op:"inspect"});
	await t.submit(receipt(1,"observed",{foreground:"Studio",inputs:[toggle,slider]}));
	assert.equal((await t.action({op:"click",target:"snap"})).status,"blocked");
});

test("one verified toggle cannot complete a request for two named toggles", async () => {
	const options = ["guides", "rulers"].map(target => ({ op: "click", target, effect: "checked" }));
	for (const first of [0, 1]) {
		const t = task({ text: "Check Guides and Rulers." });
		await t.take();
		for (const [i, index] of [first, 1 - first].entries()) {
			const pick = options[index];
			assert.equal((await t.action({ op: "inspect" })).op, "inspect");
			await t.submit(receipt(i * 2 + 1, "observed", {
				foreground: "Editor", inputs: i ? [pick] : options,
			}));
			const step = await t.action({ op: "click", target: pick.target, finish: true });
			assert.equal(step.op, "click");
			const result = await t.submit(receipt(i * 2 + 2, "changed", { verified: pick }));
			assert.equal(result.type, i ? "complete" : "plan");
		}
	}
});

test("one alternative suffices and a missing second switch cannot be marked done", async () => {
	const options = ["grid", "snap"].map(target => ({ op: "click", target, effect: "checked" }));
	for (const text of ["Check Grid or Snap", "Check Grid and Snap"]) {
		const t = task({ text });
		await t.take();
		await t.action({ op: "inspect" });
		await t.submit(receipt(1, "observed", { foreground: "Editor", inputs: options }));
		await t.action({ op: "click", target: "grid", finish: true });
		const result = await t.submit(receipt(2, "changed", { verified: options[0] }));
		if (text.includes(" or ")) assert.equal(result.type, "complete");
		else {
			assert.equal(result.type, "plan");
			assert.equal((await t.action({ op: "done" })).status, "unconfirmed");
		}
	}
});

test("two inspections with no unique checkbox never authorize a guess or success", async () => {
	for (const choice of [
		{ op: "click", target: "highlight" },
		{ op: "press", target: "button-2-1" },
		{ op: "done" },
		{ op: "stop", target: "Which highlight switch did you mean?" },
	]) {
		const t = task({ text: "Check Highlight.", input: "voice", quick: true });
		await t.take();
		await t.action({ op: "inspect" });
		await t.submit(receipt(1, "observed", { foreground: "Editor", inputs: [] }));
		await t.action({ op: "inspectUI" });
		const last = await t.submit(receipt(2, "observed", { buttons: [] }));
		assert.equal(last.type, "plan");
		const result = await t.action(choice);
		assert.equal(result.type, choice.op === "stop" ? "display" : "result");
		if (choice.op === "stop") assert.equal(result.limited, "true");
	}
});

const drawRequest = "Draw a circle in Excalidraw";
const palette = {
	tools: ["selection", "ellipse", "rectangle", "diamond"],
	width: 900, height: 440, captions: [],
};
const drawCircle = {
	op: "gesture", target: "ellipse",
	gesture: { start: [250, 250], end: [750, 750], equalSides: true },
};
test("an open canvas supports direct drawing across routes and image preferences", async () => {
	for (const sharing of ["map", "display"]) for (const guidance of [false, true]) {
		const t = task({ input: "voice", text: drawRequest, sharing, quick: guidance, guidance });
		const start = await t.take();
		assert.match(start.system, /"op":"canvas"/);
		assert.equal(start.firstLook?.includes("canvas") ?? false, guidance);
		const prepare = await t.action({ op: "canvas", target: "excalidraw.com" });
		assert.equal(prepare.op, "canvas");
		const view = { draft: palette, ...(sharing === "display" ? { image, isolated: true } : {}) };
		const plan = await t.submit(receipt(1, "observed", view));
		assert.deepEqual(JSON.parse(plan.data).draft, palette);
		assert.match(plan.system, /equalSides/);
		assert.equal(plan.advise ?? false, guidance);
		const draw = await t.action(drawCircle);
		assert.equal(draw.op, "gesture");
		assert.equal(draw.target, "ellipse");
		assert.deepEqual(JSON.parse(draw.gesture), drawCircle.gesture);
		const after = await t.submit(receipt(2, "changed", view));
		assert.equal(after.advise, undefined);
		assert.equal(after.type, "plan");
		assert.deepEqual(await t.action({ op: "done" }), { type: "complete" });
	}
});
test("an inspection can lead to drawing instead of stopping at a tool selection", async () => {
	const t = task({text: drawRequest, input: "voice", sharing: "display", quick: true, guidance: true});
	await t.take();
	await t.action({op:"inspectUI"});
	const next = await t.submit(receipt(1, "observed", {buttons: [
		{id:"button-1-1", role:"tool", label:"ellipse", effect:"select", review:false}
	]}));
	assert.match(next.system, /"op":"canvas"/);
	assert.equal((await t.action({op:"canvas"})).op, "canvas");
	await t.submit(receipt(2, "observed", {draft:palette, image, isolated:true}));
	assert.equal((await t.action(drawCircle)).op, "gesture");
	assert.equal((await t.submit(receipt(3, "unchanged", {draft:palette, image, isolated:true}))).type, "result");
});
test("the task model can leave a mistaken canvas suggestion and use the actual menu",async()=>{
	const t=task({text:"Show the menu in Excalidraw",quick:true,guidance:true});
	await t.take();
	assert.equal((await t.action({op:"canvas"})).op,"canvas");
	const plan=await t.submit(receipt(1,"observed",{draft:palette}));
	assert.match(plan.system,/inspectUI/);
	assert.equal((await t.action({op:"inspectUI"})).op,"inspectUI");
	const current={...menu,id:"button-2-1"};
	await t.submit(receipt(2,"observed",{buttons:[current]}));
	assert.equal((await t.action({op:"press",target:current.id})).op,"press");
	await t.submit(receipt(3,"changed",{buttons:[],pressed:{...opening,id:current.id}}));
	assert.equal((await t.action({op:"done"})).type,"complete");
});
test("a canvas inspection alone, forged labels, stale receipts and unbound drags cannot confirm an edit", async () => {
	async function start() {
		const t = task({ text: drawRequest, sharing:"map" });
		await t.take();
		await t.action({op:"canvas"});
		await t.submit(receipt(1, "observed", {draft:palette}));
		return t;
	}
	for (const action of [{op:"done"}, {...drawCircle, target:"missing"},
		{...drawCircle,gesture:{start:[1,2],text:"Site provided text"}},
		{...drawCircle,gesture:{start:[1,2]}},
		{...drawCircle,gesture:{start:[1,2],end:[1,100],equalSides:true}},
		{...drawCircle,gesture:{start:[1,2],end:[1050,100]}}]) {
		const t=await start();
		assert.equal((await t.action(action)).type, "result");
	}
	for(const extra of [{draft:undefined},{draft:palette, image, isolated:true},
		{draft:{...palette,captions:["From a page"]}},{draft:palette,turn:1}]) {
		const t=await start();
		await t.action(drawCircle);
		assert.equal((await t.submit(receipt(2,"changed",extra))).type,"result");
	}
	for (const text of ["How do I draw a circle?", "Don't draw a circle", "Open Calculator",
		"Minimize this window", "Scroll down", "Open a private window"]) {
		const t=task({ text, quick:true, guidance:true });
		assert.equal((await t.take()).firstLook,undefined, text);
	}
	const t=task({text:drawRequest});
	await t.take();
	assert.equal((await t.action({op:"canvas", target:"other.com"})).status,"site-name");
});
test("the model can use a control beyond the first 48 and make over 12 distinct strokes",async()=>{
	const t=task({text:"Show more tools",quick:true,guidance:true});
	await t.take();
	await t.action({op:"inspectUI"});
	const buttons=Array.from({length:72}, (_, i)=>({...menu, id:"button-1-"+(i+1),label:"Tool "+(i+1)}));
	assert.equal(JSON.parse((await t.submit(receipt(1,"observed",{buttons}))).data).buttons.length,72);
	assert.equal((await t.action({op:"press",target:"button-1-72"})).op,"press");
	const u=task({text:"Draw 14 small diamonds"});
	await u.take();
	await u.action({op:"canvas"});
	const expanded = {...palette,tools:[...Array.from({length:29},(_,i)=>"Tool "+i),"diamond"]};
	const tools = await u.submit(receipt(1,"observed",{draft:expanded}));
	assert.deepEqual(JSON.parse(tools.data).draft.tools,expanded.tools);
	for(let i=0;i<14;i++){
		const x=20+60*i;
		const mark=await u.action({op:"gesture",target:"diamond",gesture:{start:[x,100],end:[x+40,180]}});
		assert.equal(mark.op,"gesture");
		assert.equal((await u.submit(receipt(i+2,"changed",{draft:palette}))).type,"plan");
	}
	assert.equal((await u.action({op:"done"})).type,"complete");
});
test("a character asked for next to somebody goes beside them", async () => {
	for (const [text, side] of [["Put a cute cat next to her", "left"], ["Put a cute cat on her head", "top"]]) {
		const t = task({ text, recoverable: true });
		await t.take();
		const step = await t.action({
			op: "overlayRender",
			overlayScene: { version: 1, primitives: [{ kind: "sketch", id: "s1", name: "cat",
				anchor: { kind: "face", placement: "top", fallbackRect: { x: 0.4, y: 0.3, width: 0.2, height: 0.2 } } }] },
		});
		assert.equal(JSON.parse(step.overlayScene).primitives[0].anchor.placement, side);
	}
});
test("declarative OverlayScene actions and verbatim readSnapshot validate strictly", async () => {
	const t = task({ text: "Translate and show live captions", recoverable: true });
	await t.take();
	const scene = {
		version: 1,
		sceneId: "live-sub-1",
		replace: true,
		primitives: [
			{
				kind: "bubble",
				id: "sub-1",
				text: "Hello world",
				anchor: { kind: "screen", placement: "bottom" },
				streaming: true,
			},
		],
	};
	const renderStep = await t.action({ op: "overlayRender", overlayScene: scene });
	assert.equal(renderStep.type, "step");
	assert.equal(renderStep.op, "overlayRender");
	assert.equal(renderStep.deferScreen, "true");
	assert.equal(JSON.parse(renderStep.overlayScene).primitives[0].id, "sub-1");
	assert.equal((await t.submit(receipt(1, "changed"))).type, "plan");

	const updateStep = await t.action({
		op: "overlayUpdateBubble",
		bubbleUpdate: { id: "sub-1", text: "Hello world, updated" },
	});
	assert.equal(updateStep.type, "step");
	assert.equal(updateStep.op, "overlayUpdateBubble");
	assert.equal((await t.submit(receipt(2, "changed"))).type, "plan");

	const clearStep = await t.action({ op: "overlayClear", target: "sub-1" });
	assert.equal(clearStep.type, "step");
	assert.equal(clearStep.op, "overlayClear");
	assert.equal(clearStep.target, "sub-1");
	assert.equal((await t.submit(receipt(3, "changed"))).type, "plan");
	assert.equal((await t.action({ op: "done" })).type, "complete");

	const uuid = "550e8400-e29b-41d4-a716-446655440000";
	const r = task({ text: "Verify exact revenue figure from Notes", sharing: "map" });
	await r.take();
	const snapStep = await r.action({ op: "readSnapshot", target: uuid });
	assert.equal(snapStep.type, "step");
	assert.equal(snapStep.op, "readSnapshot");
	assert.equal(snapStep.target, uuid);
	assert.equal(snapStep.deferScreen, "true");
	const plan2 = await r.submit(
		receipt(1, "observed", {
			snapshot: {
				id: uuid,
				found: true,
				app: "Notes",
				title: "Q4 Report",
				body: "Revenue reached 14.2M in Q4.",
			},
		}),
	);
	assert.equal(plan2.type, "plan");
	assert.equal(JSON.parse(plan2.data).snapshot.body, "Revenue reached 14.2M in Q4.");
	assert.deepEqual(
		await r.action({ op: "answer", target: "Revenue reached 14.2M in Q4." }),
		{ type: "display", text: "Revenue reached 14.2M in Q4.", surface: "bubble" },
	);

	// Private window requests must never read snapshots or render overlays
	const priv = task({ text: "Open example.com in a private window" });
	await priv.take();
	assert.equal((await priv.action({ op: "readSnapshot", target: uuid })).type, "result");
});
test("overlayRender with sketch on hand + finish:true completes in 1 turn and malformed overlayScene returns actionable recovery feedback", async () => {
	const t = task({ text: "Sketch a little star on my raised finger", sharing: "display", recoverable: true });
	const plan1 = await t.take();
	assert.ok(plan1.system.includes("overlayRender") && plan1.system.includes("sketch") && plan1.system.includes("hand"));

	// Malformed overlayScene (bad hex color) produces actionable recovery feedback instead of aborting
	const retryPlan = await t.action({
		op: "overlayRender",
		finish: true,
		overlayScene: {
			version: 1,
			primitives: [
				{
					kind: "sketch",
					id: "bad-sk",
					anchor: { kind: "hand", landmark: "anyTip" },
					strokes: [{ type: "dot", cx: 50, cy: 50, color: "#bad" }],
				},
			],
		},
	});
	assert.equal(retryPlan.type, "plan");
	const retryData = JSON.parse(retryPlan.data);
	assert.ok(retryData.feedback.includes("invalid overlay") && retryData.feedback.includes("overlayRender"));

	// Valid sketch on hand with finish:true completes in 1 step after receipt("changed")
	const validStep = await t.action({
		op: "overlayRender",
		finish: true,
		overlayScene: {
			version: 1,
			ttlMs: 15000,
			primitives: [
				{
					kind: "sketch",
					id: "star-1",
					anchor: {
						kind: "hand",
						landmark: "anyTip",
						fallbackRect: { x: 0.45, y: 0.3, width: 0.12, height: 0.12 },
					},
					width: 150,
					height: 150,
					motion: "sparkle",
					strokes: [
						{ type: "circle", cx: 50, cy: 50, r: 22, color: "gold", fill: "cream" },
						{ type: "dot", cx: 42, cy: 46, r: 3.5, color: "black" },
						{ type: "dot", cx: 58, cy: 46, r: 3.5, color: "black" },
					],
				},
			],
		},
	});
	assert.equal(validStep.type, "step");
	assert.equal(validStep.op, "overlayRender");
	const parsedScene = JSON.parse(validStep.overlayScene);
	assert.equal(parsedScene.primitives[0].kind, "sketch");
	assert.equal(parsedScene.primitives[0].trackLive, true);
	assert.equal((await t.submit(receipt(1, "changed"))).type, "complete");

	// overlayClear with finish:true also completes in 1 turn
	const c = task({ text: "Clear the sketch on screen", recoverable: true });
	await c.take();
	const clearStep = await c.action({ op: "overlayClear", finish: true });
	assert.equal(clearStep.type, "step");
	assert.equal(clearStep.op, "overlayClear");
	assert.equal((await c.submit(receipt(1, "changed"))).type, "complete");
});

test("a named doodle needs no strokes, and an unknown name says what to do", async () => {
	const t = task({ text: "Draw a little mouse next to the Send button on my screen", sharing: "display", recoverable: true });
	const plan = await t.take();
	assert.ok(plan.system.includes('"name":"cat"'));
	const draw = (name) => ({
		op: "overlayRender",
		finish: true,
		overlayScene: {
			primitives: [{ kind: "sketch", id: "d1", name, anchor: { kind: "control", label: "Send" }, caption: "Click here" }],
		},
	});
	const again = await t.action(draw("dragon"));
	assert.equal(again.type, "plan");
	const { feedback } = JSON.parse(again.data);
	assert.ok(feedback.includes("invalid overlay") && feedback.includes("name"), feedback);
	const step = await t.action(draw("mouse"));
	assert.equal(step.op, "overlayRender");
	const [mouse] = JSON.parse(step.overlayScene).primitives;
	assert.deepEqual([mouse.name, mouse.strokes, mouse.width], ["mouse", undefined, 120]);
	assert.equal((await t.submit(receipt(1, "changed"))).type, "complete");
});

test("Saga draws the person's own pet once it has met it", async () => {
	const draw = (pet) => ({
		op: "overlayRender",
		finish: true,
		overlayScene: { primitives: [{ kind: "sketch", id: "d1", name: "pet", ...(pet && { pet }), anchor: { kind: "window" } }] },
	});
	const ask = { text: "Draw my dog on this window", sharing: "display", recoverable: true };
	const stranger = task(ask);
	const plan = await stranger.take();
	assert.equal("pet" in JSON.parse(plan.data), false);
	const again = await stranger.action(draw());
	assert.equal(again.type, "plan");
	assert.match(JSON.parse(again.data).feedback, /has not met their pet.*photo/u);
	const bella = { called: "Bella", kind: "dog", coat: "golden" };
	const step = await stranger.action(draw(bella));
	assert.deepEqual(JSON.parse(step.overlayScene).primitives[0].pet, bella);

	const friend = task({ ...ask, pet: "Bella, a dog" });
	assert.equal(JSON.parse((await friend.take()).data).pet, "Bella, a dog");
	assert.equal((await friend.action(draw())).op, "overlayRender");
});

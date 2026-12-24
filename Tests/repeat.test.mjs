import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

const source = readFileSync(".build/policy.js", "utf8");
const task = (text, extra = {}) => {
	const ctx = vm.createContext({});
	vm.runInContext(source, ctx, { timeout: 3000 });
	const engine = ctx.Saga;
	engine.start(JSON.stringify({
		mode: "live", input: "typed", sharing: "map", recoverable: true,
		quick: true, guidance: true, text, ...extra,
	}));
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
	return { take, submit, action: (order) => submit(JSON.stringify(order)) };
};
const bar = (turn, labels = ["undo", "save", "print"], effect = "act") =>
	labels.map((label, i) => ({ id: `button-${turn}-${i + 1}`, label, role: "button", effect, review: false }));
const view = (turn, result, extra = {}) => ({ turn, result, controls: [], ...extra });
const pressed = (id, effect = "acted") => ({ pressed: { id, effect, approved: false } });

// "Press Save" up to the moment the Mac reports that Save was pressed.
const saved = async (text = "Press Save", labels) => {
	const t = task(text);
	await t.take();
	await t.action({ op: "inspectUI" });
	const list = await t.submit(view(1, "observed", { buttons: bar(1) }));
	assert.equal(list.advise, true);
	assert.equal((await t.action({ op: "press", target: "button-1-2" })).target, "button-1-2");
	return { ...t, plan: await t.submit(view(2, "changed", { buttons: bar(2, labels), ...pressed("button-1-2") })) };
};

test("the helper is not asked for the same request again after a press worked", async () => {
	const { plan } = await saved();
	assert.equal(plan.type, "plan");
	assert.equal(plan.advise, undefined);
	assert.equal(plan.fastStep, undefined);
});

test("the task model learns what was pressed and that it may be finished", async () => {
	const { plan, action } = await saved();
	const data = JSON.parse(plan.data);
	assert.equal(data.pressed.label, "save");
	assert.equal(data.pressed.effect, "acted");
	assert.equal(data.history.at(-1).effect, "acted");
	assert.match(plan.system, /"op":"done"/);
	assert.doesNotMatch(plan.system, /dialog\. Unless/);
	assert.match(plan.system, /Never repeat a step that worked/);
	assert.equal((await action({ op: "done" })).type, "complete");
});

test("a button that is gone after it was pressed is explained", async () => {
	const { plan } = await saved("Press Save", ["undo", "save as", "print"]);
	assert.equal(JSON.parse(plan.data).pressed.label, "save");
	assert.match(plan.system, /may disappear/);
});

test("a second look does not hand the finished step back to the helper", async () => {
	const { action, submit } = await saved();
	await action({ op: "observe" });
	const plan = await submit(view(3, "observed", { foreground: "TextEdit", buttons: bar(3) }));
	assert.equal(plan.advise, undefined);
	const data = JSON.parse(plan.data);
	assert.equal(data.history.at(-2).effect, "acted");
	assert.equal(data.pressed.label, "save");
	assert.match(plan.system, /Never repeat a step that worked/);
});

test("clicking, typing and keys also leave the next choice to the task model", async () => {
	for (const order of [
		{ op: "clickAt", point: [120, 60], target: "Save" }, { op: "type", target: "cabins" }, { op: "key", target: "Command+S" },
	]) {
		const t = task("Save this file and search it for cabins", {
			sharing: "display", isolated: true, image: "/9j/" + "A".repeat(2000),
		});
		await t.take();
		assert.equal((await t.action(order)).op, order.op);
		const plan = await t.submit(view(1, "changed", { foreground: "TextEdit", buttons: bar(1) }));
		assert.equal(plan.advise, undefined, order.op);
	}
});

test("the helper still chooses inside an opened menu", async () => {
	const t = task("Export this as a PDF");
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: bar(1, ["file", "edit"], "reveal") }));
	await t.action({ op: "press", target: "button-1-1" });
	const plan = await t.submit(view(2, "changed", { buttons: bar(2, ["export as", "print"]), ...pressed("button-1-1", "revealed") }));
	assert.equal(plan.advise, true);
	assert.equal(plan.fastStep, true);
	assert.doesNotMatch(plan.system, /Never repeat a step that worked/);
});

test("a request with more parts can go on, and can press the same button again", async () => {
	const { action, submit } = await saved("Press Save twice, then Print");
	// "twice" already answers whether that press was meant.
	const again = await action({ op: "press", target: "button-2-2" });
	assert.equal(again.target, "button-2-2");
	const plan = await submit(view(3, "changed", { buttons: bar(3), ...pressed("button-2-2") }));
	assert.equal(plan.type, "plan");
	assert.equal((await action({ op: "press", target: "button-3-3" })).target, "button-3-3");
});

test("pressing a text field is a place to type, never the end of the request", async () => {
	const t = task("Search this window for cabins");
	await t.take();
	await t.action({ op: "inspectUI" });
	const field = (turn) => [{ id: `button-${turn}-1`, label: "search", role: "field", effect: "act", review: false }];
	await t.submit(view(1, "observed", { buttons: field(1) }));
	await t.action({ op: "press", target: "button-1-1" });
	const plan = await t.submit(view(2, "changed", { buttons: field(2), ...pressed("button-1-1") }));
	const data = JSON.parse(plan.data);
	assert.equal(data.pressed.effect, "focused");
	assert.equal(data.history.at(-1).effect, "focused");
	assert.equal(plan.advise, undefined);
	assert.match(plan.system, /Nothing was typed/);
	assert.doesNotMatch(plan.system, /Never repeat a step that worked/);
	assert.equal((await t.action({ op: "type", target: "cabins", other: "search" })).op, "type");
});

test("planned follow-ups never run before a first step that is still waiting", async () => {
	const t = task("Press Bold, then Comment, then Save");
	await t.take();
	const look = await t.action({ op: "press", target: "Bold", nextActions: [
		{ op: "press", target: "Comment" }, { op: "press", target: "Save" },
	] });
	assert.equal(look.op, "inspectUI");
	// Two buttons called Bold: Saga cannot tell which one, so nothing runs yet.
	const plan = await t.submit(view(1, "observed", { buttons: bar(1, ["bold", "comment", "save", "bold"]) }));
	assert.equal(plan.type, "plan");
	const first = await t.action({ op: "press", target: "button-1-1", nextActions: [
		{ op: "press", target: "Comment" }, { op: "press", target: "Save" },
	] });
	assert.equal(first.target, "button-1-1");
	const second = await t.submit(view(2, "changed", { buttons: bar(2, ["bold", "comment", "save"]), ...pressed("button-1-1") }));
	assert.equal(second.type, "step");
	assert.equal(second.target, "button-2-2");
});

test("a queued step never runs when looking replaced the step before it", async () => {
	for (const [text, first, then] of [
		["Make this bold and store it", { op: "press", target: "Bold", next: ["Save"] }, { op: "press", target: "Save" }],
		["Look for cabins", { op: "press", target: "Search" }, { op: "type", target: "cabins", submit: true }],
	]) {
		const t = task(text);
		await t.take();
		assert.equal((await t.action({ ...first, nextActions: [then] })).op, "inspectUI");
		const plan = await t.submit(view(1, "observed", { buttons: bar(1, ["bold", "search", "save"]) }));
		assert.equal(plan.type, "plan", text);
	}
});

const inField = async (text) => {
	const t = task(text);
	const field = (turn) => [{ id: `button-${turn}-1`, label: "search", role: "field", effect: "act", review: false }];
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: field(1) }));
	await t.action({ op: "press", target: "button-1-1" });
	return { ...t, plan: await t.submit(view(2, "changed", { buttons: field(2), ...pressed("button-1-1") })) };
};

test("done right after choosing a field is questioned once", async () => {
	const early = await inField("Search this window for cabins");
	const asked = await early.action({ op: "done" });
	assert.equal(asked.type, "plan");
	assert.match(JSON.parse(asked.data).feedback, /nothing was typed after it/);
	assert.equal((await early.action({ op: "type", target: "cabins", other: "search" })).op, "type");
	const only = await inField("Click the search field");
	await only.action({ op: "done" });
	assert.equal((await only.action({ op: "done" })).type, "complete");
});

test("a name that needs a second choice still tells what was pressed", async () => {
	const { action } = await inField("Search this window for cabins");
	const choice = await action({ op: "press", target: "Search box" });
	const data = JSON.parse(choice.data);
	assert.equal(data.pressed.effect, "focused");
	assert.equal(data.pressed.label, "search");
});

test("many looks later the helper still leaves a finished press alone", async () => {
	const { action, submit } = await saved("Store a copy of this");
	let plan;
	for (let turn = 3; turn < 14; turn++) {
		await action({ op: "observe" });
		plan = await submit(view(turn, "observed", { foreground: "TextEdit", buttons: bar(turn, ["undo", "save", "item " + turn]) }));
		assert.equal(plan.advise, undefined, "turn " + turn);
	}
	assert.equal(JSON.parse(plan.data).pressed.label, "save");
});

test("a dialog after a press is not the end", async () => {
	const t = task("Save the document");
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: bar(1) }));
	await t.action({ op: "press", target: "button-1-2" });
	const plan = await t.submit(view(2, "changed", { modal: true, buttons: bar(2, ["cancel", "replace"]), ...pressed("button-1-2") }));
	assert.equal(JSON.parse(plan.data).modal, true);
	assert.match(plan.system, /opened a dialog\. Unless opening it was the request/);
});

test("the question about a field is asked once in a task, not after every press", async () => {
	const { action, submit } = await inField("Press Search, then leave the cursor there");
	assert.match(JSON.parse((await action({ op: "done" })).data).feedback, /return done again/);
	await action({ op: "press", target: "button-2-1" });
	await submit(view(3, "changed", {
		buttons: [{ id: "button-3-1", label: "search", role: "field", effect: "act", review: false }], ...pressed("button-2-1"),
	}));
	assert.equal((await action({ op: "done" })).type, "complete");
});

test("follow-ups of a look the model asked for itself still run", async () => {
	const t = task("Click Bold, then press Save");
	await t.take();
	const look = await t.action({ op: "inspect", next: ["Bold"], nextActions: [
		{ op: "press", target: "Bold" }, { op: "press", target: "Save" },
	] });
	assert.equal(look.op, "inspectUI");
	const first = await t.submit(view(1, "observed", { buttons: bar(1, ["bold", "save"]) }));
	assert.equal(first.type, "step");
	assert.equal(first.target, "button-1-1");
});

test("a second press of the same button is questioned once, and never when it was planned", async () => {
	const { action } = await saved();
	const asked = await action({ op: "press", target: "button-2-2" });
	assert.equal(asked.type, "plan");
	assert.match(JSON.parse(asked.data).feedback, /"save" was just pressed and that press worked/);
	assert.equal((await action({ op: "done" })).type, "complete");
	const t = task("Press Save twice");
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: bar(1) }));
	await t.action({ op: "press", target: "button-1-2", nextActions: [{ op: "press", target: "Save" }] });
	const second = await t.submit(view(2, "changed", { buttons: bar(2), ...pressed("button-1-2") }));
	assert.equal(second.type, "step");
	assert.equal(second.target, "button-2-2");
});

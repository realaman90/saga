import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

// Saga should think only when something is unclear or cannot be undone.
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
const bar = (turn, labels, extra = {}) => labels.map((label, i) => ({
	id: `button-${turn}-${i + 1}`, label, role: "button", effect: "act", review: false, ...extra[label],
}));
const view = (turn, result, extra = {}) => ({ turn, result, controls: [], ...extra });
const pressed = (id, effect = "acted", seen = true) => ({ pressed: { id, effect, approved: false, ...(seen ? { seen } : {}) } });
const labels = ["bold", "comment", "save"];

test("a button the model named by its full label is pressed at once, and that can be the end", async () => {
	const t = task("Press Save");
	assert.equal((await t.take()).type, "plan");
	assert.equal((await t.action({ op: "press", target: "Save", finish: true })).op, "inspectUI");
	const press = await t.submit(view(1, "observed", { buttons: bar(1, labels) }));
	assert.equal(press.target, "button-1-3");
	assert.equal((await t.submit(view(2, "changed", { buttons: bar(2, labels), ...pressed("button-1-3") }))).type, "complete");
});

test("the model decides when a named button is unclear, risky or in a dialog", async () => {
	for (const [name, buttons, more] of [
		["none", bar(1, ["bold", "print"])],
		["two", bar(1, ["save", "save"])],
		["needs approval", bar(1, ["save"], { save: { review: true } })],
		["in a dialog", bar(1, ["save", "cancel"]), { modal: true }],
	]) {
		const t = task("Press Save");
		await t.take();
		await t.action({ op: "press", target: "Save", finish: true });
		const plan = await t.submit(view(1, "observed", { buttons, ...more }));
		assert.equal(plan.type, "plan", name);
		assert.equal(JSON.parse(plan.data).feedback, undefined, name);
	}
});

test("typing, keys and clicks at a point are never taken as the end without a look", async () => {
	for (const order of [
		{ op: "type", target: "cabins", finish: true }, { op: "key", target: "Return", finish: true },
	]) {
		const t = task("Search this window for cabins");
		await t.take();
		assert.equal((await t.action(order)).op, order.op);
		assert.equal((await t.submit(view(1, "changed", { foreground: "Notes" }))).type, "plan", order.op);
		assert.equal((await t.action({ op: "done" })).type, "complete");
	}
	const t = task("Search this window for cabins");
	await t.take();
	await t.action({ op: "observe" });
	await t.submit(view(1, "observed", { foreground: "Notes" }));
	assert.equal((await t.action({ op: "clickAt", point: [500, 500], target: "Go", finish: true })).op, "clickAt");
	assert.equal((await t.submit(view(2, "changed", { foreground: "Notes" }))).type, "plan");
});

test("text for a named field is typed only once that field has been found", async () => {
	const words = { op: "type", target: "cabins", other: "Search", submit: true, finish: true };
	const list = (...names) => bar(1, names, { search: { role: "field" }, "search notes": { role: "field" } });
	const t = task("Search this window for cabins");
	await t.take();
	assert.equal((await t.action(words)).op, "inspectUI");
	const step = await t.submit(view(1, "observed", { buttons: list("undo", "search") }));
	assert.deepEqual([step.op, step.target, step.other, step.submit], ["type", "cabins", "search", "true"]);
	assert.equal((await t.submit(view(2, "changed", { foreground: "Notes" }))).type, "plan");
	for (const [name, buttons, more] of [
		["none", list("undo")], ["two", list("search notes", "search notes")],
		["a button, not a field", bar(1, ["search"])], ["in a dialog", list("search"), { modal: true }],
	]) {
		const t = task("Search this window for cabins");
		await t.take();
		await t.action(words);
		assert.equal((await t.submit(view(1, "observed", { buttons, ...more }))).type, "plan", name);
	}
	// A click has already put the cursor somewhere on purpose.
	const after = task("Search this window for cabins");
	await after.take();
	await after.action({ op: "key", target: "Command+F", nextActions: [words] });
	assert.equal((await after.submit(view(1, "changed", { foreground: "Notes" }))).op, "type");
});

test("a spreadsheet that is all the user asked for ends when it opens", async () => {
	const sheet = { title: "Budget", unit: "SEK", sample: false, columns: ["Amount"], rows: [["Paid", 45000], ["Ads", 30000], ["Total", "sum", 1, 2]] };
	for (const finish of [true, false]) {
		const t = task("Create a budget spreadsheet in SEK with Paid 45000, Ads 30000 and a Total");
		await t.take();
		assert.equal((await t.action({ op: "sheet", finish, sheet })).op, "sheet");
		assert.equal((await t.submit(view(1, "opened", { foreground: "Numbers" }))).type, finish ? "complete" : "plan");
	}
});

test("a press that did nothing, or opened something, is never called finished", async () => {
	for (const [name, end] of [
		["nothing", view(2, "unchanged", { buttons: bar(2, labels), ...pressed("button-1-3") })],
		["menu", view(2, "changed", { buttons: bar(2, ["as pdf"]), ...pressed("button-1-3", "revealed") })],
		["dialog", view(2, "changed", { modal: true, buttons: bar(2, ["replace", "cancel"]), ...pressed("button-1-3") })],
		["new wish", view(2, "changed", { steering: "actually print it", buttons: bar(2, labels), ...pressed("button-1-3") })],
	]) {
		const t = task("Press Save");
		await t.take();
		await t.action({ op: "press", target: "Save", finish: true });
		await t.submit(view(1, "observed", { buttons: bar(1, labels) }));
		assert.equal((await t.submit(end)).type, "plan", name);
	}
});

test("one answer with a whole plan runs to the end without another question", async () => {
	const end = { op: "press", target: "Save" };
	for (const nextActions of [
		[{ op: "press", target: "Comment" }, { ...end, finish: true }],
		[{ op: "press", target: "Comment" }, end, { op: "done" }],
	]) {
		const t = task("Press Bold, then Comment, then Save");
		await t.take();
		assert.equal((await t.action({ op: "press", target: "Bold", nextActions })).op, "inspectUI");
		let step = await t.submit(view(1, "observed", { buttons: bar(1, labels) }));
		for (const turn of [1, 2, 3]) {
			assert.equal(step.target, `button-${turn}-${turn}`);
			step = await t.submit(view(turn + 1, "changed", { buttons: bar(turn + 1, labels), ...pressed(`button-${turn}-${turn}`) }));
		}
		assert.equal(step.type, "complete");
	}
});

test("an early finish is not believed while a named button was never pressed", async () => {
	const t = task("Press Bold, then Comment, then Save");
	await t.take();
	await t.action({ op: "press", target: "Bold", finish: true });
	const press = await t.submit(view(1, "observed", { buttons: bar(1, labels) }));
	assert.equal(press.target, "button-1-1");
	const plan = await t.submit(view(2, "changed", { buttons: bar(2, labels), ...pressed("button-1-1") }));
	assert.equal(plan.type, "plan");
	assert.equal(JSON.parse(plan.data).feedback, undefined);
});

test("a plan stops when one of its steps fails, and its end is forgotten", async () => {
	const t = task("Press Bold, then Comment, then Save");
	await t.take();
	await t.action({ op: "press", target: "Bold", nextActions: [{ op: "press", target: "Comment" }, { op: "press", target: "Save", finish: true }] });
	await t.submit(view(1, "observed", { buttons: bar(1, labels) }));
	// Comment is gone, so the plan no longer fits.
	const plan = await t.submit(view(2, "changed", { buttons: bar(2, ["bold", "print"]), ...pressed("button-1-1") }));
	assert.equal(plan.type, "plan");
	await t.action({ op: "press", target: "button-2-2" });
	assert.equal((await t.submit(view(3, "changed", { buttons: bar(3, ["bold", "print"]), ...pressed("button-2-2") }))).type, "plan");
});

test("clearing or removing is never run from a plan made before the button was seen", async () => {
	for (const [effect, label] of [["clear", "clear canvas"], ["remove", "remove selection"], ["act", "undo"]]) {
		const t = task("Press Bold, then tidy the drawing");
		await t.take();
		await t.action({ op: "press", target: "Bold", nextActions: [{ op: "press", target: label, finish: true }] });
		await t.submit(view(1, "observed", { buttons: bar(1, ["bold"]) }));
		const list = bar(2, ["bold", label], { [label]: { effect } });
		const next = await t.submit(view(2, "changed", { buttons: list, ...pressed("button-1-1") }));
		// The last row shows the same plan does run for an ordinary button.
		assert.equal(next.type, effect === "act" ? "step" : "plan", effect);
	}
});

test("typing accepts the field in target and the words in text", async () => {
	for (const order of [
		{ op: "type", target: "Search", text: "cabins", submit: true },
		{ op: "type", target: "Search", other: "Search", text: "cabins", submit: true },
		{ op: "type", target: "cabins", other: "Search", submit: true, finish: false },
	]) {
		const t = task("Search this window for cabins");
		await t.take();
		assert.equal((await t.action(order)).op, "inspectUI");
		const step = await t.submit(view(1, "observed", { buttons: bar(1, ["undo", "search"], { search: { role: "field" } }) }));
		assert.equal(step.op, "type");
		assert.equal(step.target, "cabins");
		assert.equal(step.other, "search");
		assert.equal(step.submit, "true");
	}
	const t = task("Search this window for cabins");
	await t.take();
	assert.equal((await t.action({ op: "press", target: "Search", text: "cabins" })).type, "plan");
});

test("an answer that is also marked as the end is simply an answer", async () => {
	const said = [];
	for (const finish of [true, false]) {
		const t = task("What does this window say?", { sharing: "display" });
		assert.equal((await t.take()).type, "plan");
		assert.equal((await t.action({ op: "observe" })).op, "observe");
		const seen = await t.submit(view(1, "observed", { foreground: "Notes", image: "/9j/" + "A".repeat(88), isolated: true }));
		assert.equal(seen.type, "plan");
		said.push(await t.action({ op: "answer", target: "Two notes mention cabins.", finish }));
	}
	assert.match(JSON.stringify(said[0]).slice(0, 300), /Two notes mention cabins/);
	assert.deepEqual(said[0], said[1]);
	// A reply has no evidence at all, so there the mark stays a mistake.
	const saved = task("Save the document");
	await saved.take();
	assert.equal((await saved.action({ op: "reply", target: "Saved.", finish: true })).type, "plan");
	// The usual rules for an answer still decide.
	const t = task("Clear this drawing");
	await t.take();
	const claim = await t.action({ op: "answer", target: "It is cleared.", finish: true });
	assert.equal(claim.type, "plan");
	assert.match(JSON.parse(claim.data).feedback, /unconfirmed/);
});

test("a finish on a look, or an unknown word, is still refused", async () => {
	for (const order of [{ op: "observe", finish: true }, { op: "inspectUI", finish: true }, { op: "press", target: "Bold", end: true }]) {
		const t = task("Make this bold");
		await t.take();
		const plan = await t.action(order);
		assert.equal(plan.type, "plan");
		assert.match(JSON.parse(plan.data).feedback, /invalid-instruction/);
	}
});

test("the model is told how to give a whole plan", async () => {
	const { system } = await task("Make this bold and underlined").take();
	assert.match(system, /"nextActions":\[\{"op":"press","target":"Underline","finish":true\}\]/);
});

// The cases below came out of a review that tried to break the short cuts.

test("a press the Mac saw no answer to is not the end", async () => {
	const t = task("Press Save");
	await t.take();
	await t.action({ op: "press", target: "Save", finish: true });
	await t.submit(view(1, "observed", { buttons: bar(1, labels) }));
	const plan = await t.submit(view(2, "changed", { buttons: bar(2, labels), ...pressed("button-1-3", "acted", false) }));
	assert.equal(plan.type, "plan");
	// The model is not told, because it would take that as a reason to press again.
	assert.equal("seen" in JSON.parse(plan.data).pressed, false);
	assert.equal((await t.action({ op: "done" })).type, "complete");
});

test("a new word from the user, or a recovery, stops what was about to run", async () => {
	for (const more of [{ steering: "Cancel that, leave it unsaved" }, { recovery: { reason: "focus" } }]) {
		for (const [text, order, role] of [
			["Press Save", { op: "press", target: "Save", finish: true }, "button"],
			["Search for cabins", { op: "type", target: "cabins", other: "Save", submit: true }, "field"],
		]) {
			const t = task(text);
			await t.take();
			await t.action(order);
			const next = await t.submit(view(1, "observed", { buttons: bar(1, ["save"], { save: { role } }), ...more }));
			assert.notEqual(next.type, "step", JSON.stringify([more, order.op]));
		}
	}
});

test("typing into something that is not a text field is refused", async () => {
	for (const [name, list] of [
		["a button that sends", bar(1, ["send"], { send: { review: true } })], ["no such field", bar(1, ["undo"])],
	]) {
		const t = task("Type hello in the Send field");
		await t.take();
		const order = { op: "type", target: "Send", text: "hello" };
		await t.action(order);
		await t.submit(view(1, "observed", { buttons: list }));
		const again = await t.action(order);
		assert.equal(again.type, "plan", name);
		assert.match(JSON.parse(again.data).feedback, /no single text field/, name);
	}
});

test("words quoted in the request are typed once the field is found", async () => {
	const t = task('Type "cabins" into the Search field');
	await t.take();
	assert.equal((await t.action({ op: "type", target: "cabins", other: "Search" })).op, "inspectUI");
	const step = await t.submit(view(1, "observed", { buttons: bar(1, ["search"], { search: { role: "field" } }) }));
	assert.deepEqual([step.op, step.target, step.other], ["type", "cabins", "search"]);
});

test("a type step that does not say which words are the field is asked again", async () => {
	for (const order of [
		{ op: "type", target: "Search", text: "Search" }, { op: "type", target: "Search", other: "Comment", text: "cabins" },
	]) {
		const t = task("Search this window for cabins");
		await t.take();
		assert.equal((await t.action(order)).type, "plan");
	}
});

test("a plan is not the end while the model or the request says something is left", async () => {
	for (const [text, order] of [
		["Press Save, then Print", { op: "press", target: "Save", finish: true, remaining: ["Print"] }],
		["Press Save twice", { op: "press", target: "Save", finish: true }],
		["Press Save 3 times", { op: "press", target: "Save", nextActions: [{ op: "press", target: "Save", finish: true }] }],
	]) {
		const t = task(text);
		await t.take();
		await t.action(order);
		let next = await t.submit(view(1, "observed", { buttons: bar(1, ["save"]) }));
		for (let turn = 1; next.type === "step" && turn < 4; turn++) {
			assert.equal(next.op, "press", text);
			next = await t.submit(view(turn + 1, "changed", { buttons: bar(turn + 1, ["save"]), ...pressed(`button-${turn}-1`) }));
		}
		assert.equal(next.type, "plan", text);
		assert.equal("seen" in JSON.parse(next.data).pressed, false, text);
	}
});

test("choosing a drawing tool is not a drawing", async () => {
	const t = task("Draw a rectangle");
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: bar(1, ["rectangle"], { rectangle: { role: "tool", effect: "select" } }) }));
	await t.action({ op: "press", target: "button-1-1", finish: true });
	const list = bar(2, ["rectangle"], { rectangle: { role: "tool", effect: "select" } });
	assert.equal((await t.submit(view(2, "changed", { buttons: list, ...pressed("button-1-1", "selected") }))).type, "plan");
});

test("a plan made for a button that is not there is dropped", async () => {
	const t = task("Press Bold then Save");
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: bar(1, ["bold text", "save"]) }));
	const asked = await t.action({ op: "press", target: "Bold", nextActions: [{ op: "press", target: "Save", finish: true }] });
	assert.equal(asked.type, "plan");
	assert.equal((await t.action({ op: "press", target: "button-1-1" })).target, "button-1-1");
	assert.equal((await t.submit(view(2, "changed", { buttons: bar(2, ["bold text", "save"]), ...pressed("button-1-1") }))).type, "plan");
});

test("a planned step can never clear, remove or need approval, however it is named", async () => {
	const extra = { archive: { review: true }, "clear all": {}, "button-1-3": {} };
	const names = ["options", "archive", "button-1-2", "clear all"];
	for (const step of [
		{ op: "click", target: "button-1-4" }, { op: "press", target: "button-1-4" }, { op: "click", target: "clear all" },
		{ op: "press", target: "button-1-2" }, { op: "press", target: "archive" },
	]) {
		const t = task("Show the options");
		await t.take();
		await t.action({ op: "inspectUI" });
		await t.submit(view(1, "observed", { buttons: bar(1, names, extra) }));
		await t.action({ op: "press", target: "button-1-1", nextActions: [{ ...step, finish: true }] });
		const next = await t.submit(view(2, "changed", { buttons: bar(2, names, extra), ...pressed("button-1-1") }));
		assert.equal(next.type, "plan", JSON.stringify(step));
	}
});

test("a cursor in another field, or some other key, does not decide where text goes", async () => {
	const words = { op: "type", target: "cabins", other: "Search", submit: true };
	const comment = { op: "click", target: "comment", effect: "focus" };
	const t = task("Click Comment then search for cabins");
	await t.take();
	await t.action({ op: "inspect" });
	await t.submit(view(1, "observed", { inputs: [comment] }));
	await t.action({ op: "click", target: "comment", nextActions: [words] });
	assert.equal((await t.submit(view(2, "changed", { verified: comment }))).op, "inspectUI");
	const other = task("Search for cabins");
	await other.take();
	await other.action({ op: "key", target: "Escape", nextActions: [words] });
	assert.equal((await other.submit(view(1, "changed", { foreground: "Notes" }))).op, "inspectUI");
});

test("a button with the exact name wins over a field that only sounds like it", async () => {
	const t = task("Find cabins in Search");
	await t.take();
	await t.action({ op: "type", target: "Search", text: "cabins", submit: true });
	const list = bar(1, ["search", "research notes"], { "research notes": { role: "field" } });
	assert.equal((await t.submit(view(1, "observed", { buttons: list }))).type, "plan");
});

test("an app that lists no text fields is still usable after one correction", async () => {
	const words = { op: "type", target: "cabins", other: "Search" };
	for (const text of ["Search for cabins", 'Type "cabins" into the Search field']) {
		const t = task(text);
		await t.take();
		await t.action(words);
		await t.submit(view(1, "observed", { buttons: [] }));
		assert.match(JSON.parse((await t.action(words)).data).feedback, /no single text field/);
		assert.equal((await t.action(words)).op, "type", text);
	}
});

test("typing planned behind a press waits when that press opened a menu", async () => {
	const t = task("Press Edit and look for cabins");
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: bar(1, ["edit"], { edit: { role: "menu", effect: "reveal" } }) }));
	await t.action({ op: "press", target: "button-1-1", nextActions: [{ op: "type", target: "cabins", submit: true }] });
	assert.equal((await t.submit(view(2, "changed", { buttons: bar(2, ["find", "undo"]), ...pressed("button-1-1", "revealed", false) }))).type, "plan");
});

test("counting follows presses that worked, and the way people say it", async () => {
	// The first try never reached the button.
	const t = task("Press Add twice");
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: bar(1, ["add"]) }));
	await t.action({ op: "press", target: "button-1-1" });
	await t.submit(view(2, "unchanged", { buttons: bar(2, ["add"]), ...pressed("button-1-1", "acted", false) }));
	await t.action({ op: "press", target: "button-2-1", nextActions: [{ op: "press", target: "Add", finish: true }] });
	const second = await t.submit(view(3, "changed", { buttons: bar(3, ["add"]), ...pressed("button-2-1") }));
	assert.equal(second.target, "button-3-1");
	for (const text of ["Press Zoom In, then press it again", "Press the plus button twice", "Go bigger with two presses of Zoom In"]) {
		const t = task(text);
		await t.take();
		await t.action({ op: "inspectUI" });
		await t.submit(view(1, "observed", { buttons: bar(1, ["zoom in", "save"]) }));
		await t.action({ op: "press", target: "button-1-1", nextActions: [{ op: "press", target: "Zoom In" }] });
		assert.equal((await t.submit(view(2, "changed", { buttons: bar(2, ["zoom in", "save"]), ...pressed("button-1-1") }))).op, "press", text);
	}
	// Two counted parts: the first alone is not the end.
	const both = task("Press Add twice then Save twice");
	await both.take();
	await both.action({ op: "inspectUI" });
	await both.submit(view(1, "observed", { buttons: bar(1, ["add"]) }));
	await both.action({ op: "press", target: "button-1-1", nextActions: [{ op: "press", target: "Add", finish: true }] });
	await both.submit(view(2, "changed", { buttons: bar(2, ["add"]), ...pressed("button-1-1") }));
	assert.equal((await both.submit(view(3, "changed", { buttons: bar(3, ["add"]), ...pressed("button-2-1") }))).type, "plan");
});

// The last review compared every answer with how Saga behaved before.

test("a plan stops at a button ID, whatever that ID or its label turns into", async () => {
	for (const [names, step] of [
		[["options", "archive"], { op: "press", target: "button-1-2" }], [["options", "button-2-2"], { op: "press", target: "button-1-2" }],
		[["options", "archive"], { op: "click", target: "button-2-2" }],
	]) {
		const t = task("Show the options");
		await t.take();
		await t.action({ op: "inspectUI" });
		await t.submit(view(1, "observed", { buttons: bar(1, names) }));
		await t.action({ op: "press", target: "button-1-1", nextActions: [{ ...step, finish: true }] });
		assert.equal((await t.submit(view(2, "changed", { buttons: bar(2, ["options", "archive"]), ...pressed("button-1-1") }))).type, "plan");
	}
});

test("a verified click that is the end runs nothing after it", async () => {
	const comment = { op: "click", target: "comment", effect: "focus" };
	const run = async (text, order) => {
		const t = task(text);
		await t.take();
		await t.action({ op: "inspect" });
		await t.submit(view(1, "observed", { inputs: [comment] }));
		const step = await t.action(order);
		return step.type === "plan" ? step : t.submit(view(2, "changed", { verified: comment }));
	};
	assert.equal((await run("Click Comment", { op: "click", target: "comment", finish: true, nextActions: [{ op: "type", target: "hello", submit: true }] })).type, "complete");
	// "done" behind it does not outweigh what the model says is left.
	assert.equal((await run("Click Comment then type hello", { op: "click", target: "comment", remaining: ["type hello"], nextActions: [{ op: "done" }] })).type, "plan");
});

test("a removal or a clear is the end, as before", async () => {
	for (const [text, label, effect, receipt] of [
		["Delete the selected shape", "delete selection", "remove", "removed"], ["Clear this drawing", "clear canvas", "clear", "cleared"],
	]) {
		const t = task(text);
		await t.take();
		await t.action({ op: "inspectUI" });
		await t.submit(view(1, "observed", { buttons: bar(1, [label], { [label]: { effect } }) }));
		await t.action({ op: "press", target: "button-1-1", nextActions: [{ op: "key", target: "Delete" }] });
		assert.equal((await t.submit(view(2, "changed", { buttons: [], ...pressed("button-1-1", receipt, false) }))).type, "complete");
	}
});

test("asking where a clearing button is does not press it", async () => {
	const t = task("Show me the Clear All button");
	await t.take();
	await t.action({ op: "press", target: "Clear All" });
	assert.equal((await t.submit(view(1, "observed", { buttons: bar(1, ["save", "clear all"]) }))).type, "plan");
});

test("a corrected button also drops what was still queued", async () => {
	const t = task("Search for cabins");
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: bar(1, ["options"]) }));
	await t.action({ op: "press", target: "button-1-1", nextActions: [{ op: "press", target: "Search" }, { op: "type", target: "cabins", submit: true }] });
	assert.equal((await t.submit(view(2, "changed", { buttons: bar(2, ["search filters"]), ...pressed("button-1-1") }))).type, "plan");
	assert.equal((await t.action({ op: "press", target: "button-2-1" })).op, "press");
	assert.equal((await t.submit(view(3, "changed", { buttons: [], ...pressed("button-2-1") }))).type, "plan");
});

test("the new way to write a type step needs a field that is really there", async () => {
	const words = { op: "type", target: "Search", text: "cabins", submit: true };
	for (const list of [bar(1, ["research notes"], { "research notes": { role: "field" } }), bar(1, ["undo"])]) {
		const t = task("Search for cabins");
		await t.take();
		await t.action({ op: "inspectUI" });
		await t.submit(view(1, "observed", { buttons: list }));
		for (const _ of [1, 2, 3]) assert.equal((await t.action(words)).type, "plan");
	}
	const t = task("Search for cabins");
	await t.take();
	await t.action({ op: "observe" });
	await t.submit(view(1, "observed", { foreground: "Notes" }));
	await t.action({ op: "clickAt", point: [500, 500], target: "Comment" });
	await t.submit(view(2, "changed", { foreground: "Notes" }));
	assert.equal((await t.action(words)).op, "inspectUI");
});

test("a planned repeat, such as two equal digits, runs as planned", async () => {
	const t = task("Enter 11 on the calculator");
	await t.take();
	await t.action({ op: "inspectUI" });
	await t.submit(view(1, "observed", { buttons: bar(1, ["1", "2"]) }));
	await t.action({ op: "press", target: "1", nextActions: [{ op: "press", target: "1" }] });
	assert.equal((await t.submit(view(2, "changed", { buttons: bar(2, ["1", "2"]), ...pressed("button-1-1") }))).target, "button-2-1");
});

test("names with accents match the plain letters the Mac lists", async () => {
	const t = task("Skriv stugor i Sök");
	await t.take();
	await t.action({ op: "type", target: "stugor", other: "Sök", submit: true });
	const step = await t.submit(view(1, "observed", { buttons: bar(1, ["sok"], { sok: { role: "field" } }) }));
	assert.deepEqual([step.op, step.target, step.other], ["type", "stugor", "sok"]);
	// And a named button with an accent still counts as unfinished.
	const two = task("Tryck på Spara och Öppna");
	await two.take();
	await two.action({ op: "press", target: "Spara", finish: true });
	await two.submit(view(1, "observed", { buttons: bar(1, ["spara", "oppna"]) }));
	assert.equal((await two.submit(view(2, "changed", { buttons: bar(2, ["spara", "oppna"]), ...pressed("button-1-1") }))).type, "plan");
});

test("a reply without evidence is refused in every wording", async () => {
	for (const more of [{ finish: true }, { finish: false }, { nextActions: [{ op: "done" }] }]) {
		const t = task("Save this draft");
		await t.take();
		assert.equal((await t.action({ op: "reply", target: "Saved.", ...more })).type, "plan", JSON.stringify(more));
	}
});

test("a plan that draws on an app it still has to open keeps its first step", async () => {
	const draw = { op: "overlayRender", overlayScene: { primitives: [] } };
	for (const nextActions of [[draw], [{ op: "observe" }, draw], [{ op: "inspect" }]]) {
		const t = task("Open Slack and show me the unread messages");
		await t.take();
		const step = await t.action({ op: "focus", target: "Slack", nextActions });
		assert.equal(step.op, "focus", JSON.stringify(nextActions));
	}
	// Anything else that is wrong with a plan is still refused.
	for (const order of [
		{ op: "focus", target: "Slack", nextActions: [{ op: "done" }] },
		{ op: "focus", target: "Slack", nextActions: [{ op: "press", target: "x", extra: 1 }] },
		{ op: "focus", target: "Slack", extra: 1, nextActions: [draw] },
		{ op: "reply", target: "Done.", nextActions: [draw] },
	]) {
		const t = task("Open Slack and show me the unread messages");
		await t.take();
		assert.equal((await t.action(order)).type, "plan", JSON.stringify(order));
	}
});

test("asked to show something, the model is told to draw it", async () => {
	const told = async (text, extra) => (await task(text, extra).take()).system.includes("They want to be shown.");
	for (const text of ["Show me where the unread messages are", "Where is the share button?", "Point out the search field",
		"Walk me through this page", "Which button exports it?", "Show me how to mute a channel"])
		assert.equal(await told(text, { foreground: "Slack" }), true, text);
	for (const text of ["Make the title bold", "What is the capital of Peru?"])
		assert.equal(await told(text, { foreground: "Slack" }), false, text);
	// "And the next one?" after a drawing is about the drawing.
	const recentTurns = [{ request: "Where is the share button?", outcome: "completed", reply: "Drew on the screen.", source: "screen" }];
	assert.equal(await told("And the next one?", { foreground: "Slack", recentTurns }), true);
	assert.equal(await told("And the next one?", { foreground: "Slack" }), false);
});

test("by voice, an app the person named a moment ago can come forward again", async () => {
	const recentTurns = [{ request: "Open Slack", outcome: "completed" }];
	const ask = async (text, turns, target = "Slack") => {
		const t = task(text, { input: "voice", foreground: "Finder", recentTurns: turns });
		await t.take();
		return t.action({ op: "focus", target });
	};
	assert.equal((await ask("Show me the unread ones", recentTurns)).op, "focus");
	assert.notEqual((await ask("Show me the unread ones", undefined)).op, "focus");
	assert.notEqual((await ask("Show me the unread ones", recentTurns, "Mail")).op, "focus");
	// An app that only Saga mentioned was never asked for.
	assert.notEqual((await ask("Show me the unread ones",
		[{ request: "What is open?", outcome: "answered", reply: "Slack and Mail", source: "screen" }])).op, "focus");
	// A request that names another app is about that one.
	for (const text of ["Open Figma", "Open Figma and show me the last file", "Switch to Mail"])
		assert.notEqual((await ask(text, recentTurns)).op, "focus", text);
	assert.equal((await ask("Open it again", recentTurns)).op, "focus");
	const said = (request, more = {}) => [{ request, outcome: "completed", ...more }];
	for (const request of ["Open Slack and tell me what is new", "What's new in Slack?", "Go to my Slack", "Slack kholo", "Slack खोलो",
		"Open Slack and close Notes", "Open Slack, don't close it", "Slack खोलो और इसका मतलब बताओ", "Open Slack."])
		assert.equal((await ask("Show me the unread ones", said(request))).op, "focus", request);
	// Only a request for that app counts, not every mention of its name.
	for (const request of ["Don't open Slack", "Close Slack", "Slack is slow today", "Open Slackline", "Slack मत खोलो", "Open slack.com",
		"Open Notes, not Slack", "Open Notes and close Slack", "Don't go and open Slack", "Don't close Slack"])
		assert.notEqual((await ask("Show me the unread ones", said(request))).op, "focus", request);
	// What they said last about the app counts.
	const both = (...texts) => texts.flatMap(text => said(text));
	assert.notEqual((await ask("Show me the unread ones", both("Open Slack", "Don't open Slack"))).op, "focus");
	assert.equal((await ask("Show me the unread ones", both("Close Slack", "Open Slack", "What time is it?"))).op, "focus");
	assert.equal((await ask("Show me the unread ones", both("Open Slack", "Don't close Slack"))).op, "focus");
	// Talk with the Live voice was never a request.
	assert.notEqual((await ask("Show me the unread ones", said("Open Slack", { source: "talk" }))).op, "focus");
});

test("talk with the Live voice in between never makes a private visit an ordinary one", async () => {
	const talk = { request: "What is Reddit?", outcome: "answered", reply: "A forum", source: "talk" };
	for (const between of [[], [talk]]) {
		const t = task("Actually, I mean Reddit", { input: "voice", foreground: "Finder",
			recentTurns: [{ request: "Open Wikipedia incognito", outcome: "completed" }, ...between] });
		await t.take();
		assert.notEqual((await t.action({ op: "visit", target: "reddit.com" })).op, "visit");
	}
	// "It" is still unclear after talk, so the window in front is left alone.
	const m = task("Minimize it", { input: "voice", foreground: "Notes",
		recentTurns: [{ request: "What is Slack?", outcome: "answered", reply: "A chat app", source: "talk" }] });
	await m.take();
	assert.notEqual((await m.action({ op: "minimize", target: "Notes" })).op, "minimize");
});

test("a request that also wants an answer, or a second control, is not over early", async () => {
	const t = task("Create a spreadsheet in SEK with A 1 and B 2 and tell me which is larger");
	await t.take();
	const sheet = { title: "Budget", unit: "SEK", sample: false, columns: ["Amount"], rows: [["A", 1], ["B", 2]] };
	await t.action({ op: "sheet", finish: true, sheet });
	assert.equal((await t.submit(view(1, "opened", { foreground: "Numbers" }))).type, "plan");
	const nav = [{ label: "settings", role: "tab", selected: false }, { label: "sync", role: "button" }];
	const s = task("Open Settings and enable Sync");
	await s.take();
	await s.action({ op: "observe" });
	await s.submit(view(1, "observed", { foreground: "Notes", controls: ["settings", "sync"], navigation: nav }));
	assert.equal((await s.action({ op: "click", target: "settings", finish: true })).op, "click");
	nav[0].selected = true;
	assert.equal((await s.submit(view(2, "changed", { controls: ["settings", "sync"], navigation: nav }))).type, "plan");
});

test("a step that is both the end and followed by more is refused", async () => {
	for (const order of [
		{ op: "press", target: "Save", finish: true, nextActions: [{ op: "press", target: "Print" }] },
		{ op: "press", target: "Save", nextActions: [{ op: "press", target: "Print", finish: true }, { op: "press", target: "Bold" }] },
	]) {
		const t = task("Press Save");
		await t.take();
		assert.equal((await t.action(order)).type, "plan");
	}
});

test("a cursor just placed in one field is not used for words meant for another", async () => {
	const t = task("Click Comment then search for cabins");
	await t.take();
	await t.action({ op: "inspectUI" });
	const list = (turn) => bar(turn, ["comment"], { comment: { role: "field" } });
	await t.submit(view(1, "observed", { buttons: list(1) }));
	await t.action({ op: "press", target: "button-1-1" });
	await t.submit(view(2, "changed", { buttons: list(2), ...pressed("button-1-1") }));
	const asked = await t.action({ op: "type", target: "cabins", other: "Search", submit: true });
	assert.match(JSON.parse(asked.data).feedback, /no single text field/);
});

test("after a shortcut a type step does what it always did, and the new wording is strict", async () => {
	const field = { role: "field" };
	const words = { op: "type", target: "cabins", other: "Search", submit: true };
	const extra = { "research notes": field, "search this site": field, searchbox: field, message: field, search: field };
	for (const names of [["research notes", "search this site"], ["searchbox", "message"], ["search", "message"], ["undo"]]) {
		for (const key of ["Command+F", "Command+K"]) {
			const t = task("Search for cabins");
			await t.take();
			await t.action({ op: "key", target: key, nextActions: [words] });
			const step = await t.submit(view(1, "changed", { foreground: "Chat", buttons: bar(1, names, extra) }));
			assert.deepEqual([step.op, step.target, step.other, step.submit], ["type", "cabins", "Search", "true"], names[0]);
		}
	}
	const reworded = { op: "type", target: "Search", text: "cabins", submit: true };
	for (const [names, planned, type] of [
		[["research notes"], false, "plan"], [["research notes"], true, "plan"], [["searchbox", "message"], false, "plan"],
		[["search this site"], true, "plan"], [["search", "message"], false, "step"], [["search", "message"], true, "step"],
	]) {
		const t = task("Search for cabins");
		await t.take();
		await t.action({ op: "key", target: "Command+K", ...(planned ? { nextActions: [reworded] } : {}) });
		let next = await t.submit(view(1, "changed", { foreground: "Chat", buttons: bar(1, names, extra) }));
		if (!planned) next = await t.action(reworded);
		assert.equal(next.type, type, JSON.stringify([names, planned]));
		if (type === "step") assert.equal(next.other, "search");
	}
});

test("words planned behind a press wait when nothing showed that it worked", async () => {
	for (const [seen, type] of [[false, "plan"], [true, "step"]]) {
		const t = task("Click Search and enter cabins, then press Return");
		await t.take();
		await t.action({ op: "inspectUI" });
		const list = (turn) => bar(turn, ["search", "comment"], { comment: { role: "field" } });
		await t.submit(view(1, "observed", { buttons: list(1) }));
		await t.action({ op: "press", target: "button-1-1", nextActions: [{ op: "type", target: "cabins", submit: true, finish: true }] });
		assert.equal((await t.submit(view(2, "changed", { buttons: list(2), ...pressed("button-1-1", "acted", seen) }))).type, type);
	}
});

test("the same digit can be pressed again without a question", async () => {
	for (const digit of ["1", "seven"]) {
		const t = task("Enter 11 on the calculator");
		await t.take();
		await t.action({ op: "inspectUI" });
		await t.submit(view(1, "observed", { buttons: bar(1, [digit, "add"]) }));
		await t.action({ op: "press", target: "button-1-1" });
		await t.submit(view(2, "changed", { buttons: bar(2, [digit, "add"]), ...pressed("button-1-1", "acted", false) }));
		assert.equal((await t.action({ op: "press", target: "button-2-1" })).op, "press", digit);
	}
});

test("without the screen, Saga says so instead of guessing", async () => {
	const looked = async () => {
		const t = task("What should my next move be?", { foreground: "Chess" });
		await t.take();
		await t.action({ op: "observe" });
		await t.submit(view(1, "observed", { controls: ["Resign"] }));
		return t;
	};
	const guessing = await looked();
	const told = await guessing.action({ op: "reply", target: "Move your knight." });
	assert.equal(told.type, "plan");
	assert.match(JSON.parse(told.data).feedback, /not shared/u);
	// Twice is enough. The person hears what is missing.
	assert.deepEqual(await guessing.action({ op: "reply", target: "Move your knight." }), { type: "result", status: "needs-display" });
	const asking = await looked();
	assert.equal((await asking.action({ op: "reply", target: "Move your knight." })).type, "plan");
	assert.equal((await asking.action({ op: "stop", target: "Which side do you play?" })).type, "display");
	const honest = await looked();
	assert.equal((await honest.action({ op: "answer", target: "I need to see it." })).status, "needs-display");
	const direct = await looked();
	assert.equal((await direct.action({ op: "needsView" })).type, "plan");
	assert.equal((await direct.action({ op: "needsView" })).status, "needs-display");
});

test("what they called off explains, and allows nothing", async () => {
	const visit = async (text, outcome, request = "Go to chess.com") => {
		const t = task(text, { foreground: "Notes", recentTurns: [{ request, outcome }] });
		await t.take();
		return t.action({ op: "visit", target: "chess.com" });
	};
	assert.equal((await visit("Try again", "failed")).confirm, "false");
	for (const text of ["Try again", "What time is it?"]) {
		const step = await visit(text, "stopped");
		assert.equal(step.confirm, "true", text);
	}
	// A private request stays private, also after a stop.
	const hidden = await visit("Try again", "stopped", "Go to chess.com in a private window");
	assert.notEqual(hidden.op, "visit");
	const focus = async (outcome) => {
		const t = task("Show me the unread ones", { input: "voice", foreground: "Finder", recentTurns: [{ request: "Open Slack", outcome }] });
		await t.take();
		return (await t.action({ op: "focus", target: "Slack" })).op;
	};
	assert.equal(await focus("completed"), "focus");
	assert.notEqual(await focus("stopped"), "focus");
	const plan = await task("No, the other one", { foreground: "Chess", recentTurns: [{ request: "Take the pawn", outcome: "stopped" }] }).take();
	assert.deepEqual(JSON.parse(plan.data).recentTurns, [{ request: "Take the pawn", outcome: "stopped" }]);
	assert.match(plan.system, /they called it off/u);
});

test("the next move knows the last one, and it permits nothing by itself", async () => {
	const recentTurns = [
		{ request: "Make the next move", outcome: "completed", reply: "On the screen I moved “knight g1 to f3”.", source: "screen" },
		{ request: "Open the one below", outcome: "failed", reply: "Stopped: The active window changed." },
	];
	const plan = await task("And the next one?", { foreground: "Chess", sharing: "display", recentTurns }).take();
	assert.deepEqual(JSON.parse(plan.data).recentTurns, recentTurns);
	assert.match(plan.system, /or did on it/u);
	const t = task("Go on", { foreground: "Finder", recentTurns: [{ request: "Make a move", outcome: "completed",
		reply: "On the screen I clicked “Slack”.", source: "screen" }] });
	await t.take();
	assert.notEqual((await t.action({ op: "focus", target: "Slack" })).op, "focus");
});

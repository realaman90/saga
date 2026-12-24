import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

const source = readFileSync(".build/policy.js", "utf8");
const image = "/9j/" + "A".repeat(88);
const desk = {
	screens: [
		{ id: 1, kind: "built-in", place: "main", current: true },
		{ id: 2, kind: "external", place: "above" },
	],
	windows: [
		{ app: "Preview", screen: 1, state: "front" },
		{ app: "FaceTime", screen: 2, state: "visible" },
		{ app: "Notes", screen: 2, state: "covered" },
	],
};
const start = (extra = {}) => {
	const ctx = vm.createContext({});
	vm.runInContext(source, ctx, { timeout: 3000 });
	const engine = ctx.Saga;
	engine.start(JSON.stringify({
		mode: "live", input: "typed", text: "Tile my windows", sharing: "display", recoverable: true, desk, ...extra,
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
const arranged = (turn, placed, extra = {}) => ({ turn, result: "arranged", controls: [], placed, ...extra });

test("the model hears which apps are open where, and how to see them", async () => {
	const plan = await start().take();
	const data = JSON.parse(plan.data);
	assert.deepEqual(data.desk, desk);
	assert.match(plan.system, /"target":"screens"/u);
	assert.match(plan.system, /"op":"arrange"/u);
	// Without a shared screen it hears nothing of the kind, and can still move what was named.
	const off = await start({ sharing: "map", desk: undefined }).take();
	assert.equal(JSON.parse(off.data).desk, undefined);
	assert.doesNotMatch(off.system, /"target":"screens"/u);
	assert.match(off.system, /"op":"arrange"/u);
});

test("a question about another screen gets a picture of all of them", async () => {
	const t = start({ text: "Who is on the call?", image, isolated: true });
	assert.equal(JSON.parse((await t.take()).data).viewScope, "only the foreground window");
	const step = await t.action({ op: "observe", target: "screens" });
	assert.equal(step.op, "observe");
	assert.equal(step.target, "screens");
	const next = await t.submit({ turn: 1, result: "observed", controls: [], image, screens: true });
	assert.equal(JSON.parse(next.data).viewScope, "all screens");
	// A place in that picture is not a place in the window in front.
	const again = await t.action({ op: "clickAt", point: [500, 500], target: "Mute" });
	assert.equal(again.type, "plan");
	assert.match(JSON.parse(again.data).feedback, /all screens/u);
	const focus = await t.action({ op: "focus", target: "FaceTime" });
	assert.equal(focus.op, "focus");
	assert.equal(focus.target, "FaceTime");
});

test("an answer read from all screens doesn't point at a place", async () => {
	const t = start({ text: "Who is on the call?" });
	await t.take();
	await t.action({ op: "observe", target: "screens" });
	await t.submit({ turn: 1, result: "observed", controls: [], image, screens: true });
	const said = await t.action({ op: "answer", target: "One person, with a red scarf." });
	assert.equal(said.type, "display");
	assert.equal(said.show, undefined);
});

test("“can you see my screen” looks at everything, not just the window in front", async () => {
	const t = start({ text: "What's on my screen?", image, isolated: true });
	await t.take();
	const step = await t.action({ op: "answer", target: "A picture in Preview." });
	assert.equal(step.op, "observe");
	assert.equal(step.target, "screens");
	const one = start({
		text: "What's on my screen?", image, isolated: true,
		desk: { screens: [{ id: 1, kind: "built-in", place: "main", current: true }], windows: [desk.windows[0]] },
	});
	await one.take();
	assert.equal((await one.action({ op: "answer", target: "A picture in Preview." })).type, "display");
});

test("a picture of all screens only follows the question for it", async () => {
	const t = start({ text: "Who is on the call?" });
	await t.take();
	await t.action({ op: "observe", target: "window" });
	const next = await t.submit({ turn: 1, result: "observed", controls: [], image, screens: true });
	assert.equal(next.type, "plan");
	assert.notEqual(JSON.parse(next.data).viewScope, "all screens");
});

test("windows go where they were asked to, in any language", async () => {
	for (const text of ["Put FaceTime on the left and Notes on the right", "Lägg FaceTime till vänster och Notes till höger", "FaceTime को बाईं ओर और Notes को दाईं ओर रखो"]) {
		const t = start({ text });
		await t.take();
		const step = await t.action({ op: "arrange", windows: [
			{ app: "FaceTime", spot: "left" }, { app: "Notes", spot: "Right half", screen: 1 },
		], finish: true });
		assert.equal(step.op, "arrange", text);
		assert.deepEqual(JSON.parse(step.windows), [
			{ app: "FaceTime", spot: "left" }, { app: "Notes", spot: "right", screen: 1 },
		]);
		const end = await t.submit(arranged(1, [
			{ app: "FaceTime", spot: "left", screen: 2, state: "placed" },
			{ app: "Notes", spot: "right", screen: 1, state: "placed" },
		]));
		assert.equal(end.type, "complete");
	}
});

test("one that stayed where it was is told", async () => {
	const t = start({ text: "Put FaceTime on the left" });
	await t.take();
	await t.action({ op: "arrange", windows: [{ app: "FaceTime", spot: "left" }], finish: true });
	const next = await t.submit(arranged(1, [{ app: "FaceTime", spot: "left", screen: 2, state: "stayed" }]));
	assert.equal(next.type, "plan");
	assert.equal(JSON.parse(next.data).placed[0].state, "stayed");
	assert.equal((await t.action({ op: "stop", target: "FaceTime didn’t move." })).type, "display");
});

test("everything that is open, the window in front, and without the screen", async () => {
	const all = start();
	await all.take();
	assert.equal((await all.action({ op: "arrange", target: "all", finish: true })).target, "all");
	const here = start({ text: "Center this window" });
	await here.take();
	assert.deepEqual(JSON.parse((await here.action({ op: "arrange", windows: [{ spot: "centre" }] })).windows), [{ app: "", spot: "center" }]);
	const off = start({ text: "Put Safari left and Notes right", sharing: "map", desk: undefined });
	await off.take();
	assert.equal((await off.action({ op: "arrange", windows: [{ app: "Safari", spot: "left" }, { app: "Notes", spot: "right" }] })).op, "arrange");
});

test("nothing moves on a guess", async () => {
	for (const [text, order] of [
		["Put FaceTime on the left", { op: "arrange", windows: [{ app: "Mail", spot: "left" }] }],
		["Put FaceTime on the left", { op: "arrange", windows: [{ app: "FaceTime", spot: "left", screen: 5 }] }],
		["Put FaceTime on the left", { op: "arrange", windows: [{ app: "FaceTime", spot: "left" }, { app: "Notes", spot: "left" }] }],
		["How do I tile my windows?", { op: "arrange", target: "all" }],
		["Tile my windows", { op: "arrange", target: "FaceTime" }],
		["Tile my windows", { op: "arrange" }],
		["Tile my windows", { op: "arrange", windows: [{ app: "Notes", spot: "under the table" }] }],
	]) {
		const t = start({ text });
		await t.take();
		const next = await t.action(order);
		assert.equal(next.type, "plan", JSON.stringify(order));
		assert.ok(JSON.parse(next.data).feedback);
	}
});

test("a wrong list is left out, and never stops the request", async () => {
	for (const bad of [
		{ ...desk, windows: [{ app: "Notes", screen: 7, state: "front" }] },
		{ ...desk, screens: [desk.screens[0], desk.screens[0]] },
		{ ...desk, windows: [{ app: "Notes", screen: 1, state: "front", title: "Diary" }] },
	]) {
		const plan = await start({ desk: bad }).take();
		assert.equal(plan.type, "plan");
		assert.equal(JSON.parse(plan.data).desk, undefined);
	}
	const odd = await start({ desk: { ...desk, windows: [...desk.windows, { app: "sk-" + "a1B2".repeat(12), screen: 1, state: "covered" }] } }).take();
	assert.deepEqual(JSON.parse(odd.data).desk, desk);
});

test("a place in the picture of all screens is never clicked, also not later in the plan", async () => {
	for (const step of [{ op: "clickAt", point: [800, 300] }, { op: "dragAt", point: [100, 100], to: [800, 300] }]) {
		const t = start({ text: "Click the play button on my other screen", image, isolated: true });
		await t.take();
		await t.action({ op: "observe", target: "screens" });
		await t.submit({ turn: 1, result: "observed", controls: [], image, screens: true });
		const look = await t.action({ op: "observe", target: "window", nextActions: [step] });
		assert.equal(look.op, "observe");
		const next = await t.submit({ turn: 2, result: "observed", controls: [], image, isolated: true });
		assert.equal(next.type, "plan");
		// From that picture it may.
		assert.equal((await t.action(step)).op, step.op);
	}
});

test("nothing is typed after moving windows before the result was read", async () => {
	const t = start({ text: "Put Notes on the left and Preview on the right, then write hello in Notes" });
	await t.take();
	const windows = [{ app: "Notes", spot: "left" }, { app: "Preview", spot: "right" }];
	const step = await t.action({ op: "arrange", windows, nextActions: [{ op: "type", text: "hello" }] });
	assert.equal(step.op, "arrange");
	const next = await t.submit(arranged(1, [
		{ app: "Notes", spot: "left", screen: 1, state: "stayed" }, { app: "Preview", spot: "right", screen: 1, state: "placed" },
	], { foreground: "Preview" }));
	assert.equal(next.type, "plan");
});

test("a request about something else moves no windows by mistake", async () => {
	for (const [text, order] of [
		["Summarize this document", { op: "arrange", target: "all", finish: true }],
		["Put Preview on the left", { op: "arrange", target: "all", finish: true }],
		["Read the selected text", { op: "arrange", windows: [{ app: "Notes", spot: "left" }] }],
	]) {
		const t = start({ text });
		await t.take();
		const again = await t.action(order);
		assert.equal(again.type, "plan", text);
		assert.match(again.data, /give the same step again/u);
		// The model is asked once. It may know words that Saga doesn't.
		assert.equal((await t.action(order)).op, "arrange");
	}
	// Words about something else don't count as windows.
	for (const text of ["Organize my notes by date", "Read the full text of every paragraph", "List all my favorite coins", "Read my screen", "List all open windows", "Move Notes to the left of the second screen", "Move this window to the other screen", "Tile this window to the left"]) {
		const t = start({ text });
		await t.take();
		assert.equal((await t.action({ op: "arrange", target: "all" })).type, "plan", text);
	}
	// A "without" isn't a no.
	for (const [text, windows] of [
		["Center this window without resizing it", [{ app: "", spot: "center" }]],
		["Center this window but do not resize it", [{ app: "", spot: "center" }]],
		["Tile Notes and Preview without moving anything else", [{ app: "Notes", spot: "left" }, { app: "Preview", spot: "right" }]],
	]) {
		const t = start({ text });
		await t.take();
		assert.equal((await t.action({ op: "arrange", windows })).op, "arrange", text);
	}
	for (const text of ["Lägg alla fönster bredvid varandra", "सभी विंडो को साथ में लगाओ", "Pon todas las ventanas en la pantalla"]) {
		const t = start({ text });
		await t.take();
		const step = await t.action({ op: "arrange", target: "all", finish: true });
		assert.equal(step.op, "arrange", text);
	}
});

test("all screens are looked at twice at most", async () => {
	const t = start({ text: "What is on my other screen?", image, isolated: true });
	await t.take();
	for (const turn of [1, 2]) {
		assert.equal((await t.action({ op: "observe", target: "screens" })).target, "screens");
		await t.submit({ turn, result: "observed", controls: [], image: image + (turn === 2 ? "BBBB" : ""), screens: true });
	}
	const next = await t.action({ op: "observe", target: "screens" });
	assert.equal(next.type, "plan");
	assert.match(next.data, /seen all screens twice/u);
});

test("an app that was only seen open is never started", async () => {
	const seen = start({ text: "Who is on the call?", image, isolated: true });
	await seen.take();
	const step = await seen.action({ op: "focus", target: "FaceTime" });
	assert.equal(step.op, "focus");
	assert.equal(step.running, "true");
	const named = start({ text: "Open FaceTime" });
	await named.take();
	assert.equal((await named.action({ op: "focus", target: "FaceTime" })).running, undefined);
});

test("windows that end up over each other are told, and the same place counts as the same", async () => {
	const t = start({ text: "Put Notes and Preview side by side" });
	await t.take();
	const same = await t.action({ op: "arrange", windows: [{ app: "Preview", spot: "left" }, { app: "Notes", spot: "left", screen: 1 }] });
	assert.equal(same.type, "plan");
	assert.match(same.data, /same spot/u);
	await t.action({ op: "arrange", finish: true, windows: [{ app: "Preview", spot: "left" }, { app: "Notes", spot: "right", screen: 1 }] });
	const next = await t.submit(arranged(1, [
		{ app: "Preview", spot: "left", screen: 1, state: "larger" }, { app: "Notes", spot: "right", screen: 1, state: "placed" },
	]));
	assert.equal(next.type, "plan");
});

test("with the screen off, nothing comes back that wasn't said", async () => {
	const t = start({ sharing: "map", desk: undefined });
	await t.take();
	await t.action({ op: "arrange", target: "all" });
	const next = await t.submit(arranged(1, [{ state: "placed" }, { state: "stayed" }]));
	assert.equal(next.type, "plan");
	assert.deepEqual(JSON.parse(next.data).placed, [{ state: "placed" }, { state: "stayed" }]);
});

test("a look at the buttons doesn't make the places of all screens count", async () => {
	const t = start({ text: "Click the play button on my other screen", image, isolated: true });
	await t.take();
	await t.action({ op: "observe", target: "screens" });
	await t.submit({ turn: 1, result: "observed", controls: [], image, screens: true });
	assert.equal((await t.action({ op: "inspectUI" })).op, "inspectUI");
	await t.submit({ turn: 2, result: "observed", controls: [], buttons: [{ id: "b1", label: "Close", role: "button", effect: "act", enabled: true }] });
	const refused = await t.action({ op: "clickAt", point: [800, 300] });
	assert.equal(refused.type, "plan");
	assert.match(refused.data, /shows all screens/u);
});

test("after moving windows it goes to the right one before it types", async () => {
	const text = 'Put Notes on the left and Preview on the right, then type "hello" in Notes';
	const windows = [{ app: "Notes", spot: "left" }, { app: "Preview", spot: "right" }];
	const t = start({ text });
	await t.take();
	await t.action({ op: "arrange", windows, finish: true });
	// The words are still to be typed, so this isn't the end.
	const next = await t.submit(arranged(1, windows.map((w) => ({ ...w, screen: 1, state: "placed" })), { foreground: "Preview" }));
	assert.equal(next.type, "plan");
	const blind = await t.action({ op: "type", text: "hello" });
	assert.equal(blind.type, "plan");
	assert.match(blind.data, /names Notes, and this step is for Preview/u);
	// Asking for the fields of the one in front doesn't make it the right one.
	assert.equal((await t.action({ op: "inspect" })).op, "inspect");
	await t.submit({ turn: 2, result: "observed", controls: [], inputs: [] });
	const wrong = await t.action({ op: "type", text: "hello" });
	assert.equal(wrong.type, "plan");
	assert.match(wrong.data, /windows were moved/u);
	assert.equal((await t.action({ op: "focus", target: "Notes" })).op, "focus");
});

test("spoken words after moving windows aren't forgotten", async () => {
	const windows = [{ app: "Notes", spot: "left" }, { app: "Preview", spot: "right" }];
	for (const [text, type] of [
		["Put Notes on the left and Preview on the right, then type hello in Notes", "plan"],
		["Lägg Notes till vänster och Preview till höger och skriv sedan hej i Notes", "plan"],
		["Put Notes on the left and Preview on the right", "complete"],
	]) {
		const t = start({ text, input: "voice" });
		await t.take();
		await t.action({ op: "arrange", windows, finish: true });
		assert.equal((await t.submit(arranged(1, windows.map((w) => ({ ...w, screen: 1, state: "placed" }))))).type, type, text);
	}
});

test("something on the other screen can be reached", async () => {
	const t = start({ text: "Click Mute on my other screen", image, isolated: true });
	await t.take();
	await t.action({ op: "observe", target: "screens" });
	await t.submit({ turn: 1, result: "observed", controls: [], image, screens: true });
	const step = await t.action({ op: "focus", target: "FaceTime" });
	assert.equal(step.op, "focus");
	assert.equal(step.running, "true");
});

test("the second window of an app has its own screen", async () => {
	const t = start({ text: "Put my Preview windows on the left of each screen", desk: {
		...desk, windows: [{ app: "Preview", screen: 1, state: "front" }, { app: "Preview", screen: 2, state: "visible" }],
	} });
	await t.take();
	const step = await t.action({ op: "arrange", windows: [{ app: "", spot: "left", screen: 1 }, { app: "Preview", spot: "left" }] });
	assert.equal(step.op, "arrange");
});

test("words go only where they were asked to go", async () => {
	const t = start({ text: 'Type "hello" in Notes' });
	await t.take();
	assert.equal((await t.action({ op: "focus", target: "FaceTime" })).type, "plan");
	assert.equal((await t.action({ op: "focus", target: "Notes" })).op, "focus");
	// Without a shared screen the one window that was moved is the one in front.
	const off = start({ text: "Move this window to the left and type hello", sharing: "map", desk: undefined, foreground: "TextEdit" });
	await off.take();
	await off.action({ op: "arrange", windows: [{ app: "", spot: "left" }] });
	await off.submit(arranged(1, [{ spot: "left", state: "placed" }], { foreground: "TextEdit" }));
	await off.action({ op: "inspect" });
	await off.submit({ turn: 2, result: "observed", controls: [], inputs: [] });
	assert.equal((await off.action({ op: "type", text: "hello" })).op, "type");
});

test("a second place from a picture of the whole screen waits for a new look", async () => {
	for (const isolated of [true, undefined]) {
		const t = start({ text: "Click the play button and then the next button", image, isolated: true });
		await t.take();
		await t.action({ op: "observe" });
		await t.submit({ turn: 1, result: "observed", controls: [], image, isolated });
		const click = await t.action({ op: "clickAt", point: [600, 300], target: "Play", nextActions: [{ op: "clickAt", point: [800, 300], target: "Next" }] });
		assert.equal(click.op, "clickAt");
		const next = await t.submit({ turn: 2, result: "changed", controls: [], image: image + "BBBB", isolated: true });
		assert.equal(next.type, isolated ? "step" : "plan");
	}
});

test("done after moving windows is asked about once when more was wanted", async () => {
	const windows = [{ app: "Notes", spot: "left" }, { app: "Preview", spot: "right" }];
	const t = start({ text: "Put Notes on the left and Preview on the right, then type hello in Notes", input: "voice" });
	await t.take();
	await t.action({ op: "arrange", windows, finish: true });
	await t.submit(arranged(1, windows.map((w) => ({ ...w, screen: 1, state: "placed" }))));
	const again = await t.action({ op: "done" });
	assert.equal(again.type, "plan");
	assert.match(again.data, /asks for something after that/u);
	assert.equal((await t.action({ op: "done" })).type, "complete");
});

test("the app that was named comes first, whatever is in front", async () => {
	// Typing, pressing and going elsewhere are each asked about once.
	for (const [text, op] of [
		['Type "hello" in Notes', { op: "type", text: "hello" }],
		["Type hello in Notes", { op: "type", text: "hello" }],
		["Type hello in Notes", { op: "focus", target: "FaceTime" }],
		["Skriv hej i Notes", { op: "type", text: "hej" }],
		["Notes में नमस्ते लिखो", { op: "type", text: "नमस्ते" }],
		["Focus Notes and type hello", { op: "type", text: "hello" }],
		['Type "Preview" in Notes', { op: "type", text: "Preview" }],
		['Type "FaceTime" in Notes', { op: "focus", target: "FaceTime" }],
	]) {
		const t = start({ text, foreground: "Preview" });
		await t.take();
		const first = await t.action(op);
		assert.equal(first.type, "plan", text);
		assert.equal((await t.action({ op: "focus", target: "Notes" })).op, "focus", text);
	}
	const bold = start({ text: "Click Bold in Notes", foreground: "Preview" });
	await bold.take();
	await bold.action({ op: "inspectUI" });
	await bold.submit({ turn: 1, result: "observed", controls: [], buttons: [{ id: "b1", label: "Bold", role: "button", effect: "act", enabled: true }] });
	const press = await bold.action({ op: "press", target: "b1" });
	assert.equal(press.type, "plan");
	assert.match(press.data, /names Notes, and this step is for Preview/u);
	assert.equal((await bold.action({ op: "focus", target: "Notes" })).op, "focus");
	// One window was moved, and the words are for another.
	const moved = start({ text: 'Move this window to the left, then type "hello" in Notes', foreground: "Preview" });
	await moved.take();
	await moved.action({ op: "arrange", windows: [{ app: "", spot: "left" }] });
	await moved.submit(arranged(1, [{ app: "Preview", spot: "left", screen: 1, state: "placed" }], { foreground: "Preview" }));
	await moved.action({ op: "inspect" });
	await moved.submit({ turn: 2, result: "observed", controls: [], inputs: [] });
	assert.equal((await moved.action({ op: "type", text: "hello" })).type, "plan");
	assert.equal((await moved.action({ op: "focus", target: "Notes" })).op, "focus");
});

test("going to the named app is never refused", async () => {
	for (const text of ['Type "hello" into Notes', 'Type "hello" in Notes and press Return', 'Type "hello" in Notes', "Open Notes and type hello"]) {
		const t = start({ text, foreground: "Preview" });
		await t.take();
		assert.equal((await t.action({ op: "focus", target: "Notes" })).op, "focus", text);
		const late = start({ text, foreground: "Preview" });
		await late.take();
		await late.action({ op: "inspect" });
		await late.submit({ turn: 1, result: "observed", controls: [], inputs: [] });
		assert.equal((await late.action({ op: "focus", target: "Notes" })).op, "focus", text);
	}
});

test("a word that only looks like an app costs one question at most", async () => {
	const free = start({ text: "Take notes about this page and type hello", foreground: "Preview" });
	await free.take();
	await free.action({ op: "inspect" });
	await free.submit({ turn: 1, result: "observed", controls: [], inputs: [] });
	assert.equal((await free.action({ op: "type", text: "hello" })).op, "type");
	const once = start({ text: "Add this to notes at the bottom of the page: hello", foreground: "Preview" });
	await once.take();
	await once.action({ op: "inspect" });
	await once.submit({ turn: 1, result: "observed", controls: [], inputs: [] });
	assert.equal((await once.action({ op: "type", text: "hello" })).type, "plan");
	assert.equal((await once.action({ op: "type", text: "hello" })).op, "type");
});

test("an app that was only moved doesn't get the words for another", async () => {
	const t = start({ text: 'Move Preview to the left, then type "hello" in Notes', foreground: "Preview" });
	await t.take();
	await t.action({ op: "arrange", windows: [{ app: "Preview", spot: "left" }] });
	await t.submit(arranged(1, [{ app: "Preview", spot: "left", screen: 1, state: "placed" }], { foreground: "Preview" }));
	await t.action({ op: "inspect" });
	await t.submit({ turn: 2, result: "observed", controls: [], inputs: [] });
	const typed = await t.action({ op: "type", text: "hello" });
	assert.equal(typed.type, "plan");
	assert.match(typed.data, /names Notes, and this step is for Preview/u);
	assert.equal((await t.action({ op: "focus", target: "Notes" })).op, "focus");
});

test("a step that was planned ahead is asked about when it comes again", async () => {
	const t = start({ text: "Click Bold in Notes", foreground: "Preview" });
	const buttons = [{ id: "b1", label: "Bold", role: "button", effect: "act", enabled: true }];
	await t.take();
	await t.action({ op: "inspectUI", nextActions: [{ op: "press", target: "Bold" }] });
	assert.equal((await t.submit({ turn: 1, result: "observed", controls: [], buttons })).type, "plan");
	const again = await t.action({ op: "press", target: "b1" });
	assert.equal(again.type, "plan");
	assert.match(again.data, /names Notes, and this step is for Preview/u);
});

test("both apps that a request names can be worked in", async () => {
	const t = start({ text: "Copy the text from Preview to Notes", foreground: "Preview", image, isolated: true });
	await t.take();
	await t.action({ op: "observe" });
	await t.submit({ turn: 1, result: "observed", controls: [], image, isolated: true });
	assert.equal((await t.action({ op: "clickAt", point: [500, 500], target: "the text" })).op, "clickAt");
});

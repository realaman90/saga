import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

const source = readFileSync(".build/policy.js", "utf8");
const image = "/9j/" + "A".repeat(88);
const start = (text, extra = {}) => {
	const ctx = vm.createContext({});
	vm.runInContext(source, ctx, { timeout: 3000 });
	const engine = ctx.Saga;
	engine.start(JSON.stringify({ mode: "live", input: "voice", text, sharing: "display", recoverable: true, ...extra }));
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
const now = (turn, level, result = "changed") => ({ turn, result, controls: [], level });
const snag = (turn, reason, note = "Look again.") => ({ turn, result: "unchanged", controls: [], recovery: { reason, note } });

test("the model hears that it can change the sound and the brightness", async () => {
	const plan = await start("Turn it down a bit, it hurts").take();
	assert.match(plan.system, /"op":"level"/u);
	assert.match(plan.system, /never say you can’t/u);
});

test("the ways a model writes it all reach the Mac as one", async () => {
	for (const [target, other, of, wish] of [
		["volume", "+15", "volume", "by:15"], ["volume", "-8", "volume", "by:-8"], ["sound", "down", "volume", "by:-15"],
		["volume", "up 10", "volume", "by:10"], ["volume", "40%", "volume", "set:40"], ["volume", "mute", "volume", "mute"],
		["volume", "off", "volume", "mute"], ["volume", "unmute", "volume", "unmute"], ["brightness", "max", "brightness", "set:100"],
		["screen brightness", "dimmer", "brightness", "by:-15"], ["brightness", "0", "brightness", "set:0"],
	]) {
		const t = start(`Fix the ${of} for me tonight, please`);
		await t.take();
		const step = await t.action({ op: "level", target, other, finish: true });
		assert.deepEqual([step.op, step.target, step.other], ["level", of, wish], `${target} ${other}`);
		assert.equal((await t.submit(now(1, { of, percent: 40, ...(wish === "mute" ? { muted: true } : {}) }))).type, "complete");
	}
});

test("what makes no sense is explained and nothing is changed", async () => {
	for (const order of [
		{ op: "level", target: "volume", other: "200" }, { op: "level", target: "volume", other: "+" },
		{ op: "level", target: "brightness", other: "mute" }, { op: "level", target: "keyboard", other: "+15" },
		{ op: "level", target: "volume", other: "+0" },
	]) {
		const t = start("Turn the sound up");
		await t.take();
		const plan = await t.action(order);
		assert.equal(plan.type, "plan", JSON.stringify(order));
		assert.match(JSON.parse(plan.data).feedback, /level needs target/u);
	}
});

test("a percentage is done with the level, and no slider is waited for", async () => {
	const t = start("Set the volume to 40%");
	await t.take();
	assert.equal((await t.action({ op: "level", target: "volume", other: "40", finish: true })).other, "set:40");
	assert.equal((await t.submit(now(1, { of: "volume", percent: 40 }))).type, "complete");
	// Without finish, done is enough.
	const u = start("Set the volume to 40%");
	await u.take();
	await u.action({ op: "level", target: "volume", other: "40" });
	const next = await u.submit(now(1, { of: "volume", percent: 40 }));
	assert.deepEqual(JSON.parse(next.data).level, { of: "volume", percent: 40 });
	assert.equal((await u.action({ op: "done" })).type, "complete");
});

test("maximizing the brightness is not about a window", async () => {
	for (const text of ["Maximize the brightness", "Minimize the volume", "Restore my volume"]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "level", target: /bright/u.test(text) ? "brightness" : "volume", other: "max" })).op, "level", text);
	}
	const w = start("Minimize this window");
	await w.take();
	assert.equal((await w.action({ op: "level", target: "volume", other: "max" })).type, "plan");
});

test("asking how loud it is reads it, and changes nothing", async () => {
	for (const sharing of ["display", "map"]) {
		const t = start("How loud is my Mac right now?", { sharing });
		await t.take();
		const step = await t.action({ op: "level", target: "volume", other: "read", finish: true });
		assert.equal(step.other, "read");
		const plan = await t.submit(now(1, { of: "volume", percent: 38 }, "observed"));
		assert.equal(plan.type, "plan");
		assert.equal(JSON.parse(plan.data).level.percent, 38);
		const said = await t.action({ op: "answer", target: "It is at 38 percent." });
		assert.equal(said.type, "display");
		assert.equal(said.show, undefined);
	}
	const t = start("How do I turn the volume up?");
	await t.take();
	const plan = await t.action({ op: "level", target: "volume", other: "+15", finish: true });
	assert.match(JSON.parse(plan.data).feedback, /only asks something/u);
});

test("what can only be set on the device is said, not claimed", async () => {
	const t = start("Turn the volume up");
	await t.take();
	await t.action({ op: "level", target: "volume", other: "+15", finish: true });
	const plan = await t.submit(now(1, { of: "volume", fixed: true }, "unchanged"));
	assert.equal(plan.type, "plan");
	assert.equal((await t.action({ op: "done" })).type, "plan");
	assert.equal((await t.action({ op: "stop", target: "This speaker has its own buttons." })).type, "display");
});

test("the other screen is only a matter when they are on it or mean it", async () => {
	for (const [text, others, type] of [
		["Turn the brightness down", "elsewhere", "complete"], ["Turn the brightness down", "here", "plan"],
		["Dim my monitor", "elsewhere", "plan"], ["Make both screens darker", "elsewhere", "plan"],
		["Gör båda skärmarna mörkare", "elsewhere", "plan"],
	]) {
		const t = start(text);
		await t.take();
		await t.action({ op: "level", target: "brightness", other: "-15", finish: true });
		assert.equal((await t.submit(now(1, { of: "brightness", percent: 30, others }))).type, type, text + others);
	}
});

test("what was asked besides still gets done", async () => {
	const t = start("Turn the volume down and then open Notes");
	await t.take();
	await t.action({ op: "level", target: "volume", other: "-15", finish: true });
	assert.equal((await t.submit(now(1, { of: "volume", percent: 20 }))).type, "plan");
	assert.equal((await t.action({ op: "focus", target: "Notes" })).op, "focus");
});

test("the sound of the Mac isn’t changed for something else", async () => {
	for (const [text, target, other] of [
		["Mute my microphone", "volume", "mute"], ["Mute the Zoom call", "volume", "mute"],
		["Turn up the volume in Spotify", "volume", "+15"], ["Open Notes", "volume", "100"],
		["Write an email about the trip", "brightness", "+15"], ["Mute Slack notifications", "volume", "mute"],
		["Make this photo brighter", "brightness", "+15"], ["Turn on dark mode", "brightness", "-15"],
		["Mute this chat", "volume", "mute"], ["Mute me during my Zoom call", "volume", "mute"],
	]) {
		const t = start(text);
		await t.take();
		const plan = await t.action({ op: "level", target, other, finish: true });
		assert.equal(plan.type, "plan", text);
		assert.match(JSON.parse(plan.data).feedback, /give the same step again/u);
		// The model has the last word.
		assert.equal((await t.action({ op: "level", target, other, finish: true })).op, "level", text);
	}
	for (const [text, other] of [["It’s way too loud", "-15"], ["It’s too loud in here for a call, bring the sound down to thirty percent please", "30"],
		["I can’t hear anything", "+15"], ["Jag hör ingenting, höj ljudet", "+15"], ["Kovemmalle", "+15"], ["Moins fort", "-15"]]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "level", target: "volume", other, finish: true })).op, "level", text);
	}
	const more = start("A bit more", { recentTurns: [{ request: "Turn the volume up", outcome: "completed" }] });
	await more.take();
	assert.equal((await more.action({ op: "level", target: "volume", other: "+8", finish: true })).op, "level");
	const other = start("Open Notes", { recentTurns: [{ request: "Turn the volume up", outcome: "completed" }] });
	await other.take();
	assert.equal((await other.action({ op: "level", target: "volume", other: "+8", finish: true })).type, "plan");
});

test("a question changes nothing, and what they rule out is never done", async () => {
	for (const [text, target, other] of [
		["What does this button do, raise the volume?", "volume", "+15"], ["What does this button do: dim the screen?", "brightness", "-15"],
		["Don't mute my Mac, just lower the volume.", "volume", "mute"], ["Don't change the brightness, just increase the volume.", "brightness", "-15"],
		["Don't mute my Mac, just lower the volume.", "volume", "0"], ["Don't raise the volume, lower it", "volume", "+15"],
	]) {
		const t = start(text);
		await t.take();
		for (let i = 0; i < 2; i++)
			assert.equal((await t.action({ op: "level", target, other })).type, "plan", text);
	}
	for (const [text, target, other] of [
		["Don't change the brightness, just increase the volume.", "volume", "+15"], ["It's never loud enough, turn it up", "volume", "+15"],
		["What's the volume, can you raise it?", "volume", "+15"], ["Don't mute it, just turn it down", "volume", "-15"],
		["Don't raise the volume, lower it", "volume", "-15"], ["Don't turn it up, turn the volume down", "volume", "-15"],
	]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "level", target, other })).op, "level", text);
	}
});

test("the number they say is the number that is set", async () => {
	for (const [text, of, wrong, right] of [
		["It's too loud in here for a call. Bring the sound down to 30 percent, please.", "volume", "40", "30"],
		["It's too loud in here for a call, bring the sound down to 30% please.", "volume", "40", "30"],
		["Bring the sound down to thirty percent", "volume", "40", "30"], ["Set the brightness to forty-five percent", "brightness", "40", "45"],
		["Set the volume to 25", "volume", "40", "25"], ["Sätt volymen på 25 procent", "volume", "40", "25"],
		["Mets le volume à 25", "volume", "40", "25"], ["आवाज़ ३० प्रतिशत करो", "volume", "40", "30"],
	]) {
		const t = start(text);
		await t.take();
		assert.match(JSON.parse((await t.action({ op: "level", target: of, other: wrong, finish: true })).data).feedback, new RegExp(`they said ${right}, and this sets ${wrong}`, "u"), text);
		assert.equal((await t.action({ op: "level", target: of, other: right, finish: true })).other, `set:${right}`, text);
	}
	// Asked once: after looking, "20% lower" can be a number they never said.
	const lower = start("Make the volume 20% lower");
	await lower.take();
	assert.equal((await lower.action({ op: "level", target: "volume", other: "35" })).type, "plan");
	assert.equal((await lower.action({ op: "level", target: "volume", other: "35" })).other, "set:35");
	for (const [text, other] of [["Set the volume to 40% and the brightness to 60%", "40"], ["Turn the volume all the way up", "100"],
		["Turn it to half volume", "50"], ["I have a call at 10:30, set the volume to 20", "20"], ["Raise the volume by 10", "+10"]]) {
		const t = start(text);
		await t.take();
		const reply = await t.action({ op: "level", target: "volume", other });
		assert.doesNotMatch(reply.data ? JSON.parse(reply.data).feedback ?? "" : "", /they said/u, text);
	}
});

test("what is theirs never reaches a web search, and ordinary questions do", async () => {
	for (const [text, target, before] of [
		["Where's my Orion file?", "orion"], ["Show me my notes about Orion", "orion"], ["Look up my calendar entry for Orion", "orion"],
		["Does my clipboard contain Orion?", "orion"], ["Change my password to Sunflower", "sunflower"],
		["Type Sunflower into my document", "sunflower"], ["Type Sunflower", "sunflower"], ["Reply Sunflower to Anna", "sunflower"],
		["Search for hiking trails this weekend", "orion", "Copy Orion to the clipboard"], ["Search for that", "orion", "Open the Orion project"],
		["Search the web for hiking trails", "orion", "Could you open the Orion project?"],
		["Find 212-555-0147 in my call history", "212"], ["Find 212-555-0147", "212"], ["Who called from 212 555 0147", "555 0147"],
		["Search my inbox for the Orion web design proposal", "orion"], ["Search my inbox for the best offer from Orion", "orion"],
		["Type Sunflower in my document and check the weather online", "sunflower"], ["Look up the weather in Oslo and save it in my Orion file", "orion"],
		["Call 212-555-2024", "212 555 2024"], ["Call 212-555-2024", "555"], ["Open my Orion website mockup", "orion"],
		["Why does my document mention Orion?", "orion"], ["What did Anna write in her message about Orion?", "orion"], ["Find Anna's email about Orion", "orion"], ["How many of my files mention Orion?", "orion"],
	]) {
		const t = start(text, before ? { recentTurns: [{ request: before, outcome: "completed" }] } : {});
		await t.take();
		assert.equal((await t.action({ op: "search", target })).type, "plan", text);
	}
	for (const [text, target, wanted, before] of [
		["Search the web for hiking trails", "orion hiking trails", "hiking trails", "Could you open the Orion project?"],
		["Search for hiking trails", "orion hiking trails", "hiking trails", "Copy the Orion website mockup to the clipboard"],
		["Type Sunflower in my document and check the weather online", "sunflower weather", "weather"],
		["Find an app to organize my photos", "app organize photos", "app organize photos"], ["How do I change my password on Instagram?", "change password instagram", "change password instagram"],
		["How can I free up space in my photos?", "free up space photos", "free up space photos"], ["Search for their opening hours", "bluetti opening hours", "bluetti opening hours", "Open the Bluetti website"],
		["Why is my phone so slow?", "phone slow", "phone slow"], ["Search for how to back up my photos", "back up photos", "back up photos"],
		["Search online for apps for my notes", "apps notes", "apps notes"], ["Find gift ideas for my contacts at work", "gift ideas", "gift ideas"],
		["Compare the iPhone prices of 2024 2025 2026", "iphone prices 2024 2025 2026", "iphone prices 2024 2025 2026"],
		["Look up the weather in Oslo and type it into my document", "weather oslo", "weather oslo"], ["Write me a summary of the Swedish election", "swedish election", "swedish election"],
		["Find password managers", "password managers", "password managers"], ["Search for flats under 1200000 kronor", "flats 1200000 kronor", "flats 1200000 kronor"],
		["What does it cost?", "bluetti ac200 cost", "bluetti ac200 cost", "Can you tell me about the Bluetti AC200?"],
		["What is the phone number of the Louvre?", "phone number louvre", "phone number louvre"], ["Find a restaurant for my meeting on Friday", "restaurant friday", "restaurant friday"],
	]) {
		const t = start(text, before ? { recentTurns: [{ request: before, outcome: "answered", reply: "It is large." }] } : {});
		await t.take();
		assert.equal((await t.action({ op: "search", target })).target, wanted, text);
	}
});

test("what is drawn is not a website", async () => {
	for (const [text, target] of [["Draw a whimsical cat", "whimsical.com"], ["Draw a mural of the ocean", "mural.com"], ["Draw a volcano with magma", "magma.com"],
		["Draw on the mural", "mural.com"], ["Make a drawing of a cat", "cat.com"], ["Make a picture of a tree", "tree.com"], ["Skissa en katt", "katt.com"]]) {
		const t = start(text, { pageHost: "jspaint.app", image, isolated: true });
		await t.take();
		const reply = await t.action({ op: "canvas", target });
		assert.notEqual(reply.target, target, text);
		const v = start(text);
		await v.take();
		assert.equal((await v.action({ op: "visit", target })).confirm, "true", text);
	}
	for (const [text, target] of [["Draw an app icon", "icon"], ["Draw a website mockup", "mockup"], ["Draw a web browser", "browser"], ["Draw an open book", "book"]]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "search", target, other: "site" })).type, "plan", text);
	}
	for (const [text, target] of [["Draw a cat in Whimsical", "whimsical.com"], ["Open Mural and draw a cat", "mural.com"], ["Draw a cat in Excalidraw", "excalidraw.com"],
		["Go to Paper Cloud and draw a cat", "papercloud.com"]]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "canvas", target })).target, target, text);
	}
	for (const text of ["Find the PaperCloud website and sketch a cat there", "Sketch a cat on a website called PaperCloud"]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "search", target: "papercloud", other: "site" })).op, "search", text);
	}
});

test("louder is never quieter, and each number belongs to its own", async () => {
	for (const [text, of, wrong, right] of [
		["Don't mute it, just turn it down", "volume", "+15", "-15"], ["The screen is too bright, turn it down", "brightness", "+15", "-15"],
		["It's too loud", "volume", "+15", "-15"], ["Not so loud please", "volume", "+15", "-15"], ["Bring the volume back up", "volume", "-15", "+15"], ["The screen is too dark", "brightness", "-15", "+15"], ["Sänk volymen lite", "volume", "+8", "-8"],
		["Höj ljudet", "volume", "-15", "+15"], ["Baisse le son", "volume", "+15", "-15"], ["Sube el volumen", "volume", "-15", "+15"], ["आवाज़ कम करो", "volume", "+15", "-15"],
		["Lower the volume and raise the brightness", "volume", "+15", "-15"], ["Lower the volume and raise the brightness", "brightness", "-15", "+15"],
		["Lower the volume to 20% and raise the brightness to 80%", "volume", "80", "20"], ["Lower the volume to 20% and raise the brightness to 80%", "brightness", "20", "80"],
	]) {
		const t = start(text);
		await t.take();
		assert.match(JSON.parse((await t.action({ op: "level", target: of, other: wrong })).data).feedback, /they (?:said|ask for)/u, `${text} ${wrong}`);
		assert.equal((await t.action({ op: "level", target: of, other: right })).op, "level", text);
	}
	const speakers = start("Unmute my speakers and keep my mic muted");
	await speakers.take();
	await speakers.action({ op: "level", target: "volume", other: "unmute" });
	assert.equal((await speakers.action({ op: "level", target: "volume", other: "unmute" })).other, "unmute");
	const kept = start("Set the volume to 20% but keep it muted");
	await kept.take();
	assert.equal((await kept.action({ op: "level", target: "volume", other: "unmute" })).type, "plan");
	assert.equal((await kept.action({ op: "level", target: "volume", other: "20" })).other, "set:20:quiet");
	const off = start("Don't unmute my Mac, just lower the volume");
	await off.take();
	assert.equal((await off.action({ op: "level", target: "volume", other: "unmute" })).type, "plan");
	assert.equal((await off.action({ op: "level", target: "volume", other: "unmute" })).type, "plan");
});

test("closing a notice doesn’t finish a site that wasn’t found", async () => {
	const t = start("Find the PaperCloud website and sketch a cat there", { image, isolated: true });
	await t.take();
	await t.action({ op: "search", target: "papercloud", other: "site" });
	await t.submit({ turn: 1, result: "searched", controls: [], links: [] });
	await t.action({ op: "observe" });
	await t.submit(snag(2, "site-unverified"));
	await t.action({ op: "observe" });
	await t.submit({ turn: 3, result: "observed", controls: [], image, isolated: true });
	assert.equal((await t.action({ op: "clickAt", point: [10, 10], target: "Close" })).op, "clickAt");
	await t.submit({ turn: 4, result: "changed", controls: [], image, isolated: true });
	assert.match(JSON.parse((await t.action({ op: "done" })).data).feedback, /wasn’t found/u);
});

test("a button that mutes isn’t clicked when they said not to", async () => {
	const t = start("Don't mute my Mac, just lower the volume", { image, isolated: true });
	await t.take();
	assert.equal((await t.action({ op: "clickAt", point: [10, 10], target: "Mute" })).type, "plan");
});

test("scrolling is not forgotten over the sound", async () => {
	const t = start("Scroll down and lower the volume");
	await t.take();
	await t.action({ op: "level", target: "volume", other: "-15", finish: true });
	assert.equal((await t.submit(now(1, { of: "volume", percent: 25 }))).type, "plan");
	assert.equal((await t.action({ op: "scrollDown" })).op, "scrollDown");
});

test("both are done before it ends", async () => {
	for (const text of ["Set the volume to 40% and brightness to 60%", "Mute the Mac and dim the screen", "Set volume and brightness to 50%", "Set the volume to 40% and brighten the screen", "Turn the volume down and darken the screen"]) {
		const t = start(text), number = text.includes("50%") ? 50 : 40;
		await t.take();
		await t.action({ op: "level", target: "volume", other: String(number), finish: true });
		assert.equal((await t.submit(now(1, { of: "volume", percent: number }))).type, "plan", text);
		assert.match(JSON.parse((await t.action({ op: "done" })).data).feedback, /only one was set/u, text);
		const light = text.includes("50%") ? 50 : 60;
		await t.action({ op: "level", target: "brightness", other: text.includes("%") && !text.includes("brighten") ? String(light) : text.includes("brighten") ? "+20" : "-20", finish: true });
		assert.equal((await t.submit(now(2, { of: "brightness", percent: light }))).type, "complete", text);
	}
});

test("asking first and telling then is no question", async () => {
	for (const [text, target, other] of [
		["Tell me the volume, then raise it.", "volume", "+15"], ["How loud is the Mac? Lower the volume a little.", "volume", "-8"],
		["What's the brightness? Dim the screen.", "brightness", "-15"], ["Don't mute my Mac, just lower the volume.", "volume", "-15"],
		["Scroll down and turn the volume up", "volume", "+15"],
	]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "level", target, other })).op, "level", text);
	}
});

test("one of two screens can be meant", async () => {
	const desk = {
		screens: [{ id: 1, kind: "built-in", place: "main", current: true }, { id: 2, kind: "external", place: "above" }],
		windows: [{ app: "Notes", screen: 1, state: "front" }],
	};
	const t = start("Dim only the external monitor", { desk });
	await t.take();
	const plan = await t.action({ op: "level", target: "brightness", other: "-15", finish: true });
	assert.match(JSON.parse(plan.data).feedback, /add "screen"/u);
	const step = await t.action({ op: "level", target: "brightness", other: "-15", screen: 2, finish: true });
	assert.equal(step.screen, "2");
	await t.submit(now(1, { of: "brightness", fixed: true }, "unchanged"));
	assert.equal((await t.action({ op: "stop", target: "That one has its own buttons." })).type, "display");
	for (const [text, screen, sure] of [["Dim only the external monitor", 1, 2], ["Dim the main display", 2, 1], ["Dim the other screen", 1, 2], ["Dim this screen only", 2, 1], ["Set brightness to 50% on both displays", 1, undefined]]) {
		const w = start(text, { desk });
		await w.take();
		assert.equal((await w.action({ op: "level", target: "brightness", other: "50", screen, finish: true })).type, "plan", text);
		assert.equal((await w.action({ op: "level", target: "brightness", other: "50", ...(sure ? { screen: sure } : {}), finish: true })).op, "level", text);
	}
	const blind = start("Dim only the external monitor");
	await blind.take();
	assert.match(JSON.parse((await blind.action({ op: "level", target: "brightness", other: "-15" })).data).feedback, /can’t be picked/u);
	for (const text of ["Dim this screen only", "Lower the brightness on my laptop", "Dim the external monitor all the way"]) {
		const w = start(text, { desk });
		await w.take();
		assert.match(JSON.parse((await w.action({ op: "level", target: "brightness", other: "-15", finish: true })).data).feedback, /add "screen"/u, text);
	}
	const plainly = start("Dim the screen right now for a second", { desk });
	await plainly.take();
	assert.equal((await plainly.action({ op: "level", target: "brightness", other: "-15" })).op, "level");
	const u = start("Dim the screen", { desk });
	await u.take();
	assert.equal((await u.action({ op: "level", target: "brightness", other: "-15", screen: 5 })).type, "plan");
	assert.equal((await u.action({ op: "level", target: "volume", other: "-15", screen: 1 })).type, "plan");
	assert.equal((await u.action({ op: "level", target: "brightness", other: "-15" })).op, "level");
	// It says so before it is done.
	await u.submit(now(1, { of: "brightness", percent: 30, others: "here" }));
	assert.match(JSON.parse((await u.action({ op: "done" })).data).feedback, /stayed as it was/u);
	assert.equal((await u.action({ op: "stop", target: "Only the Mac itself could be changed." })).type, "display");
});

test("a receipt that doesn’t fit is not believed", async () => {
	for (const receipt of [
		now(1, { of: "brightness", percent: 20 }), { turn: 1, result: "changed", controls: [] },
		now(1, { of: "volume", percent: 20 }, "observed"), now(1, { of: "volume" }),
	]) {
		const t = start("Turn the volume down");
		await t.take();
		await t.action({ op: "level", target: "volume", other: "-15", finish: true });
		assert.notEqual((await t.submit(receipt)).type, "complete", JSON.stringify(receipt));
	}
});

// The four stops from the log of 24 December.

test("a web search that can’t run says why, and takes the words said just before", async () => {
	const recentTurns = [{ request: "Tell me about the Bluetti AC200 battery", outcome: "answered", reply: "It is a large battery." }];
	const t = start("Look up what it costs", { recentTurns });
	await t.take();
	const plan = await t.action({ op: "search", target: "purple falcon" });
	assert.match(JSON.parse(plan.data).feedback, /only use words the person said/u);
	const step = await t.action({ op: "search", target: "Bluetti AC200 battery costs falcon" });
	assert.equal(step.op, "search");
	assert.equal(step.target, "bluetti ac200 battery costs");
});

test("everyday searches run, and their own things stay off the web", async () => {
	for (const [text, target, wanted] of [
		["Search for a good screen for my Mac", "good screen mac", "good screen mac"],
		["Find out why my phone is so slow", "phone slow", "phone slow"],
		["Search for tutorials about paintings", "painting tutorials", "paintings tutorials"],
		["Search for private schools in Stockholm", "private schools stockholm", "private schools stockholm"],
		["Search for clipboard managers for Mac", "clipboard managers mac", "clipboard managers mac"],
		["Search for how to back up my photos", "back up photos", "back up photos"],
		["Find 24/7 gyms nearby", "24/7 gyms", "24 7 gyms"], ["Search for AI", "AI", "ai"], ["मुंबई का मौसम खोजो", "मुंबई मौसम", "मुंबई मौसम"],
		// Nothing they didn’t say goes along, not even the end of a word.
		["Search for gold prices", "golden gold prices", "gold prices"], ["Search for AC200 prices", "ac200p prices", "ac200 prices"],
		["hitta en bra restaurang i Malmö", "restauranger malmö", "restaurang malmö"],
		["Search for my local cinema’s phone number", "local cinema phone number", "local cinema phone number"],
		["Search for the history of email", "history of email", "history of email"], ["Search for the best iPhone calendar", "best iphone calendar", "best iphone calendar"],
		["Search for the X Files", "x files", "x files"], ["Search for the National Archives documents", "national archives documents", "national archives documents"],
		["Search for how to take a screenshot on my Mac", "take screenshot mac", "take screenshot mac"],
	]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "search", target })).target, wanted, text);
	}
	for (const [text, target] of [
		["Search my inbox for the invoice", "inbox invoice"], ["Find the plan in my work documents", "plan work"],
		["Look for my phone number", "phone number"], ["Find Orion in my work project files", "orion"],
		["Find Orion in my files please", "orion"], ["Find Orion in my notes app", "orion"], ["Find Orion in my account settings", "orion"],
		["Find the file /Users/demo/Orion.pdf", "users demo orion pdf"], ["Find the email from Anna", "email anna"],
		["Find Orion on my Mac", "orion"], ["Find Orion in Downloads", "orion"], ["Sök efter Orion i mina filer", "orion"],
		["Find ~/Orion.pdf", "orion pdf"], ["Find Orion in my Google Drive", "orion"], ["Find Orion on my calendar", "orion"],
		["Find Orion on my clipboard", "orion"], ["Find Orion in the project files", "orion"], ["Search the shared folder for Orion", "orion"],
	]) {
		const t = start(text);
		await t.take();
		const plan = await t.action({ op: "search", target });
		assert.equal(plan.type, "plan", text);
		assert.match(JSON.parse(plan.data).feedback, /their own/u);
	}
});

test("a site search never gets around that", async () => {
	for (const text of ["Find Orion in my files", "Search my inbox for Orion"]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "search", target: "orion", other: "site" })).type, "plan", text);
	}
});

test("a long number stays off the web, also when it is put right", async () => {
	const t = start("Find invoice 87654321 for the city library");
	await t.take();
	for (const target of ["invoice 87654321", "invoice 8765432"])
		assert.equal((await t.action({ op: "search", target })).type, "plan", target);
});

test("a search is about what they ask now", async () => {
	for (const before of ["Type Orion into Notes", "Open the Orion project"]) for (const text of ["Search for hiking", "Find hiking trails", "Search for One Direction", "Search for IT jobs"]) {
		const t = start(text, { recentTurns: [{ request: before, outcome: "completed" }] });
		await t.take();
		assert.equal((await t.action({ op: "search", target: "orion" })).type, "plan", before + text);
	}
	// What they had done before isn’t something to look up.
	for (const before of ["Copy Orion to the clipboard", "Open the Orion project"]) {
		const t = start("Search the web for hiking trails", { recentTurns: [{ request: before, outcome: "completed" }] });
		await t.take();
		assert.equal((await t.action({ op: "search", target: "orion hiking trails" })).target, "hiking trails", before);
	}
	const recentTurns = [{ request: "Tell me about the Bluetti AC200 battery", outcome: "answered", reply: "It is large." }];
	for (const [text, target, wanted] of [
		["Search for current prices in Sweden", "Bluetti AC200 prices Sweden", "bluetti ac200 prices sweden"],
		["Search for reviews in English", "Bluetti AC200 reviews", "bluetti ac200 reviews"],
		["Look that up", "Bluetti AC200 battery", "bluetti ac200 battery"], ["Search the web", "Bluetti AC200 battery", "bluetti ac200 battery"],
		["Sök på nätet", "Bluetti AC200", "bluetti ac200"],
	]) {
		const t = start(text, { recentTurns });
		await t.take();
		assert.equal((await t.action({ op: "search", target })).target, wanted, text);
	}
});

test("an earlier request only counts when they go back to it", async () => {
	const recentTurns = [{ request: "Type Orion into Notes", outcome: "completed" }];
	const t = start("Search the web for hiking trails", { recentTurns });
	await t.take();
	assert.match(JSON.parse((await t.action({ op: "search", target: "orion" })).data).feedback, /only use words/u);
	assert.equal((await t.action({ op: "search", target: "orion hiking trails" })).target, "hiking trails");
});

test("a site can have an ordinary word in its name", async () => {
	for (const [text, target, wanted] of [
		["Find the Screen Studio website", "screen studio", "screenstudio"],
		["Look up the Bank of America website", "bankofamerica", "bankofamerica"],
		["Find the PaperCloud website on my Mac", "papercloud", "papercloud"],
	]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "search", target, other: "site" })).target, wanted, text);
	}
});

test("what is to be drawn is never taken for a website", async () => {
	for (const target of ["cat.com", "draw.com"]) {
		const t = start("Draw a cat for me");
		await t.take();
		assert.equal((await t.action({ op: "canvas", target })).type, "plan", target);
	}
	for (const [text, target] of [["Draw a cat in Miro", "miro.com"], ["Excalidraw: draw a cat", "excalidraw.com"],
		["Draw a cat in the Paper Cloud app", "papercloud.com"], ["Rita en katt i excalidraw", "excalidraw.com"],
		["Draw a cat in the Pixlr editor", "pixlr.com"], ["Open Paper Cloud and draw a cat", "papercloud.com"], ["Draw a cat on cat.com", "cat.com"]]) {
		const t = start(text);
		await t.take();
		assert.equal((await t.action({ op: "canvas", target })).target, target, text);
	}
});

test("a word of the drawing opens no site, and an unknown place is asked about", async () => {
	for (const [text, target] of [["Draw a cat in red", "red.com"], ["Draw a cat with stripes", "stripes.com"],
		["Draw a cat on paper cloud", "papercloud.com"], ["Draw a cat in the Pixlr editor", "thepixlr.com"],
		["Draw an app icon", "icon.com"], ["Draw a website mockup", "mockup.com"], ["Draw a web browser", "browser.com"], ["Draw a chat app", "chat.com"]]) {
		const t = start(text);
		await t.take();
		const plan = await t.action({ op: "canvas", target });
		assert.equal(plan.type, "plan", text);
	}
	const t = start("Draw a cat on paper cloud", { pageHost: "jspaint.app", image, isolated: true });
	await t.take();
	assert.match(JSON.parse((await t.action({ op: "canvas", target: "papercloud.com" })).data).feedback, /open it with/u);
	assert.equal((await t.action({ op: "visit", target: "papercloud.com" })).confirm, "true");
	const red = start("Draw a cat in red");
	await red.take();
	assert.equal((await red.action({ op: "visit", target: "red.com" })).confirm, "true");
	// They named the place, and another page is in front.
	const other = start("Draw a cat in the Pixlr editor", { pageHost: "jspaint.app", image, isolated: true });
	await other.take();
	assert.match(JSON.parse((await other.action({ op: "canvas" })).data).feedback, /draw in pixlr/u);
	assert.equal((await other.action({ op: "canvas", target: "pixlr.com" })).target, "pixlr.com");
	const same = start("Draw a cat in Pixlr", { pageHost: "pixlr.com", image, isolated: true });
	await same.take();
	assert.equal((await same.action({ op: "canvas" })).op, "canvas");
});

test("drawing goes on in the page that is open, not on a site nobody named", async () => {
	const t = start("Draw a cat for me", { pageHost: "jspaint.app", image, isolated: true });
	await t.take();
	const step = await t.action({ op: "canvas", target: "excalidraw.com" });
	assert.deepEqual([step.op, step.target], ["canvas", ""]);
	const u = start("Draw a cat for me");
	await u.take();
	const plan = await u.action({ op: "canvas", target: "excalidraw.com" });
	assert.equal(plan.type, "plan");
	assert.match(JSON.parse(plan.data).feedback, /"op":"visit"/u);
	const visit = await u.action({ op: "visit", target: "excalidraw.com" });
	assert.deepEqual([visit.op, visit.confirm], ["visit", "true"]);
});

test("a page without known drawing tools is drawn on by hand", async () => {
	const t = start("Draw a cat for me", { pageHost: "jspaint.app", image, isolated: true });
	await t.take();
	await t.action({ op: "canvas" });
	assert.equal((await t.submit(snag(1, "drawing-tools"))).type, "plan");
	const again = await t.action({ op: "canvas" });
	assert.match(JSON.parse(again.data).feedback, /no drawing tools/u);
	assert.equal((await t.action({ op: "observe" })).op, "observe");
	await t.submit({ turn: 2, result: "observed", controls: [], image, isolated: true });
	const drag = await t.action({ op: "dragAt", point: [200, 200], to: [600, 500], target: "back of the cat" });
	assert.equal(drag.op, "dragAt");
});

test("a named page without drawing tools isn’t tried over and over", async () => {
	const t = start("Draw a cat on jspaint.app", { image, isolated: true });
	await t.take();
	assert.equal((await t.action({ op: "canvas", target: "jspaint.app" })).op, "canvas");
	await t.submit(snag(1, "drawing-tools"));
	assert.match(JSON.parse((await t.action({ op: "canvas", target: "jspaint.app" })).data).feedback, /no drawing tools/u);
});

test("a search for a site without any result ends, and the work goes on", async () => {
	const t = start("Find the PaperCloud website and sketch a cat there", { image, isolated: true });
	await t.take();
	await t.action({ op: "search", target: "papercloud", other: "site" });
	const first = await t.submit({ turn: 1, result: "searched", controls: [], links: [], image, isolated: true });
	assert.equal(JSON.parse(first.data).feedback, undefined);
	// It can still turn up a moment later. When the Mac gives up, the page is one like any other.
	assert.equal((await t.action({ op: "observe" })).op, "observe");
	assert.equal((await t.submit(snag(2, "site-unverified"))).type, "plan");
	assert.match(JSON.parse((await t.action({ op: "done" })).data).feedback, /papercloud wasn’t found/u);
	assert.equal((await t.action({ op: "observe" })).op, "observe");
	await t.submit({ turn: 3, result: "observed", controls: [], image, isolated: true });
	// Closing a notice doesn’t use up the question about another site.
	assert.equal((await t.action({ op: "clickAt", point: [300, 200], target: "Close notice" })).op, "clickAt");
	await t.submit({ turn: 4, result: "changed", controls: [], image, isolated: true });
	for (const other of ["PaperCloud alternatives at OtherCloud.com"])
		assert.equal((await t.action({ op: "clickAt", point: [300, 300], target: other })).type, "plan", other);
	const late = start("Find the PaperCloud website and sketch a cat there", { image, isolated: true });
	await late.take();
	await late.action({ op: "search", target: "papercloud", other: "site" });
	await late.submit({ turn: 1, result: "searched", controls: [], links: [] });
	await late.action({ op: "observe" });
	await late.submit({ turn: 2, result: "observed", controls: [], links: [] });
	await late.action({ op: "observe" });
	await late.submit({ turn: 3, result: "observed", controls: [], links: ["papercloud.com"] });
	assert.equal((await late.action({ op: "article", target: "papercloud.com" })).op, "article");
});

test("a site that didn’t show up doesn’t stop every click after it", async () => {
	const t = start("Find the PaperCloud website and sketch a cat there", { image, isolated: true });
	await t.take();
	assert.equal((await t.action({ op: "search", target: "papercloud", other: "site" })).op, "search");
	assert.equal((await t.submit(snag(1, "site-unverified"))).type, "plan");
	assert.equal((await t.action({ op: "observe" })).op, "observe");
	await t.submit({ turn: 2, result: "observed", controls: [], image, isolated: true });
	const plan = await t.action({ op: "clickAt", point: [300, 300], target: "OtherCloud sponsored result" });
	assert.match(JSON.parse(plan.data).feedback, /Never open a different site instead/u);
	assert.equal((await t.action({ op: "clickAt", point: [300, 420], target: "Paper Cloud, papercloud.example" })).op, "clickAt");
});

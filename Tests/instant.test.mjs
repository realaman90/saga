import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";

// What somebody plainly wants, in whatever words they say it, without waiting for a model. The
// sentences in instant-sentences.json were written by somebody who hadn't seen the rules.
const ctx = vm.createContext({});
vm.runInContext(readFileSync(".build/policy.js", "utf8"), ctx, { timeout: 3000 });
const read = (text) => text && JSON.parse(text);
const apps = ["Notes", "Slack", "Google Chrome", "Spotify", "Calendar", "Preview", "Visual Studio Code"];
// Written by hand, unless a test is about what was heard. A website opens right away then.
const instant = (text, more) => read(ctx.Saga.instant(JSON.stringify({ text, apps, typed: true, ...more }))) || undefined;
const lesson = (text, action, more) => read(ctx.Saga.learn(JSON.stringify({ text, action, apps, ...more })));
const learn = (...about) => lesson(...about).keep;
const does = (text, more) => {
	const action = instant(text, more)?.action;
	return action && (action.host ?? action.name);
};
const site = (host) => ({ do: "site", host });
const app = (name) => ({ do: "app", name });
const key = (name) => ({ do: "key", name });
const { opens, small, model } = JSON.parse(readFileSync("Tests/instant-sentences.json", "utf8"));
const hosts = {
	youtube: "youtube.com", linkedin: "linkedin.com", gmail: "mail.google.com", netflix: "netflix.com", whatsapp: "web.whatsapp.com",
	github: "github.com", amazon: "amazon.com", "google maps": "maps.google.com", notion: "notion.com",
};

test("one app, website or folder opens, whatever way it is asked", () => {
	const missed = [];
	for (const [, said, name] of opens) {
		const got = does(said);
		if (!got) missed.push(said);
		else assert.equal(got.toLowerCase(), (hosts[name] ?? name).toLowerCase(), said);
	}
	assert.ok(missed.length <= opens.length * 0.03, missed.join("\n"));
});

test("small steps work in every language", () => {
	const missed = [];
	for (const [, said, name] of small) {
		const got = does(said, { browser: true });
		if (!got) missed.push(said);
		else assert.equal(got, name, said);
	}
	assert.ok(missed.length <= small.length * 0.06, missed.join("\n"));
});

test("anything that asks for more, or for something else, goes to the model", () => {
	for (const [, said] of model) assert.equal(does(said, { browser: true }), undefined, said);
	for (const said of [
		"open YouTube and play jazz", "open YouTube, then Gmail", "don't open YouTube", "never mind, not YouTube", "YouTube, no, Netflix",
		"is YouTube open", "YouTube is open", "was YouTube open", "did you open YouTube", "I opened YouTube", "why did you open YouTube",
		"open YouTube at five", "open YouTube tomorrow", "if you open YouTube", "open YouTube on my phone", "open the YouTube app on my TV",
		"close YouTube", "quit Slack", "hide Notes", "open Slack settings", "open the YouTube settings", "open a YouTube video", "open my YouTube channel",
		"open YouTube in Chrome", "open YouTube in a private window", "open incognito YouTube", "open Slack with Anna", "message Anna on Slack",
		"how do I open YouTube", "tell me about YouTube", "what is Notes", "open Terminal", "open the first result", "open it", "open that", "open",
		"delete my YouTube account", "sign in to LinkedIn", "buy it on Amazon", "send it on WhatsApp", 'open "YouTube"', "open youtube.com/watch", "open me@youtube.com",
		"scroll down to the comments", "scroll down and copy", "scroll down twice", "scroll down until you see prices", "don't scroll down", "copy the second link",
		"copy that bit over there", "undo the booking", "close the other tab", "close all tabs", "close tab two", "paste it into Slack", "zoom to 150 percent", "zoom in on the map",
		"did you copy that", "I already undid that", "select all the red ones", "öppna inte YouTube", "stäng YouTube", "är YouTube öppen", "älä avaa YouTubea", "onko YouTube auki",
		"åbn ikke YouTube", "er YouTube åben", "n'ouvre pas YouTube", "YouTube est ouvert", "no abras YouTube", "YouTube está abierto", "YouTube mat kholo", "YouTube band karo", "यूट्यूब मत खोलो", "यूट्यूब बंद करो",
		"open YouTube, then open it again", "I can open YouTube", "jag kan öppna YouTube", "scroll all the way down", "scroll down a lot", "scrolla ner mycket",
		"go to linkedin.com/me", "open github.com/now", "open you.tube", "go to https://github.com/?me", "open the WhatsApp app", "open WhatsApp in the app", "open the app for WhatsApp",
		"Hey Saga, can I close this tab?", "Saga, can I paste that here?",
		"Can I paste that here?", "can I undo that", "I can undo that", "¿Puedo cerrar esta pestaña?", "je peux copier ça", "kan jag ångra det",
	]) assert.equal(does(said, { browser: true }), undefined, said);
});

test("what changes something is only done when it is plainly asked, and for this one", () => {
	for (const said of [
		"Close the first tab.", "close the next tab", "close the right tab", "close tab right", "next, close the tab first", "close my first tab", "shut the next tab", "paste it here first", "pehle tab band karo", "पहले tab बंद करो",
		"Is it possible to close this tab?", "Well, can I close this tab?", "is it possible to paste here", "Is it OK to undo that?", "so could I copy this", "hey um may I undo that", "what about undo that",
		"Close this tab?", "Undo that?", "går det att stänga fliken?", "Kan man stänga den här fliken?", "är det möjligt att ångra det", "Voiko tämän välilehden sulkea?", "er det muligt at lukke fanen", "est-ce possible de fermer cet onglet ?", "c'est possible de copier ça", "¿Se puede cerrar esta pestaña?", "es posible pegar esto", "Can I go back?", "is it possible to reload the page",
		"¿Tengo que pegar esto ya?", "¿Me toca cerrar esta pestaña?", "Can we close this tab", "Kan vi stänga fliken", "Saisko sulkea tämän välilehden", "Ku jeg lukke fanen", "Ce serait possible de fermer cet onglet", "क्या हम ये टैब बंद करें",
		"अरे नहीं टैब बंद करना", "अरे नहीं पेस्ट करना", "are nahi paste karna", "nahi undo karna", "No deshacer el último cambio", "I'll just close this tab.", "I'm going to copy this", "Let me close this tab", "Jag ska kopiera det här",
		"Go back a minute", "go back a second", "go back a bit", "go forward a bit", "gå tillbaka lite", "vuelve un poco", "No deshagas el último cambio", "no deshagas eso", "no rehagas eso", "Do I close this tab?", "Ska jag stänga fliken?",
	]) assert.equal(does(said, { browser: true }), undefined, said);
	for (const [said, name] of [
		["Could you close this tab?", "closeTab"], ["Right, close this tab please", "closeTab"], ["close this tab right now", "closeTab"], ["all right, undo that", "undo"], ["um, can you please just undo that", "undo"], ["Oops, undo that", "undo"],
		["Can you go back?", "back"], ["Kan du stänga fliken?", "closeTab"], ["¿Puedes cerrar esta pestaña?", "closeTab"], ["Tu peux fermer cet onglet ?", "closeTab"], ["scroll down first", "scrollDown"], ["No, deshaz eso", "undo"], ["नहीं, undo करो", "undo"], ["I need to undo that", "undo"], ["Kan du gå tillbaka lite snabbt", "back"], ["¿Me copias esto?", "copy"], ["Could ya undo that?", "undo"],
		["Sulkisitko tämän välilehden?", "closeTab"], ["क्या आप टैब बंद कर सकते हैं?", "closeTab"], ["Can you paste it right here?", "paste"], ["Can I scroll down?", "scrollDown"],
	]) assert.equal(does(said, { browser: true }), name, said);
});

test("undo is about what Saga did last, when it did something", () => {
	for (const before of ["whisk me to Notes", "open Notes", "scroll down", "write to Anna that I am late", "", "a".repeat(3000)])
		for (const said of ["No, undo that", "undo that", "redo that"]) assert.equal(does(said, { before }), undefined, before.slice(0, 40));
	for (const before of ["undo that", "paste that here", "redo that"]) assert.equal(does("undo that", { before }), "undo", before);
	assert.equal(does("undo that"), "undo");
	assert.equal(does("scroll down", { before: "open Notes" }), "scrollDown");
});

test("an app that is there comes before the website of the same name", () => {
	assert.equal(does("pull up WhatsApp"), "web.whatsapp.com");
	assert.equal(does("pull up WhatsApp", { apps: [...apps, "WhatsApp"] }), "WhatsApp");
	assert.equal(does("open Slack"), "Slack");
	assert.equal(does("open Slack", { apps: [] }), "slack.com");
	assert.equal(does("open the Slack website"), "slack.com");
	assert.equal(does("open Google"), "google.com");
	assert.equal(does("open Google Maps"), "maps.google.com");
	assert.equal(does("open svt.se"), "svt.se");
	assert.equal(does("take me to https://www.klarna.com/"), "klarna.com");
	assert.equal(does("open Klarna"), undefined);
	assert.equal(does("open the Slack app"), "Slack");
	assert.equal(does("open Apple Music"), "music.apple.com");
	assert.equal(does("open the Apple Music app", { apps: ["Music"] }), "Music");
	assert.equal(does("open the website for Apple Music", { apps: ["Music"] }), "music.apple.com");
	assert.equal(does("open Apple Music", { apps: ["Music", "Apple Music"] }), "Apple Music");
	// On Windows and Linux it is somebody else's.
	assert.equal(does("open Apple Music", { apps: ["Music"], os: "linux" }), "music.apple.com");
});

test("a short name counts when there is only one such app", () => {
	assert.equal(does("open Chrome"), "Google Chrome");
	assert.equal(does("open Photoshop", { apps: ["Adobe Photoshop 2026"] }), "Adobe Photoshop 2026");
	assert.equal(does("open Photoshop", { apps: ["Adobe Photoshop 2026", "Adobe Photoshop 2025"] }), undefined);
	assert.equal(does("open VS Code"), "Visual Studio Code");
	assert.equal(does("öppna Kalendern"), "Calendar");
	assert.equal(does("avaa kalenteri"), "Calendar");
	assert.equal(does("open Saf", { apps: ["Safari"] }), undefined);
});

test("an ordinary word needs a clear verb", () => {
	assert.equal(does("open Preview"), "Preview");
	assert.equal(does("open the Preview app"), "Preview");
	for (const said of ["Preview", "show me the preview", "Notes", "Calendar", "get the notes"]) assert.equal(does(said), undefined, said);
	assert.equal(does("show me the Notes app"), "Notes");
	assert.equal(does("switch to Notes"), "Notes");
	// A website would only open again, at its front page.
	assert.equal(does("switch to YouTube"), undefined);
});

test("the keys for a page are only for a browser", () => {
	// In Xcode the ones for "reload" run the program.
	for (const said of ["refresh the page", "could you refresh the browser tab", "close this tab", "open a new tab", "go back"]) {
		assert.equal(does(said), undefined, said);
		assert.ok(does(said, { browser: true }), said);
	}
	for (const said of ["undo that", "copy this", "scroll down", "zoom in"]) assert.ok(does(said), said);
});

test("a name alone answers a question, and back only means a page in a browser", () => {
	assert.equal(does("YouTube"), "youtube.com");
	assert.equal(does("YouTube", { asked: true }), undefined);
	assert.equal(does("open YouTube", { asked: true }), "youtube.com");
	assert.equal(does("go back"), undefined);
	assert.equal(does("go back", { browser: true }), "back");
	for (const said of ["down", "up", "back", "forward", "ner", "copie"]) assert.equal(does(said, { browser: true }), undefined, said);
});

const voice = { typed: false };
const heard = (text, more) => read(ctx.Saga.heard(JSON.stringify({ text, apps, ...more })));

test("a website that was heard is for the model, until it was opened once", () => {
	for (const said of [
		"open YouTube", "Hey, open chess.com.", "open Gmail", "YouTube", "take me to Netflix", "open Klarna.com", "open chest.com", "öppna Aftonbladet",
		"open the Slack website", "open the chess website", "यूट्यूब खोलो",
	]) assert.equal(does(said, voice), undefined, said);
	// Apps, folders and keys are on this computer, so there is nothing to mix them up with.
	assert.equal(does("open Slack", voice), "Slack");
	assert.equal(does("open downloads", voice), "downloads");
	assert.equal(does("scroll down", voice), "scrollDown");
	const learned = learn("open YouTube", site("youtube.com"));
	assert.deepEqual(learned, [{ kind: "name", say: "youtube", action: site("youtube.com") }]);
	// By every one of its names, and no other website with it. Only that one name is taken back.
	for (const said of ["open YouTube", "can you pull up YouTube for me", "YouTube"])
		assert.deepEqual(instant(said, { ...voice, learned }), { action: site("youtube.com"), learned: "youtube" }, said);
	for (const said of ["open youtube.com", "यूट्यूब खोलो"])
		assert.deepEqual(instant(said, { ...voice, learned }), { action: site("youtube.com") }, said);
	for (const said of ["open Netflix", "open chess.com", "open YouTube and play jazz", "don't open YouTube", "search YouTube for cats"])
		assert.equal(does(said, { ...voice, learned }), undefined, said);
	assert.equal(does("open the chess website"), "chess.com");
	assert.equal(does("open chess"), undefined);
});

test("what an address was mistaken for is remembered", () => {
	const learned = learn("Hey, open chest.com.", site("chess.com"));
	assert.deepEqual(learned, [{ kind: "name", say: "chest.com", action: site("chess.com") }]);
	for (const said of ["open chest.com", "open chess.com", "could you open chess.com"])
		assert.equal(does(said, { ...voice, learned }), "chess.com", said);
	// Another address is another website, also when only a hyphen or a dot is different.
	const near = [...learn("open git-hub.com", site("git-hub.com")), ...learn("open docsgoogle.com", site("docsgoogle.com")), ...learn("open north-bank.com", site("north-bank.com"))];
	assert.equal(near.length, 3);
	assert.equal(does("open north.bank.com", { ...voice, learned: near }), undefined);
	assert.equal(does("open git-hub.com", { ...voice, learned: near }), "git-hub.com");
	for (const said of ["open github.com", "open docs.google.com", "open githu-b.com"]) assert.equal(does(said, { ...voice, learned: near }), undefined, said);
	// Also with an ending that nobody else has, or with the verb in it.
	const cloud = learn("Open cloud.ai.", site("claude.ai"));
	assert.deepEqual(cloud, [{ kind: "name", say: "cloud.ai", action: site("claude.ai") }]);
	assert.deepEqual(instant("open cloud.ai", { ...voice, learned: cloud }), { action: site("claude.ai"), learned: "cloud.ai" });
	assert.equal(does("open cloud.ai"), undefined);
	const glued = learn("Openklarna.com.", site("klarna.com"));
	assert.equal(does("Openklarna.com.", { ...voice, learned: glued }), "klarna.com");
	assert.deepEqual(learn("Öppna chest.com", site("chess.com")).map(({ say }) => say), ["chest.com"]);
	assert.deepEqual(learn("Open Klarna dot com", site("klarna.com")).map(({ say }) => say), ["klarna dot com"]);
	assert.deepEqual(learn("open Amazon", site("amazon.se")).map(({ say }) => say), ["amazon"]);
	// A lookalike is never kept, and neither is a part of somebody else's.
	for (const [said, host] of [["Open GitHub", "git-hub.com"], ["open github.com", "git-hub.com"], ["open Google", "go-ogle.com"], ["open github.io", "alice.github.io"], ["open the chess website", "chess-login.com"]])
		assert.deepEqual(learn(said, site(host)), [], said);
	for (const [said, host] of [
		["Open GitHub", "github.shop"], ["Open Netflix", "netflix.xyz"], ["whisk me to GitHub", "github.shop"], ["whisk me to GitHub", "git-hub.com"], ["open github.com", "github.shop"],
		["open Google Docs", "mail.google.com"], ["open the chess website", "chess.shop"], ["Open GitHub", "github.io"], ["Open PayPal", "paypal.shop"], ["whisk me to PayPal", "paypal.xyz"],
		["Open a1b2c3d4e5f6g7h8.acme.com", "a1b2c3d4e5f6g7h8.acme.com"], ["Open acme.com", "a1b2c3d4e5f6g7h8.acme.com"], ["Open Acme", "a1b2c3d4e5f6g7h8.acme.com"],
	]) assert.deepEqual(learn(said, site(host)), [], said + " " + host);
	// Another country, or another part of the same website.
	for (const [said, host] of [["Open Amazon", "amazon.co.uk"], ["Open Amazon", "amazon.com.au"], ["Open Wikipedia", "en.wikipedia.org"], ["Open WhatsApp", "whatsapp.com"], ["Open PayPal", "paypal.com"], ["Open Allegro", "allegro.pl"], ["Open Board Leaf", "boardleaf.app"], ["Open boardleaf.shop", "boardleaf.shop"], ["Open Mastodon", "mastodon.social"], ["Open Tuva", "tuva.is"]])
		assert.equal(learn(said, site(host)).length, 1, said + " " + host);
	// One that was kept before this rule doesn't count any more.
	const bad = [{ kind: "name", say: "github", action: site("github.shop") }, { kind: "name", say: "acme", action: site("a1b2c3d4e5f6g7h8.acme.com") }];
	for (const said of ["open GitHub", "open Acme"]) assert.equal(does(said, { ...voice, learned: bad }), undefined, said);
	// Whoever writes it means it.
	assert.equal(does("open chest.com", { learned }), "chest.com");
	assert.deepEqual(learn("open chest.com", app("Notes")), []);
	// A well-known one is never another website.
	assert.deepEqual(learn("open chess.com", site("lichess.org")), []);
});

test("an address is read the way it was said", () => {
	for (const [said, is] of [
		["Hey, OpenChess.com.", "Hey, open Chess.com."], ["HeyOpenChess.com.", "Hey, open Chess.com."], ["Hey OpenChess.com.", "Hey open Chess.com."],
		["OpenLichess.org", "Open Lichess.org"], ["OpenSlack", "Open Slack"], ["OpenYouTube please", "Open YouTube please"],
		["Kan du öppna chess punkt com?", "Kan du öppna chess.com?"], ["Open up Linear dot app.", "Open up linear.app."], ["Open Claude dot AI.", "Open claude.ai."],
		["hey open chess dot com", "hey open chess.com"], ["Open app linear dot app.", "Open app linear.app."], ["open docs dot google dot com", "open docs.google.com"], ["open bbc dot com and read the news", "open bbc.com and read the news"],
	]) assert.equal(heard(said), is, said);
	for (const said of [
		// Nobody knows these. The model decides.
		"Openklarna.com.", "open klarna dot com", "OpenSSH.com", "OpenDNS.com", "Go to Open AI dot com", "Open Table dot com", "Hey, OpenChest.com.",
		"Type the three words chess dot com", "say chess dot com out loud", "Open Notes and type the meeting point in town", "write that the point is clear", "mail dot chess dot com", "OpenAI.com", "Open OpenAI.com", "OpenTable.com", "OpenStreetMap.org", "Open chess.com.", "Opening hours of IKEA", "Opened Slack", "Open board leaf dot com",
		"What is OpenSlack", "What does dot com mean?", "the dot com bubble", "Put a point in the middle", "connect the dots", "launchpad", "Visitors", "Reopen the tab", "",
		"I read about OpenChess.com yesterday", "a".repeat(400),
	]) assert.equal(heard(said), said, said.slice(0, 40));
	assert.equal(heard("OpenSlack", { apps: ["OpenSlack"] }), "OpenSlack");
});

test("the model hears which well-known website an address may have been", () => {
	const slips = (text) => read(ctx.Saga.slips(text));
	for (const [said, host] of [["open chest.com", "chess.com"], ["Hey, open chase.com.", "chess.com"], ["open youtub.com", "youtube.com"], ["Open lychess.org.", "lichess.org"], ["open cloud.ai", "claude.ai"]])
		assert.ok(slips(said).includes(host), said + " " + slips(said));
	// The same kind of address, and only what they ask to open.
	assert.deepEqual(slips("open googel.com"), ["google.com"]);
	assert.deepEqual(slips("open https://chest.com"), ["chess.com"]);
	assert.ok(slips("Öppna chest.com").includes("chess.com") && slips("open chest.com and start a game").includes("chess.com"));
	assert.deepEqual(slips("Hey, OpenChest.com."), ["chess.com"]);
	assert.deepEqual(slips("open docs.googel.com"), ["docs.google.com"]);
	assert.deepEqual(slips("Open chest.com, please."), ["chess.com"]);
	for (const said of ["Show me chest.com, in this document", "Show me chest.com in this document", "OpenChest.com is a website", "OpenSSH.com", "open Notes and type chest.com", "What happens if I say, open chest.com?", "Show me where chest.com is mentioned", "don't open chest.com", "open chest.net", "open mail.chest.com"])
		assert.deepEqual(slips(said), [], said);
	for (const said of ["open chess.com", "open klarna.com", "open clana.com", "open chess.net", "open YouTube", "what is chest.com about", "scroll down"]) assert.deepEqual(slips(said), [], said);
	const names = read(ctx.Saga.names());
	assert.ok(names.length > 90 && names.length < 200 && new Set(names).size === names.length);
	for (const name of ["open", "chess.com", "youtube", "claude.ai", "linear.app"]) assert.ok(names.includes(name), name);
	for (const name of names) assert.match(name, /^[\p{L}\p{N} .&'+-]{2,40}$/u);
});

test("a wording that worked is kept for that sentence, and for every name after two", () => {
	assert.equal(does("whisk me to Amazon"), undefined);
	const { keep: first, drop } = lesson("Hey, could you whisk me to Amazon please", site("amazon.com"));
	const amazon = { kind: "name", say: "amazon", action: site("amazon.com") };
	assert.deepEqual([first, drop], [[amazon, { kind: "line", say: "whisk me to amazon", action: site("amazon.com"), times: 2 }], []]);
	assert.deepEqual(instant("Whisk me to Amazon!", { learned: first }), { action: site("amazon.com"), learned: "whisk me to amazon" });
	assert.equal(does("whisk me to Netflix", { learned: first }), undefined);
	// The same name twice is still one name.
	assert.deepEqual(learn("whisk me to my Amazon now", site("amazon.com"), { learned: first }).map(({ kind }) => kind), ["line"]);
	const { keep: second, drop: old } = lesson("whisk me to Slack", app("Slack"), { learned: first });
	assert.deepEqual(second, [{ kind: "way", say: "whisk me to *" }]);
	// Whoever forgets the way has forgotten all of it.
	assert.deepEqual(old, [{ kind: "line", say: "whisk me to amazon" }]);
	assert.deepEqual(instant("please whisk me to Gmail", { learned: second }), { action: site("mail.google.com"), learned: "whisk me to *" });
	assert.equal(does("whisk me to Gmail and write to Anna", { learned: second }), undefined);
	assert.equal(does("don't whisk me to Gmail", { learned: second }), undefined);
});

test("a new website keeps its name", () => {
	const learned = learn("open Klarna", site("klarna.com"));
	assert.deepEqual(learned, [{ kind: "name", say: "klarna", action: site("klarna.com") }]);
	assert.equal(does("can you pull up Klarna for me", { learned }), "klarna.com");
	assert.equal(does("search Klarna for shoes", { learned }), undefined);
	assert.deepEqual(learn("öppna board leaf", site("boardleaf.com")), [{ kind: "name", say: "board leaf", action: site("boardleaf.com") }]);
	assert.equal(does("open Klarna", { apps: [...apps, "Klarna"], learned }), "Klarna");
});

test("other words for a small step are kept too, but only for harmless ones", () => {
	const once = learn("glide a tad lower down", key("scrollDown"));
	assert.equal(does("glide a tad lower down", { learned: once }), undefined);
	const learned = learn("glide a tad lower down", key("scrollDown"), { learned: once });
	assert.equal(does("glide a tad lower down please", { learned }), "scrollDown");
	for (const name of ["undo", "paste", "closeTab", "copy", "selectAll", "redo"]) assert.deepEqual(learn("do the usual thing", key(name)), [], name);
});

test("a sentence without the name has to end the same way twice", () => {
	const bank = (host, learned) => learn("fetch the pink bank", site(host), { learned });
	const once = bank("klarna.com");
	assert.deepEqual(once, [{ kind: "line", say: "fetch the pink bank", action: site("klarna.com"), times: 1 }]);
	assert.equal(does("fetch the pink bank", { learned: once }), undefined);
	assert.equal(does("fetch the pink bank", { learned: bank("klarna.com", once) }), "klarna.com");
	assert.equal(bank("nordea.se", once)[0].times, 1);
});

test("nothing is learned from a wish for more, or about something private", () => {
	for (const [said, action] of [
		["search Amazon for shoes", site("amazon.com")], ["delete my Amazon account", site("amazon.com")], ["read the news on BBC", site("bbc.com")],
		["open that thing we used yesterday", app("Slack")], ["whisk me to Amazon and buy it", site("amazon.com")], ["whisk me to my 2024 taxes", app("Notes")],
		["not Netflix, whisk me to Amazon", site("amazon.com")], ["why not whisk me to Amazon", site("amazon.com")],
		["whisk me to my password list", app("Notes")], ["whisk me to anna@example.com", app("Notes")], ["sök jobb på LinkedIn", site("linkedin.com")],
		["whisk me to the page with the very long name that nobody would ever say twice", app("Notes")],
		["pull up Notes for my HIV results", app("Notes")], ["whisk me to Notes about Anna", app("Notes")], ["whisk me to YouTube in Safari", site("youtube.com")],
		["Safari YouTube", site("youtube.com")], ["open YouTube in Firefox", site("youtube.com")], ["open YouTube in Orion", site("youtube.com")],
		["my HIV results in Notes", app("Notes")], ["HIV results in Notes", app("Notes")], ["open WhatsApp app", site("web.whatsapp.com")],
		["HIV in Notes", app("Notes")], ["Notes credit card", app("Notes")], ["credit card Notes", app("Notes")], ["Anna's Notes", app("Notes")], ["Anna's Slack", app("Slack")], ["HIV Notes mein kholo jaldi abhi", app("Notes")], ["my pink bank", site("klarna.com")],
		["drag the big holiday plan to Notes", app("Notes")],
		["scroll all the way down", key("scrollDown")], ["glide right to the end", key("scrollDown")],
	]) assert.deepEqual(learn(said, action), [], said);
	// "Summon" could be anything, so it only counts once it has worked for another name. The apps don't write it down before.
	const once = learn("summon Notes", app("Notes"));
	assert.deepEqual(once, [{ kind: "line", say: "summon notes", action: app("Notes"), times: 1 }]);
	assert.equal(learn("summon Notes", app("Notes"), { learned: once })[0].times, 1);
	for (const said of ["holiday budget to Notes", "cancer to Notes", "HIV Notes", "nip along to Notes"]) assert.equal(learn(said, app("Notes"), { learned: learn(said, app("Notes")) })[0].times, 1, said);
	assert.deepEqual(lesson("summon Slack", app("Slack"), { learned: once }), { keep: [{ kind: "way", say: "summon *" }], drop: [{ kind: "line", say: "summon notes" }] });
});

test("what was learned is only trusted in its own form", () => {
	for (const entry of [
		{ kind: "way", say: "whisk me to *", extra: 1 }, { kind: "line", say: "whisk", action: { do: "run", name: "x" }, times: 2 },
		{ kind: "line", say: "whisk me", action: site("javascript:alert(1)"), times: 2 }, { kind: "line", say: "whisk me", action: site("localhost"), times: 2 }, "whisk me", null,
		{ kind: "line", say: "whisk me", action: key("paste"), times: 2 }, { kind: "name", say: "whisk me", action: key("undo") }, { kind: "name", say: "whisk me" },
	]) assert.equal(does("whisk me", { learned: [entry] }), undefined);
	// An app that is gone doesn't open any more.
	assert.equal(does("fetch my editor", { learned: [{ kind: "line", say: "fetch my editor", action: app("Gone"), times: 2 }] }), undefined);
	for (const bad of ["", "{", "null", "[]", '{"text":5}']) {
		assert.equal(ctx.Saga.instant(bad), "");
		assert.ok(["", '{"keep":[],"drop":[]}'].includes(ctx.Saga.learn(bad)));
	}
	assert.equal(does("a".repeat(500)), undefined);
});

test("a no right after it means it was wrong", () => {
	for (const said of ["No", "no, not that one", "wrong", "nej, inte den", "ei tuota", "forkert", "non, pas ça", "no era eso", "नहीं", "galat"]) assert.ok(ctx.Saga.unwanted(said), said);
	for (const said of ["open Notes", "note this", "now open Slack", "yes", "nothing else"]) assert.ok(!ctx.Saga.unwanted(said), said);
});

test("it is quick", () => {
	instant("open YouTube");
	const many = Array.from({ length: 300 }, (_, i) => `Some App ${i}`);
	const start = performance.now();
	for (let i = 0; i < 50; i++) instant("could you please write a long and friendly letter to my mother about Spain", { apps: many });
	assert.ok((performance.now() - start) / 50 < 10);
});

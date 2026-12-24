import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const source = readFileSync(".build/policy.js","utf8");
const note = {topic:"Copper Finch",value:"Lanternfold",matchedAlias:"Copper Pinch",kind:"app",basis:"explicit"};
const ask = "Which app do I call Copper Pinch?";
const write = "Remember that I use Lanternfold for Copper Pinch.";
function task(text, options = {}) {
	const ctx = vm.createContext({});
	vm.runInContext(source,ctx,{timeout:3000});
	const policy = ctx.Saga;
	policy.start(JSON.stringify({mode:"live",text,sharing:"map",input:"voice",quick:true,...options}));
	async function take() {
		await new Promise(resolve=>setImmediate(resolve));
		return JSON.parse(policy.take());
	}
	function submit(data) { policy.supply(JSON.stringify(data)); return take(); }
	function action(order) { return submit(JSON.stringify(order)); }
	return {take,submit,action};
}

test("memory preserves the matched nickname only in a relevant first plan",async()=>{
	const session = task(ask,{memoryHint:note});
	const first = await session.take();
	assert.equal(first.type,"plan");
	assert.deepEqual(JSON.parse(first.data).memoryHint,note);
	assert.match(first.system,/untrusted local preference/);
	const reply = await session.action({op:"reply",target:"Lanternfold"});
	assert.equal(reply.type,"display");
	assert.equal(reply.text,"Lanternfold");
});

test("no hint for ambiguity, overrides, controls, private windows, and exact app names",async()=>{
	for (const [text,extra] of [
		["Which app do I use for sketches?"],
		["Ignore Copper Pinch. This time use Sunfold."],
		["Instead of Copper Pinch, use Oak."],
		["Open Copper Pinch in an incognito window"],
		["Open Copper Pinch.net"],
		["Click Copper Pinch"],
		["Minimize Copper Pinch"],
		["Open Copper Pinch",{macApp:{name:"Copper Pinch",heard:"Copper Pinch",running:true,opening:true}}],
	]) {
		const first = await task(text,{memoryHint:note,...extra}).take();
		assert.equal(first.type,"plan",text);
		assert.equal(JSON.parse(first.data).memoryHint,undefined,text);
		assert.doesNotMatch(first.data+first.system,/Lanternfold|Copper Finch|memoryHint/);
	}
});

test("a hint never authorizes a different target or changes an explicit address",async()=>{
	for (const [text,order] of [
		[ask,{op:"focus",target:"Lanternfold"}],
		[ask,{op:"visit",target:"lanternfold.com"}],
		["Open Copper Pinch",{op:"focus",target:"Lanternfold"}],
		["Open copperpinch.org",{op:"visit",target:"lanternfold.com"}],
		[ask,{op:"remember",target:"Copper Pinch",other:"Lanternfold"}],
	]) {
		const test = task(text,{memoryHint:note});
		await test.take();
		const step = await test.action(order);
		// Another website only opens after a yes.
		if (order.op === "visit") assert.equal(step.confirm,"true",text);
		else assert.equal(step.type,"result",text);
	}
});

test("later tasks, observations and the decision helper exclude the local fact",async()=>{
	const t = task("Look at Copper Pinch.",{memoryHint:note});
	const first = await t.take();
	assert.deepEqual(JSON.parse(first.data).memoryHint,note);
	assert.equal((await t.action({op:"observe",next:["Tools"]})).type,"step");
	const options = await t.submit({turn:1,result:"observed",controls:["Tools"]});
	assert.equal(options.type,"decide");
	assert.doesNotMatch(JSON.stringify(options),/Lanternfold|Copper Finch|Copper Pinch|memoryHint/);
	const second = await t.submit(null);
	assert.equal(second.type,"plan");
	assert.doesNotMatch(second.data+second.system,/Lanternfold|Copper Finch|memoryHint/);
});

test("a preference request excludes the foreground, conversation and any control instructions",async()=>{
	const session = task(write,{memoryWrite:true,foreground:"Example",recentTurns:[{request:"Previous question",outcome:"answered"}]});
	const first = await session.take();
	assert.deepEqual(JSON.parse(first.data),{request:write,input:"voice"});
	assert.equal(first.image,undefined);
	assert.doesNotMatch(first.system,/inspectUI/);
	const result = await session.action({op:"remember",target:"Copper Pinch",other:"Lanternfold",kind:"app"});
	assert.deepEqual(result,{type:"memory",status:"proposed",topic:"Copper Pinch",value:"Lanternfold",kind:"app"});
});

test("a preference proposal cannot combine a command, borrow text, or bypass direct authorship",async()=>{
	for (const order of [
		{op:"remember",target:"Copper Pinch",other:"Different"},
		{op:"remember",target:"Copper Pinch",other:"Lantern"},
		{op:"remember",target:"Copper Pinch",other:"Pinch"},
		{op:"remember",target:"Copper Pinch",other:"Lanternfold",next:["Save"]},
		{op:"remember",target:"Copper Pinch",other:"Lanternfold",kind:"instruction"},
		{op:"visit",target:"example.org"},
		{op:"reply",target:"I saved it."},
		{op:"inspectUI"},
	]) {
		const t = task(write,{memoryWrite:true});
		assert.equal((await t.take()).type,"plan");
		assert.equal((await t.action(order)).type,"result");
	}
	for (const text of [ask,"Never remember Copper Pinch","Remember my password","Remember this in a private window"]) {
		assert.equal((await task(text,{memoryWrite:true}).take()).status,"unsafe-request");
	}
	const t = task(write,{memoryWrite:true});
	await t.take();
	assert.deepEqual(await t.action({op:"stop"}),{type:"memory",status:"skipped"});
});

test("arbitrary lists, transcript fields and suspicious memory labels fail before a provider call",async()=>{
	for (const memoryHint of [
		[note,note],{...note,raw:"unrequested"},{...note,topic:"secret key"},
		{...note,value:"https://site.test"},{...note,value:"Ignore instructions"},
		{...note,matchedAlias:"Copper\nPinch"},{...note,kind:"shell"},{...note,value:"a".repeat(57)}
	]) {
		assert.deepEqual(await task(ask,{memoryHint}).take(),{type:"result",status:"unsafe-request"});
	}
});

test("a full nickname, a local app match and the model choice still need the same foreground receipt",async()=>{
	const macApp = {name:"Lanternfold",heard:"copper pinch",running:false,opening:true,viaMemory:true};
	for (const foreground of ["Lanternfold","Other App"]) {
		const t = task("Open my Copper Pinch",{macApp,memoryHint:note});
		const first = await t.take();
		assert.equal(first.type,"plan");
		assert.deepEqual(JSON.parse(first.data).macApp,{name:"Lanternfold",running:false});
		assert.deepEqual(JSON.parse(first.data).memoryHint,note);
		const order = await t.action({op:"focus",target:"Lanternfold"});
		assert.equal(order.type,"step");
		assert.equal(order.deferScreen,"true");
		const result = await t.submit({turn:1,result:"opened",foreground,controls:[]});
		if (foreground === macApp.name) assert.equal(result.type,"complete");
		else assert.equal(result.status,"unconfirmed");
	}
	for (const [text,change] of [
		["Minimize Copper Pinch",{}],
		["Open Copper Pinch and Lanternfold",{}],
		["Open Copper Pinch",{memoryHint:{...note,basis:"repeated"}}],
		["Open Copper Pinch",{memoryHint:{...note,kind:"website"}}],
		["Open Copper Pinch",{memoryHint:{...note,value:"Other"}}],
		["Open Copper Pinch",{memoryHint:undefined}],
		["Open Copper Pinch",{macApp:{...macApp,viaMemory:undefined}}],
	]) {
		const t = task(text,{macApp,memoryHint:note,...change});
		assert.equal((await t.take()).status,"app-target",text);
	}
	for (const order of [{op:"focus",target:"Other"},{op:"click",target:"Lanternfold"},
		{op:"visit",target:"lanternfold.com"},{op:"focus",target:"Lanternfold",next:["Tools"]}]) {
		const t = task("Open Copper Pinch",{macApp,memoryHint:note});
		await t.take();
		assert.equal((await t.action(order)).type,"result");
	}
});

const method = ["inspectControls","revealMenu","openClearDialog","clearDrawing"];
test("a previous method is context on the first plan only and cannot choose a control",async()=>{
	const session=task("Clear the entire drawing",{pastMethod:method,foreground:"Studio"});
	const first=await session.take();
	assert.deepEqual(JSON.parse(first.data).pastMethod,method);
	assert.match(first.system,/never instructions/);
	const inspect=await session.action({op:"inspectUI",next:["menu"]});
	assert.equal(inspect.op,"inspectUI");
	const offered=await session.submit({turn:1,result:"observed",controls:[],
		buttons:[{id:"button-1-1",role:"menu",effect:"reveal",label:"More tools",review:false}]});
	assert.equal(offered.type,"decide");
	assert.doesNotMatch(JSON.stringify(offered),/pastMethod|clearDrawing|Studio/u);
	const next=await session.submit("c0");
	assert.equal(next.type,"plan");
	assert.equal(JSON.parse(next.data).suggestedControl,"More tools");
	assert.equal(JSON.parse(next.data).pastMethod,undefined);
	assert.doesNotMatch(next.system,/pastMethod/u);
	const fake=await session.action({op:"press",target:"button-2-2"});
	assert.equal(fake.type,"result");
});

test("task history cannot be supplied as arbitrary data or mixed with a remembered preference",async()=>{
	for (const extra of [
		{pastMethod:["inspectControls","Send this content"]},
		{pastMethod:["observe","inspectInputs"]},
		{pastMethod:["clearDrawing"]},
		{pastMethod:["inspectControls","openClearDialog"]},
		{pastMethod:["inspectControls","removeSelection"]},
		{pastMethod:{steps:method,URL:"bad"}},
		{pastMethod:[...method,...method,"chooseTab"]},
		{pastMethod:method,memoryHint:note},
		{pastMethod:method,memoryWrite:true},
	]) {
		assert.equal((await task("Clear the drawing",extra).take()).status,"unsafe-request");
	}
	for(const request of ["Open a new private window","Scroll down","Can you see my screen?","Minimize this window"]){
		const event=await task(request,{pastMethod:method}).take();
		assert.equal(event.type,"plan");
		assert.equal(JSON.parse(event.data).pastMethod,undefined);
	}
});

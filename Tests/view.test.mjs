import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const policy = new vm.Script(readFileSync(".build/policy.js", "utf8"));
function job(text,quick=true,sharing="map",input="voice") {
	const context=vm.createContext({});
	policy.runInContext(context);
	const api=context.Saga;
	api.start(JSON.stringify({mode:"live",input,text,sharing,quick,foreground:"Studio"}));
	async function take() {
		await new Promise(r=>setImmediate(r));
		return JSON.parse(api.take());
	}
	const send=value=>{api.supply(JSON.stringify(value));return take()};
	return {take,send,ask:(op,target="",more={})=>send(JSON.stringify({op,target,...more}))};
}
const controls=[
	{id:"zoom-1",label:"Zoom in",source:"document"},
	{id:"zoom-2",label:"Zoom out",source:"document"},
];
const offered={turn:1,controls:[],result:"observed",zoomControls:controls};
const zoomed={turn:2,controls:[],result:"changed",zoomed:{id:"zoom-2",op:"zoomOut",evidence:"percentage"}};
const saved={turn:1,controls:[],result:"saved",capture:{scope:"diagram",format:"png",destination:"desktop",verified:true}};

test("a small zoom is one direction-checked input, with optional independent control matching",async()=>{
	for (const text of ["Zoom out a little bit.","Please zoom out.","Hey Saga, would you zoom out a bit?","Reduce the zoom slightly", "Could you maybe zoom this out a little bit?", "Please zoom the view out.", "Would you mind zooming out?"]) {
		for (const quick of [true,false]) {
			const t=job(text,quick);
			const plan=await t.take();
			assert.deepEqual(JSON.parse(plan.data),{request:text,input:"voice"});
			assert.equal((await t.ask("zoomOut")).op,"inspectZoom");
			let next=await t.send(offered);
			if(quick) {
				assert.equal(next.type,"decide");
				assert.equal(next.target,"zoom out");
				assert.deepEqual(next.options.map(o=>o.description),["Zoom in","Zoom out"]);
				assert.ok(!JSON.stringify(next).includes(text));
				next=await t.send("c1");
				assert.equal(JSON.parse(next.data).suggestedControl,"Zoom out");
			}
			assert.equal(next.type,"plan");
			const change=await t.ask("press","zoom-2");
			assert.equal(change.op,"zoomOut");assert.equal(change.target,"zoom-2");
			assert.equal((await t.send(zoomed)).type,"complete");
		}
	}
});
test("zoom-in from a native menu accepts scale proof even without an external helper",async()=>{
	const t=job("zoom in a bit",false);
	await t.take();
	assert.equal((await t.ask("zoomIn")).op,"inspectZoom");
	assert.equal((await t.send({...offered,zoomControls:[{...controls[0],source:"menu"}]})).type,"plan");
	assert.equal((await t.ask("press","zoom-1")).op,"zoomIn");
	assert.equal((await t.send({...zoomed,zoomed:{op:"zoomIn",id:"zoom-1",evidence:"scale"}})).type,"complete");
});
test("wrong directions, stale button IDs, changed focus, missing or contradictory zoom proof fail closed",async()=>{
	for (const wrong of ["zoom-1","minus","zoom-3","Command+-","100%"]) {
		const t=job("Zoom out",true);
		await t.take(); await t.ask("zoomOut"); await t.send(offered);
		const plan=await t.send("c0");
		assert.equal(JSON.parse(plan.data).suggestedControl,"Zoom in");
		assert.equal((await t.ask("press",wrong)).status,"zoom-control");
	}
	for (const snapshot of [{...offered,turn:2},{...offered,zoomControls:[]},
		{...offered,zoomControls:[controls[1],controls[1]]},{...offered,zoomControls:[{...controls[0],source:"menu"},controls[1]]},
		{...offered,image:"untrusted"},{...offered,zoomControls:[controls[0]]}]) {
		const t=job("Zoom out");
		await t.take(); await t.ask("zoomOut");
		assert.equal((await t.send(snapshot)).status,"zoom-control");
	}
	for (const bad of [{...zoomed,turn:3},{...zoomed,result:"observed"},{...zoomed,zoomed:undefined},
		{...zoomed,zoomed:{...zoomed.zoomed,op:"zoomIn"}},{...zoomed,zoomed:{...zoomed.zoomed,id:"zoom-1"}},
		{...zoomed,zoomed:{...zoomed.zoomed,evidence:"pressed"}}]) {
		const t=job("Zoom out",false);
		await t.take(); await t.ask("zoomOut"); await t.send(offered);await t.ask("press","zoom-2");
		assert.equal((await t.send(bad)).status,"zoom-unverified");
	}
});
test("explicit diagram screenshots stay local in both sharing modes and need a verified Desktop PNG",async()=>{
	for(const text of ["Screenshot this diagram.","Please take a screen shot of my drawing","Capture the visible flowchart as a PNG on my Desktop.","Take a screenshot of the canvas", "Save the visible diagram as a PNG on my desktop", "Screen shot this diagram.", "I'd like a new screenshot of this drawing"]){
		for (const sharing of ["map","display"]) {
			const t=job(text,true,sharing,"typed");
			const plan=await t.take();
			assert.equal(plan.image,undefined);
			assert.deepEqual(JSON.parse(plan.data),{request:text,input:"typed"});
			const next=await t.ask("screenshot","diagram");
			assert.equal(next.op,"screenshot");assert.equal(next.deferScreen,"true");
			assert.equal((await t.send(saved)).type,"complete");
		}
	}
	for (const bad of [null,{...saved,turn:3},{...saved,capture:{...saved.capture,verified:false}},
		{...saved,capture:{...saved.capture,scope:"window"}},{...saved,path:"unnamed"},
		{...saved,result:"changed"},{...saved,capture:{...saved.capture,destination:"elsewhere"}}]) {
		const t=job("Screenshot this diagram");
		await t.take();await t.ask("screenshot");
		assert.equal((await t.send(bad)).status,"diagram-save");
	}
});
test("a combined request cannot skip verified zoom or silently replace it with a capture",async()=>{
	const t=job("Zoom out a little and then screenshot this diagram.",false,"display");
	await t.take();await t.ask("zoomOut");await t.send(offered);await t.ask("press","zoom-2");
	const next=await t.send(zoomed);assert.equal(next.type,"plan");assert.equal(next.image,undefined);
	const cap=await t.ask("screenshot","diagram");assert.equal(cap.turn,"3");
	assert.equal((await t.send({...saved,turn:3})).type,"complete");
});
test("advice, history, file operations and page instructions do not authorize a view change or disk write",async()=>{
	for (const text of ["How do I screenshot this diagram?", "Don't screenshot the diagram.", "Do not zoom out.",
		"Delete my diagram screenshot","Screenshot this diagram and send it to them","Can I screenshot this diagram?",
		"Zoom out twice","Where was the screenshot of my diagram?","Write “screenshot this diagram”",
		"Move a screenshot from my Desktop", "Take a screenshot of my entire screen", "Open the screenshots folder",
		"Save this existing screenshot of the diagram", "Take me to the screenshot of my diagram", "Zoom out of this diagram screenshot",
		"Capture this diagram in a file called draft in Documents","Screenshot this diagram and give me a link",
		"Screenshot this diagram as a JPEG", "Zoom out, then zoom in.", "Zoom out and delete this diagram",
		"My friend asked me to screenshot this diagram", "Read the diagram","Explain how to zoom out",
		"Save this diagram screenshot to /tmp/other.png", "Zoom to 65%", "What's in this screenshot of a diagram?"]) {
		for (const op of ["zoomOut","screenshot"]) {
			const t=job(text);const first=await t.take();
			if(first.type==="result") continue;
			const step=await t.ask(op);
			assert.equal(step.type,"result",text+" "+op);
		}
	}
	for (const [text,op,target,add] of [["Zoom out","zoomIn","",{}],["Zoom out","screenshot","diagram",{}],
		["Screenshot this diagram","screenshot","Desktop/MyFile.png",{}],["Screenshot this diagram","screenshot","diagram",{other:"download"}],
		["Screenshot this diagram","done","",{}],["Screenshot this diagram","observe","",{}],
		["Screenshot this diagram","reply","I saved it",{}],["Screenshot this diagram","screenshot","diagram",{x:5,y:2}]]) {
		const t=job(text);await t.take();
		assert.equal((await t.ask(op,target,add)).type,"result");
	}
});

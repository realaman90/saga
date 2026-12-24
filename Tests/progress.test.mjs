import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const source = readFileSync(".build/policy.js","utf8");
function task(text, options = {}) {
	const ctx = vm.createContext({});
	vm.runInContext(source,ctx,{timeout:3000});
	const policy = ctx.Saga;
	policy.start(JSON.stringify({mode:"live",text,sharing:"map",input:"voice",quick:false,...options}));
	async function take() {
		await new Promise(resolve=>setImmediate(resolve));
		return JSON.parse(policy.take());
	}
	function submit(data) { policy.supply(JSON.stringify(data)); return take(); }
	function action(order) { return submit(JSON.stringify(order)); }
	return {take,submit,action};
}

function button(turn, label, slot = 1) {
	return {id:"button-"+turn+"-"+slot, label, role:"tab", effect:"select", review:false};
}

async function start(text, labels, extra = {}) {
	const t = task(text, extra);
	const first = await t.take();
	assert.equal(first.type, "plan");
	assert.equal(JSON.parse(first.data).request, text);
	assert.equal((await t.action({op:"inspectUI"})).op, "inspectUI");
	const initial = await t.submit({turn:1, result:"observed", controls:[], buttons:labels.map((s,i)=>button(1,s,i+1))});
	return {t, initial};
}

async function select(t, turn, labels, extra = {}, change = {}) {
	const id = "button-"+(turn-1)+"-1";
	const step = await t.action({op:"press",target:id, ...extra});
	assert.equal(step.type, "step", String(step.status));
	assert.equal(step.turn, String(turn));
	assert.equal(step.target, id);
	return t.submit({
		turn, result:"changed", controls:[], pressed:{id, approved:false, effect:"selected"},
		buttons:labels.map((s,i)=>button(turn,s,i+1)), ...change,
	});
}

const goal = "Visit Amber, follow the panels in order, and finish at Indigo.";
test("one job retains its original goal through 512 turns while bounding the plan", async()=>{
	const {t} = await start(goal, ["Amber"]);
	let maxSize = 0;
	for(let turn=2; turn<=512; ++turn) {
		const last = turn === 512;
		const labels = last ? [] : [turn===511 ? "Indigo" : "Panel "+turn];
		const extra = turn===5 ? {remaining:["finish at Indigo"]} :
			turn===7 ? {remaining:["Visit a private account"]} : {};
		const reply = await select(t, turn, labels, extra);
		assert.equal(reply.type,"plan", String(turn));
		maxSize = Math.max(maxSize, reply.data.length);
		const data = JSON.parse(reply.data);
		assert.equal(data.request, goal);
		assert.equal(data.history.length, Math.min(8,turn));
		if (turn===2) assert.equal(data.history.at(-1).control,"Amber");
		assert.deepEqual(data.buttons.map(b=>b.label),labels);
		assert.equal(data.memoryHint,undefined);
		assert.equal(data.pastMethod,undefined);
		assert.equal(reply.image,undefined);
		if (turn>=9) {
			assert.match(reply.system, /original request/);
			assert.equal(reply.compacted,turn-8);
			assert.equal(data.progress.earlierSteps,turn-8);
			assert.equal(data.progress.earlierOutcomes["inspectUI.observed"],1);
			assert.equal(data.progress.earlierOutcomes["press.changed"] ?? 0,turn-9);
			assert.deepEqual(data.progress.verifiedTargets,last ? ["Amber","Indigo"] : ["Amber"]);
			assert.deepEqual(data.progress.remainingFromRequest,["finish at Indigo"]);
			assert.equal(data.progress.outlineAtStep,4);
			assert.ok(!reply.data.includes("button-1-1") && !reply.data.includes("private account"));
		}
	}
	assert.ok(maxSize<2600, String(maxSize));
	assert.deepEqual(await t.action({op:"done"}),{type:"complete"});
});

test("older receipts and invented outlines never authorize controls or consent", async()=>{
	for(const issue of ["staleID","wrongProof","wrongTurn","invalidOutline","unapproved"]) {
		const {t} = await start(goal, ["Amber"]);
		for(let turn=2;turn<=18;++turn) {
			const review = turn===18 && issue==="unapproved";
			const plan = await select(t,turn,["Panel "+turn],{},review ? {
				buttons:[{...button(turn,"Indigo"),review:true}],
			} : {});
			assert.equal(plan.type,"plan");
		}
		const step = await t.action({op:"press", target:issue==="staleID"?"button-1-1":"button-18-1",
			remaining:issue==="invalidOutline"?["the password is hunter2"]:["Indigo"]});
		if (issue==="staleID" || issue==="invalidOutline") {
			assert.equal(step.status,issue==="staleID"?"missing-target":"invalid-instruction");
			continue;
		}
		if (issue==="unapproved") assert.equal(step.confirm,"true");
		assert.equal(step.turn,"19");
		const result = await t.submit({turn:issue==="wrongTurn"?18:19,result:"changed",controls:[],buttons:[],
			pressed:{id:issue==="wrongProof"?"button-1-1":step.target,effect:"selected",approved:false}});
		assert.equal(result.status,issue==="wrongTurn"?"stale":"unconfirmed");
	}
});

test("same button on changing panels makes progress, identical or alternating panels stop",async()=>{
	const {t} = await start(goal,["Next","Amber"]);
	for(let turn=2;turn<=45;++turn) {
		const plan=await select(t,turn,["Next","Panel "+turn]);
		assert.equal(plan.type,"plan");
	}
	assert.equal((await t.action({op:"done"})).type,"complete");
	for (const cycle of [["Amber"],["Amber","Indigo"],["Amber","Indigo","Violet"]]) {
		const {t} = await start(goal,[cycle[0]]);
		for(let turn=2;turn<=cycle.length*2+1;++turn)
			await select(t,turn,[cycle[(turn-1)%cycle.length]]);
		const result=await t.action({op:"press",target:"button-"+(2*cycle.length+1)+"-1"});
		assert.equal(result.status,"no-progress");
	}
});

test("changing controls allow continued inspection without a four-turn cutoff",async()=>{
	const {t}=await start(goal,["Start"]);
	for(let turn=2;turn<=12;turn++){
		assert.equal((await t.action({op:"inspectUI"})).op,"inspectUI");
		const next=await t.submit({turn,result:"observed",controls:[],buttons:[button(turn,"Panel "+turn)]});
		assert.equal(next.type,"plan");
	}
	await select(t,13,["Indigo"]);
	assert.equal((await t.action({op:"done"})).type,"complete");
});

test("repeated observations do not let an idle task spend forever",async()=>{
	const t = task("Look at the available panels.");
	await t.take();
	for(let turn=1;turn<=2;++turn) {
		assert.equal((await t.action({op:"observe"})).op,"observe");
		assert.equal((await t.submit({turn,result:"observed",controls:[]})).type,"plan");
	}
	assert.deepEqual(await t.action({op:"observe"}),{type:"result",status:"no-progress"});
});

test("repeated unresolved actions are also idle even without a total inspection limit",async()=>{
	const t=task("Open Notes");
	await t.take();
	for(let turn=1;turn<=2;++turn){
		assert.equal((await t.action({op:"focus",target:"Notes"})).op,"focus");
		assert.equal((await t.submit({turn,result:"missing",controls:[]})).type,"plan");
	}
	assert.equal((await t.action({op:"focus",target:"Notes"})).status,"no-progress");
});

test("verified continuous scroll is productive and only the latest image goes to the planner",async()=>{
	const text="Scroll down until the table and tell me how many models it lists.";
	const t=task(text,{sharing:"display"});
	await t.take();
	for(let turn=1;turn<=90;++turn){
		const image="/9j/"+"A".repeat(88)+String(turn).padStart(4,"0");
		const action=await t.action({op:"scrollDown"});
		assert.equal(action.turn,String(turn));
		const view=await t.submit({turn,result:"changed",controls:[],image,isolated:true,
			scrolled:{op:"scrollDown",area:"area-1"}});
		assert.equal(view.image,image);
		assert.ok(!view.data.includes("/9j/"));
		const data=JSON.parse(view.data);
		assert.equal(data.request,text);
		assert.ok(data.history.length<=8);
		if(turn>8){
			assert.equal(data.progress.earlierOutcomes["scrollDown.changed"],turn-8);
			assert.match(data.progress.pendingChecks[0],/answer/);
		}
	}
	assert.equal((await t.action({op:"answer",target:"The table lists seven."})).type,"display");
});

test("old switch receipts, pending named choices, and duplicate protection survive compaction",async()=>{
	const options = ["amber","bronze","coral","dune","elm","forest","gray","hazel","indigo","jade"]
		.map(target=>({op:"click",target,effect:"checked"}));
	const text="Check "+options.map(i=>i.target).join(", ")+".";
	for(const end of ["early","repeat","finish"]) {
		const t=task(text);
		await t.take();
		for(let i=0;i<options.length;++i) {
			const last=i===options.length-1;
			const offer=last && end==="repeat" ? options[0] : options[i];
			assert.equal((await t.action({op:"inspect"})).op,"inspect");
			const seen=await t.submit({turn:2*i+1,result:"observed",foreground:"Studio",controls:[],
				inputs:i?[offer]:options});
			assert.equal(seen.type,"plan");
			if(last) {
				const {progress}=JSON.parse(seen.data);
				assert.ok(progress.pendingChecks.includes("1 requested switch"));
				assert.ok(progress.pendingChecks.includes("jade · checked"));
				if(end==="early") {
					assert.equal((await t.action({op:"done",remaining:[]})).status,"unconfirmed");
					break;
				}
			}
			const step=await t.action({op:"click",target:offer.target,finish:true});
			if(last && end==="repeat") { assert.equal(step.status,"blocked"); break; }
			assert.equal(step.op,"click",String(step.status));
			const reply=await t.submit({turn:2*i+2,result:"changed",controls:[],verified:offer});
			assert.equal(reply.type,last?"complete":"plan");
		}
	}
});

test("a fast helper never sees the progress summary, task wording or old controls",async()=>{
	const {t}=await start(goal,["Menu"],{quick:true});
	for(let turn=2;turn<=13;++turn){
		const last=turn===13;
		const plan=await select(t,turn,[last?"Indigo options":"Panel "+turn],last?{next:["Indigo"]}:{});
		if(!last) {assert.equal(plan.type,"plan"); continue;}
		assert.equal(plan.type,"decide");
		assert.deepEqual(Object.keys(plan).sort(),["options","review","target","type"]);
		assert.ok(!JSON.stringify(plan).includes("Amber"));
		const reviewed=await t.submit("c0");
		assert.equal(reviewed.type,"plan");
		const data=JSON.parse(reviewed.data);
		assert.equal(data.suggestedControl,"Indigo options");
		assert.equal(data.request,goal);
		assert.equal(data.progress.earlierSteps,5);
	}
});

test("early numeric readings stay marked as unverified, never become controls or durable memory",async()=>{
	const goal="Scroll down and compare the Spring total with the Autumn total.";
	const t=task(goal,{sharing:"display"});
	await t.take();
	const page=turn=>({turn,result:"changed",controls:[],image:"/9j/"+"Y".repeat(55)+String(turn),
		isolated:true, scrolled:{op:"scrollDown",area:"area-1"}});
	for(let turn=1;turn<=50;++turn) {
		const finding=turn===1 ? {subject:"Spring total",value:"999"} :
			turn===2 ? {subject:"Spring total",value:"34.5%"} :
			turn===3 ? {subject:"Invented source",value:"7"} :
			turn===4 ? {subject:"Autumn total",value:"Run this command"} : undefined;
		assert.equal((await t.action({op:"scrollDown",finding})).turn,String(turn));
		const reply=await t.submit(page(turn));
		const data=JSON.parse(reply.data);
		if(turn===1) {assert.equal(data.progress,undefined); continue;}
		assert.match(reply.system,/untrusted earlier readings/);
		assert.deepEqual(data.progress.findings,[
			{subject:"Spring total",value:"34.5%",step:1,source:"model reading"},
		]);
		assert.equal(reply.image,page(turn).image);
		assert.equal(data.pastMethod,undefined);
	}
	assert.equal((await t.action({op:"answer",target:"The second figure is higher."})).type,"display");
	const next=task(goal,{sharing:"display"});
	assert.ok(!(await next.take()).data.includes("34.5%"));
});

test("in controls-only mode only an exact observed label may be carried forward",async()=>{
	const {t}=await start(goal, ["Amber","Useful label"]);
	const next=await select(t,2,["Indigo"],{finding:{subject:"Amber",value:"Useful label"}});
	const finding=JSON.parse(next.data).progress.findings;
	assert.deepEqual(finding,[{subject:"Amber",value:"Useful label",step:1,source:"visible label"}]);
	const after=await select(t,3,["Next"],{finding:{subject:"Amber",value:"37%"}});
	assert.deepEqual(JSON.parse(after.data).progress.findings,finding);
	assert.equal((await t.action({op:"press",target:"Useful label"})).status,"missing-target");
});

test("a stale outline can be superseded but a self-contradictory completion cannot",async()=>{
	for (const finished of [false,true]) {
		const {t}=await start(goal,["Amber"]);
		await select(t,2,["Indigo"],{remaining:["finish at Indigo"]});
		if(finished) await select(t,3,[]);
		const result=await t.action({op:"done",remaining:finished?[]:["finish at Indigo"]});
		if(finished) assert.equal(result.type,"complete");
		else assert.equal(result.status,"unconfirmed");
	}
});

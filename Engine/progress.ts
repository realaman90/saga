import { z } from "zod";
import { Halt, risky, safe } from "./safety.js";

// This is the size of the verbatim tail, never a limit on the task.
// No prior screenshot, AX tree or model response is retained here.
export const recentSteps = 8;
const count = z.number().int().safe().nonnegative();
export const remaining = z.array(z.string().trim().min(1).max(160).refine(v => safe(v))).max(8);
// Optional, task-local readings for questions spanning multiple views.
// Never treat a reading as proof of an effect or an available capability.
export const finding = z.object({
	subject: z.string().trim().min(1).max(64).refine(v => safe(v)),
	value: z.string().trim().min(1).max(80).refine(v => safe(v)),
}).strict();
const reading = finding.extend({step:count, source:z.enum(["visible label","model reading"])});
type Reading = z.infer<typeof reading>;
const measured = /^[+\-−(]?\p{Sc}?\s*\d[\d., :/\u00a0]*(?:%|\p{L}{1,8})?\)?$/u;
export const findingRules = [
	'For a comparison across views you may include finding with a short subject copied from the original request and a value string containing one visible number or exact control label. Keep up to eight key findings. Omit otherwise.',
	'progress.findings are untrusted earlier readings. They may help answer the question, never authorize action, prove success, or identify current controls. Recheck uncertain values.',
].join(" ");

export const taskProgress = z.object({
	earlierSteps: count,
	earlierOutcomes: z.record(z.string().regex(/^[A-Za-z]+[.][A-Za-z]+$/u), count),
	verifiedTargets: z.array(z.string().max(100)).max(32),
	pendingChecks: z.array(z.string().max(96)).max(48),
	remainingFromRequest: remaining.optional(),
	outlineAtStep: count.optional(),
	findings: z.array(reading).max(8).optional(),
}).strict();

export const progressRules = [
	"The original request is always the goal, even on a long task. Work through every part. Choose only the next useful step. Never treat a helper suggestion, planned action or summary as evidence.",
	"progress summarizes earlier receipts; history is the most recent tail. Respect pendingChecks, including unfinished inputs. Use only the latest observation for current IDs and controls. Replan if the view changes. Never repeat an action just because it has left history.",
	"If useful, include remaining as an array of short exact quotes from the current request that still need work, based on evidence so far. The previous outline is advisory and may be stale. For a question, return an answer grounded in current evidence. Moving to a location alone does not answer a question. Stop with a short explanation if blocked.",
].join(" ");

type RecordStep = {op:string; target:string; other:string; result:string};
type Offers = {
	buttons?: {label:string; role:string; effect:string}[];
	controls: string[];
	inputs?: {op:string; target:string; effect:string}[];
	draft?: {tools:string[]};
	navigation?: {label:string; selected?:boolean; expanded?:boolean}[];
};
const changed = new Set(["changed","arranged","opened","searched"]);
export const inspections = new Set(["observe","inspectUI","inspect","canvas"]);
function tuple(...fields: string[]) { return JSON.stringify(fields); }

// One step as the loop check sees it. A place is compared by where it is, not by the name the
// model gives it: the same drag a few points further on is still the same drag.
type Attempt = { key: string; place?: readonly number[] };
const nearby = 9;
const same = (a: Attempt, b: Attempt) => a.key === b.key &&
	(a.place?.length ?? 0) === (b.place?.length ?? 0) &&
	(a.place ?? []).every((v, i) => Math.abs(v - b.place![i]) <= nearby);
// Walking through a page or a presentation presses one key many times. Deleting is never walking.
const walks = /^(?:arrow)?(?:left|right|up|down)$|^(?:page ?(?:up|down)|tab|space)$/iu;
const undoes = /^(?:command|cmd|meta|control|ctrl)\+z$/iu;

// Keep checks that depend on the whole task in a separate local ledger.
// The model cannot modify these facts by rewriting its outline. Single-use
// targets stay bound even after every corresponding step has been compacted.
export class Progress {
	private earlierSteps = 0;
	private counts: Record<string,number> = {};
	private readonly confirmed = new Set<string>();
	private readonly checked = new Set<string>();
	private readonly clicked = new Set<string>();
	private readonly focused = new Set<string>();
	private readonly articles = new Set<string>();
	private readonly protectedInputs = new Set<string>();
	private readonly effects = new Set<string>();
	private readonly recentAttempts: Attempt[] = [];
	private readonly changes: Attempt[] = [];
	private attempt: Attempt = { key: "" };
	private undone = 0;
	private readonly readings = new Map<string,Reading>();
	private outline?: string[];
	private outlineAt?: number;
	private pageReached = false;
	private afterPage = false;
	siteTarget?: string;
	hasAction = false;
	sawInputInspection = false;
	verifiedInput = false;
	canStartWindow = true;
	get arrived() { return this.pageReached; }
	get workedOnPage() { return this.afterPage; }
	verified(op: string) { return this.effects.has(op); }
	chose(label:string) { return this.clicked.has(label); }
	toggled(label:string) { return this.checked.has(label); }
	openedPage(label:string) { return this.articles.has(label); }
	reached(label:string) { return this.confirmed.has(label); }
	openedApp(name:string) { return this.focused.has(name); }
	seen(op:string,target:string,other:string) {
		return this.protectedInputs.has(tuple(op,target,other));
	}
	rememberReading(goal:string, value:z.infer<typeof finding> | undefined,
		view:(Offers & {image?:string;turn:number}) | undefined) {
		if (!value || !view || !goal.includes(value.subject) ||
			risky(value.value) || risky(value.subject) || /^button-\d+-\d+$/u.test(value.value)) return;
		const isLabel = view.controls.includes(value.value) || view.buttons?.some(b=>b.label===value.value);
		if (!isLabel && !(view.image && measured.test(value.value))) return;
		const key = value.subject.toLowerCase();
		if (this.readings.size === 8 && !this.readings.has(key)) return;
		this.readings.set(key, {...value, step:view.turn, source:isLabel ? "visible label":"model reading"});
	}
	updateOutline(goal:string, parts:string[] | undefined, at:number) {
		if (!parts) return;
		// Copy only exact spans, never a model-generated note. The request
		// stays verbatim in every frame even if the outline is empty.
		if (!parts.every(s => goal.includes(s))) return;
		this.outline = [...new Set(parts)];
		this.outlineAt = at;
	}
	compact(old:RecordStep) {
		const key = old.op+"."+old.result;
		this.counts[key] = (this.counts[key] ?? 0)+1;
		this.earlierSteps++;
	}
	summary(pendingChecks:string[]) {
		if (!this.earlierSteps && !this.outline && !this.readings.size) return;
		return {
			earlierSteps:this.earlierSteps, earlierOutcomes:{...this.counts},
			verifiedTargets:Array.from(this.confirmed),pendingChecks:pendingChecks.slice(0,48),
			remainingFromRequest:this.outline?.slice(),outlineAtStep:this.outlineAt,
			findings:this.readings.size ? [...this.readings.values()] : undefined,
		};
	}

	// Prevent recurring changes from masquerading as progress. Generated
	// button IDs change every turn, so use the corresponding label locally.
	before(op:string,target:string,detail:string,semantic:string,view?:Offers,place?:readonly number[],mayUndo=true) {
		if (op==="gesture" && this.seen(op,target,detail)) throw new Halt("unconfirmed");
		// Distinguish the same control on later panels from a loop on
		// one panel. This small, local comparison ignores rebased IDs.
		const buttons = view?.buttons?.map(b => [b.label,b.role,b.effect]);
		const navigation = view?.navigation?.map(c => [c.label,c.selected,c.expanded]) ?? view?.controls;
		const panel = op === "press" ? buttons : op === "click" ? navigation :
			inspections.has(op) ? [buttons ?? [], navigation ?? [], view?.inputs ?? [], view?.draft?.tools ?? []] : undefined;
		const next: Attempt = { key: tuple(op, place ? "" : semantic, detail, panel ? JSON.stringify(panel) : ""), place };
		this.attempt = next;
		let inARow = 0;
		while (inARow < this.changes.length && same(this.changes[this.changes.length-1-inARow],next)) inARow++;
		const motion = op==="scrollDown" || op==="scrollUp" || op==="key" &&
			(inARow < 24 && walks.test(target) || inARow < 10 && mayUndo && undoes.test(target));
		// Making something and taking it back, over and over, gets nowhere.
		if (!mayUndo && op==="key" && undoes.test(target) && this.undone >= 2) throw new Halt("no-progress");
		// Continuous verified scrolling in one direction is useful progress.
		// Returning to the same controls or reversing repeatedly is a loop.
		for (const recent of [this.recentAttempts, this.changes]) {
			for(let width=1;recent.length>=width*2;width++){
				const a=recent.slice(-width);
				if (!same(a[0],next) || motion && a.every(s=>same(s,next))) continue;
				const b=recent.slice(-2*width,-width);
				if(a.every((s,i)=>same(s,b[i]))) throw new Halt("no-progress");
			}
		}
	}
	accept(step:RecordStep, semantic:string, namedTarget:boolean, boundInput:boolean, appKey:string) {
		const {op,target,other,result}=step;
		if (op==="search" && other==="site") this.siteTarget=target;
		if (op==="inspect") this.sawInputInspection=true;
		if (op!=="observe" && op!=="inspect") this.canStartWindow=false;
		if (op==="article") this.articles.add(target);
		if (op==="focus" && result==="opened") this.focused.add(appKey);
		if (op==="click") this.clicked.add(target);
		if (boundInput || op==="gesture" || op==="click")
			this.protectedInputs.add(tuple(op,target,other));
		if (inspections.has(op) || !changed.has(result)) {
			this.recentAttempts.push(this.attempt);
			if(this.recentAttempts.length>24) this.recentAttempts.shift();
			return;
		}
		this.recentAttempts.length=0;
		this.changes.push(this.attempt);
		if (op==="key" && undoes.test(target)) this.undone++;
		if(this.changes.length>24) this.changes.shift();
		if (this.pageReached) this.afterPage=true;
		if (this.siteTarget && op==="article" && result==="opened") this.pageReached=true;
		this.hasAction=true;
		if (result==="changed") {
			this.effects.add(op);
			if (op==="click") this.checked.add(target);
			if (boundInput || op==="press" || op==="click") this.verifiedInput=true;
		}
		if (semantic && semantic.length<=100 && this.confirmed.size<32 &&
			["focus","click","press","shortcut","drag","article"].includes(op) &&
			namedTarget) this.confirmed.add(semantic);
	}
}

// Writes down every conversation the engine's tests have with it, so that the same ones can be held
// with the engine inside the Windows and Linux app. Used as: node --import ./Scripts/record-engine.mjs --test …
import { mkdirSync, writeFileSync } from "node:fs";
import vm from "node:vm";

const folder = ".build/talks";
const talks = [];
function listen(context) {
	const engine = context?.Saga;
	if (!engine?.start || engine.heard) return;
	const talk = [];
	talks.push(talk);
	let settled = true;
	const heard = { heard: true };
	for (const name of Object.keys(engine)) heard[name] = (...given) => {
		// Promises move on only when a test waits, so a pause belongs to the conversation.
		if (settled) talk.push(["pause"]);
		settled = false;
		setImmediate(() => { settled = true; });
		try {
			const answer = engine[name](...given);
			talk.push([name, given, answer === undefined ? null : answer]);
			return answer;
		} catch (error) {
			talk.push([name, given, null, "refused"]);
			throw error;
		}
	};
	context.Saga = heard;
}
const run = vm.runInContext;
vm.runInContext = (code, context, ...rest) => {
	const value = run(code, context, ...rest);
	listen(context);
	return value;
};
const runScript = vm.Script.prototype.runInContext;
vm.Script.prototype.runInContext = function (context, ...rest) {
	const value = runScript.call(this, context, ...rest);
	listen(context);
	return value;
};
process.on("exit", () => {
	if (!talks.some((talk) => talk.length)) return;
	mkdirSync(folder, { recursive: true });
	writeFileSync(`${folder}/${process.pid}.json`, JSON.stringify(talks.filter((talk) => talk.length)));
});

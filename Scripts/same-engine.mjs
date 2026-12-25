// Does the engine still say and do exactly what it did before? Runs every engine test against two
// engines at once, the one from an earlier commit and the one here, and compares each word.
//   node Scripts/same-engine.mjs [commit]        without a commit: origin/main
import { execFileSync, spawnSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

const root = resolve(import.meta.dirname, "..");
const commit = process.argv[2] ?? "origin/main";
const work = mkdtempSync(join(tmpdir(), "saga-same-"));
try {
	const engine = (folder) => {
		symlinkSync(join(root, "node_modules"), join(folder, "node_modules"));
		execFileSync(process.execPath, ["Scripts/engine.mjs"], { cwd: folder, stdio: "inherit" });
		return readFileSync(join(folder, ".build/policy.js"), "utf8");
	};
	const old = join(work, "old"), now = join(work, "now");
	mkdirSync(old); mkdirSync(now);
	execFileSync("tar", ["-x", "-C", old], {
		input: execFileSync("git", ["archive", commit], { cwd: root, maxBuffer: 1 << 28 }),
	});
	for (const part of ["Engine", "Scripts", "Tests", "Resources", "Sources", "Docs", "package.json", "tsconfig.json"])
		cpSync(join(root, part), join(now, part), { recursive: true });
	const before = engine(old), after = engine(now);

	// Both get the same input. A difference in any answer, or in whether it refuses, is written down
	// outside of the test, because a test that expects a refusal would take it for one.
	writeFileSync(join(now, ".build/policy.js"), `
var before = (function(){ ${before}; return Saga; })();
var after = (function(){ ${after}; return Saga; })();
var Saga = {};
Object.keys(before).forEach(function(name) {
	Saga[name] = function() {
		var given = arguments;
		var both = [before, after].map(function(engine) {
			try { return { value: engine[name].apply(null, given) }; } catch (error) { return { error: error }; }
		});
		var words = both.map(function(one) { return one.error ? "refused: " + one.error : JSON.stringify(one.value) || ""; });
		sagaCompared(words[0] === words[1] ? "" : "in " + name + "\\nbefore: " + words[0].slice(0, 600) + "\\nnow:    " + words[1].slice(0, 600));
		if (both[1].error) throw both[1].error;
		return both[1].value;
	};
});
`);
	const notes = join(work, "notes");
	mkdirSync(notes);
	writeFileSync(join(work, "listen.mjs"), `
import vm from "node:vm";
import { writeFileSync } from "node:fs";
const make = vm.createContext, seen = { answers: 0, different: [] };
vm.createContext = (box = {}, ...more) => {
	const value = (what) => { seen.answers++; if (what) seen.different.push(what); };
	return make(Object.defineProperty(box, "sagaCompared", { value }), ...more);
};
process.on("exit", () => { if (seen.answers) writeFileSync(${JSON.stringify(notes)} + "/" + process.pid + ".json", JSON.stringify(seen)); });
`);
	const had = new Set(readdirSync(join(old, "Tests")));
	const tests = readdirSync(join(now, "Tests")).filter((name) => name.endsWith(".test.mjs") && had.has(name)
		&& readFileSync(join(now, "Tests", name), "utf8").includes("vm.createContext("));
	const run = spawnSync(process.execPath, ["--import", pathToFileURL(join(work, "listen.mjs")).href, "--test", ...tests.map((name) => "Tests/" + name)],
		{ cwd: now, encoding: "utf8", maxBuffer: 1 << 28 });
	const seen = readdirSync(notes).map((name) => JSON.parse(readFileSync(join(notes, name), "utf8")));
	const answers = seen.reduce((all, one) => all + one.answers, 0), different = seen.flatMap((one) => one.different);
	console.log(`${answers - different.length} of ${answers} answers in ${seen.length} of ${tests.length} test files were the same from both engines (${commit} and now).`);
	if (different.length || run.status !== 0 || !answers || seen.length !== tests.length) {
		console.log([...new Set(different)].slice(0, 3).join("\n\n") || (run.stdout + run.stderr).slice(-3000));
		process.exitCode = 1;
	}
} finally {
	rmSync(work, { recursive: true, force: true });
}

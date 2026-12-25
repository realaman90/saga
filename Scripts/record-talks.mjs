// Holds the engine's tests and writes down each conversation, for the Windows and Linux app's own test.
import { spawnSync } from "node:child_process";
import { readdirSync, rmSync } from "node:fs";

rmSync(".build/talks", { recursive: true, force: true });
const tests = readdirSync("Tests").filter((name) => name.endsWith(".test.mjs")).map((name) => "Tests/" + name);
const run = spawnSync(process.execPath, ["--import", "./Scripts/record-engine.mjs", "--test", ...tests], { stdio: ["ignore", "ignore", "inherit"] });
if (run.status !== 0) console.error("A test failed. Run node --test Tests/*.test.mjs to see which.");
process.exit(run.status ?? 1);

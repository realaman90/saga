import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { spawnSync } from "node:child_process";

test("the app's face matches the website's drawing",{skip:!existsSync("Site/notch/draw.py")},()=>{
	const run=spawnSync("python3",["Site/notch/draw.py","app","check"],{encoding:"utf8"});
	assert.equal(run.status,0,run.stderr);
});

import { build } from "esbuild";
import { mkdir } from "node:fs/promises";
await mkdir(".build", { recursive: true });
await build({
	entryPoints: ["Engine/index.ts"],
	bundle: true,
	format: "iife",
	globalName: "Saga",
	platform: "browser",
	target: "safari17",
	outfile: ".build/policy.js",
	minifySyntax: true,
	legalComments: "inline",
	define: { "process.env.NODE_ENV": '"production"' },
});

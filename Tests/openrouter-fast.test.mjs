import assert from "node:assert/strict";
import test from "node:test";
import { eligible, fastEntry } from "../Scripts/openrouter-fast.mjs";

const id = "example/gpt";
const model = {
	id, architecture: { input_modalities: ["text"], output_modalities: ["text"] },
	endpoints: ["/api/v1/chat/completions"],
	reasoning: { supported_efforts: ["high", "none", "low", "other"], mandatory: true },
};
const regular = { model_id: id, service_tier: null, status: 0, pricing: { prompt: "1", completion: "4" } };
const fast = { ...regular, service_tier: "priority", pricing: { prompt: "2", completion: "8" } };

test("Fast requires an exact operational priority endpoint on a chat model", () => {
	for (const bad of [id + ":free", "~" + id, "example/../gpt", "openrouter/auto", "example/gpt:tee"]) {
		assert.ok(!eligible({ ...model, id: bad }));
	}
	assert.ok(!eligible({ ...model, endpoints: ["/api/v1/decisions"] }));
	assert.equal(fastEntry(model, { id: "another/model", endpoints: [fast] }), null);
	for (const bad of [regular, { ...fast, status: 1 }, { ...fast, model_id: "another/model" }]) {
		assert.equal(fastEntry(model, { id, endpoints: [bad] }), null);
	}
});

test("Only display an exact multiple when all live routes agree on both prices", () => {
	const profile = (endpoints) => fastEntry(model, { id, endpoints });
	assert.equal(profile([regular, fast]), '    "example/gpt": ([.low, .high], .double),');
	assert.match(profile([fast]), /\.routed/);
	assert.match(profile([regular, fast, { ...regular, pricing: { prompt: 1, completion: 6 } }]), /\.routed/);
	assert.match(profile([regular, { ...fast, pricing: { prompt: 2.5, completion: 10 } }]), /\.twoAndHalf/);
});

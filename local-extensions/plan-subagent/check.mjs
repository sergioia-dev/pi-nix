// Self-check for index.ts (not loaded by pi): run `node check.mjs` in this directory.
// Drives the plan-mode hook with fakes; exits non-zero on failure.
import assert from "node:assert/strict";
import { default as setup } from "./index.ts";

function makeHarness({ plan, entries, replies = [], fail = false }) {
	const listeners = new Map();
	const notes = [];
	const spawns = [];
	const pi = {
		events: {
			on(channel, handler) {
				if (!listeners.has(channel)) listeners.set(channel, new Set());
				listeners.get(channel).add(handler);
				return () => listeners.get(channel).delete(handler);
			},
			emit(_channel, data) {
				if (fail) return;
				const respond = (reply) => {
					queueMicrotask(() => {
						for (const handler of listeners.get(`subagents:rpc:v1:reply:${data.requestId}`) ?? []) handler(reply);
					});
				};
				if (data.method === "ping") return respond({ version: 1, requestId: data.requestId, success: true, data: {} });
				if (data.method === "spawn") {
					spawns.push(data.params);
					respond({ version: 1, requestId: data.requestId, ...(replies.shift() ?? { success: true, data: {} }) });
				}
			},
		},
		on() {},
	};
	setup(pi);
	const branch = entries ?? (plan ? [{ type: "custom", customType: "plan-mode-state", data: { latestPlan: plan } }] : []);
	const ctx = {
		model: { provider: "deepseek", id: "deepseek-flash" },
		cwd: "/repo",
		sessionManager: { getBranch: () => branch },
		ui: { notify: (message, level) => notes.push({ message, level }) },
	};
	return { notes, spawns, launch: (preset) => globalThis.__piPlanSubagentLaunch(ctx, preset) };
}

const results = [];
async function check(name, fn) {
	try {
		await fn();
		results.push(`ok   ${name}`);
	} catch (error) {
		results.push(`FAIL ${name}: ${error.message}`);
		process.exitCode = 1;
	}
}

await check("no plan warns and does not spawn", async () => {
	const h = makeHarness({ plan: undefined });
	await h.launch({});
	assert.equal(h.spawns.length, 0);
	assert.match(h.notes.at(-1).message, /No plan on this branch/);
});

await check("pi-subagents missing aborts before spawn", async () => {
	const h = makeHarness({ plan: "PLAN", fail: true });
	await h.launch({});
	assert.equal(h.spawns.length, 0);
	assert.match(h.notes.at(-1).message, /pi-subagents is not running/);
});

await check("fresh launch uses the selected model and thinking", async () => {
	const h = makeHarness({
		plan: "PLAN",
		replies: [{ success: true, data: { runId: "r9" } }],
	});
	await h.launch({ model: { provider: "anthropic", modelId: "claude-sonnet-4" }, thinkingLevel: "low" });
	assert.equal(h.spawns.length, 1);
	assert.equal(h.spawns[0].context, "fresh");
	assert.equal(h.spawns[0].agent, "worker");
	assert.equal(h.spawns[0].model, "anthropic/claude-sonnet-4:low");
	assert.match(h.spawns[0].task, /^Implement exactly this plan\./);
	assert.match(h.spawns[0].task, /Do not expand scope/);
	assert.match(h.spawns[0].task, /PLAN$/);
	assert.match(h.notes[0].message, /\(run r9\)/);
});

// Regression: a fork inherited plan-mode state and came up read-only. A fresh child
// inherits no cwd either, so the spawn params carry cwd rather than a session name.
await check("spawn params carry cwd and no sessionName", async () => {
	const h = makeHarness({ plan: "PLAN" });
	await h.launch({});
	assert.equal(h.spawns.length, 1);
	assert.equal(Object.hasOwn(h.spawns[0], "sessionName"), false);
	assert.equal(h.spawns[0].cwd, "/repo");
});

await check("no thinking level keeps a bare model string", async () => {
	const h = makeHarness({ plan: "PLAN" });
	await h.launch({ model: { provider: "deepseek", modelId: "deepseek-flash" } });
	assert.equal(h.spawns[0].model, "deepseek/deepseek-flash");
});

await check("missing preset model falls back to the session model", async () => {
	const h = makeHarness({ plan: "PLAN" });
	await h.launch({ thinkingLevel: "high" });
	assert.equal(h.spawns[0].model, "deepseek/deepseek-flash:high");
});

await check("failure reply surfaces the error", async () => {
	const h = makeHarness({ plan: "PLAN", replies: [{ success: false, error: { message: "unknown model" } }] });
	await h.launch({ model: { provider: "deepseek", modelId: "nope" } });
	assert.equal(h.spawns.length, 1);
	assert.match(h.notes.at(-1).message, /unknown model/);
});

// shortcut: the 15s spawn-timeout branch is not exercised, it would need fake timers.

await check("savedPlan fallback still counts as a plan", async () => {
	const h = makeHarness({
		entries: [{ type: "custom", customType: "plan-mode-state", data: { savedPlan: { plan: "SAVED", source: "file" } } }],
	});
	await h.launch({});
	assert.match(h.spawns[0].task, /SAVED/);
});

await check("last state entry wins", async () => {
	const h = makeHarness({
		entries: [
			{ type: "custom", customType: "plan-mode-state", data: { latestPlan: "OLD" } },
			{ type: "custom", customType: "plan-mode-state", data: {} },
		],
	});
	await h.launch({});
	assert.equal(h.spawns.length, 0);
	assert.match(h.notes.at(-1).message, /No plan on this branch/);
});

console.log(results.join("\n"));

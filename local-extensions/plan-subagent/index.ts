/**
 * Backs plan-mode's "Use subagent" toggle (see nix/patches/plan-mode-subagent-toggle.mjs):
 * with the toggle on, the approved plan runs in a background pi-subagents session
 * instead of this session being replaced by ctx.newSession().
 *
 * plan-mode's menu code cannot reach pi.events, so it calls the globalThis hook
 * registered at the bottom of this file.
 */
import * as crypto from "node:crypto";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const STATE_ENTRY_TYPE = "plan-mode-state";
const RPC_REQUEST = "subagents:rpc:v1:request";
const RPC_REPLY_PREFIX = "subagents:rpc:v1:reply:";
const PING_TIMEOUT_MS = 1500;
const SPAWN_TIMEOUT_MS = 15_000;
const TASK_HEADER =
	"Implement exactly this plan. Do not expand scope. Stop and ask via contact_supervisor before any irreversible action (migrations, deletions, pushes, deploys).";

type RpcReply = { success?: boolean; data?: any; error?: { message?: string } };
type Preset = { model?: { provider: string; modelId: string }; thinkingLevel?: string };

function isRecord(value: unknown): value is Record<string, any> {
	return typeof value === "object" && value !== null;
}

/** Latest plan from the last plan-mode state entry on the branch. */
function branchPlan(entries: unknown[]): string | undefined {
	for (let i = entries.length - 1; i >= 0; i--) {
		const entry = entries[i];
		if (!isRecord(entry) || entry.type !== "custom" || entry.customType !== STATE_ENTRY_TYPE) continue;
		const data = isRecord(entry.data) ? entry.data : {};
		if (typeof data.latestPlan === "string" && data.latestPlan.trim()) return data.latestPlan;
		const saved = isRecord(data.savedPlan) ? data.savedPlan : undefined;
		if (typeof saved?.plan === "string" && saved.plan.trim()) return saved.plan;
		return undefined;
	}
	return undefined;
}

export default function (pi: ExtensionAPI) {
	/** One request/reply round trip over the pi-subagents RPC bridge. */
	function rpc(method: string, params: Record<string, unknown>, timeoutMs: number) {
		const requestId = `plan-subagent-${crypto.randomUUID()}`;
		return new Promise<{ requestId: string; reply?: RpcReply }>((resolve) => {
			const off = pi.events.on(`${RPC_REPLY_PREFIX}${requestId}`, (data: unknown) => {
				clearTimeout(timer);
				off();
				resolve({ requestId, reply: isRecord(data) ? (data as RpcReply) : undefined });
			});
			const timer = setTimeout(() => {
				off();
				resolve({ requestId });
			}, timeoutMs);
			pi.events.emit(RPC_REQUEST, { version: 1, requestId, method, params });
		});
	}

	async function launch(ctx: any, preset?: Preset): Promise<void> {
		// Ping proves pi-subagents is loaded; its ready event only fires on session_start.
		const { reply: pong } = await rpc("ping", {}, PING_TIMEOUT_MS);
		if (!pong?.success) {
			ctx.ui.notify("pi-subagents is not running — enable it in packages, then restart pi.", "error");
			return;
		}

		const plan = branchPlan(ctx.sessionManager.getBranch());
		if (!plan) {
			ctx.ui.notify("No plan on this branch — finish a plan with plan_mode_complete first.", "warning");
			return;
		}

		// The thinking level only travels as a "provider/id:level" suffix.
		const model = preset?.model
			? `${preset.model.provider}/${preset.model.modelId}`
			: ctx.model
				? `${ctx.model.provider}/${ctx.model.id}`
				: "";
		if (!model) {
			ctx.ui.notify("No model available to launch a subagent.", "error");
			return;
		}
		const thinking = preset?.thinkingLevel;
		const task = [TASK_HEADER, plan].join("\n\n");

		// "fresh": the child must not inherit this session's plan-mode state. A fork
		// copies `enabled: true` into the child and it comes up read-only. A fresh
		// child has no inherited cwd either, so pass cwd explicitly.
		const { requestId, reply } = await rpc(
			"spawn",
			{
				agent: "worker",
				task,
				context: "fresh",
				cwd: ctx.cwd,
				model: thinking ? `${model}:${thinking}` : model,
			},
			SPAWN_TIMEOUT_MS,
		);
		if (!reply) {
			ctx.ui.notify(
				`pi-subagents did not answer in 15s — check /subagents-fleet, or ask status for id "rpc-spawn-${requestId}".`,
				"warning",
			);
			return;
		}
		if (!reply.success) {
			ctx.ui.notify(`Subagent launch failed: ${reply.error?.message ?? "unknown error"}`, "error");
			return;
		}

		// The child is running, so this session no longer needs Plan mode: hand the
		// shell back. The hook is installed by the patched plan-mode menu.
		(globalThis as Record<string, any>).__piPlanSubagentExit?.();
		const runId = reply.data?.runId ?? reply.data?.details?.runId;
		ctx.ui.notify(
			`Implementation subagent started${runId ? ` (run ${runId})` : ""} — /subagents-fleet to watch, s to steer, D to stop.`,
			"info",
		);
	}

	// Called by the patched plan-mode menu (see nix/patches/plan-mode-subagent-toggle.mjs).
	(globalThis as Record<string, any>).__piPlanSubagentLaunch = launch;
}

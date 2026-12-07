/**
 * Bridges Telegram `/plan …` into Pi's own `/plan` command (@narumitw/pi-plan-mode).
 *
 * Repo-tracked and wired through `extraExtensions` in flake.nix, so a fresh `nix` install gets it with no
 * manual copy into `$PI_AGENT_DIR/extensions`. It is a store path, so edits need `nix build` + restart
 * rather than `/reload`.
 *
 * Four non-obvious choices:
 * - The bridge's `ctx.enqueuePrompt()` only queues plain user text, so `/plan start` would reach the
 *   model as a string. Extension commands run only through Pi's message path, hence
 *   `pi.sendUserMessage(..., { expandPromptTemplates: true })`.
 * - `@llblab/pi-telegram` is installed under `$PI_CODING_AGENT_DIR/npm/node_modules`, which is not on
 *   this file's Node resolution path, so the module is imported by absolute path. Its command registry
 *   lives on `globalThis`, so the second module instance registers into the same registry.
 * - `/plan-fresh` opens sessions and reads `pi.setModel`, which only a command context provides; the
 *   Telegram buttons therefore route through this command instead of acting on the `tool_result` hook.
 * - The "Background subagent" option calls `globalThis.__piPlanSubagentLaunch`, registered by the
 *   optional `plan-subagent` extension. Without it that option warns and the new-session path still runs.
 */
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const agentDir = process.env.PI_CODING_AGENT_DIR ?? `${process.env.HOME}/.pi/agent`;
const bridgeCommands = `${agentDir}/npm/node_modules/@llblab/pi-telegram/dist/lib/commands.js`;
const bridgeDelivery = `${agentDir}/npm/node_modules/@llblab/pi-telegram/dist/lib/delivery.js`;

/**
 * Bridge-injected Telegram prompts: `[telegram]` in classic mode, `[telegram|thread:<label>]`
 * in BotFather Threaded Mode (`createTelegramTurnPrefix`, dist/lib/turns.js:35-43).
 */
const TELEGRAM_TURN = /^\[telegram(?:\]|\|)/;
const OWNER = "telegram-plan-mirror";
const CHOICE_TIMEOUT_MS = 10 * 60_000;
/** Latest plan mirrored to Telegram; `/plan-fresh` starts a session from it. */
let pendingPlan = "";

/**
 * True once this session has seen a bridge-injected Telegram prompt (`TELEGRAM_TURN`).
 * Session-wide because plan-mode starts turns of its own ("Finalize the current implementation plan now…"),
 * and those carry no prefix, so a last-message check would skip the mirror exactly when it is needed.
 */
function isTelegramSession(ctx: any): boolean {
	const entries = ctx?.sessionManager?.getEntries?.() ?? [];
	return entries.some((entry: any) => {
		const message = entry?.message;
		if (message?.role !== "user") return false;
		const blocks = Array.isArray(message.content) ? message.content : [{ text: message.content }];
		return blocks.some(
			(block: any) => typeof block?.text === "string" && TELEGRAM_TURN.test(block.text.trimStart()),
		);
	});
}
export default async function (pi: ExtensionAPI) {
	const { registerTelegramCommand } = await import(bridgeCommands);
	const { openTelegramChoice, sendTelegramView } = await import(bridgeDelivery);

	/** One Telegram choice round trip: the picked id, or undefined when it was dismissed or timed out. */
	async function ask(
		scope: { kind: "instance" },
		owner: string,
		question: string,
		choices: { id: string; label: string }[],
		cancelLabel = "Cancel",
	) {
		const opened = await openTelegramChoice({
			owner,
			scope,
			question,
			choices,
			cancelLabel,
			timeoutMs: CHOICE_TIMEOUT_MS,
			signal: AbortSignal.timeout(CHOICE_TIMEOUT_MS),
		});
		if (!opened.ok) return undefined;
		const decision = await opened.handle.result;
		return decision.status === "selected" ? String(decision.choiceId) : undefined;
	}
	const unregister = registerTelegramCommand({
		name: "plan",
		emoji: "📋",
		showInMenu: true,
		description: "Forward /plan to Pi (start, show, save, implement, exit…)",
		handler: async (ctx: { args: string; reply: (text: string) => Promise<void> }) => {
			const args = (ctx.args ?? "").trim();
			const command = args ? `/plan ${args}` : "/plan";
			pi.sendUserMessage(command, { expandPromptTemplates: true });
			await ctx.reply(`Forwarded \`${command}\` to Pi.`);
		},
	});

	// plan-mode renders its questionnaire and its finished plan in the TUI only, so a Telegram turn hangs or
	// sees nothing. Mirror both onto Telegram: a blocked tool call is the only way to answer a question tool
	// from here, so the answers ride back in the block reason.
	pi.on("tool_call", async (event, ctx) => {
		if (event.toolName !== "plan_mode_question" || !isTelegramSession(ctx)) return;

		const questions = (event.input as any)?.questions;
		if (!Array.isArray(questions) || questions.length === 0) return;

		const answers: string[] = [];
		for (const question of questions) {
			const options = (question?.options ?? []).slice(0, 4);
			if (options.length < 2) return;

			const opened = await openTelegramChoice({
				owner: `${OWNER}:question:${event.toolCallId}:${answers.length}`,
				scope: { kind: "instance" },
				question: `${question.header ?? ""} ${question.question ?? ""}`.trim(),
				choices: options.map((option: any, index: number) => ({ id: `option-${index}`, label: String(option.label) })),
				cancelLabel: "Cancel",
				timeoutMs: CHOICE_TIMEOUT_MS,
				signal: AbortSignal.timeout(CHOICE_TIMEOUT_MS),
			});
			// Telegram disconnected or the bridge is unbound: leave the call alone so plan-mode asks in the TUI.
			if (!opened.ok) return;
			const decision = await opened.handle.result;
			if (decision.status === "cancelled") {
				return { block: true, reason: "The user cancelled the questionnaire in Telegram." };
			}
			// Expired/aborted without an answer: nobody saw it remotely, so let the TUI ask instead of blocking.
			if (decision.status !== "selected") return;
			const picked = options[Number(String(decision.choiceId).slice("option-".length))];
			answers.push(`${question.header ?? question.id ?? "Answer"}: ${picked?.label ?? decision.choiceId}`);
		}

		return {
			block: true,
			reason: `Answered in Telegram, not the terminal. These are the user's answers:\n${answers.join("\n")}`,
		};
	});

	pi.on("tool_result", async (event, ctx) => {
		if (event.toolName !== "plan_mode_complete" || event.isError || !isTelegramSession(ctx)) return;

		const plan = String(
			(event.input as any)?.plan ?? event.content?.map((block: any) => block?.text ?? "").join("\n") ?? "",
		).trim();
		if (!plan) return;
		pendingPlan = plan;

		const scope = { kind: "instance" as const };
		try {
			const posted = await sendTelegramView({ text: plan, parseMode: "markdown" }, { scope });
			if (!posted.ok) console.error(`[telegram-plan] plan not delivered: ${posted.reason}: ${posted.message}`);

			// Opening resolves the target now; the decision can arrive long after this turn ended, so it is not awaited.
			const opened = await openTelegramChoice({
				owner: `${OWNER}:complete:${event.toolCallId}`,
				scope,
				question: "Plan ready — implement it?",
				choices: [
					{ id: "implement", label: "Implement here", style: "primary" },
					{ id: "fresh", label: "Start fresh and implement" },
					{ id: "keep", label: "Keep for later" },
				],
				cancelLabel: "Dismiss",
				timeoutMs: CHOICE_TIMEOUT_MS,
				signal: AbortSignal.timeout(CHOICE_TIMEOUT_MS),
			});
			if (!opened.ok) return;

			void opened.handle.result.then((decision) => {
				// The question was answered in Telegram, so plan-mode's ready menu (still waiting for a keypress
				// in the TUI) is stale: abort it for every outcome, including Dismiss and Keep.
				(globalThis as any).__piPlanDismissReadyMenu?.();
				if (decision.status !== "selected") return;
				try {
					if (decision.choiceId === "implement") {
						// plan-mode owns the transition out of read-only planning, so ask it instead of sending prose.
						pi.sendUserMessage("/plan implement", { expandPromptTemplates: true });
					} else if (decision.choiceId === "fresh") {
						// Ask the two knobs plan-mode's own menu offers before switching anything.
						void startFresh(scope, `${OWNER}:fresh:${event.toolCallId}`, ctx);
					}
				} catch (error) {
					console.error(`[telegram-plan] could not start implementation: ${String(error)}`);
				}
			});
		} catch (error) {
			console.error(`[telegram-plan] mirroring the plan failed: ${String(error)}`);
		}
	});
	/**
	 * "Start fresh" asks plan-mode's own two knobs first — where it runs and with which model — then lets
	 * `/plan-fresh` act on them, because only a command context can open a session or read `pi.setModel`.
	 */
	async function startFresh(scope: { kind: "instance" }, owner: string, ctx: any) {
		const mode = await ask(scope, `${owner}:mode`, "Start fresh and implement — where?", [
			{ id: "session", label: "New session (swap this terminal)" },
			{ id: "subagent", label: "Background subagent" },
		]);
		if (!mode) return;

		const current = ctx.model ? `${ctx.model.provider}/${ctx.model.id}` : "";
		const models = [current, ...(ctx.modelRegistry?.getAvailable?.() ?? []).map((m: any) => `${m.provider}/${m.id}`)]
			.filter((ref: string, index: number, all: string[]) => ref && all.indexOf(ref) === index)
			.slice(0, 10);
		const model = models.length
			? await ask(
					scope,
					`${owner}:model`,
					"Which model?",
					models.map((ref) => ({ id: ref, label: ref === current ? `${ref} (current)` : ref })),
				)
			: "";
		if (model === undefined) return;

		pi.sendUserMessage(`/plan-fresh ${mode} ${model}`.trim(), { expandPromptTemplates: true });
	}

	pi.registerCommand("plan-fresh", {
		description: "Implement the Telegram-mirrored plan (fresh session, or a background subagent)",
		handler: async (args, ctx) => {
			const plan = pendingPlan.trim();
			if (!plan) {
				ctx.ui.notify("No mirrored plan yet — finalize a plan first.", "warning");
				return;
			}
			// "session deepseek/deepseek-chat"; bare when the command is typed by hand.
			const [mode, ref] = String(args ?? "").trim().split(/\s+/);
			const slash = (ref ?? "").indexOf("/");
			const model =
				(slash > 0 ? ctx.modelRegistry.find(ref.slice(0, slash), ref.slice(slash + 1)) : undefined) ?? ctx.model;

			if (mode === "subagent") {
				const launch = (globalThis as Record<string, any>).__piPlanSubagentLaunch;
				if (typeof launch !== "function") {
					ctx.ui.notify("plan-subagent is not loaded — cannot start a subagent.", "error");
					return;
				}
				await launch(ctx, { model: model ? { provider: model.provider, modelId: model.id } : undefined });
				return;
			}

			await ctx.newSession({
				parentSession: ctx.sessionManager.getSessionFile(),
				// Same handoff plan-mode writes for its own "Start fresh and implement".
				withSession: async (freshCtx) => {
					if (model && !(await pi.setModel(model))) {
						ctx.ui.notify(`Could not switch to ${model.provider}/${model.id} — using the default model.`, "warning");
					}
					await freshCtx.sendUserMessage(
						`A previous agent produced the plan below to accomplish the user's task. Implement the plan in a fresh context. Treat the plan as the source of user intent, re-read files as needed, and carry the work through implementation and verification.\n\n${plan}`,
					);
				},
			});
		},
	});
	pi.on("session_shutdown", () => unregister());
}

#!/usr/bin/env node
// Adds a "Use subagent" row to plan-mode's fresh-implementation menu.
// The toggle makes "Start fresh and implement" run the plan in a background
// subagent session through the globalThis hook registered by the plan-subagent
// extension (local-extensions/plan-subagent/index.ts, loaded via flake extraExtensions) instead
// of replacing the current pi session.
//
// Usage: node plan-mode-subagent-toggle.mjs <pi-plan-mode-package-dir>
// Exits non-zero if the expected anchors are missing, so the build fails loudly
// when plan-mode changes shape.
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const dir = process.argv[2];
if (!dir) throw new Error("usage: plan-mode-subagent-toggle.mjs <pi-plan-mode-package-dir>");

const chunks = readdirSync(join(dir, "dist/chunks")).filter((file) => /^interactive-ui-.*\.ts$/.test(file));
if (chunks.length !== 1) throw new Error(`expected one interactive-ui chunk, found: ${chunks.join(", ")}`);
const file = join(dir, "dist", "chunks", chunks[0]);
let src = readFileSync(file, "utf8");
const original = src;

function sub(needle, replacement, expected = 1) {
	const hits = src.split(needle).length - 1;
	if (hits !== expected) throw new Error(`expected ${expected} match(es) for:\n${needle}\nfound ${hits}`);
	src = src.split(needle).join(replacement);
}

// 1. Flow state.
sub(
	`  let selectedThinkingLevel = implementationDefaults?.thinkingLevel;`,
	`  let selectedThinkingLevel = implementationDefaults?.thinkingLevel;\n  let useSubagent = false;`,
);

// 2. Toggle row first in the settings screen, so it is visible before Start.
sub(
	`      items: [\n        {\n          id: "start-fresh",`,
	`      items: [\n        {\n          id: "toggle-subagent",\n          label: useSubagent ? "Use subagent: yes" : "Use subagent: no",\n          description: "Launch the implementation as a background subagent session instead of a new session.",\n          action: "toggle-subagent"\n        },\n        {\n          id: "start-fresh",`,
);

// 3. Action handlers in both menus (plan-action and ready-plan menus each have one).
sub(
	`      "select-thinking": async ({ itemId }) => {\n        freshFlow.selectThinking(itemId);\n        return { kind: "back" };\n      },`,
	`      "select-thinking": async ({ itemId }) => {\n        freshFlow.selectThinking(itemId);\n        return { kind: "back" };\n      },\n      "toggle-subagent": async () => {\n        freshFlow.toggleSubagent();\n        return { kind: "stay" };\n      },`,
	2,
);

// 4. Flow methods.
sub(
	`    selectThinking(itemId) {\n      selectedThinkingLevel = IMPLEMENTATION_THINKING_LEVELS.find((level) => level === itemId);\n    },`,
	`    selectThinking(itemId) {\n      selectedThinkingLevel = IMPLEMENTATION_THINKING_LEVELS.find((level) => level === itemId);\n    },\n    toggleSubagent() {\n      useSubagent = !useSubagent;\n    },`,
);

// 5. start(): hand off to the subagent hook when the toggle is on.
sub(
	`      const model = selectedModel?.model ?? planModel;\n      const thinkingLevel = selectedThinkingLevel ?? planThinkingLevel;`,
	`      const model = selectedModel?.model ?? planModel;\n      const thinkingLevel = selectedThinkingLevel ?? planThinkingLevel;\n      const launchSubagent = useSubagent ? (globalThis as any).__piPlanSubagentLaunch : void 0;\n      if (launchSubagent) {\n        return launchSubagent(ctx, { ...model ? { model } : {}, ...thinkingLevel ? { thinkingLevel } : {} }, signal);\n      }`,
);

// 6. Expose plan-mode's own exit action so the subagent launcher can leave Plan
// mode in this session once the child has started. `options.exit()` is the same
// call as the menu's "Discard plan and exit" item: it publishes the normal
// contract, sets enabled=false, clears the plan and persists the state.
sub(
	`async function showPlanModeMenu(ctx, options) {`,
	`async function showPlanModeMenu(ctx, options) {\n  (globalThis as any).__piPlanSubagentExit = () => options.exit();`,
);
sub(
	`async function showReadyPlanMenu(ctx, options) {`,
	`async function showReadyPlanMenu(ctx, options) {\n  (globalThis as any).__piPlanSubagentExit = () => options.exit();`,
);
if (src === original) throw new Error("patch produced no change");
writeFileSync(file, src);
console.log(`patched ${file}`);

// 7. Expose the ready-menu abort so a remote surface (Telegram's "Dismiss") can close the TUI menu
// without touching the plan, plan mode, or the session: invalidateReadyMenu() aborts the controller
// whose signal runMenu awaits, so the overlay returns {kind:"stale"} and the terminal is free again.
const mainFile = join(dir, "dist", "index.ts");
const mainOriginal = readFileSync(mainFile, "utf8");
src = mainOriginal;
sub(
	`  function invalidateReadyMenu() {\n    readyMenuController.abort(new DOMException("Plan presentation superseded", "AbortError"));\n    readyMenuController = new AbortController();\n  }`,
	`  function invalidateReadyMenu() {\n    readyMenuController.abort(new DOMException("Plan presentation superseded", "AbortError"));\n    readyMenuController = new AbortController();\n  }\n  (globalThis as any).__piPlanDismissReadyMenu = invalidateReadyMenu;`,
);
if (src === mainOriginal) throw new Error("patch produced no change in dist/index.ts");
writeFileSync(mainFile, src);
console.log(`patched ${mainFile}`);

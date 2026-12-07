#!/usr/bin/env node
// Makes async subagent child sessions show up in /resume, nested under the
// session that spawned them.
//
// pi-subagents stores a child transcript at
//   <sessionsDir>/<parentId>/async-<runId>/<childId>.jsonl
// or, for forks, at
//   <sessionsDir>/<project>/<parentStem>/forks/<forkId>/<childId>.jsonl
// while /resume only lists the top level of <sessionsDir> and derives the tree
// from each file's `parentSession` header — so children are invisible today.
// This patch teaches the session lister to descend into those run directories
// and to infer the parent from the directory layout, without touching
// pi-subagents (whose own session bookkeeping stays exactly as it is).
//
// Usage: node resume-show-subagent-sessions.mjs <session-manager.ts>

import { readFileSync, writeFileSync } from "node:fs";

const file = process.argv[2];
if (!file) {
	console.error("usage: resume-show-subagent-sessions.mjs <session-manager.ts>");
	process.exit(2);
}

let content = readFileSync(file, "utf8");

function sub(needle, replacement, expected = 1) {
	const found = content.split(needle).length - 1;
	if (found !== expected) {
		console.error(`expected ${expected} match(es) for:\n${needle}\nfound ${found}`);
		process.exit(1);
	}
	content = content.split(needle).join(replacement);
}

// 1. `dirname` is needed to derive the parent from the child's path.
sub(
	['import { basename, join, resolve } from "path";'].join("\n"),
	['import { basename, dirname, join, resolve } from "path";'].join("\n"),
);

// 2. Fall back to the directory layout when the transcript header has no parent.
sub(
	["\t\tconst parentSessionPath = header.parentSession;"].join("\n"),
	["\t\tconst parentSessionPath = header.parentSession ?? inferSubagentParentPath(filePath);"].join("\n"),
);

// 3. Helpers, inserted before the session lister that uses them.
sub(
	["async function listSessionsFromDir("].join("\n"),
	[
		"/**",
		" * Async subagent sessions live below the sessions dir as",
		" * `<sessionsDir>/<parentId>/async-<runId>/<childId>.jsonl`. Rebuild the parent",
		" * session path from that layout so /resume can nest them under the parent.",
		" */",
		"function inferSubagentParentPath(filePath: string): string | undefined {",
		"\tlet dir = dirname(filePath);",
		"\tfor (let depth = 0; depth < 4; depth += 1) {",
		'\t\tif (basename(dir).startsWith("async-")) {',
		"\t\t\tconst sessionDir = dirname(dir);",
		"\t\t\tconst parentId = basename(sessionDir);",
		'\t\t\tif (!parentId || parentId === "." || parentId === "..") return undefined;',
		"\t\t\treturn join(dirname(sessionDir), `${parentId}.jsonl`);",
		"\t\t}",
		"\t\tconst next = dirname(dir);",
		"\t\tif (next === dir) return undefined;",
		"\t\tdir = next;",
		"\t}",
		"\treturn undefined;",
		"}",
		"",
		"/** Relative paths of the subagent child transcripts inside a sessions dir. */",
		"async function listSubagentSessionFiles(dir: string, dirEntries: string[]): Promise<string[]> {",
		"\tconst found: string[] = [];",
		"\tconst collect = async (relative: string, depth: number): Promise<void> => {",
		"\t\tif (depth > 3) return;",
		"\t\tconst entries = await readdir(join(dir, relative), { withFileTypes: true }).catch(() => undefined);",
		"\t\tif (!entries) return;",
		"\t\tfor (const entry of entries) {",
		"\t\t\tconst childRelative = join(relative, entry.name);",
		"\t\t\tif (entry.isFile()) {",
		'\t\t\t\tif (entry.name.endsWith(".jsonl")) found.push(childRelative);',
		"\t\t\t} else if (entry.isDirectory()) {",
		"\t\t\t\tawait collect(childRelative, depth + 1);",
		"\t\t\t}",
		"\t\t}",
		"\t};",
		"\tfor (const entry of dirEntries) {",
		'\t\tif (entry.startsWith(".") || entry.endsWith(".jsonl") || entry === "subagent-artifacts") continue;',
		"\t\tconst children = await readdir(join(dir, entry), { withFileTypes: true }).catch(() => undefined);",
		"\t\tif (!children) continue;",
		"\t\tfor (const child of children) {",
		"\t\t\tif (child.isDirectory()) await collect(join(entry, child.name), 1);",
		'\t\t\telse if (child.isFile() && child.name.endsWith(".jsonl")) found.push(join(entry, child.name));',
		"\t\t}",
		"\t}",
		"\treturn found;",
		"}",
		"",
		"async function listSessionsFromDir(",
	].join("\n"),
);

// 4. Include the nested child transcripts in the listing.
sub(
	[
		"\t\tconst dirEntries = await readdir(dir);",
		"\t\tconst files = dirEntries",
		'\t\t\t.filter((file) => file.endsWith(".jsonl"))',
		"\t\t\t.sort((a, b) => b.localeCompare(a))",
		"\t\t\t.map((file) => ({ path: join(dir, file) }));",
	].join("\n"),
	[
		"\t\tconst dirEntries = await readdir(dir);",
		"\t\tconst nestedFiles = await listSubagentSessionFiles(dir, dirEntries);",
		"\t\tconst files = dirEntries",
		'\t\t\t.filter((file) => file.endsWith(".jsonl"))',
		"\t\t\t.concat(nestedFiles)",
		"\t\t\t.sort((a, b) => b.localeCompare(a))",
		"\t\t\t.map((file) => ({ path: join(dir, file) }));",
	].join("\n"),
);

// 5. Helper: the project dir that owns a session file nested below it.
sub(
	["export function getDefaultSessionDir(cwd: string, agentDir: string = getDefaultAgentDir()): string {"].join("\n"),
	[
		"/**",
		" * Subagent child sessions live below the project dir (<sessionsDir>/<project>/...),",
		" * so opening one derives a nested dir and /resume would list only that subtree.",
		" * Return the project dir, a direct child of the sessions root, instead.",
		" */",
		"function inferForkProjectSessionDir(filePath: string): string | undefined {",
		"\tconst sessionsRoot = getSessionsDir();",
		"\tlet dir = dirname(filePath);",
		"\tfor (let depth = 0; depth < 6; depth += 1) {",
		'\t\tif (resolve(dir, "..") === sessionsRoot) return dir;',
		"\t\tconst next = dirname(dir);",
		"\t\tif (next === dir) return undefined;",
		"\t\tdir = next;",
		"\t}",
		"\treturn undefined;",
		"}",
		"",
		"export function getDefaultSessionDir(cwd: string, agentDir: string = getDefaultAgentDir()): string {",
	].join("\n"),
);

// 6. Open a nested child session as if it lived in the project dir, so /resume
//    lists every session instead of only the fork subtree.
sub(
	[
		"\t\t// If no sessionDir provided, derive from file's parent directory",
		'\t\tconst dir = sessionDir ? normalizePath(sessionDir) : resolve(resolvedPath, "..");',
	].join("\n"),
	[
		"\t\t// If no sessionDir provided, derive from file's parent directory, except for a",
		"\t\t// subagent child: its file sits below the project dir, which /resume lists.",
		'\t\tconst dir = sessionDir ? normalizePath(sessionDir) : inferForkProjectSessionDir(resolvedPath) ?? resolve(resolvedPath, "..");',
	].join("\n"),
);

writeFileSync(file, content);
console.log(`patched ${file}`);

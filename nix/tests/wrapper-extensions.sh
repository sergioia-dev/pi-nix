#!/usr/bin/env bash
# Extension contract: npm/git/ai-skills symlinks always point at the store
# tree, and local-extension warnings fire only for broken checkouts.
set -euo pipefail
. "$LIB"

new_home
AGENT="$(agent_dir)"
export PI_TEST_ARGV_FILE="$HOME/argv"

"$WRAPPER" extensions-fresh
NPM="$AGENT/npm/node_modules"
assert_symlink_to "$NPM" "$EXT_TREE/node_modules"

# Foreign symlink -> replaced.
rm -f "$NPM"
ln -s /tmp/pi-nix-foreign-node_modules "$NPM"
"$WRAPPER" extensions-foreign
assert_symlink_to "$NPM" "$EXT_TREE/node_modules"

# Dangling symlink -> replaced.
rm -f "$NPM"
ln -s /nix/store/pi-nix-test-gone-node_modules "$NPM"
"$WRAPPER" extensions-dangling
assert_symlink_to "$NPM" "$EXT_TREE/node_modules"

# No git extensions configured -> no git tree is created.
[ ! -e "$AGENT/git" ] || fail "git extension dir created without any git extension"

# Git extensions are walked generically and re-linked when dangling.
new_home
AGENT="$(agent_dir)"
"$WRAPPER_GIT" git-fresh
GIT_BASE="$AGENT/git/github.com/an-owner"
assert_symlink_to "$GIT_BASE/repo-one" "$EXT_TREE_GIT/git/github.com/an-owner/repo-one"
assert_symlink_to "$GIT_BASE/repo-two" "$EXT_TREE_GIT/git/github.com/an-owner/repo-two"
rm -f "$GIT_BASE/repo-one"
ln -s /nix/store/pi-nix-test-gone-git/repo-one "$GIT_BASE/repo-one"
"$WRAPPER_GIT" git-dangling
assert_symlink_to "$GIT_BASE/repo-one" "$EXT_TREE_GIT/git/github.com/an-owner/repo-one"

# ai-skills: created, then stale links are replaced.
assert_symlink_to "$AGENT/skills/ai-skills" "$AI_SKILLS_SRC"
rm -f "$AGENT/skills/ai-skills"
ln -s /tmp/pi-nix-foreign-skills "$AGENT/skills/ai-skills"
"$WRAPPER" ai-skills-stale
assert_symlink_to "$AGENT/skills/ai-skills" "$AI_SKILLS_SRC"

# Local extension warnings.
new_home
err="$("$WRAPPER_MISSING_EXT" missing 2>&1 >/dev/null || true)"
assert_contains "$err" "local extension path does not exist"
assert_not_contains "$err" "submodule update --init"

new_home
err="$("$WRAPPER_EMPTY_EXT" empty 2>&1 >/dev/null || true)"
assert_contains "$err" "has no index.ts or package.json"
assert_not_contains "$err" "submodule update --init"

new_home
err="$("$WRAPPER_VALID_EXT" valid 2>&1 >/dev/null || true)"
[ -z "$err" ] || fail "unexpected warnings for a valid extension: $err"

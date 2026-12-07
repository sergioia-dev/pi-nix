#!/usr/bin/env bash
# Install / stamp contract: first launch writes every config file, a repeated
# launch with the same stamp changes nothing, a new stamp rewrites everything.
set -euo pipefail
. "$LIB"

new_home
AGENT="$(agent_dir)"
export PI_TEST_ARGV_FILE="$HOME/argv"

"$WRAPPER" first-run

assert_valid_symlink "$AGENT/settings.json"
assert_regular_file "$AGENT/models.json"
assert_file_content_nl "$AGENT/models.json" "$MODELS_JSON"
assert_regular_file "$AGENT/keybindings.json"
assert_file_content_nl "$AGENT/keybindings.json" "$KEYS_JSON"
assert_regular_file "$AGENT/pi-plan-mode.json"
assert_file_content_nl "$AGENT/pi-plan-mode.json" "$PLAN_JSON"
assert_regular_file "$AGENT/extensions/subagent/config.json"
assert_file_content_nl "$AGENT/extensions/subagent/config.json" "$SUBAGENTS_JSON"
assert_regular_file "$AGENT/billion-context.json"
assert_file_content_nl "$AGENT/billion-context.json" "$BILI_JSON"
assert_file_content_nl "$AGENT/.install-stamp" "$STAMP_V1"

# Same stamp: no rewrite. A rewrite would either replace the symlink inode or
# bump the heredoc file's mtime.
settings_inode="$(stat -c %i "$AGENT/settings.json")"
models_mtime="$(stat -c %Y "$AGENT/models.json")"
plan_mtime="$(stat -c %Y "$AGENT/pi-plan-mode.json")"
sleep 1
"$WRAPPER" second-run
assert_eq "$(stat -c %i "$AGENT/settings.json")" "$settings_inode" "settings.json inode across same-stamp launch"
assert_eq "$(stat -c %Y "$AGENT/models.json")" "$models_mtime" "models.json mtime across same-stamp launch"
assert_eq "$(stat -c %Y "$AGENT/pi-plan-mode.json")" "$plan_mtime" "pi-plan-mode.json mtime across same-stamp launch"

# Different stamp (a config value changed): everything is reinstalled.
"$WRAPPER_V2" changed-config
assert_file_content_nl "$AGENT/.install-stamp" "$STAMP_V2"
assert_valid_symlink "$AGENT/settings.json"
assert_regular_file "$AGENT/pi-plan-mode.json"
assert_file_content_nl "$AGENT/pi-plan-mode.json" "$PLAN_JSON"
assert_regular_file "$AGENT/models.json"
assert_file_content_nl "$AGENT/models.json" "$MODELS_JSON"
assert_regular_file "$AGENT/extensions/subagent/config.json"

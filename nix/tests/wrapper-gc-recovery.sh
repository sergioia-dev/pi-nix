#!/usr/bin/env bash
# GC-recovery contract: when a store-backed config path disappears, the next
# launch restores every config file and rewrites the stamp.
set -euo pipefail
. "$LIB"

new_home
AGENT="$(agent_dir)"
export PI_TEST_ARGV_FILE="$HOME/argv"
"$WRAPPER" prime

# 1. settings.json symlink pointing at a GC'd store path.
rm -f "$AGENT/settings.json"
ln -s /nix/store/pi-nix-test-gone-settings/settings.json "$AGENT/settings.json"
"$WRAPPER" after-settings-gc
assert_valid_symlink "$AGENT/settings.json"
assert_file_content_nl "$AGENT/models.json" "$MODELS_JSON"
assert_file_content_nl "$AGENT/keybindings.json" "$KEYS_JSON"
assert_file_content_nl "$AGENT/pi-plan-mode.json" "$PLAN_JSON"
assert_file_content_nl "$AGENT/.install-stamp" "$STAMP_V1"

# 2. pi-plan-mode.json simply deleted, settings.json still healthy.
rm -f "$AGENT/pi-plan-mode.json"
"$WRAPPER" after-plan-deleted
assert_regular_file "$AGENT/pi-plan-mode.json"
assert_file_content_nl "$AGENT/pi-plan-mode.json" "$PLAN_JSON"

# 3. A non-symlink config deleted and the settings symlink dangling together.
rm -f "$AGENT/models.json" "$AGENT/pi-plan-mode.json" "$AGENT/settings.json"
ln -s /nix/store/pi-nix-test-gone-settings/settings.json "$AGENT/settings.json"
"$WRAPPER" after-mixed-gc
assert_valid_symlink "$AGENT/settings.json"
assert_regular_file "$AGENT/models.json"
assert_file_content_nl "$AGENT/models.json" "$MODELS_JSON"
assert_file_content_nl "$AGENT/pi-plan-mode.json" "$PLAN_JSON"
assert_file_content_nl "$AGENT/.install-stamp" "$STAMP_V1"

# 4. Subagent config deleted.
rm -f "$AGENT/extensions/subagent/config.json"
"$WRAPPER" after-subagent-deleted
assert_regular_file "$AGENT/extensions/subagent/config.json"
assert_file_content_nl "$AGENT/extensions/subagent/config.json" "$SUBAGENTS_JSON"

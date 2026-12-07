#!/usr/bin/env bash
# Graphify skill contract: install once, skip while the stamps match, reinstall
# on a version/skill-stamp change, and never block the launch on failure.
set -euo pipefail
. "$LIB"

new_home
AGENT="$(agent_dir)"
export PI_TEST_ARGV_FILE="$HOME/argv"

"$WRAPPER" graphify-first
assert_file_content_nl "$HOME/graphify-calls" "call"
assert_file_content_nl "$AGENT/.graphify-pi-stamp" "$SKILL_STAMP"
[ -f "$AGENT/skills/graphify/SKILL.md" ] || fail "SKILL.md was not installed"
assert_file_content_nl "$AGENT/skills/graphify/.graphify_version" "$GRAPHIFY_VERSION"

# Second launch: stamps match, install is skipped.
"$WRAPPER" graphify-second
assert_file_content_nl "$HOME/graphify-calls" "call"

# .graphify_version drifts from the package version -> reinstall.
printf 'stale-version\n' > "$AGENT/skills/graphify/.graphify_version"
"$WRAPPER" graphify-version-drift
assert_file_content_nl "$HOME/graphify-calls" "$(printf 'call\ncall')"
assert_file_content_nl "$AGENT/skills/graphify/.graphify_version" "$GRAPHIFY_VERSION"

# Our own stamp drifts (patch revision bumped) -> reinstall.
printf 'stale-stamp\n' > "$AGENT/.graphify-pi-stamp"
"$WRAPPER" graphify-stamp-drift
assert_file_content_nl "$HOME/graphify-calls" "$(printf 'call\ncall\ncall')"
assert_file_content_nl "$AGENT/.graphify-pi-stamp" "$SKILL_STAMP"

# Install failure -> warning, no stamp written, launch still reaches pi.
new_home
AGENT="$(agent_dir)"
export PI_TEST_ARGV_FILE="$HOME/argv"
err="$(GRAPHIFY_FAIL=1 "$WRAPPER" graphify-fail 2>&1 >/dev/null || true)"
assert_contains "$err" "warning: could not install the graphify pi skill"
[ ! -e "$AGENT/.graphify-pi-stamp" ] || fail "the skill stamp must not be written when the install failed"
assert_file_content_nl "$HOME/argv" "graphify-fail"

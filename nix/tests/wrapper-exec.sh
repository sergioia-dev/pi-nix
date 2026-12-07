#!/usr/bin/env bash
# Launch contract: argv is forwarded verbatim, the exit status propagates, and
# the environment pi sees is fully set up.
set -euo pipefail
. "$LIB"

new_home
export PI_TEST_ARGV_FILE="$HOME/argv"
export PI_TEST_ENV_FILE="$HOME/env"

"$WRAPPER" --flag=value "two words" ""
printf '%s\n' --flag=value "two words" "" > "$HOME/argv.expected"
diff -u "$HOME/argv.expected" "$HOME/argv" >/dev/null || fail "argv not forwarded verbatim (got: $(cat "$HOME/argv"))"

# Exit-status propagation.
expect_exit 0 env PI_TEST_EXIT=0 "$WRAPPER" "ok"
expect_exit 42 env PI_TEST_EXIT=42 "$WRAPPER" "boom"

# Environment handed to pi.
agent="$HOME/.local/share/pi-nix/agent"
env_dump="$(cat "$HOME/env")"
assert_contains "$env_dump" "PI_CODING_AGENT_DIR=$agent"
assert_contains "$env_dump" "PI_HOME=$agent"
assert_contains "$env_dump" "PI_SKIP_VERSION_CHECK=1"
assert_contains "$env_dump" "BILI_CONFIG_FILE=$agent/billion-context.json"

# PATH must resolve every tool the wrapper promises.
for tool in graphify python3 notify-send bili node opencode; do
  resolved="$(printf '%s\n' "$env_dump" | sed -n "s/^which-$tool=//p")"
  case "$resolved" in
    /*) ;;
    *) fail "PATH does not resolve $tool (got [$resolved])" ;;
  esac
done

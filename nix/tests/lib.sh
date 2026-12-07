# Shared assertions for the wrapper checks. Sourced by nix/tests/*.sh.
# Callers set `set -euo pipefail` and provide $WRAPPER; each script works in a
# throwaway $HOME so the real ~/.pi is never touched.

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_eq() { # actual expected [label]
  if [ "$1" != "$2" ]; then
    fail "${3:-value}: expected [$2] got [$1]"
  fi
}

assert_symlink_to() { # path target
  [ -L "$1" ] || fail "not a symlink: $1"
  assert_eq "$(readlink "$1")" "$2" "symlink $1"
}

assert_valid_symlink() {
  [ -L "$1" ] || fail "not a symlink: $1"
  [ -e "$1" ] || fail "dangling symlink: $1 -> $(readlink "$1")"
}

assert_regular_file() {
  [ -f "$1" ] || fail "missing file: $1"
  [ ! -L "$1" ] || fail "expected regular file, got symlink: $1"
}

# Wrapper-written files always end in exactly one newline (heredoc / echo).
assert_file_content_nl() { # path content-without-trailing-newline
  printf '%s\n' "$2" | diff -u - "$1" >/dev/null || fail "content mismatch: $1 (got: $(cat "$1"))"
}

assert_contains() { # haystack needle [label]
  case "$1" in
    *"$2"*) ;;
    *) fail "${3:-output}: missing [$2] in: $1" ;;
  esac
}

assert_not_contains() { # haystack needle [label]
  case "$1" in
    *"$2"*) fail "${3:-output}: unexpected [$2] in: $1" ;;
    *) ;;
  esac
}

new_home() {
  HOME="$(mktemp -d "${TMPDIR:-/tmp}/pi-nix-check.XXXXXX")"
  export HOME
}

agent_dir() {
  echo "$HOME/.local/share/pi-nix/agent"
}

expect_exit() { # expected-status command...
  local want="$1"
  shift
  local rc=0
  "$@" || rc=$?
  assert_eq "$rc" "$want" "exit status of $*"
}

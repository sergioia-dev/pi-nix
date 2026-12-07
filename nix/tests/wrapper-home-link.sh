#!/usr/bin/env bash
# ~/.pi link contract: point it at the pi-nix parent, backing up whatever was
# there, and leave a correct link alone.
set -euo pipefail
. "$LIB"

# Absent -> created.
new_home
"$WRAPPER" link-missing
assert_symlink_to "$HOME/.pi" "$HOME/.local/share/pi-nix"

# Real directory -> moved to the first free backup name.
new_home
mkdir -p "$HOME/.pi"
touch "$HOME/.pi/marker"
"$WRAPPER" link-real-dir
assert_symlink_to "$HOME/.pi" "$HOME/.local/share/pi-nix"
[ -d "$HOME/.pi.bak.1" ] || fail "expected backup dir ~/.pi.bak.1"
[ -f "$HOME/.pi.bak.1/marker" ] || fail "backup is missing the original content"

# Occupied backup names are skipped.
new_home
mkdir -p "$HOME/.pi" "$HOME/.pi.bak.1"
"$WRAPPER" link-second-backup
assert_symlink_to "$HOME/.pi" "$HOME/.local/share/pi-nix"
[ -d "$HOME/.pi.bak.2" ] || fail "expected second backup at ~/.pi.bak.2"

# Foreign symlink -> backed up, relinked.
new_home
ln -s /tmp/pi-nix-foreign-target "$HOME/.pi"
"$WRAPPER" link-foreign
assert_symlink_to "$HOME/.pi" "$HOME/.local/share/pi-nix"
[ -L "$HOME/.pi.bak.1" ] || fail "expected the foreign symlink to be moved to ~/.pi.bak.1"
assert_eq "$(readlink "$HOME/.pi.bak.1")" "/tmp/pi-nix-foreign-target" "backed-up foreign link"

# Already correct -> untouched, no backup.
new_home
mkdir -p "$HOME/.local/share"
ln -s "$HOME/.local/share/pi-nix" "$HOME/.pi"
"$WRAPPER" link-correct
assert_symlink_to "$HOME/.pi" "$HOME/.local/share/pi-nix"
[ ! -e "$HOME/.pi.bak.1" ] || fail "no backup should be created when the link is correct"

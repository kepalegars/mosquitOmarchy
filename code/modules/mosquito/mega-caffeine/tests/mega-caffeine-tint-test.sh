#!/usr/bin/env bash
set -euo pipefail

module="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$module/mega-caffeine"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
log="$tmp/log"

cat >"$tmp/bin/hyprctl" <<'SH'
#!/bin/bash
printf 'hyprctl %s\n' "$*" >>"$LOG"
SH
cat >"$tmp/bin/pkill" <<'SH'
#!/bin/bash
printf 'pkill %s\n' "$*" >>"$LOG"
SH
chmod +x "$tmp"/bin/*
export PATH="$tmp/bin:$PATH" LOG="$log"
export TINT_PREV_FILE="$tmp/prev" TINT_HYPRSUNSET_FILE="$tmp/hvrs"
export RED_TEMP=1500 IDENTITY_TEMP=6000

eval "$(sed -n '/^restore_tint()/,/^}/p' "$script")"
[[ -n $(declare -f restore_tint) ]] || { echo "restore_tint not found"; exit 1; }

run(){ : >"$log"; restore_tint; }
say(){ grep -qx "$1" "$log"; }

printf '4000\n' >"$TINT_PREV_FILE"; printf 'yes\n' >"$TINT_HYPRSUNSET_FILE"
run
say 'hyprctl hyprsunset temperature 4000' || { echo "night light not restored: $(cat "$log")"; exit 1; }
say 'pkill -x hyprsunset' && { echo "killed a hyprsunset the session did not start"; exit 1; }

printf '\n' >"$TINT_PREV_FILE"; printf 'yes\n' >"$TINT_HYPRSUNSET_FILE"
run
say 'hyprctl hyprsunset identity' || { echo "neutral restore did not reset the matrix: $(cat "$log")"; exit 1; }
grep -q 'temperature 6000' "$log" && { echo "6000K left a tint behind"; exit 1; }

printf '6500\n' >"$TINT_PREV_FILE"; printf 'no\n' >"$TINT_HYPRSUNSET_FILE"
run
say 'hyprctl hyprsunset identity' || { echo "6500K was treated as a tint: $(cat "$log")"; exit 1; }
say 'pkill -x hyprsunset' || { echo "session-started hyprsunset not stopped"; exit 1; }
[[ ! -e $TINT_PREV_FILE && ! -e $TINT_HYPRSUNSET_FILE ]] || { echo "state files left behind"; exit 1; }

echo ok

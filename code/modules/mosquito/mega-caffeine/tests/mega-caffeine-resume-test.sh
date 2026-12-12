#!/usr/bin/env bash
set -euo pipefail

module="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$module/mega-caffeine"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() { echo "mega-caffeine-resume-test: $*" >&2; exit 1; }

mkdir -p "$tmp/bin" "$tmp/state"
cat >"$tmp/bin/pgrep" <<'EOF'
#!/bin/sh
case "$*" in
  *inhibit*) exit "${STUB_INHIBIT:-1}" ;;
  *--monitor*) exit "${STUB_MONITOR:-1}" ;;
esac
exit 1
EOF
for c in pkill hyprctl omarchy-shell; do printf '#!/bin/sh\nexit 0\n' >"$tmp/bin/$c"; done
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
export CAFFEINE_STATE_DIR="$tmp/state" \
       CAFFEINE_STAYAWAKE_FILE="$tmp/stay-awake" \
       CAFFEINE_LIVE_FLAG="$tmp/live"

seed() {
  echo on > "$tmp/state/state"
  echo 99999999 > "$tmp/state/inhibit.pid"
  echo 1500 > "$tmp/state/tint_prev"
  echo yes > "$tmp/state/hyprsunset_was_running"
  echo off > "$tmp/state/stayawake_prev"
  touch "$tmp/stay-awake"
}

seed
STUB_INHIBIT=1 STUB_MONITOR=0 bash "$script" --active || fail "live session reported off"
[[ $(cat "$tmp/state/state") == on ]] || fail "live session was written off"
[[ -e $tmp/state/tint_prev ]] || fail "live session's tint state was cleaned"

seed
STUB_INHIBIT=1 STUB_MONITOR=1 bash "$script" --active && fail "dead session reported on"
[[ $(cat "$tmp/state/state") == off ]] || fail "stale session was not cleared"

echo "mega-caffeine-resume-test: ok"

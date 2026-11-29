#!/usr/bin/env bash
# Installing Ableton through Wires must never apply the R2R patch: that is an
# explicit, separate opt-in via the P shortcut on the Setup row.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
S="$ROOT/code/modules/Apps/ableton/wires/setup-ableton-wires.sh"
if grep -nE 'ABLETON_PREFIX=.*patch|bash .*patch-ableton-wires|cmd_run_patch' "$S"; then
  echo 'fail: the Wires installer runs the R2R patch' >&2
  exit 1
fi
echo 'ok: the R2R patch is opt-in only'

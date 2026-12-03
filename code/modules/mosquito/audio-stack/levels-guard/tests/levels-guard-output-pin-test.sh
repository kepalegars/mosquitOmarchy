#!/usr/bin/env bash
# Self-check for levels-guard-output-pin: the effective default output is
# written back as the explicit default, once at startup and on every change,
# so a newly plugged interface cannot take the output over.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
helper="$here/levels-guard-output-pin"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
log="$tmp/log"

cat >"$tmp/bin/pw-metadata" <<'SH'
#!/bin/bash
# --once reads the dump; the monitor prints its fixture then exits.
if [[ ${1:-} == -m ]]; then cat "$MONITOR"; else cat "$DUMP"; fi
SH
cat >"$tmp/bin/pactl" <<'SH'
#!/bin/bash
printf '%s %s\n' "$1" "$2" >>"$LOG"
SH
chmod +x "$tmp"/bin/*
export PATH="$tmp/bin:$PATH"
export LOG="$log"
export DUMP="$tmp/dump"
export MONITOR="$tmp/monitor"

line(){ # line <key> <json>
  printf "update: id:0 key:'%s' value:'%s' type:'Spa:String:JSON'\n" "$1" "$2"
}

{
  line default.configured.audio.sink '{ "name": "stale" }'
  line default.audio.sink '{"name":"alsa_output.speakers"}'
} >"$DUMP"

: >"$log"
"$helper" --once
grep -qx 'set-default-sink alsa_output.speakers' "$log" \
  || { echo "--once did not pin the effective output: $(cat "$log")"; exit 1; }

# A device change pins the new output once; the repeated event is ignored.
{
  line default.audio.sink '{"name":"alsa_output.speakers"}'
  line default.audio.sink '{"name":"alsa_output.evo8"}'
  line default.audio.sink '{"name":"alsa_output.evo8"}'
} >"$MONITOR"
: >"$log"
"$helper"
[[ $(wc -l <"$log") == 2 ]] || { echo "monitor pinned the wrong count: $(cat "$log")"; exit 1; }
grep -qx 'set-default-sink alsa_output.speakers' "$log" || { echo "startup pin missing: $(cat "$log")"; exit 1; }
grep -qx 'set-default-sink alsa_output.evo8' "$log" || { echo "change pin missing: $(cat "$log")"; exit 1; }

echo ok

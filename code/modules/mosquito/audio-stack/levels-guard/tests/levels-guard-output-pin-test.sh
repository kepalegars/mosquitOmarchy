#!/usr/bin/env bash
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
helper="$here/levels-guard-output-pin"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/state/live-mode" "$tmp/config/live-mode"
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
export XDG_STATE_HOME="$tmp/state"
export XDG_CONFIG_HOME="$tmp/config"

line(){ # line <key> <json>
  printf "update: id:0 key:'%s' value:'%s' type:'Spa:String:JSON'\n" "$1" "$2"
}

{
  line default.configured.audio.sink '{ "name": "stale" }'
  line default.audio.sink '{"name":"alsa_output.speakers"}'
  line default.audio.source '{"name":"alsa_input.mic"}'
} >"$DUMP"

: >"$log"
"$helper" --once
grep -qx 'set-default-sink alsa_output.speakers' "$log" \
  || { echo "--once did not pin the effective output: $(cat "$log")"; exit 1; }
grep -q 'set-default-source' "$log" \
  && { echo "input pinned outside a live session"; exit 1; }

: >"$tmp/state/live-mode/active"
: >"$log"
"$helper" --once
grep -qx 'set-default-source alsa_input.mic' "$log" \
  || { echo "live session did not pin the input: $(cat "$log")"; exit 1; }

printf 'PIN_AUDIO_DEFAULTS="no"\n' >"$tmp/config/live-mode/settings"
: >"$log"
"$helper" --once
grep -q 'set-default-source' "$log" \
  && { echo "PIN_AUDIO_DEFAULTS=no still pinned the input"; exit 1; }
rm -f "$tmp/config/live-mode/settings"

{
  line default.audio.sink '{"name":"alsa_output.speakers"}'
  line default.audio.sink '{"name":"alsa_output.evo8"}'
  line default.audio.sink '{"name":"alsa_output.evo8"}'
  line default.audio.source '{"name":"alsa_input.mic"}'
  line default.audio.source '{"name":"alsa_input.usb"}'
} >"$MONITOR"
: >"$log"
"$helper"
[[ $(wc -l <"$log") == 4 ]] || { echo "monitor pinned the wrong count: $(cat "$log")"; exit 1; }
grep -qx 'set-default-sink alsa_output.speakers' "$log" || { echo "startup pin missing: $(cat "$log")"; exit 1; }
grep -qx 'set-default-sink alsa_output.evo8' "$log" || { echo "change pin missing: $(cat "$log")"; exit 1; }
grep -qx 'set-default-source alsa_input.mic' "$log" || { echo "startup input pin missing: $(cat "$log")"; exit 1; }
grep -qx 'set-default-source alsa_input.usb' "$log" || { echo "change input pin missing: $(cat "$log")"; exit 1; }

echo ok

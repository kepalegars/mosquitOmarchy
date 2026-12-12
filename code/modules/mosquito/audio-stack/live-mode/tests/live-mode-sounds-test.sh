#!/usr/bin/env bash
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
script="$here/live-mode"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/gs"
log="$tmp/pactl.log"
pwlog="$tmp/pw.log"

cat >"$tmp/bin/pactl" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >>"$PACTL_LOG"
SH
cat >"$tmp/bin/pw-metadata" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >>"$PW_LOG"
if [[ $1 == -n && $2 == default && $# == 2 ]]; then cat "$PW_DUMP"; fi
SH
cat >"$tmp/bin/gsettings" <<'SH'
#!/bin/bash
if [[ $1 == get ]]; then
  cat "$GS_DIR/$3" 2>/dev/null
else
  printf '%s\n' "$4" >"$GS_DIR/$3"
fi
SH
chmod +x "$tmp"/bin/*
export PATH="$tmp/bin:$PATH"
export PACTL_LOG="$log" PW_LOG="$pwlog" PW_DUMP="$tmp/dump" GS_DIR="$tmp/gs"

fn="$(sed -n '/^snapshot_audio_source()/,/^}/p; /^restore_audio_source()/,/^}/p; /^mute_system_sounds()/,/^}/p; /^restore_system_sounds()/,/^}/p' "$script")"
[[ -n $fn ]] || { echo "audio-default/sound functions not found in live-mode"; exit 1; }
eval "$fn"

AUDIO_SOURCE_BEFORE="$tmp/source_before"
SOUND_PREV="$tmp/sound_before"

line(){ printf "update: id:0 key:'%s' value:'%s' type:'Spa:String:JSON'\n" "$1" "$2"; }

{
  line default.configured.audio.source '{"name":"alsa_input.usb-Explicit"}'
  line default.audio.source '{"name":"alsa_input.onboard"}'
} >"$tmp/dump"
PIN_AUDIO_DEFAULTS=yes
snapshot_audio_source
grep -q 'Explicit' "$AUDIO_SOURCE_BEFORE" || { echo "explicit source not recorded"; exit 1; }
: >"$log"
restore_audio_source
grep -qx 'set-default-source alsa_input.usb-Explicit' "$log" \
  || { echo "explicit source not restored: $(cat "$log")"; exit 1; }
[[ ! -e $AUDIO_SOURCE_BEFORE ]] || { echo "source state file left behind"; exit 1; }

line default.audio.source '{"name":"alsa_input.onboard"}' >"$tmp/dump"
snapshot_audio_source
[[ ! -s $AUDIO_SOURCE_BEFORE ]] || { echo "implicit source recorded as explicit"; exit 1; }
: >"$pwlog"
restore_audio_source
grep -qx '^-n default -d 0 default.configured.audio.source$' "$pwlog" \
  || { echo "implicit source was not released: $(cat "$pwlog")"; exit 1; }

PIN_AUDIO_DEFAULTS=no
rm -f "$AUDIO_SOURCE_BEFORE"
snapshot_audio_source
[[ ! -e $AUDIO_SOURCE_BEFORE ]] || { echo "PIN_AUDIO_DEFAULTS=no still recorded state"; exit 1; }

printf 'true\n' >"$tmp/gs/event-sounds"
printf 'false\n' >"$tmp/gs/input-feedback-sounds"
MUTE_SYSTEM_SOUNDS=yes
mute_system_sounds
[[ $(cat "$tmp/gs/event-sounds") == false ]] || { echo "event sounds not muted"; exit 1; }
[[ $(cat "$tmp/gs/input-feedback-sounds") == false ]] || { echo "input feedback not muted"; exit 1; }
restore_system_sounds
[[ $(cat "$tmp/gs/event-sounds") == true ]] || { echo "event sounds not restored"; exit 1; }
[[ $(cat "$tmp/gs/input-feedback-sounds") == false ]] || { echo "input feedback not restored"; exit 1; }
[[ ! -e $SOUND_PREV ]] || { echo "sound state file left behind"; exit 1; }

MUTE_SYSTEM_SOUNDS=no
mute_system_sounds
[[ ! -e $SOUND_PREV ]] || { echo "MUTE_SYSTEM_SOUNDS=no recorded state"; exit 1; }
[[ $(cat "$tmp/gs/event-sounds") == true ]] || { echo "MUTE_SYSTEM_SOUNDS=no muted sounds"; exit 1; }

echo ok

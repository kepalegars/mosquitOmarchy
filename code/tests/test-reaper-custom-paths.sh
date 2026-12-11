#!/usr/bin/env bash
# The shipped REAPER config is home-relative: the snapshot rewrites $HOME to ~
# and drops paths that belong to this machine only (another /home, removable
# drives under /run/media/<user>), so no username can be committed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SNAP="$ROOT/code/modules/Apps/reaper/configs/update-custom-config.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

RES="$TMP/res"
DEST="$TMP/dest"
mkdir -p "$RES" "$DEST"

cat > "$RES/reaper.ini" <<EOF
[.swell_recent_path]
path0=/run/media/$USER/drive/kits
path1=$HOME/Music/Reaper
[reaper]
defrecpath=$HOME/Music/Reaper/Temp/Recordings/
lastrenderpath2=/home/someoneelse/Music/
EOF
printf 'x=1\n' > "$RES/reaper-themeconfig.ini"
printf 'x=1\n' > "$RES/reaper-extstate.ini"
mkdir -p "$RES/SMB"
printf '{"openFolders": []}\n' > "$RES/SMB/settings.json"

REAPER_RESOURCE_PATH="$RES" REAPER_CONFIG_DEST="$DEST" bash "$SNAP" >/dev/null

grep -qx 'defrecpath=~/Music/Reaper/Temp/Recordings/' "$DEST/reaper.ini"
grep -qx 'path1=~/Music/Reaper' "$DEST/reaper.ini"
! grep -q 'path0=' "$DEST/reaper.ini"
! grep -q 'lastrenderpath2=' "$DEST/reaper.ini"
! grep -rq -- "$USER" "$DEST"
! grep -rq '/home/' "$DEST"
[[ ! -e $DEST/SMB ]] || { echo "fail: SMB snapshot still copied" >&2; exit 1; }

echo "ok: REAPER snapshot keeps paths home-relative, drops machine-only paths and SMB"

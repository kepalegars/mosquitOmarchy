#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RES="${REAPER_RESOURCE_PATH:-$HOME/.config/REAPER}"
DEST="${REAPER_CONFIG_DEST:-$HERE/custom}"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m ✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m !\033[0m %s\n' "$*" >&2; }

for f in reaper.ini reaper-themeconfig.ini reaper-extstate.ini; do
  [[ -f "$RES/$f" ]] || { echo "Missing $RES/$f" >&2; exit 1; }
done
mkdir -p "$DEST"

if command -v pgrep >/dev/null 2>&1 && pgrep -x reaper >/dev/null 2>&1; then
  warn "REAPER is running: its ini may be rewritten on exit. Close it for a clean snapshot."
fi

for f in reaper-themeconfig.ini reaper-extstate.ini reaper-kb.ini reapack.ini \
         reaper-screensets.ini reaper-menu.ini reaper-fxtags.ini BR.ini \
         'S&M.ini' 'S&M_Cyclactions.ini' sws-autocoloricon.ini; do
  if [[ -f "$RES/$f" ]]; then
    cp -f -- "$RES/$f" "$DEST/$f"
  elif [[ $f == reaper-kb.ini || $f == reapack.ini ]]; then
    warn "$f not present — no custom actions/repositories were snapshotted."
    rm -f -- "$DEST/$f"
  else
    rm -f -- "$DEST/$f"
  fi
done

mkdir -p "$DEST/ReaPack"
if [[ -f "$RES/ReaPack/registry.db" ]]; then
  cp -f -- "$RES/ReaPack/registry.db" "$DEST/ReaPack/registry.db"
else
  rm -f -- "$DEST/ReaPack/registry.db"
fi

python3 - "$RES/reaper.ini" "$DEST/reaper.ini" <<'PY'
import sys

src, dst = sys.argv[1:3]
out, skip = [], False
for line in open(src, encoding="utf-8", errors="replace").read().splitlines():
    if line.strip().startswith("["):
        skip = line.strip() == "[nag]"  # licence/eval state: never shipped
    if skip:
        continue
    if line.startswith(("lastthemefn5=", "splashimage=")):
        continue  # written by the installer with the real paths
    out.append(line)
open(dst, "w", encoding="utf-8").write("\n".join(out).rstrip() + "\n")
PY

rm -rf -- "$DEST/SMB"   # SMB dropped: not used and no longer shipped
for d in Scripts ReaImGui Effects FXChains TrackTemplates ProjectTemplates; do
  if [[ -d "$RES/$d" ]]; then
    rm -rf -- "$DEST/$d"
    mkdir -p -- "$DEST/$d"
    cp -a -- "$RES/$d/." "$DEST/$d/"
  else
    rm -rf -- "$DEST/$d"
  fi
  if [[ -d $DEST/$d ]] && ! find "$DEST/$d" -mindepth 1 -print -quit | grep -q .; then
    : > "$DEST/$d/.gitkeep"
  fi
done

LIST="$HERE/extra-user-plugins.list"
mkdir -p "$DEST/UserPlugins"
wanted=()
if [[ -f $LIST ]]; then
  while IFS= read -r line || [[ -n $line ]]; do
    line="${line%%#*}"
    line="$(printf '%s' "$line" | tr -d '[:space:]')"
    [[ -n $line ]] || continue
    case "$line" in
      reaper_reapack-*|reaper_sws-*|reaper_imgui-*)
        warn "Skipping module-managed extension in the list: $line" ; continue ;;
    esac
    wanted+=("$line")
  done < "$LIST"
fi
for old in "$DEST"/UserPlugins/*; do
  [[ -e $old ]] || continue
  name="$(basename "$old")"
  [[ $name == .gitkeep ]] && continue
  keep=0
  for w in "${wanted[@]:-}"; do [[ $w == "$name" ]] && keep=1; done
  ((keep)) || rm -f -- "$old"
done
for name in "${wanted[@]:-}"; do
  [[ -n $name ]] || continue
  if [[ -f "$RES/UserPlugins/$name" ]]; then
    cp -f -- "$RES/UserPlugins/$name" "$DEST/UserPlugins/$name"
  else
    warn "Listed extension not installed: $name"
    rm -f -- "$DEST/UserPlugins/$name"
  fi
done
if ! find "$DEST/UserPlugins" -mindepth 1 -print -quit | grep -q .; then
  : > "$DEST/UserPlugins/.gitkeep"
fi

python3 - "$DEST" <<'PY'
import os, sys
from pathlib import Path

dest = Path(sys.argv[1])
home = os.environ.get("HOME", "").rstrip("/")
user = os.environ.get("USER") or os.path.basename(home)
external = (f"/home/", f"/run/media/{user}/") if user else ("/home/",)

for path in dest.rglob("*"):
    if not path.is_file() or path.suffix not in (".ini", ".json"):
        continue
    # newline="" keeps CRLF files byte-identical outside the lines we drop.
    with path.open(encoding="utf-8", newline="") as fh:
        original = fh.read()
    text = original

    if home:
        text = text.replace(home + "/", "~/")

    # Multi-path values (vstpath, clap_path, ...) keep their generic entries;
    # a whole line is dropped only when a machine-specific path survives.
    if path.suffix == ".ini":
        kept = []
        for line in text.splitlines(keepends=True):
            body = line.rstrip("\r\n")
            if any(p in body for p in external) and not body.startswith((";", "#")):
                continue  # recent folders / drive shortcuts of this machine
            kept.append(line)
        text = "".join(kept)

    if text != original:
        with path.open("w", encoding="utf-8", newline="") as fh:
            fh.write(text)
PY

info "Custom config updated from $RES"
for f in reaper.ini reaper-themeconfig.ini reaper-extstate.ini reaper-kb.ini reapack.ini \
         reaper-screensets.ini reaper-menu.ini reaper-fxtags.ini BR.ini \
         'S&M.ini' 'S&M_Cyclactions.ini' sws-autocoloricon.ini ReaPack/registry.db; do
  [[ -f $DEST/$f ]] && printf '    %-26s %s bytes\n' "$f" "$(wc -c < "$DEST/$f")"
done
for d in Scripts ReaImGui Effects FXChains TrackTemplates ProjectTemplates UserPlugins; do
  [[ -d $DEST/$d ]] && printf '    %-26s %s files\n' "$d/" "$(find "$DEST/$d" -type f | wc -l)"
done
ok "Review the diff from the repo root, then commit: git diff --stat -- code/modules/Apps/reaper/configs/custom/"

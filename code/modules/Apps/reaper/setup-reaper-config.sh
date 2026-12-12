#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/gui-run.bash"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/elevate.bash"  # mq_sudo
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIGS="$HERE/configs"
RES="${REAPER_RESOURCE_PATH:-$HOME/.config/REAPER}"
STATE="$RES/.mosquitomarchy"
MANIFEST="$STATE/manifest"
BACKUP_ROOT="${REAPER_BACKUP_DIR:-$HERE/backups}"
BK="$BACKUP_ROOT/$(date +%Y-%m-%d_%H-%M-%S)-install"
TARGET="$RES/ColorThemes/Reapertips Theme – Omarchy.ReaperThemeZip"

MODE=install
FONTS=system
for a in "$@"; do
  case "$a" in
    --fonts=*) FONTS="${a#*=}" ;;
    --revert) MODE=revert ;;
  esac
done
case "$FONTS" in
  system|roboto|Roboto) FONT_NAME=Roboto ;;
  reapertips)           FONT_NAME='Fira Sans' ;;
  '')                   echo "Empty font choice" >&2; exit 1 ;;
  *)                    FONT_NAME="$FONTS" ;;
esac

if [[ $RES == "$HOME/.config/REAPER" ]] && command -v pgrep >/dev/null 2>&1 && pgrep -x reaper >/dev/null 2>&1; then
  echo "REAPER is running — close it before applying/restoring the config." >&2
  exit 1
fi

write_info() { # write_info <backup dir> <action>
  {
    printf 'REAPER config backup\n'
    printf 'action: %s\n' "$2"
    printf 'date: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    printf 'source: %s\n' "$RES"
  } >"$1/backup-info.txt"
}

backup_file() { # backup_file <absolute destination>
  local dst="$1" rel
  [[ -e $dst || -L $dst ]] || return 0
  rel="${dst#"$RES"/}"
  mkdir -p "$BK/$(dirname "$rel")"
  cp -a -- "$dst" "$BK/$rel"
}

track_rel() { # track_rel B|A <path relative to RES>
  grep -qxF "$1$2" "$MANIFEST" 2>/dev/null && return 0
  printf '%s%s\n' "$1" "$2" >>"$MANIFEST"
}

track_file() {
  local dst="$1" rel
  rel="${dst#"$RES"/}"
  [[ $dst == "$RES"/* ]] || return 0
  grep -qxF "B$rel" "$MANIFEST" 2>/dev/null && return 0
  grep -qxF "A$rel" "$MANIFEST" 2>/dev/null && return 0
  if [[ -e $dst || -L $dst ]]; then
    backup_file "$dst"
    track_rel B "$rel"
  else
    track_rel A "$rel"
  fi
}

set_ini() { # set_ini <key> <value>  (inside [reaper], one copy only)
  local ini="$RES/reaper.ini" key="$1" val="$2"
  [[ -f $ini ]] || return 0
  awk -v k="$key" -v v="$key=$val" '
    BEGIN { in_reaper = 0; seen = 0 }
    /^\[reaper\][[:space:]]*$/ {
      print; print v; in_reaper = 1; seen = 1; next
    }
    /^\[/ { in_reaper = 0 }
    index($0, k "=") == 1 { next }
    { print }
    END { if (!seen) print v }
  ' "$ini" >"$ini.mosq-tmp" && cat "$ini.mosq-tmp" >"$ini" && rm -f "$ini.mosq-tmp"
}

del_ini() { # del_ini <key>
  [[ -f $RES/reaper.ini ]] || return 0
  sed -i "/^$1=/d" "$RES/reaper.ini"
}

revert() {
  if [[ ! -f $MANIFEST ]]; then
    echo "Nothing to restore: no REAPER config backup was recorded." >&2
    echo "Install the config with P in Setup first." >&2
    exit 1
  fi

  local restore_bk="$BACKUP_ROOT/$(date +%Y-%m-%d_%H-%M-%S)-before-restore"
  mkdir -p "$restore_bk"
  if [[ -f $RES/reaper.ini ]]; then
    cp -a -- "$RES/reaper.ini" "$restore_bk/reaper.ini"
  fi
  write_info "$restore_bk" "before-restore"
  echo "Current config saved to $restore_bk/reaper.ini"

  local line rel d src restored=0
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    rel="${line:1}"
    case "$line" in
      A*) # created by the install: nothing to put back, just remove it
        if [[ $rel == reaper.ini ]]; then
          continue
        fi
        if [[ -e $RES/$rel || -L $RES/$rel ]]; then
          rm -f -- "$RES/$rel"
          restored=$((restored + 1))
        fi
        ;;
      B*) # the oldest install backup is the true pre-install file
        src=""
        for d in "$BACKUP_ROOT"/*-install; do
          [[ -d $d ]] || continue
          if [[ -e $d/$rel || -L $d/$rel ]]; then src="$d/$rel"; break; fi
        done
        if [[ -n $src ]]; then
          mkdir -p "$(dirname "$RES/$rel")"
          cp -a -- "$src" "$RES/$rel"
          restored=$((restored + 1))
        fi
        ;;
    esac
  done <"$MANIFEST"

  local cur
  cur="$(sed -n 's/^lastthemefn5=//p' "$RES/reaper.ini" 2>/dev/null | tail -1)"
  if [[ $cur == *"/ColorThemes/Reapertips Theme – "* && ! -f $cur ]]; then
    del_ini lastthemefn5
  fi
  cur="$(sed -n 's/^splashimage=//p' "$RES/reaper.ini" 2>/dev/null | tail -1)"
  if [[ $cur == "$RES/splash.png" && ! -f $cur ]]; then
    del_ini splashimage
  fi

  if [[ -f $STATE/fonts-added ]]; then
    local f
    while IFS= read -r f; do
      [[ -n $f ]] && rm -f -- "$f"
    done <"$STATE/fonts-added"
    command -v fc-cache >/dev/null 2>&1 && fc-cache -f >/dev/null || true
  fi

  rm -f -- "$STATE"/reapertips-base*.ReaperThemeZip "$STATE/libSwell-base.colortheme" \
    "$STATE/font-mode" "$MANIFEST" "$STATE/fonts-added"

  echo "Restored $restored file(s). Backups: $BACKUP_ROOT"
  echo "Launch REAPER from the launcher (or: ~/.local/bin/reaper-launch)."
}

if [[ $MODE == revert ]]; then
  revert
  exit 0
fi

shopt -s nullglob
archives=("$CONFIGS"/[Rr]eapertips*Theme*.zip)
if (( ${#archives[@]} == 0 )); then
  downloaded=("$HOME"/Downloads/[Rr]eapertips*Theme*.zip)
  if (( ${#downloaded[@]} )); then
    newest="$(printf '%s\n' "${downloaded[@]}" | sort -V | tail -1)"
    mkdir -p "$CONFIGS"
    cp -f -- "$newest" "$CONFIGS/"
    echo "Copied theme archive from Downloads: $(basename "$newest")"
    archives=("$CONFIGS"/[Rr]eapertips*Theme*.zip)
  fi
fi
shopt -u nullglob
if (( ${#archives[@]} == 0 )); then
  echo "No Reapertips theme archive found." >&2
  echo "Put 'Reapertips Theme v*.zip' in ~/Downloads (or in $CONFIGS) and retry." >&2
  exit 1
fi
ARCHIVE="$(printf '%s\n' "${archives[@]}" | sort -V | tail -1)"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
unzip -q "$ARCHIVE" -d "$TMP"

THEME_DARK="$(find "$TMP" -type f -path '*/02_Theme/Theme Variations/*Purple*.ReaperThemeZip' -print -quit)"
[[ -n $THEME_DARK ]] || THEME_DARK="$(find "$TMP" -type f -path '*/02_Theme/*Purple*.ReaperThemeZip' -print -quit)"
[[ -n $THEME_DARK ]] || { echo "The archive has no Purple ReaperThemeZip in 02_Theme/" >&2; exit 1; }
THEME_LIGHT="$(find "$TMP" -type f -path '*/02_Theme/Theme Variations/*– Light.ReaperThemeZip' -print -quit)"

FONTDIR="$(find "$TMP" -type d -path '*/01_Install these fonts' -print -quit)"
TOOLBAR="$(find "$TMP" -type d -path '*/04_Toolbar Icons/other colors/purple' -print -quit)"
COLORTHEME="$(find "$TMP" -type f -path '*/03_Extras/Linux Colortheme/libSwell-user.colortheme' -print -quit)"
SPLASH="$(find "$TMP" -type f -path '*/03_Extras/REAPER 7 Splash Screens/Mac/Reapertips_Splash-01_small.png' -print -quit)"
[[ -n $SPLASH ]] || SPLASH="$(find "$TMP" -type f -name Reapertips_Splash-01_small.png -print -quit)"
[[ -n $SPLASH ]] || SPLASH="$(find "$TMP" -type f -path '*/03_Extras/REAPER 7 Splash Screens/Mac/Reapertips_Splash-01.png' -print -quit)"
[[ -n $SPLASH ]] || SPLASH="$(find "$TMP" -type f -name Reapertips_Splash-01.png -print -quit)"

mkdir -p "$STATE" "$RES/ColorThemes" "$RES/Data/toolbar_icons/150" "$RES/Data/toolbar_icons/200" "$HOME/.local/bin" "$BACKUP_ROOT"

track_file "$RES/reaper.ini"

echo "== 1/7 LSP plugins =="
if mq_sudo pacman -S --needed --noconfirm \
    lsp-plugins lsp-plugins-clap lsp-plugins-vst3 lsp-plugins-vst lsp-plugins-lv2; then
  echo "LSP plugins ready (VST2/VST3/CLAP/LV2)."
else
  echo "WARNING: LSP plugins could not be installed (offline?). The theme still goes in." >&2
fi

echo "== 2/7 ReaPack + SWS ="
bash "$HERE/reaper-addons.bash" install "$RES/UserPlugins" || true

echo "== 3/7 Fonts ($FONT_NAME) =="
if [[ -d $FONTDIR ]]; then
  mkdir -p "$HOME/.local/share/fonts"
  for f in "$FONTDIR"/*.ttf; do
    [[ -f $f ]] || continue
    dst="$HOME/.local/share/fonts/$(basename "$f")"
    [[ -e $dst ]] || printf '%s\n' "$dst" >>"$STATE/fonts-added"
    cp -f -- "$f" "$dst"
  done
  command -v fc-cache >/dev/null 2>&1 && fc-cache -f "$HOME/.local/share/fonts" >/dev/null || true
  echo "Installed the bundled fonts (Fira Sans, Roboto)."
fi

if [[ $FONT_NAME == Roboto ]] \
   && ! fc-match 'Roboto:style=Regular' -f '%{family}\n' 2>/dev/null | grep -qx Roboto; then
  mkdir -p "$HOME/.local/share/fonts"
  curl -fsSL --max-time 60 -o "$HOME/.local/share/fonts/Roboto.ttf" \
    'https://raw.githubusercontent.com/google/fonts/main/ofl/roboto/Roboto%5Bwdth%2Cwght%5D.ttf' || true
  command -v fc-cache >/dev/null 2>&1 && fc-cache -f "$HOME/.local/share/fonts" >/dev/null || true
fi

echo "== 4/7 Custom config (backup first) =="
echo "The newest Reapertips Theme v*.zip in ~/Downloads is copied into $CONFIGS"
echo "automatically — no bootstrap needed. It is not shipped with the repo."
CUSTOM="$CONFIGS/custom"
if [[ -d $CUSTOM ]]; then
  applied=0
  while IFS= read -r -d '' src; do
    rel="${src#"$CUSTOM"/}"
    dst="$RES/$rel"
    backup_file "$dst"
    mkdir -p "$(dirname "$dst")"
    cp -a -- "$src" "$dst"
    case "$dst" in
      *.ini|*.json) sed -i "s|~/|$HOME/|g" "$dst" ;;
    esac
    applied=$((applied + 1))
  done < <(find "$CUSTOM" \( -type f -o -type l \) ! -name .gitkeep ! -name README.md -print0)
  echo "Applied $applied file(s) from configs/custom/."
else
  echo "No configs/custom/ folder — theme assets only."
fi

echo "== 5/7 Theme (dark/light) + Linux window colours =="
mkdir -p "$BK"
write_info "$BK" install
cp -f -- "$THEME_DARK" "$STATE/reapertips-base-dark.ReaperThemeZip"
if [[ -n $THEME_LIGHT ]]; then
  cp -f -- "$THEME_LIGHT" "$STATE/reapertips-base-light.ReaperThemeZip"
fi
printf '%s\n' "$FONT_NAME" >"$STATE/font-mode"
if [[ -f $COLORTHEME ]]; then
  [[ -f $STATE/libSwell-base.colortheme ]] || cp -f -- "$COLORTHEME" "$STATE/libSwell-base.colortheme"
fi
track_file "$TARGET"
track_file "$RES/libSwell-user.colortheme"
bash "$HERE/reaper-theme-apply"
echo "Theme: $TARGET (applied once)"

echo "== 6/7 Toolbar icons + splash =="
if [[ -d $TOOLBAR ]]; then
  for f in "$TOOLBAR"/*; do
    [[ -f $f ]] || continue
    dst="$RES/Data/toolbar_icons/$(basename "$f")"
    track_file "$dst"
    cp -f -- "$f" "$dst"
  done
  for d in 150 200; do
    [[ -d $TOOLBAR/$d ]] || continue
    for f in "$TOOLBAR/$d"/*; do
      [[ -f $f ]] || continue
      dst="$RES/Data/toolbar_icons/$d/$(basename "$f")"
      track_file "$dst"
      cp -f -- "$f" "$dst"
    done
  done
  echo "Toolbar icons: $RES/Data/toolbar_icons/"
fi
if [[ -f $SPLASH ]]; then
  track_file "$RES/splash.png"
  cp -f -- "$SPLASH" "$RES/splash.png"
  echo "Splash: $RES/splash.png"
fi

echo "== 7/7 REAPER settings =="
mkdir -p "$RES"
touch "$RES/reaper.ini"
set_ini lastthemefn5 "$TARGET"
if [[ -f $SPLASH ]]; then
  set_ini splash 1
  set_ini splashimage "$RES/splash.png"
fi

mkdir -p "$HOME/Music/Reaper/Temp/Recordings" "$HOME/Music/Reaper/Temp/ReaPeaks"

echo "Backup: $BK"
echo "Recording/peak folders ready: $HOME/Music/Reaper/Temp"
echo "Done. Launch REAPER from the launcher (or: ~/.local/bin/reaper-launch)."

#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export GUI_RUN_EXEC=1
export XDG_DATA_HOME="$TMP/xdg-data"
export XDG_CONFIG_HOME="$TMP/xdg-config"
export XDG_STATE_HOME="$TMP/xdg-state"
fails=0
check(){ # description expected actual
  if [[ $3 == "$2" ]]; then
    echo "  ✓ $1"
  else
    echo "  ✗ $1: got '$3', want '$2'" >&2
    fails=1
  fi
}

# ── marker_strip ──────────────────────────────────────────────────────────
# shellcheck source=../lib/marker-strip.bash
source "$ROOT/code/lib/marker-strip.bash"
mf="$TMP/markers.txt"
printf 'top\n-- >>> block >>>\nbroken line\n-- >>> next block >>>\nbottom\n' >"$mf"
chmod 640 "$mf"
rc=0
marker_strip "$mf" '-- >>> block >>>' '-- <<< block <<<' 2>/dev/null || rc=$?
check "unterminated block cut to next boundary" 0 "$rc"
check "block and its broken line removed" 'top
-- >>> next block >>>
bottom' "$(cat "$mf")"
check "marker strip preserves permissions" 640 "$(stat -c %a "$mf")"

printf 'top\n-- >>> block >>>\nonly start\n' >"$mf"
before="$(cat "$mf")"
rc=0
marker_strip "$mf" '-- >>> block >>>' '-- <<< block <<<' 2>/dev/null || rc=$?
check "unterminated block without boundary fails" 1 "$rc"
check "failed marker strip leaves file untouched" "$before" "$(cat "$mf")"

# ── fix-hyprland-autofocus ────────────────────────────────────────────────
cfg="$TMP/hypr-cfg"
mkdir -p "$cfg/hypr" "$TMP/bin"
cat >"$TMP/bin/hyprctl" <<'SH'
#!/bin/sh
if [ "${1:-}" = configerrors ]; then exit 0; fi
exit 0
SH
cat >"$TMP/bin/luac" <<'SH'
#!/bin/sh
exit 0
SH
chmod +x "$TMP/bin/hyprctl" "$TMP/bin/luac"
printf '%s\n' '-- config' >"$cfg/hypr/hyprland.lua"
chmod 640 "$cfg/hypr/hyprland.lua"
PATH="$TMP/bin:$PATH" XDG_CONFIG_HOME="$cfg" bash "$ROOT/code/modules/Fixes/fix-hyprland-autofocus.sh" apply >/dev/null
grep -q '>>> mosquito-no-autofocus >>>' "$cfg/hypr/hyprland.lua"
check "autofocus apply preserves config mode" 640 "$(stat -c %a "$cfg/hypr/hyprland.lua")"
PATH="$TMP/bin:$PATH" XDG_CONFIG_HOME="$cfg" bash "$ROOT/code/modules/Fixes/fix-hyprland-autofocus.sh" --remove >/dev/null
check "autofocus remove restores config" '-- config' "$(cat "$cfg/hypr/hyprland.lua")"
printf '%s\n' '-- config' '-- >>> mosquito-no-autofocus >>>' 'no end and no boundary' >"$cfg/hypr/hyprland.lua"
before="$(cat "$cfg/hypr/hyprland.lua")"
rc=0
PATH="$TMP/bin:$PATH" XDG_CONFIG_HOME="$cfg" bash "$ROOT/code/modules/Fixes/fix-hyprland-autofocus.sh" apply >/dev/null 2>&1 || rc=$?
check "autofocus refuses malformed markers" 1 "$rc"
check "autofocus leaves malformed file untouched" "$before" "$(cat "$cfg/hypr/hyprland.lua")"

# ── fix-ableton-fullscreen ────────────────────────────────────────────────
ahome="$TMP/ableton-home"
mkdir -p "$ahome/.local/bin" "$ahome/.local/share/applications"
printf '#!/bin/sh\n' >"$ahome/.local/bin/ableton-live"
chmod +x "$ahome/.local/bin/ableton-live"
desk="$ahome/.local/share/applications/io.github.shibco.ableton-linux.auz.desktop"
cat >"$desk" <<'DESK'
[Desktop Entry]
Name=Ableton Live
Exec=/home/other/.local/bin/ableton-live %U
DESK
HOME="$ahome" XDG_DATA_HOME="$ahome/.local/share" bash "$ROOT/code/modules/Fixes/fix-ableton-fullscreen.sh" apply >/dev/null
[[ -x $ahome/.local/bin/ableton-live-fx ]]
grep -qF "Exec=$ahome/.local/bin/ableton-live-fx %U" "$desk"
HOME="$ahome" XDG_DATA_HOME="$ahome/.local/share" bash "$ROOT/code/modules/Fixes/fix-ableton-fullscreen.sh" remove >/dev/null
grep -qF "Exec=$ahome/.local/bin/ableton-live %U" "$desk"
[[ ! -e $ahome/.local/bin/ableton-live-fx ]]

# ── tweak-wine-theme ──────────────────────────────────────────────────────
whome="$TMP/wine-home"
wstate="$TMP/wine-state"
wcfg="$TMP/wine-cfg"
mkdir -p "$whome/.wine/drive_c" "$wstate/omarchy/current/theme" "$wcfg"
printf 'mode = "light"\n' >"$wstate/omarchy/current/theme/colors.toml"
cat >"$whome/.wine/user.reg" <<'REG'
WINE REGISTRY Version 2
[Control Panel\\Colors] 1700000000
"ButtonFace"="10 10 10"
"Window"="10 10 10"
REG
chmod 640 "$whome/.wine/user.reg"
orig_reg="$(cat "$whome/.wine/user.reg")"
HOME="$whome" XDG_STATE_HOME="$wstate" XDG_CONFIG_HOME="$wcfg" \
  bash "$ROOT/code/modules/Tweaks/tweak-wine-theme.sh" --quiet
grep -qF '"ButtonFace"="245 245 245"' "$whome/.wine/user.reg"
check "wine theme apply preserves user.reg mode" 640 "$(stat -c %a "$whome/.wine/user.reg")"
[[ -x $wcfg/omarchy/hooks/theme-set.d/wine-theme ]]
[[ -f $wstate/mosquitomarchy/wine-theme/mode ]]
HOME="$whome" XDG_STATE_HOME="$wstate" XDG_CONFIG_HOME="$wcfg" \
  bash "$ROOT/code/modules/Tweaks/tweak-wine-theme.sh" --remove >/dev/null
check "wine theme remove restores user.reg" "$orig_reg" "$(cat "$whome/.wine/user.reg")"
[[ ! -e $wcfg/omarchy/hooks/theme-set.d/wine-theme ]]

# ── colors-unifier marker ranges ──────────────────────────────────────────
python3 - "$ROOT/code/modules/Tweaks/colors-unifier.py" <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location("colors_unifier", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
text = "a\n" + mod.BEGIN + "\nno end\n"
span = mod.find_block_span(text, mod.BEGIN, mod.END)
assert span is not None
b, e = span
assert text[b:e] == mod.BEGIN + "\n", (b, e, text[b:e])
PY

# ── setup-mosquitomarchy-update XDG config ────────────────────────────────
uhome="$TMP/update-home"
ucfg="$TMP/update-cfg"
mkdir -p "$uhome" "$ucfg"
HOME="$uhome" XDG_CONFIG_HOME="$ucfg" \
  bash "$ROOT/code/main tui/update/setup-mosquitomarchy-update.sh" -y >/dev/null 2>&1
[[ -x $ucfg/omarchy/hooks/post-boot.d/zzz-mosquitomarchy-update-check ]]
[[ -x $ucfg/omarchy/hooks/post-update.d/zzz-mosquitomarchy-plugin-clones ]]
[[ ! -e $uhome/.config/omarchy/hooks/post-boot.d/zzz-mosquitomarchy-update-check ]]

# ── TUI menu script: XDG config + permissions ─────────────────────────────
mhome="$TMP/menu-home"
mcfg="$TMP/menu-cfg"
mkdir -p "$mhome" "$mcfg/omarchy/extensions"
mfile="$mcfg/omarchy/extensions/omarchy-menu.jsonc"
printf '{\n  "trigger.other": {\n    "label": "Other"\n  }\n}\n' >"$mfile"
chmod 640 "$mfile"
HOME="$mhome" XDG_CONFIG_HOME="$mcfg" bash "$ROOT/code/modules/TUIs/setup-basalt-menu.sh" >/dev/null 2>&1
grep -q 'trigger.system.basalt' "$mfile"
check "menu script apply preserves menu mode" 640 "$(stat -c %a "$mfile")"
HOME="$mhome" XDG_CONFIG_HOME="$mcfg" bash "$ROOT/code/modules/TUIs/setup-basalt-menu.sh" --remove >/dev/null 2>&1
[[ $(grep -c 'trigger.system.basalt' "$mfile" || true) == 0 ]]
python3 - "$mfile" <<'PY'
import json, re, sys
t = open(sys.argv[1], encoding="utf-8").read()
t = re.sub(r'^\s*//[^\n]*', '', t, flags=re.M)
json.loads(t)
PY

# ── fix-omarchy-menu: exact shell.json replacement + current launcher key ──
ohome="$TMP/omarchy-home"
ocfg="$TMP/omarchy-cfg"
obins="$TMP/omarchy-bins"
mkdir -p "$ohome" "$obins" "$ocfg/omarchy/plugins/custom.menu" "$ocfg/omarchy/extensions"
cat >"$ocfg/omarchy/plugins/custom.menu/manifest.json" <<'JSON'
{"id":"custom.menu","clonedFrom":"omarchy.menu"}
JSON
printf '{\n  "bar": {"layout": {"right": [{"id": "custom.menu"}]}}\n}\n' >"$ocfg/omarchy/shell.json"
printf '{\n  // comment\n  "setup.mosquito.manager": {"label": "mosquitOmarchy"},\n}\n' >"$ocfg/omarchy/extensions/omarchy-menu.jsonc"
cat >"$obins/omarchy" <<'SH'
#!/bin/sh
case "$1 ${2:-} ${3:-}" in
  "plugin remove custom.menu"*) exit 0 ;;
  "plugin enable omarchy.menu"*) exit 0 ;;
  "restart shell "*) exit 0 ;;
  "shell shell ping"*) exit 0 ;;
esac
exit 0
SH
cat >"$obins/omarchy-shell" <<'SH'
#!/bin/sh
exit 0
SH
cat >"$obins/sleep" <<'SH'
#!/bin/sh
exit 0
SH
chmod +x "$obins/omarchy" "$obins/omarchy-shell" "$obins/sleep"
HOME="$ohome" XDG_CONFIG_HOME="$ocfg" PATH="$obins:$PATH" \
  bash "$ROOT/code/modules/Fixes/fix-omarchy-menu.sh" >/dev/null 2>&1
check "menu fix rewrites clone id exactly" '"omarchy.menu"' \
  "$(jq -r '.bar.layout.right[0].id' "$ocfg/omarchy/shell.json" | sed 's/^/"/; s/$/"/')"
ls "$ocfg/omarchy/shell.json".bak.fix-menu-* >/dev/null
grep -q '"setup.mosquito.manager"' "$ocfg/omarchy/extensions/omarchy-menu.jsonc"

# ── fix-reaper-cursors: pinned checksum rejection ─────────────────────────
rbin="$TMP/reaper-bin"
rhome="$TMP/reaper-home"
mkdir -p "$rbin" "$rhome"
cat >"$rbin/curl" <<'SH'
#!/bin/sh
out=""
while [ $# -gt 0 ]; do
  if [ "$1" = -o ]; then out="$2"; shift 2; else shift; fi
done
printf 'tampered\n' > "$out"
SH
chmod +x "$rbin/curl"
rc=0
HOME="$rhome" PATH="$rbin:$PATH" bash "$ROOT/code/modules/Fixes/fix-reaper-cursors.sh" --apply \
  >"$TMP/reaper.log" 2>&1 || rc=$?
check "reaper cursor shim rejects bad checksum" 1 "$rc"
grep -q 'Checksum mismatch' "$TMP/reaper.log"
[[ ! -e $rhome/.local/lib/reaper-cursors/libgdk_pixbuf-2.0.so.0.4200.12 ]]

# ── touchpad: Lua escaping + mode preservation ────────────────────────────
if [[ -d /usr/share/omarchy ]]; then
  thome="$TMP/touchpad-home"
  tcfg="$TMP/touchpad-cfg"
  tbin="$TMP/touchpad-bin"
  mkdir -p "$thome" "$tcfg/hypr" "$tbin"
  printf -- '-- config\n' >"$tcfg/hypr/hyprland.lua"
  chmod 640 "$tcfg/hypr/hyprland.lua"
  cat >"$tbin/hyprctl" <<'SH'
#!/bin/sh
exit 0
SH
  chmod +x "$tbin/hyprctl"
  HOME="$thome" XDG_CONFIG_HOME="$tcfg" PATH="$tbin:$PATH" \
    TOUCHPAD_NAME='pad "one"\x' KINETIC_SCROLL_ENABLED=0 \
    bash "$ROOT/code/modules/Plugins/touchpad/touchpad.sh" -y >/dev/null 2>&1
  grep -qF 'name = "pad \"one\"\\x",' "$tcfg/hypr/touchpad.lua"
  check "touchpad apply preserves hyprland.lua mode" 640 "$(stat -c %a "$tcfg/hypr/hyprland.lua")"
  HOME="$thome" XDG_CONFIG_HOME="$tcfg" PATH="$tbin:$PATH" \
    bash "$ROOT/code/modules/Plugins/touchpad/touchpad.sh" --remove >/dev/null 2>&1
  [[ ! -e $tcfg/hypr/touchpad.lua ]]
  check "touchpad remove preserves hyprland.lua mode" 640 "$(stat -c %a "$tcfg/hypr/hyprland.lua")"
fi

if ((fails)); then
  echo "test-audit-p1-fixes: FAILED" >&2
  exit 1
fi
echo "test-audit-p1-fixes: ok"

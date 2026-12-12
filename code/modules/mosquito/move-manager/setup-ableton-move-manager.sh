#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/gui-run.bash"  # gui-run: reopen in a terminal when launched from a file manager
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/elevate.bash"  # mq_sudo: native pkexec prompt when not root
set -euo pipefail
[[ -f "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/go-build-env.bash" ]] && source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/go-build-env.bash"  # contained Go caches (no ~/go)

export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:-mscoree,mshtml=}"

_waited_close=0
wait_any_key_close() {
  (( _waited_close )) && return 0
  _waited_close=1
  [[ -t 0 && -z ${GUI_RUN_EXEC:-} ]] || return 0
  printf '\n  ✓ Press a key to close this window.\n'
  read -r -n1 2>/dev/null || true
  printf '\r\033[K\n' 2>/dev/null || true
}
trap wait_any_key_close EXIT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

info() { echo -e "\033[1;34m==>\033[0m $*"; }
ok()   { echo -e "\033[1;32m  ✓\033[0m $*"; }
warn() { echo -e "\033[1;33m  !\033[0m $*"; }
err()  { echo -e "\033[1;31m  ✗\033[0m $*" >&2; }

if [[ $EUID -eq 0 && -n ${SUDO_USER:-} ]]; then
  REAL_USER="$SUDO_USER"
else
  REAL_USER="${USER:-$(id -un)}"
fi
REAL_HOME="$(getent passwd "$REAL_USER" | cut -d: -f6 || true)"
REAL_HOME="${REAL_HOME:-$HOME}"

BIN_DIR="$REAL_HOME/.local/bin"
MENU_DIR="$REAL_HOME/.config/omarchy/extensions"
MENU="$MENU_DIR/omarchy-menu.jsonc"
MENU_START="// >>> mosquitOmarchy - ableton-move-manager (managed by setup-ableton-move-manager.sh)"
MENU_END="// <<< mosquitOmarchy - ableton-move-manager (managed by setup-ableton-move-manager.sh)"
LEGACY_MENU_START="// >>> Omarchy_Custom_Scripts - ableton-move-converter (managed by setup-ableton-move-manager.sh)"
LEGACY_MENU_END="// <<< Omarchy_Custom_Scripts - ableton-move-converter (managed by setup-ableton-move-manager.sh)"
LEGACY_MENU_START2="// >>> Omarchy_Custom_Scripts - managed by setup-move-session.sh"
LEGACY_MENU_END2="// <<< Omarchy_Custom_Scripts - managed by setup-move-session.sh"
UDEV_SRC="$SCRIPT_DIR/99-ableton-move.rules"
UDEV_DST="/etc/udev/rules.d/99-ableton-move.rules"
CHROMIUM_POLICY_SRC="$SCRIPT_DIR/99-ableton-move-chromium-policy.json"
CHROMIUM_POLICY_DIRS=(
  /etc/chromium/policies/managed
  /etc/opt/chrome/policies/managed
  /etc/opt/edge/policies/managed
  /etc/brave/policies/managed
)
chromium_policy_installed(){
  local d
  for d in "${CHROMIUM_POLICY_DIRS[@]}"; do
    [[ -f $d/ableton-move.json ]] && return 0
  done
  return 1
}
SUDOERS_DST="/etc/sudoers.d/mosquito-move-manager-ydotoold"
LEGACY_DESKTOP="$REAL_HOME/.local/share/applications/move-session.desktop"
WEBAPP_ICON_SRC="$SCRIPT_DIR/move-manager-icon.png"
WEBAPP_ICON_DST="$REAL_HOME/.local/share/icons/hicolor/256x256/apps/ableton-move-manager.png"
MOVE_DIR="$REAL_HOME/Music/Ableton Move Projects"
if [[ -f "$REAL_HOME/.config/move-session/prefs" ]]; then
  source "$REAL_HOME/.config/move-session/prefs" || true
  [[ -n ${MOVE_PROJECTS_DIR:-} ]] && MOVE_DIR="$MOVE_PROJECTS_DIR"
fi

if [[ ! -d /usr/share/omarchy ]]; then
  echo "This script is meant for Omarchy." >&2
  exit 1
fi

REMOVE=false
YES=0
STATUS_ONLY=0
usage() {
  cat <<USAGE_EOF
Usage: $0 [options]

  (no option)          interactive menu (install / uninstall / status / quit)
  -y, --yes            non-interactive install (idempotent)
  --uninstall, --remove  remove the menu entry + udev rule + browser policy + ydotool NOPASSWD (binaries stay)
  --status             show the current state, modify nothing
  -h, --help           this help

  The udev rule + browser policy + ydotool NOPASSWD rule require root: run with 'sudo bash $0' (or '$0' options).
USAGE_EOF
}
while (($#)); do
  case "$1" in
    -y|--yes) YES=1 ;;
    --uninstall|--remove) REMOVE=true ;;
    --status) STATUS_ONLY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) err "Unknown option: $1 (see -h)"; exit 1 ;;
  esac
  shift
done

do_status() {
  local b
  echo
  info "mosquito Move Manager — status"
  for b in mosquito-move-manager mosquito-move-manager-tui \
           lib-move-manager-core.sh move-bundle-to-midi move-bundle-to-als \
           move-udev-refresh move-manager-webapp; do
    if [[ -x $BIN_DIR/$b ]]; then
      local v
      v=$("$BIN_DIR/$b" --version 2>/dev/null | head -1) || v=""
      ok "$b -> $BIN_DIR/$b${v:+ ($v)}"
    else
      warn "$b -> not deployed ($BIN_DIR/$b)"
    fi
  done
  if [[ -f $BIN_DIR/bwpreset-converter/convert_bw_kit.py ]]; then
    ok "Bitwig preset converter: $BIN_DIR/bwpreset-converter/"
  else
    warn "Bitwig preset converter not deployed ($BIN_DIR/bwpreset-converter/) — Bitwig .bwpreset conversion disabled"
  fi
  if [[ -d $MOVE_DIR ]]; then
    ok "projects folder: $MOVE_DIR"
  else
    warn "projects folder missing: $MOVE_DIR (created on install)"
  fi
  if [[ -f /etc/udev/rules.d/99-ableton-move.rules ]]; then
    ok "udev rule installed: /etc/udev/rules.d/99-ableton-move.rules"
  else
    warn "udev rule not installed (requires root: sudo bash $0)"
  fi
  if chromium_policy_installed; then
    ok "browser policy installed (no 'Keep?' prompt on Move Manager downloads)"
  else
    warn "browser policy not installed (requires root: sudo bash $0)"
  fi
  if [[ -f $SUDOERS_DST ]]; then
    ok "ydotoold NOPASSWD rule installed: $SUDOERS_DST (Bitwig direct-open works from the TUI)"
  else
    warn "ydotoold NOPASSWD rule not installed (requires root: sudo bash $0) — Bitwig direct-open falls back to a bare launch"
  fi
  if [[ -f $WEBAPP_ICON_DST ]]; then
    ok "webapp icon installed: $WEBAPP_ICON_DST"
  else
    warn "webapp icon not installed ($WEBAPP_ICON_DST) — Move Manager launcher falls back to a generic icon"
  fi
  if [[ -f $REAL_HOME/.config/move-session/prefs ]]; then
    ok "prefs: $(grep -v '^#' "$REAL_HOME/.config/move-session/prefs" | tr '\n' ' ')"
  else
    ok "prefs: none yet (created at first session)"
  fi
  echo
}

step_main_menu() {
  local choice installed=0
  [[ -x $BIN_DIR/mosquito-move-manager ]] && installed=1
  echo
  echo "   What to do ?"
  if (( installed )); then
    echo "    1) Re-install / update (already deployed)"
  else
    echo "    1) Install mosquito Move Manager"
  fi
  echo "    2) Uninstall (menu entry + udev rule + chromium policy + ydotool NOPASSWD; binaries stay)"
  echo "    3) Status"
  echo "    4) Quit"
  echo
  read -rp "   Choice [1-4] : " choice || choice=""
  case "$choice" in
    1) return 0 ;;                # normal installation flow
    2) remove_menu; remove_udev; remove_chromium_policy; remove_ydotoold_nopasswd; remove_confirm_plugin; echo; info "Uninstall complete: menu entry + udev rule + chromium policy + ydotool NOPASSWD + confirm overlay removed."; echo "  The binaries stay in $BIN_DIR (mosquito-move-manager (+ -tui/lib-move-manager-core.sh, -features.sh), move-bundle-to-midi, move-bundle-to-als, move-udev-refresh, move-manager-webapp)."; exit 0 ;;
    3) do_status; exit 0 ;;
    4) echo "Bye."; exit 0 ;;
    q|Q) echo "Bye."; exit 0 ;;
    *) warn "Invalid choice — we continue the installation."; return 0 ;;
  esac
}

touch_baseline_dirs() {
  mkdir -p "$MOVE_DIR/ablbundle" "$MOVE_DIR/als" "$MOVE_DIR/bwproject" "$MOVE_DIR/bwproject/midi" "$MOVE_DIR/Presets"
}

deploy_bin() {
  local name="$1" src dst
  [[ -n ${1:-} ]] || return 0
  src="$SCRIPT_DIR/$name"
  dst="$BIN_DIR/$name"
  if [[ ! -f $src ]]; then
    warn "$name not found in $SCRIPT_DIR — ignored."
    return 0
  fi
  if [[ -f $dst ]] && cmp -s "$src" "$dst"; then
    ok "$name already in place and up to date ($dst)"
    return 0
  fi
  cp "$src" "$dst"
  chmod +x "$dst"
  if head -1 "$dst" | grep -q python; then
    python3 -c "import ast,sys; ast.parse(open(sys.argv[1], encoding='utf-8').read())" "$dst" \
      || { err "Invalid syntax: $name"; return 1; }
  else
    bash -n "$dst" || { err "Invalid syntax: $name"; return 1; }
  fi
  ok "$name deployed ($dst)"
}

deploy_elevate() {
  local src="$SCRIPT_DIR/../../../lib/elevate.bash" dst="$BIN_DIR/elevate.bash"
  if [[ ! -f $src ]]; then
    warn "elevate.bash not found ($src) — mq_sudo falls back to sudo"
    return 0
  fi
  if [[ -f $dst ]] && cmp -s "$src" "$dst"; then
    ok "elevate.bash already in place and up to date ($dst)"
    return 0
  fi
  cp "$src" "$dst"
  chmod 0644 "$dst"
  ok "elevate.bash deployed ($dst)"
}

deploy_webapp_browser(){
  local exe="$SCRIPT_DIR/../../../lib/mosquitomarchy-webapp-browser" dst="$BIN_DIR/mosquitomarchy-webapp-browser"
  if [[ ! -f $exe ]]; then
    warn "webapp browser helper not found ($exe) — webapps fall back to Chrome."
    return 0
  fi
  chmod +x "$exe"
  ln -sfn "$exe" "$dst"
  ok "webapp browser helper linked ($dst)"
}

deploy_converter_resources() {
  local src="$SCRIPT_DIR/converter" dst="$BIN_DIR/converter"
  [[ -d $src ]] || { warn "converter/ resources not found in $SCRIPT_DIR — .ablpresetbundle step will be limited."; return 0; }
  mkdir -p "$dst"
  local f rel
  while IFS= read -r -d '' f; do
    rel="${f#$src/}"
    mkdir -p "$(dirname "$dst/$rel")"
    if [[ -f "$dst/$rel" ]] && cmp -s "$f" "$dst/$rel"; then
      continue
    fi
    cp "$f" "$dst/$rel"
  done < <(find "$src" -type f -print0)
  ok "converter resources deployed ($dst)"
}

deploy_bwpreset_converter() {
  local src="$SCRIPT_DIR/bwpreset-converter" dst="$BIN_DIR/bwpreset-converter"
  [[ -d $src ]] || { warn "bwpreset-converter/ not found in $SCRIPT_DIR — Bitwig .bwpreset conversion disabled."; return 0; }
  mkdir -p "$dst"
  local f rel
  while IFS= read -r -d '' f; do
    rel="${f#$src/}"
    mkdir -p "$(dirname "$dst/$rel")"
    if [[ -f "$dst/$rel" ]] && cmp -s "$f" "$dst/$rel"; then
      continue
    fi
    cp "$f" "$dst/$rel"
  done < <(find "$src" -type f -print0)
  if [[ -f $dst/convert_bw_kit.py ]]; then
    chmod +x "$dst/convert_bw_kit.py"
    python3 -c "import ast,sys; ast.parse(open(sys.argv[1], encoding='utf-8').read())" "$dst/convert_bw_kit.py" \
      || { err "Invalid syntax: bwpreset-converter/convert_bw_kit.py"; return 1; }
  fi
  ok "bwpreset-converter deployed ($dst)"
}

deploy_move_bitwig() {
  local src="$SCRIPT_DIR/move-bitwig" dst="$REAL_HOME/.local/share/mosquito-move-manager/move-bitwig"
  [[ -d $src ]] || { warn "move-bitwig/ not found in $SCRIPT_DIR — Bitwig Move integration skipped."; return 0; }
  mkdir -p "$dst"
  local f rel
  while IFS= read -r -d '' f; do
    rel="${f#$src/}"
    mkdir -p "$(dirname "$dst/$rel")"
    if [[ -f "$dst/$rel" ]] && cmp -s "$f" "$dst/$rel"; then
      continue
    fi
    cp "$f" "$dst/$rel"
  done < <(find "$src" -type f -print0)
  ok "move-bitwig sources deployed ($dst)"
}

deploy_native_bitwig() {
  local src="$SCRIPT_DIR/native-bitwig" dst="$REAL_HOME/.local/share/mosquito-move-manager/native-bitwig"
  [[ -d $src ]] || { warn "native-bitwig/ not found in $SCRIPT_DIR — native Bitwig route skipped."; return 0; }
  mkdir -p "$dst"
  local f rel
  while IFS= read -r -d '' f; do
    rel="${f#$src/}"
    mkdir -p "$(dirname "$dst/$rel")"
    if [[ -f "$dst/$rel" ]] && cmp -s "$f" "$dst/$rel"; then
      continue
    fi
    cp "$f" "$dst/$rel"
  done < <(find "$src" -type f -print0)
  ok "native Bitwig route deployed ($dst)"
}

configure_tracker_exclusion() {
  [[ $EUID -eq 0 ]] && return 0
  command -v gsettings >/dev/null 2>&1 || return 0
  local dir_name current
  dir_name="$(basename "$MOVE_DIR")"
  current=$(gsettings get org.freedesktop.Tracker3.Miner.Files ignored-directories 2>/dev/null) || return 0
  [[ $current == *"'$dir_name'"* ]] && { ok "Tracker already excludes $dir_name"; return 0; }
  local updated="${current%]}, '$dir_name']"
  if gsettings set org.freedesktop.Tracker3.Miner.Files ignored-directories "$updated" 2>/dev/null; then
    ok "Tracker/localsearch excluded from $dir_name (avoids a known libmodplug MIDI-parsing crash)"
  else
    warn "could not update Tracker's ignored-directories — MIDI exports may still trigger a localsearch-extractor crash (harmless to your files, just a system service restarting)"
  fi
}

build_and_deploy_tui() {
  if ! command -v go >/dev/null 2>&1; then
    warn "go not found — mosquito-move-manager-tui (Go/Bubble Tea) won't be built. The TUI is the ONLY interface, so the menu can't launch until it is. Install go (e.g. via mise, or sudo pacman -S go) and re-run this installer."
    return 0
  fi
  local tmp_out
  tmp_out="$(mktemp "$BIN_DIR/.mosquito-move-manager-tui.XXXXXX")"
  if ! (cd "$SCRIPT_DIR/tui-go" && go build -o "$tmp_out" .); then
    rm -f "$tmp_out"
    warn "mosquito-move-manager-tui build failed — the menu can't launch until it builds (re-run this installer after fixing the cause)."
    return 0
  fi
  chmod +x "$tmp_out"
  mv -f "$tmp_out" "$BIN_DIR/mosquito-move-manager-tui"
  ok "mosquito-move-manager-tui built and deployed ($BIN_DIR/mosquito-move-manager-tui)"
}

ensure_confirm_plugin() {
  local PLUG_DIR="$REAL_HOME/.config/omarchy/plugins"
  local SRC_DIR="$SCRIPT_DIR/omarchy-plugins/mosquito.move-manager"
  if [[ -d $SRC_DIR ]]; then
    mkdir -p "$PLUG_DIR/mosquito.move-manager"
    cp -a "$SRC_DIR/." "$PLUG_DIR/mosquito.move-manager/"
    ok "Omarchy overlay mosquito.move-manager installed/updated (module-owned Yes/No card)"
  elif [[ -d "$PLUG_DIR/mosquito.move-manager" ]]; then
    ok "Omarchy overlay mosquito.move-manager already present (repo source not found to re-sync from — kept as-is)"
  else
    warn "mosquito.move-manager sources not found — prompts will use the zenity fallback."
    return 0
  fi
  omarchy plugin enable mosquito.move-manager >/dev/null 2>&1 || true
  ok "Omarchy overlay mosquito.move-manager enabled (module-owned Yes/No card)"
}

remove_confirm_plugin() {
  omarchy plugin disable mosquito.move-manager >/dev/null 2>&1 || true
  rm -rf "$REAL_HOME/.config/omarchy/plugins/mosquito.move-manager"
  ok "Omarchy overlay mosquito.move-manager removed"
}

ensure_tui_float_windowrule() {
  local CONF="$REAL_HOME/.config/hypr/hyprland.lua"
  mkdir -p "$REAL_HOME/.config/hypr"
  touch "$CONF"
  HYPRLAND_CONFIG="$CONF" bash "$(dirname "${BASH_SOURCE[0]}")/../../../lib/hypr-tui.sh" \
    install "org.omarchy.mosquito-move-manager-tui" "move-manager-tui-setup" \
    || { warn "could not install the Move Manager TUI float rule"; return 1; }
  ok "Hyprland float rule for the TUI window installed/updated ($CONF)"
}

ensure_webapp_float_windowrule() {
  local CONF="$REAL_HOME/.config/hypr/hyprland.lua"
  mkdir -p "$REAL_HOME/.config/hypr"
  touch "$CONF"
  sed -i '/-- >>> move-manager-webapp-setup >>>/,/-- <<< move-manager-webapp-setup <<</d' "$CONF"
  cat >>"$CONF" <<'EOF'
-- >>> move-manager-webapp-setup >>> float & center the Move Manager webapp
-- (a Chromium --app= window titled "Move Manager") instead of tiling it at
-- some small grid fraction. Matches the Chromium family class with that page
-- title, so normal browser windows are unaffected. Monitor-relative size, so the
-- panel keeps the same footprint on any screen.
o.window({ class = "[cC]hrom.*", title = "^Move Manager" }, { float = true, center = true, size = { "monitor_w*0.72", "monitor_h*0.75" } })
-- <<< move-manager-webapp-setup <<<
EOF
  hyprctl reload >/dev/null 2>&1 || true
  ok "Hyprland float rule for the Move Manager webapp installed/updated ($CONF)"
}

remove_legacy_launcher() {
  if [[ -f $LEGACY_DESKTOP ]]; then
    rm -f "$LEGACY_DESKTOP"
    ok "Legacy launcher removed ($LEGACY_DESKTOP)"
  else
    ok "No legacy launcher left, nothing to remove."
  fi
}

remove_stale_binary() {
  if [[ -f "$BIN_DIR/move-session" ]]; then
    rm -f "$BIN_DIR/move-session"
    ok "Stale legacy binary removed ($BIN_DIR/move-session)"
  fi
  if [[ -f "$BIN_DIR/ableton-move-converter" ]]; then
    rm -f "$BIN_DIR/ableton-move-converter"
    ok "Stale legacy binary removed ($BIN_DIR/ableton-move-converter, renamed to mosquito-move-manager)"
  fi
  if [[ -f "$BIN_DIR/setup-ableton-move-converter.sh" ]]; then
    rm -f "$BIN_DIR/setup-ableton-move-converter.sh"
    ok "Stale legacy installer removed ($BIN_DIR/setup-ableton-move-converter.sh)"
  fi
}

FIX_JSONC=$(cat << 'PYEOF'
import json, re, sys, io
path = sys.argv[1]
data = io.open(path, encoding='utf-8').read()
data = re.sub(r'(?m)^[ \t]*//.*$', '', data)
data = re.sub(r'/\*.*?\*/', '', data, flags=re.S)
data = re.sub(r',(\s*[}\]])', r'\1', data)
try:
    json.loads(data)
    print("ok")
except Exception as e:
    sys.stderr.write("menu-not-json: %s\n" % e)
    sys.exit(1)
PYEOF
)

write_menu() {
  if [[ ! -f $MENU ]]; then return 0; fi
  local out
  out=$(python3 -c "$FIX_JSONC" "$MENU" 2>&1) || {
    warn "Invalid JSONC in $MENU (python said: $out)"
    return 1
  }
  ok "Menu $MENU valid"
  return 0
}

ensure_menu_readable() {
  [[ -f $MENU ]] || return 0
  chmod 644 "$MENU" 2>/dev/null || true
  if [[ $EUID -eq 0 ]]; then
    chown "$REAL_USER:$REAL_USER" "$MENU" 2>/dev/null || true
  fi
  if [[ -f $MENU.bak ]]; then
    chmod 644 "$MENU.bak" 2>/dev/null || true
    if [[ $EUID -eq 0 ]]; then
      chown "$REAL_USER:$REAL_USER" "$MENU.bak" 2>/dev/null || true
    fi
  fi
}

PURGE_LEGACY=$(cat << 'PYEOF'
import json, re, sys, io
path = sys.argv[1]
raw = io.open(path, encoding='utf-8').read()
data = re.sub(r'(?m)^[ \t]*//.*$', '', raw)
data = re.sub(r'/\*.*?\*/', '', data, flags=re.S)
data = re.sub(r',(\s*[}\]])', r'\1', data)
tree = json.loads(data)

MANAGED = "trigger.music.ableton-move-converter"
START_MARKER = sys.argv[2]
END_MARKER = sys.argv[3]

# Superseded entry points. Only these may be purged.
PROTECTED_PREFIXES = ("setup.",)
LEGACY_ACTIONS = (
    "vst-manager",
    "vst-install",
    "vst-converter",
    "mosquitomarchy-move-converter",
    "ableton-move-converter",
    "move-converter",
)
# The retired Trigger > Music entries. They normally disappear with this script's
# own managed block, but a menu written by an older version may carry them
# WITHOUT markers, in which case nothing else would ever clean them up. Matched
# by key, since their action (mosquito-move-manager) is the current one and so
# does not look legacy.
RETIRED_KEYS = (
    "trigger.music.ableton-move-converter",
    # The parent submenu: it was declared by this script solely to hold the entry
    # above, so removing the entry but leaving "trigger.music" behind would show
    # an empty Music submenu in the launcher.
    "trigger.music",
)

def is_ours(key, value):
    if key == MANAGED:
        return False
    if key.lower() in RETIRED_KEYS:
        return True
    k = key.lower()
    # Never delete a Setup-screen entry. Those belong to the mosquitomarchy TUI
    # setup ("Setup > mosquito > Move manager"), not to this purge.
    if k.startswith(PROTECTED_PREFIXES):
        return False
    if not isinstance(value, dict):
        return False
    # A legacy menu entry is one that still launches a SUPERSEDED binary. The
    # previous predicate matched on the word "move" appearing in the key or the
    # value, which also matched the current, perfectly valid
    # "setup.mosquito.move" entry (its description says "Ableton Move manager"
    # and its action runs mosquito-move-manager-tui). Running the setup
    # therefore deleted a menu entry that is supposed to exist, and a user
    # building from the repo ended up with no Move Manager in Setup. Match the
    # binary instead of the word.
    action = str(value.get("action", "")).lower()
    return any(a in action for a in LEGACY_ACTIONS)

def collect(node, path=()):
    out = []
    if isinstance(node, dict):
        for k, v in node.items():
            here = path + (k,)
            if is_ours(k, v):
                out.append(here)
            elif isinstance(v, (dict, list)):
                out.extend(collect(v, here))
    elif isinstance(node, list):
        for i, item in enumerate(node):
            if isinstance(item, (dict, list)):
                out.extend(collect(item, path + (i,)))
    return out

victims = collect(tree)

# Remove each victim from the ORIGINAL TEXT, by brace counting, instead of
# re-serialising the whole file. A json.dumps(indent=2) rewrite drops every
# comment in omarchy-menu.jsonc -- including the
# ">>> mosquitOmarchy - mosquitomarchy setup >>>" markers that
# mosquitomarchy-setup.sh uses to find and replace its own block. Once those
# markers are gone the next mosquitomarchy-setup run cannot strip its block and
# appends a second copy of every mosquito entry. Cutting only the offending
# object leaves the rest of the file, comments included, byte-for-byte intact.
def cut(text, key):
    m = re.search(r'"%s"\s*:\s*[\{\[]' % re.escape(key), text)
    if not m:
        return None
    open_ch = text[m.end() - 1]
    close_ch = '}' if open_ch == '{' else ']'
    depth = 0
    i = m.end() - 1
    end = None
    while i < len(text):
        c = text[i]
        if c == open_ch:
            depth += 1
        elif c == close_ch:
            depth -= 1
            if depth == 0:
                end = i + 1
                break
        i += 1
    if end is None:
        return None
    # Swallow the separating comma and, if the object was alone on its line,
    # the whole line and its indentation.
    while end < len(text) and text[end] in ' \t':
        end += 1
    if end < len(text) and text[end] == ',':
        end += 1
    else:
        # last entry in its object: eat a trailing comma BEFORE it instead
        j = m.start()
        while j > 0 and text[j - 1] in ' \t':
            j -= 1
        if j > 0 and text[j - 1] == ',':
            m = re.match(r',', text[j - 1:]) and m
            text = text[:j - 1] + text[j:]
            j = m.start()
    ls = text.rfind('\n', 0, m.start()) + 1
    if text[ls:m.start()].strip() == '':
        m_start = ls
    else:
        m_start = m.start()
    le = text.find('\n', end)
    le = len(text) if le == -1 else le + 1
    if text[end:le].strip() == '':
        pass
    else:
        le = end
    return text[:m_start] + text[le:]

out = raw
removed = 0
# `path` is the FILE path (sys.argv[1]) -- do not shadow it with the loop
# variable, or the io.open() below is handed a tuple instead of a filename.
for vpath in victims:
    for key in reversed(vpath):
        if not isinstance(key, str):
            continue
        new = cut(out, key)
        if new is not None:
            out = new
            removed += 1
            break

if removed == 0:
    sys.stderr.write("no legacy converter menu entry to purge — file left untouched\n")
    sys.exit(0)

io.open(path, 'w', encoding='utf-8').write(out)
sys.stderr.write("purged %d legacy converter menu entry/ies; every comment and marker left intact\n" % removed)

PYEOF
)

purge_legacy_entries() {
  [[ -f $MENU ]] || { ok "No menu file yet, nothing to purge."; return 0; }
  if [[ ! -r $MENU ]]; then
    warn "Menu $MENU is root-readable only on this host — legacy purge skipped (run it with: sudo bash $0)"
    return 1
  fi
  cp "$MENU" "$MENU.bak" 2>/dev/null || true
  local out
  out=$(python3 -c "$PURGE_LEGACY" "$MENU" "$MENU_START" "$MENU_END" 2>&1) || {
    rm -f "$MENU.bak"
    warn "Could not purge legacy entries in $MENU (python said: $out) — fix manually."
    return 1
  }
  ok "$out (backup: $MENU.bak)"
  ensure_menu_readable
}

menu_block() {
  cat <<MC_EOF
$MENU_START
$MENU_END
MC_EOF
}

menu_block_range() {
  local file="$1" start="" end="" l
  for m in "$MENU_START" "$LEGACY_MENU_START" "$LEGACY_MENU_START2"; do
    l=$(grep -nF "$m" "$file" 2>/dev/null | head -1 | cut -d: -f1)
    if [[ -n $l ]]; then start=$l; break; fi
  done
  [[ -n $start ]] || return 1
  for m in "$MENU_END" "$LEGACY_MENU_END" "$LEGACY_MENU_END2"; do
    l=$(grep -nF "$m" "$file" 2>/dev/null | awk -F: -v s="$start" '$1 >= s { print $1; exit }')
    if [[ -n $l ]]; then end=$l; break; fi
  done
  [[ -n $end ]] || return 1
  echo "$start $end"
}

install_menu() {
  if [[ -f $MENU ]] && { [[ ! -r $MENU || ! -w $MENU ]]; }; then
    warn "Menu $MENU is root-readable only — install it with: sudo bash $0"
    return 0
  fi
  mkdir -p "$MENU_DIR" || { warn "Menu directory not writable — install it with: sudo bash $0"; return 0; }
  local block range start_line end_line open_line tmp
  block="$(menu_block)"
  if [[ ! -f $MENU ]]; then
    printf '{\n%s\n}\n' "$block" > "$MENU"
  elif range=$(menu_block_range "$MENU"); then
    start_line=${range% *}
    end_line=${range#* }
    if [[ -z $start_line || -z $end_line || $end_line -le $start_line ]]; then
      warn "Inconsistent ableton-move-converter markers in $MENU — manual fix needed."
      return 0
    fi
    tmp=$(mktemp)
    head -n $((start_line - 1)) "$MENU" > "$tmp"
    printf '%s\n' "$block" >> "$tmp"
    tail -n +$((end_line + 1)) "$MENU" >> "$tmp"
    mv "$tmp" "$MENU"
  else
    open_line=$(grep -n '^{[[:space:]]*$' "$MENU" | head -1 | cut -d: -f1 || true)
    if grep -qF '"trigger.music.ableton-move-converter"' "$MENU"; then
      warn "A retired trigger > music entry survived the purge in $MENU — remove it manually."
      return 0
    fi
    tmp=$(mktemp)
    if [[ -n $open_line ]]; then
      head -n ${open_line} "$MENU" > "$tmp"
      printf '%s\n' "$block" >> "$tmp"
      tail -n +$((open_line + 1)) "$MENU" >> "$tmp"
    else
      cp "$MENU" "$tmp"
      printf '%s\n' "$block" >> "$tmp"
      printf '%s\n' '}' >> "$tmp"
    fi
    mv "$tmp" "$MENU"
  fi
  if write_menu; then
    ok "Menu bar entry ensured: Setup > mosquito > Move manager"
  else
    warn "Menu JSONC invalid after adding the entry — fix $MENU manually."
  fi
  ensure_menu_readable
}

remove_menu() {
  if [[ -f $MENU ]] && { [[ ! -r $MENU || ! -w $MENU ]]; }; then
    warn "Menu $MENU is root-readable only — remove it with: sudo bash $0 --uninstall"
    return 0
  fi
  local range start_line end_line tmp
  if [[ -f $MENU ]] && range=$(menu_block_range "$MENU"); then
    start_line=${range% *}
    end_line=${range#* }
    if [[ -n $start_line && -n $end_line && $end_line -gt $start_line ]]; then
      tmp=$(mktemp)
      head -n $((start_line - 1)) "$MENU" > "$tmp"
      tail -n +$((end_line + 1)) "$MENU" >> "$tmp"
      mv "$tmp" "$MENU"
      sed -i ':a;N;$!ba;s/,\([[:space:]]*\n[[:space:]]*}\)/\1/' "$MENU"
      [[ -s $MENU ]] || printf '{\n}\n' > "$MENU"
      write_menu || true
      ok "Menu bar entry removed: ableton-move-converter"
    else
      warn "Inconsistent ableton-move-converter markers in $MENU."
    fi
  else
    ok "No ableton-move-converter entry in the menu, nothing to do."
  fi
  ensure_menu_readable
}

install_udev() {
  if [[ ! -f $UDEV_SRC ]]; then
    warn "udev rule not found ($UDEV_SRC) — auto-detect on plug disabled."
    return 0
  fi
  if mq_sudo bash -c '
      set -e
      install -o root -g root -m 0644 "$1" "$2"
      udevadm control --reload
    ' _ "$UDEV_SRC" "$UDEV_DST"; then
    ok "udev rule installed ($UDEV_DST)"
  else
    warn "udev rule not installed."
  fi
}

remove_udev() {
  if [[ -f $UDEV_DST ]]; then
    if mq_sudo bash -c '
        set -e
        rm -f "$1"
        udevadm control --reload 2>/dev/null || true
      ' _ "$UDEV_DST"; then
      ok "udev rule removed ($UDEV_DST)"
    else
      warn "udev rule kept."
    fi
  else
    ok "udev rule absent, nothing to do."
  fi
}

install_chromium_policy() {
  if [[ ! -f $CHROMIUM_POLICY_SRC ]]; then
    warn "browser policy not found ($CHROMIUM_POLICY_SRC) — the 'Keep?' prompt stays."
    return 0
  fi
  local d failed=0
  for d in "${CHROMIUM_POLICY_DIRS[@]}"; do
    mq_sudo install -D -o root -g root -m 0644 "$CHROMIUM_POLICY_SRC" "$d/ableton-move.json" || failed=1
  done
  if ((failed)); then
    warn "browser policy not installed in every browser directory."
  else
    ok "browser policy installed (${CHROMIUM_POLICY_DIRS[*]})"
  fi
}

ensure_ydotool_pkg() {
  if command -v ydotool >/dev/null 2>&1; then
    ok "ydotool already installed"
    return 0
  fi
  info "ydotool is missing — installing it (needed to open the .als in Bitwig)"
  if mq_sudo pacman -S --needed --noconfirm ydotool; then
    ok "ydotool installed"
  else
    warn "could not install ydotool — the direct-open path will stay unavailable"
  fi
}

ensure_ydotoold_nopasswd() {
  if ! command -v visudo >/dev/null 2>&1; then
    warn "visudo not found — refusing to install $SUDOERS_DST"
    return 0
  fi
  local tmp
  tmp="$(mktemp)" || {
    warn "could not create a temp file — NOPASSWD rule not installed"
    return 0
  }
  cat > "$tmp" <<SUDOEOF
# Managed by setup-ableton-move-manager.sh — ydotool direct-open for the Go
# TUI (no terminal for a sudo password prompt). Exact commands used by
# open_als_in_bitwig_via_ydotool() in lib-move-manager-core.sh.
$REAL_USER ALL=(root) NOPASSWD: /usr/bin/ydotoold
$REAL_USER ALL=(root) NOPASSWD: /usr/bin/env YDOTOOL_SOCKET=/tmp/.ydotool_socket ydotool key *
$REAL_USER ALL=(root) NOPASSWD: /usr/bin/rm -f /tmp/.ydotool_socket
$REAL_USER ALL=(root) NOPASSWD: /usr/bin/kill
$REAL_USER ALL=(root) NOPASSWD: /usr/bin/true
SUDOEOF
  if ! visudo -cf "$tmp" >/dev/null 2>&1; then
    rm -f "$tmp"
    warn "ydotoold NOPASSWD rule failed visudo validation — removed, not installed"
    return 0
  fi
  if ! mq_sudo bash -c '
      set -e
      tmp="$(mktemp /etc/sudoers.d/.mosquito-move-manager-ydotoold.XXXXXX)"
      trap "rm -f \"$tmp\"" EXIT
      cp "$1" "$tmp"
      chmod 0440 "$tmp"
      chown root:root "$tmp" 2>/dev/null || true
      visudo -cf "$tmp" >/dev/null 2>&1
      mv -f "$tmp" "$2"
      trap - EXIT
    ' _ "$tmp" "$SUDOERS_DST"; then
    rm -f "$tmp"
    warn "could not install $SUDOERS_DST — NOPASSWD rule not installed"
    return 0
  fi
  rm -f "$tmp"
  ok "ydotoold NOPASSWD rule installed ($SUDOERS_DST)"
}

remove_ydotoold_nopasswd() {
  if [[ -f $SUDOERS_DST ]]; then
    if mq_sudo rm -f "$SUDOERS_DST"; then
      ok "ydotoold NOPASSWD rule removed ($SUDOERS_DST)"
    else
      warn "ydotoold NOPASSWD rule kept."
    fi
  else
    ok "ydotoold NOPASSWD rule absent, nothing to do."
  fi
}

install_webapp_icon() {
  if [[ ! -f $WEBAPP_ICON_SRC ]]; then
    warn "webapp icon not found ($WEBAPP_ICON_SRC) — Move Manager launcher will use a generic icon."
    return 0
  fi
  if [[ -f $WEBAPP_ICON_DST ]] && cmp -s "$WEBAPP_ICON_SRC" "$WEBAPP_ICON_DST"; then
    ok "webapp icon already in place ($WEBAPP_ICON_DST)"
    return 0
  fi
  mkdir -p "$(dirname "$WEBAPP_ICON_DST")"
  cp "$WEBAPP_ICON_SRC" "$WEBAPP_ICON_DST"
  ok "webapp icon installed ($WEBAPP_ICON_DST)"
  command -v gtk-update-icon-cache >/dev/null 2>&1 \
    && gtk-update-icon-cache -f -t "$REAL_HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
}

remove_webapp_icon() {
  if [[ -f $WEBAPP_ICON_DST ]]; then
    rm -f "$WEBAPP_ICON_DST"
    ok "webapp icon removed ($WEBAPP_ICON_DST)"
  else
    ok "webapp icon absent, nothing to do."
  fi
}

remove_chromium_policy() {
  if ! chromium_policy_installed; then
    ok "browser policy absent, nothing to do."
    return 0
  fi
  local d failed=0
  for d in "${CHROMIUM_POLICY_DIRS[@]}"; do
    mq_sudo rm -f "$d/ableton-move.json" || failed=1
  done
  if ((failed)); then
    warn "browser policy kept."
  else
    ok "browser policy removed"
  fi
}

if (( ! STATUS_ONLY )); then
  if ! lm_guard_check "the Move Manager setup"; then exit 1; fi
fi
if [[ $REMOVE == true ]]; then
  remove_menu
  remove_udev
  remove_chromium_policy
  remove_ydotoold_nopasswd
  remove_webapp_icon
  remove_confirm_plugin
  info "Uninstall complete: menu entry + udev rule + chromium policy + ydotool NOPASSWD + webapp icon + confirm overlay removed."
  echo "  The binaries stay in $BIN_DIR (mosquito-move-manager (+ -tui/lib-move-manager-core.sh), move-bundle-to-midi, move-bundle-to-als, move-udev-refresh, move-manager-webapp):"
  echo "    use the 'ableton-move-manager' module of mosquitomarchy-setup.sh --uninstall to remove them too."
elif (( STATUS_ONLY )); then
  do_status
else
  if (( ! YES )); then
    if [[ ! -t 0 ]]; then
      err "stdin without a TTY: a flag is required (e.g. -y, --uninstall, --status)."
      echo "  see: $0 -h" >&2
      exit 1
    fi
    step_main_menu
  fi
  mkdir -p "$BIN_DIR"
  touch_baseline_dirs
  remove_stale_binary
  deploy_bin "lib-move-manager-core.sh"
  deploy_elevate
  deploy_webapp_browser
  deploy_bin "lib-move-manager-features.sh"
  deploy_bin "mosquito-move-manager-actions"
  build_and_deploy_tui
  deploy_bin "mosquito-move-manager"
  deploy_bin "move-bundle-to-midi"
  deploy_bin "move-bundle-to-als"
  deploy_bin "move-udev-refresh"
  deploy_bin "move-manager-webapp"
  deploy_bin "schwung-manager-webapp"
  deploy_bin "convert-adg-to-move"
  deploy_converter_resources
  deploy_bwpreset_converter
  deploy_move_bitwig
  deploy_native_bitwig
  if [[ -f $BIN_DIR/mosquito-move-manager-native ]]; then
    rm -f "$BIN_DIR/mosquito-move-manager-native"
    ok "Stale native-interface script removed ($BIN_DIR/mosquito-move-manager-native)"
  fi
  if [[ -f $REAL_HOME/.config/move-session/interface ]]; then
    rm -f "$REAL_HOME/.config/move-session/interface"
    ok "Stale interface mode file removed (~/.config/move-session/interface)"
  fi
  rm -f "$REAL_HOME/.config/move-session/interface-switch.log"
  ensure_confirm_plugin || true
  ensure_tui_float_windowrule || true
  ensure_webapp_float_windowrule || true
  configure_tracker_exclusion || true
  purge_legacy_entries || true
  install_menu
  remove_legacy_launcher
  install_udev
  install_chromium_policy
  ensure_ydotool_pkg
  ensure_ydotoold_nopasswd
  install_webapp_icon

  info "Setup complete. Summary:"
  echo "  • Interactive menu  -> $BIN_DIR/mosquito-move-manager (dispatcher: no args = the TUI,"
  echo "                        opened in a foot/xterm window if you aren't in one already)"
  echo "  • Flag actions      -> status / --demo / --address / --midi / --skip-manager /"
  echo "                        --no-bitwig / --pick-file (same dispatcher, with the flag)"
  echo "  • MIDI export      -> $BIN_DIR/move-bundle-to-midi"
  echo "  • .als export (beta) -> $BIN_DIR/move-bundle-to-als (Move → Live .als, no Ableton)"
  echo "  • udev disconnect-warn -> $BIN_DIR/move-udev-refresh"
  echo "  • Move Manager     -> $BIN_DIR/move-manager-webapp (dedicated Chromium profile, downloads → $MOVE_DIR/ablbundle)"
  echo "  • Convert a preset -> $BIN_DIR/convert-adg-to-move + converter/ resources (Ableton .adg → Move preset)"
  echo "  • Bitwig preset     -> $BIN_DIR/bwpreset-converter/ (Bitwig .bwpreset → Move preset; output in <working-dir>/Presets)"
  echo "  • Schwung Manager  -> $BIN_DIR/schwung-manager-webapp (dedicated Chromium profile, http://move[N].local:7700)"
  echo "  • Bitwig Move      -> .local/share/mosquito-move-manager/{move-bitwig,native-bitwig} (both controller routes)"
  echo "  • browser policy    -> no 'Keep?' prompt on Move Manager downloads (as root)"
  echo "  • ydotool NOPASSWD -> /etc/sudoers.d/mosquito-move-manager-ydotoold (as root; lets the TUI open the .als in Bitwig)"
  echo "  • Webapp icon      -> $WEBAPP_ICON_DST (custom Move Manager icon)"
  echo "  • Disconnect warn  -> udev rule (notifies only while the Move Manager webapp is actively in use)"
  echo "  • Folders          -> $MOVE_DIR/{ablbundle,als,bwproject,bwproject/midi}"
  echo "  • Omarchy overlay  -> mosquito.move-manager plugin (native Yes/No prompts)"
  echo "  • Omarchy menu     -> Setup > mosquito > Move manager (TUI: address / Move Manager / convert)"
  echo
  echo "  Run the menu from the Omarchy launcher or with: mosquito-move-manager"
  echo "  (if not run as root, run once: sudo bash $0 for the udev rule + chromium policy + ydotool NOPASSWD)"
fi
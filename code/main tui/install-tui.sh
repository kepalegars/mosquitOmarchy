#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/code/lib/gui-run.bash"  # gui-run: reopen in a terminal when launched from a file manager
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/code/lib/elevate.bash"   # mq_sudo: native pkexec prompt when not root
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/code/lib/hypr-tui.sh"    # one float rule for every mosquito TUI
set -euo pipefail
[[ -f "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../lib/go-build-env.bash" ]] && source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../lib/go-build-env.bash"  # contained Go caches (no ~/go)

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TUI_GO="$REPO/code/main tui/go"
DISPATCHER="$REPO/code/main tui/mosquitomarchy"
TUI_TMP_OUT="${TUI_TMP_OUT:-}"
BIN_DIR="${XDG_BIN_HOME:-$HOME/.local/bin}"
TUI_BIN="$BIN_DIR/mosquitomarchy-tui"
DISPATCHER_DST="$BIN_DIR/mosquitomarchy"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
HYPR_DIR="$CONFIG_DIR/hypr"
HYPRLAND="$HYPR_DIR/hyprland.lua"
FLOAT_BEGIN="-- >>> mosquitomarchy-tui-floating >>>"
FLOAT_END="-- <<< mosquitomarchy-tui-floating <<<"
SHELL_JSON="$CONFIG_DIR/omarchy/shell.json"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/mosquitomarchy"
HOOK_DIR="$CONFIG_DIR/omarchy/hooks/post-boot.d"
HOOK_FILE="$HOOK_DIR/zzz-mosquitomarchy-update-check"
POST_HOOK="$CONFIG_DIR/omarchy/hooks/post-update.d/zzz-mosquitomarchy-plugin-clones"
APPS_DIR="$DATA_DIR/applications"
MOSQ_APP_DIR="$REPO/code/main tui"
ACTIONS_SRC="$MOSQ_APP_DIR/mosquitomarchy-actions"
AGENT_CRASH_SRC="$MOSQ_APP_DIR/mosquitomarchy-agent-crash"
SKILL_SRC="$MOSQ_APP_DIR/skills/mosquitomarchy-crash"
GO_BIN=""

ok()  { echo -e "\033[32m ●\033[0m $*"; }
info(){ echo -e "\033[34m==>\033[0m $*"; }
warn(){ echo -e "\033[33m ●\033[0m $*" >&2; }
err() { echo -e "\033[31m ✗\033[0m $*" >&2; }

usage() { sed -n '2,30p' "$0"; exit "${1:-0}"; }
YES=0; STATUS=false; REMOVE=false; REBUILD=false
for a in "$@"; do case $a in
  -y|--yes) YES=1 ;;
  --status)  STATUS=true ;;
  --remove|--uninstall) REMOVE=true ;;
  --rebuild-only) REBUILD=true ;;
  -h|--help) usage 0 ;;
  *) usage 1 ;;
esac; done

resolve_go() {
  local go_cmd
  go_cmd="$(command -v go 2>/dev/null || true)"
  if [[ -z $go_cmd || $go_cmd == *"/mise/shims/go"* ]]; then
    if command -v mise >/dev/null 2>&1; then
      GO_BIN="$(cd "${HOME:-/tmp}" && mise which go 2>/dev/null || true)"
    fi
    [[ -x $GO_BIN ]] || GO_BIN="/usr/bin/go"
  else
    GO_BIN="$go_cmd"
  fi
  [[ -x $GO_BIN ]] && "$GO_BIN" version >/dev/null 2>&1 && return 0
  GO_BIN="/usr/bin/go"
  [[ -x $GO_BIN ]] && "$GO_BIN" version >/dev/null 2>&1
}

ensure_go() {
  if resolve_go; then ok "go present ($("$GO_BIN" version | awk '{print $3}'))"; return 0; fi

  if [[ -n ${MQ_TUI_NO_ELEVATE:-} ]]; then
    warn "Go is missing — no dependency install at launch (install it manually)."
    return 1
  fi

  info "Go is not installed — installing it now (needed to build the TUI)."

  if command -v mise >/dev/null 2>&1; then
    info "Trying mise…"
    local mise_log; mise_log="$(mktemp)"
    if (cd "${HOME:-/tmp}" && mise use -g go@latest) >"$mise_log" 2>&1; then
      if resolve_go; then
        ok "go installed via mise ($("$GO_BIN" version | awk '{print $3}'))"
        rm -f "$mise_log"
        return 0
      fi
      warn "mise did not produce a usable go:"
      sed 's/^/    /' "$mise_log"
    else
      warn "mise failed:"
      sed 's/^/    /' "$mise_log"
    fi
    rm -f "$mise_log"
    warn "mise did not produce a usable go — trying the system package manager."
  fi

  if command -v pacman >/dev/null 2>&1; then
    info "Trying pacman — this asks for your password."
    local pac; for pac in "-S" "-Sy"; do
      command -v sudo >/dev/null 2>&1 || break
      if [[ $pac == "-Sy" ]]; then
        info "sudo pacman -Sy --needed go   (populating the package databases first)"
      else
        info "sudo pacman -S --needed go"
      fi
      if sudo pacman "$pac" --needed go; then
        if resolve_go; then ok "go installed via pacman ($("$GO_BIN" version | awk '{print $3}'))"; return 0; fi
      fi
      [[ $pac == "-S" ]] || break
    done
  fi

  err "Could not install Go automatically."
  err "  Arch:  sudo pacman -Sy --needed go   (-Sy syncs first, needed on a"
  err "        machine whose package databases were never populated)"
  err "  mise:  (cd \"\$HOME\" && mise use -g go@latest)"
  err "Then re-run this script."
  return 1
}

ensure_zenity() {
  command -v zenity >/dev/null 2>&1 && { ok "zenity present (GTK sudo prompt)"; return 0; }
  if [[ -n ${MQ_TUI_NO_ELEVATE:-} ]]; then
    warn "zenity is missing — no dependency install at launch (install it manually)."
    return 1
  fi
  command -v pacman >/dev/null 2>&1 || { warn "zenity missing; no pacman to install the GTK sudo prompt."; return 1; }

  local dbpath repo found=0 missing=0 mode=-S
  local -a repos=()
  dbpath="$(pacman-conf DBPath 2>/dev/null || echo /var/lib/pacman)"
  [[ -n $dbpath ]] || dbpath=/var/lib/pacman
  dbpath="${dbpath%/}"
  if command -v pacman-conf >/dev/null 2>&1; then
    mapfile -t repos < <(pacman-conf --repo-list 2>/dev/null || true)
  fi
  if ((${#repos[@]})); then
    for repo in "${repos[@]}"; do
      [[ -f "$dbpath/sync/$repo.db" ]] || missing=1
    done
  else
    for repo in "$dbpath"/sync/*.db; do [[ -f $repo ]] && found=1; done
    ((found)) || missing=1
  fi
  ((missing)) && mode=-Sy

  info "Installing zenity for GTK sudo prompts (asks for authorization once)."
  if mq_pkexec pacman "$mode" --needed --noconfirm zenity && command -v zenity >/dev/null 2>&1; then
    ok "zenity installed (GTK sudo prompt)"
    return 0
  fi
  warn "Could not install zenity; sudo will use the available askpass fallback."
  return 1
}

ensure_repo_source() {
  [[ -f $TUI_GO/main.go ]] || { err "TUI source not found at $TUI_GO"; return 1; }
  [[ -f $DISPATCHER   ]] || { err "Dispatcher not found at $DISPATCHER";   return 1; }
}

build_tui() {
  ensure_go || return 1
  ensure_repo_source || return 1
  info "Building the TUI (Go/Bubble Tea)…"
  local version
  version="$(cat "$REPO/VERSION" 2>/dev/null)"
  [[ -n $version ]] || { err "Cannot read $REPO/VERSION — refusing to build a TUI with an unknown version."; return 1; }
  (cd "$TUI_GO" && "$GO_BIN" build -ldflags "-X main.appVersion=$version" -o "$TUI_BIN" .) || { err "TUI build failed."; return 1; }
  ok "TUI built and deployed: $TUI_BIN"
  install -m 0755 "$DISPATCHER" "$DISPATCHER_DST"
  ok "Dispatcher deployed: $DISPATCHER_DST"
}

install_backend_links() {
  mkdir -p "$BIN_DIR" "$HOME/.agents/skills" 2>/dev/null || true
  if [[ -f $ACTIONS_SRC ]]; then
    chmod +x "$ACTIONS_SRC"
    ln -sf "$ACTIONS_SRC" "$BIN_DIR/mosquitomarchy-actions"
    rm -f "$BIN_DIR/mosquitomathy-actions"
    ok "Backend linked: $BIN_DIR/mosquitomarchy-actions"
  else
    warn "mosquitomarchy-actions not found at $ACTIONS_SRC"
  fi
  if [[ -f $AGENT_CRASH_SRC ]]; then
    chmod +x "$AGENT_CRASH_SRC"
    ln -sf "$AGENT_CRASH_SRC" "$BIN_DIR/mosquitomarchy-agent-crash"
    ok "Crash-diagnosis tool linked: $BIN_DIR/mosquitomarchy-agent-crash"
  fi
  if [[ -d $SKILL_SRC ]]; then
    ln -sfn "$SKILL_SRC" "$HOME/.agents/skills/mosquitomarchy-crash"
    ok "Crash skill linked: ~/.agents/skills/mosquitomarchy-crash"
  fi
}

install_float_rule() {
  mkdir -p "$HYPR_DIR"
  touch "$HYPRLAND"
  HYPRLAND_CONFIG="$HYPRLAND" mq_tui_install "org.omarchy.mosquitomarchy-tui" \
    "mosquitomarchy-tui-floating" \
    || { warn "Hyprland float rule could not be installed."; return 0; }
  ok "Hyprland float rule installed (org.omarchy.mosquitomarchy-tui)."
}

install_post_boot_hook() {
  local mod="$REPO/code/main tui/update/setup-mosquitomarchy-update.sh"
  if [[ -f $mod ]] && GUI_RUN_EXEC=1 bash "$mod" -y >/dev/null 2>&1; then
    ok "Post-boot update-check hook installed (mosquitomarchy-update module)."
    return 0
  fi
  warn "mosquitomarchy-update module unavailable — minimal hook instead."
  local hook_actions="$BIN_DIR/mosquitomarchy-actions"
  mkdir -p "$HOOK_DIR"
  cat > "$HOOK_FILE" <<HOOK
#!/usr/bin/env bash
# mosquitOmarchy update-check (minimal fallback): notify when the GitHub
# scripts have moved ahead of the local clone.
command -v omarchy >/dev/null || exit 0
command -v jq >/dev/null || exit 0
"$hook_actions" update-check 2>/dev/null | jq -e '.repo_update or ((.modules // []) | length > 0)' >/dev/null 2>&1 \
  && omarchy-notification-send --urgency low "update available for mosquitomarchy" "click this to open the update page" --exec mosquitomarchy --update \
  || true
HOOK
  chmod +x "$HOOK_FILE"
  ok "Post-boot update-check hook installed (minimal)."
}

install_shell_state() {
  mkdir -p "$STATE_DIR"
  touch "$STATE_DIR/excluded"
  ok "State dir ready: $STATE_DIR"
}

install_menu_entry() {
  rm -f "$APPS_DIR/install.mosquitomarchy.desktop"
  update-desktop-database "$APPS_DIR" 2>/dev/null || true

  strip_shell_entry

  if menu_entry_present; then
    ok "Menu entry present (Setup ▸ mosquito ▸ mosquitOmarchy)"
  else
    warn "Not in the Omarchy menu yet — run the 'mosquitomarchy' module of mosquitomarchy-setup.sh."
  fi
}

strip_shell_entry() {
  [[ -f $SHELL_JSON ]] || return 0
  grep -qF 'install.mosquitomarchy' "$SHELL_JSON" || return 0
  if python3 - "$SHELL_JSON" <<'PY'
import json, os, stat, sys, tempfile
p = sys.argv[1]
try:
    with open(p) as fh:
        data = json.load(fh)
except Exception as e:
    sys.stderr.write("shell.json is not valid JSON (%s) — left untouched\n" % e)
    sys.exit(1)
removed = 0
for side in ("left", "center", "right"):
    row = data.get("entries", {}).get(side)
    if isinstance(row, list) and "install.mosquitomarchy" in row:
        data["entries"][side] = [e for e in row if e != "install.mosquitomarchy"]
        removed += 1
if not removed:
    sys.exit(0)
d = os.path.dirname(os.path.abspath(p))
fd, tmp = tempfile.mkstemp(prefix=".shell.json.", dir=d)
try:
    with os.fdopen(fd, "w") as fh:
        json.dump(data, fh, indent=2)
        fh.write("\n")
        fh.flush()
        os.fsync(fh.fileno())
    os.chmod(tmp, stat.S_IMODE(os.stat(p).st_mode))
    os.replace(tmp, p)
except BaseException:
    try: os.unlink(tmp)
    except OSError: pass
    raise
PY
  then
    ok "Removed the dangling 'install.mosquitomarchy' bar entry (it pointed at a deleted .desktop)."
  else
    warn "Could not clean the stale 'install.mosquitomarchy' entry from shell.json."
  fi
}

menu_entry_present() {
  local menu="$CONFIG_DIR/omarchy/extensions/omarchy-menu.jsonc"
  [[ -f $menu ]] || return 1
  grep -qF '"setup.mosquito"' "$menu"
}

install_shell_plugin() {
  mkdir -p "$(dirname "$SHELL_JSON")"
  strip_shell_entry
  ok "shell.json checked (no shell plugin is owned by the TUI module)."
}

do_status() {
  echo "tui binary       : $([[ -x $TUI_BIN ]] && echo "present ($(stat -c %Y "$TUI_BIN" 2>/dev/null))" || echo absent)"
  echo "dispatcher      : $([[ -x $DISPATCHER_DST ]] && echo "present" || echo absent)"
  echo "hyprland float   : $(grep -qF -e "$FLOAT_BEGIN" "$HYPRLAND" 2>/dev/null && echo installed || echo absent)"
  echo "post-boot hook   : $([[ -x $HOOK_FILE ]] && echo installed || echo absent)"
  echo "post-update hook : $([[ -x $POST_HOOK ]] && echo installed || echo absent)"
  echo "menu entry       : $(menu_entry_present && echo "registered (Setup ▸ mosquito)" || echo "ABSENT — run the 'mosquitomarchy' module")"
  if [[ -f $SHELL_JSON ]] && grep -qF 'install.mosquitomarchy' "$SHELL_JSON"; then
    echo "stale bar entry  : YES — shell.json still asks for install.mosquitomarchy (no such .desktop)"
  else
    echo "stale bar entry  : none"
  fi
  echo "backend actions  : $([[ -e $BIN_DIR/mosquitomarchy-actions ]] && echo linked || echo absent)"
  echo "crash agent      : $([[ -e $BIN_DIR/mosquitomarchy-agent-crash ]] && echo linked || echo absent)"
  echo "crash skill      : $([[ -e $HOME/.agents/skills/mosquitomarchy-crash ]] && echo linked || echo absent)"
  echo "go               : $(command -v go >/dev/null && go version | awk '{print $3}')"
}

do_remove() {
  info "Uninstalling the mosquito manager TUI"
  rm -f "$TUI_BIN" "$DISPATCHER_DST" && ok "Binaries removed."
  rm -f "$BIN_DIR/mosquitomarchy-actions" "$BIN_DIR/mosquitomarchy-agent-crash" \
    "$HOME/.agents/skills/mosquitomarchy-crash" && ok "Backend/crash links removed."
  rm -f "$APPS_DIR/install.mosquitomarchy.desktop" && update-desktop-database "$APPS_DIR" 2>/dev/null || true
  ok "Desktop entry removed."
  local menu="$CONFIG_DIR/omarchy/extensions/omarchy-menu.jsonc"
  local ms="// >>> mosquitOmarchy - mosquitOmarchy setup (managed by mosquitomarchy-setup.sh)"
  local me="// <<< mosquitOmarchy - mosquitOmarchy setup (managed by mosquitomarchy-setup.sh)"
  if [[ -f $menu ]] && grep -qF "$ms" "$menu"; then
    marker_strip "$menu" "$ms" "$me"
    omarchy menu refresh >/dev/null 2>&1 || true
    ok "Omarchy menu entry removed."
  fi
  strip_shell_entry
  ok "Shell entry removed."
  rm -f "$HOOK_FILE" "$POST_HOOK" && ok "Update hooks removed."
  if [[ -f $HYPRLAND ]] && grep -qF -e "$FLOAT_BEGIN" "$HYPRLAND"; then
    marker_strip "$HYPRLAND" "$FLOAT_BEGIN" "$FLOAT_END"
    hyprctl reload >/dev/null 2>&1 || true
    ok "Hyprland float rule removed."
  fi
}

main_tui(){
case "$REMOVE" in
  true)  do_remove; return 0 ;;
esac
case "$STATUS" in
  true)  do_status; return 0 ;;
esac
case "$REBUILD" in
  true)  build_tui; return 0 ;;
esac

ensure_zenity || true
build_tui
install_backend_links
install_float_rule
install_post_boot_hook
install_shell_state
install_menu_entry
install_shell_plugin
ok "mosquitOmarchy TUI installed. Launch with: mosquitomarchy"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main_tui
fi

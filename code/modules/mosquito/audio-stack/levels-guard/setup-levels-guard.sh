#!/usr/bin/env bash
# =============================================================================
# mosquitOmarchy - Levels Guard (install / status / uninstall)
# =============================================================================
# Owns the native control surfaces that must not touch a Mixbay-managed
# interface's USB hardware volume while Mixbay controls it:
#   1. the cloned Omarchy audio panel (mosquito.levels-guard);
#   2. the media-key block in Hyprland bindings;
#   3. the default-output pin, so a newly plugged interface cannot steal the
#      output on its own (WirePlumber only protects an explicit default).
#
# The Mixbay TUI only writes ~/.config/mosquitomixbay/ui.json
# (`allow_native_volume`); this script never rewrites an explicit preference.
# A missing key means free, which is the shipped default (exclusive is opt-in).
# While a live session runs with LOCK_OUTPUT_VOLUME on (the default), the
# output volume stays exclusive whatever ui.json says.
#
# Usage:
#   ./setup-levels-guard.sh            install
#   ./setup-levels-guard.sh -y         non-interactive
#   ./setup-levels-guard.sh --status   ok | partial:missing ... | missing
#   ./setup-levels-guard.sh --plugin-status  clone drift for the Health check
#   ./setup-levels-guard.sh --refresh  rebuild the clone from the current panel
#   ./setup-levels-guard.sh --uninstall
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# live-mode guard (shared with the other audio modules).
_lm_guard="${LIVE_MODE_GUARD_LIB:-$HOME/.local/lib/mosquitomarchy/live-mode-guard.bash}"
[[ -r $_lm_guard ]] || _lm_guard="$SCRIPT_DIR/../live-mode/live-mode-guard.bash"
[[ -r $_lm_guard ]] && source "$_lm_guard"
declare -F lm_guard_check >/dev/null 2>&1 || lm_guard_check() { return 0; }

BIN_DIR="$HOME/.local/bin"
PLUGIN_ID="mosquito.levels-guard"
PLUGIN_NAME="Mosquito Levels Guard"
PLUGIN_DIR="$HOME/.config/omarchy/plugins/$PLUGIN_ID"
OLD_PLUGIN_ID="mosquito.mixbay-audio"
OLD_PLUGIN_DIR="$HOME/.config/omarchy/plugins/$OLD_PLUGIN_ID"
AUDIO_UPSTREAM="/usr/share/omarchy/shell/plugins/panels/audio"
SHELL_JSON="$HOME/.config/omarchy/shell.json"
HYPR_BINDINGS="$HOME/.config/hypr/bindings.lua"
HELPER_SRC="$SCRIPT_DIR/levels-guard"
HELPER_BIN="$BIN_DIR/levels-guard"
OUTPUT_PIN_SRC="$SCRIPT_DIR/levels-guard-output-pin"
OUTPUT_PIN_BIN="$BIN_DIR/levels-guard-output-pin"
OUTPUT_PIN_UNIT="$HOME/.config/systemd/user/levels-guard-output-pin.service"
OLD_HELPER_BIN="$BIN_DIR/mixbay-native-volume"
PATCH="$SCRIPT_DIR/levels-guard-plugin/patch.py"
# shellcheck source=../../../../lib/bar-widget.bash
source "$SCRIPT_DIR/../../../../lib/bar-widget.bash"

info()  { echo -e "\033[1;34m==>\033[0m $*"; }
ok()    { echo -e "\033[1;32m ✓\033[0m $*"; }
warn()  { echo -e "\033[1;33m !\033[0m $*"; }

STATUS_ONLY=0 PLUGIN_STATUS=0 REFRESH=0 UNINSTALL=0 YES=0
for a in "$@"; do case "$a" in
  -y|--yes) YES=1 ;;
  --status) STATUS_ONLY=1 ;;
  --plugin-status) PLUGIN_STATUS=1 ;;
  --refresh) REFRESH=1 ;;
  --uninstall|--remove) UNINSTALL=1 ;;
esac; done

plugin_enabled(){
  command -v omarchy-plugin-list >/dev/null 2>&1 || return 1
  command -v jq >/dev/null 2>&1 || return 1
  omarchy-plugin-list --json 2>/dev/null |
    jq -e --arg id "$PLUGIN_ID" 'any(.[]; .id == $id and .enabled == true)' >/dev/null 2>&1
}

# Is the guard widget actually placed in the bar? A restored shell.json (the
# quickshell-bar fix drops unknown widgets) keeps the plugin installed and
# enabled while the volume panel silently disappears from the bar.
bar_widget_present(){
  [[ -f $SHELL_JSON ]] || return 1
  python3 - "$SHELL_JSON" "$PLUGIN_ID" <<'PY'
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as f:
        layout = json.load(f).get("bar", {}).get("layout")
except (OSError, ValueError):
    sys.exit(1)
if not isinstance(layout, dict):
    sys.exit(1)
items = [it for values in layout.values() if isinstance(values, list)
         for it in values if isinstance(it, dict)]
sys.exit(0 if any(it.get("id") == sys.argv[2] for it in items) else 1)
PY
}

restart_shell(){
  if command -v omarchy-restart-shell >/dev/null 2>&1; then
    omarchy-restart-shell >/dev/null 2>&1 \
      || warn "restart the shell to load the guard (omarchy-restart-shell)"
  else
    warn "restart the shell to load the guard"
  fi
}

# ensure_bar_widget [--no-restart] — adopt the stock audio entry in place, or
# put the guard widget (omarchy bar) when the bar has neither; the offline
# append only runs when the shell cannot place it.
ensure_bar_widget(){
  local no_restart=0 changed=""
  [[ ${1:-} == --no-restart ]] && no_restart=1
  [[ -f $SHELL_JSON ]] || return 0
  changed="$(mq_normalize_bar_widget "$SHELL_JSON" "${USER:-$(id -un)}" audio "$PLUGIN_ID" "$OLD_PLUGIN_ID" 2>/dev/null || true)"
  bar_widget_present && {
    [[ $changed == changed ]] && (( ! no_restart )) && restart_shell
    return 0
  }
  # No entry to adopt: ask the shell to put the widget, so placement and the
  # live config stay the shell's job. The append below is the offline fallback
  # for a machine where the shell is not running yet (omarchy bar then answers
  # 0 without placing anything).
  if command -v omarchy-bar >/dev/null 2>&1; then
    omarchy-bar put "$PLUGIN_ID" right >/dev/null 2>&1 || true
    bar_widget_present && changed+="changed"
  fi
  if ! bar_widget_present; then
    changed+="$(python3 - "$SHELL_JSON" "$PLUGIN_ID" <<'PY'
import json, os, sys
path, wid = sys.argv[1], sys.argv[2]
try:
    with open(path, encoding="utf-8") as f:
        data = json.load(f)
except (OSError, ValueError):
    sys.exit(0)
layout = data.get("bar", {}).get("layout")
if not isinstance(layout, dict):
    sys.exit(0)
section = "right" if isinstance(layout.get("right"), list) else next(
    (k for k, v in layout.items() if isinstance(v, list)), None)
if section is None:
    sys.exit(0)
layout[section].append({"id": wid})
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
os.replace(tmp, path)
print("changed")
PY
)"
  fi
  [[ $changed == *changed* ]] && (( ! no_restart )) && restart_shell
  return 0
}

# keep_clone: the installed clone is still valid; repair only what surrounds
# it (enabled state, bar entry) and never rebuild it.
keep_clone(){
  if ! plugin_enabled && command -v omarchy-plugin-enable >/dev/null 2>&1; then
    omarchy-plugin-enable "$PLUGIN_ID" >/dev/null 2>&1 \
      || warn "could not enable $PLUGIN_ID"
  fi
  ensure_bar_widget
}

guard_status(){
  local miss=""
  [[ -x $HELPER_BIN ]] || miss="${miss:+$miss, }levels-guard helper"
  [[ -d $PLUGIN_DIR ]] || miss="${miss:+$miss, }$PLUGIN_ID plugin"
  if [[ -d $PLUGIN_DIR ]] && ! plugin_enabled; then
    miss="${miss:+$miss, }$PLUGIN_ID disabled"
  fi
  if [[ -d $PLUGIN_DIR ]] && ! bar_widget_present; then
    miss="${miss:+$miss, }$PLUGIN_ID bar widget"
  fi
  grep -qF -- '-- >>> levels-guard >>>' "$HYPR_BINDINGS" 2>/dev/null \
    || miss="${miss:+$miss, }media-key block"
  [[ -x $OUTPUT_PIN_BIN ]] || miss="${miss:+$miss, }default-output pin"
  systemctl --user is-active --quiet levels-guard-output-pin.service 2>/dev/null \
    || miss="${miss:+$miss, }default-output pin service"
  if [[ -n $miss ]]; then
    if [[ ! -d $PLUGIN_DIR && ! -x $HELPER_BIN ]]; then echo missing
    else echo "partial:missing ${miss# }"; fi
    return
  fi
  echo ok
}

audio_upstream_hash(){
  ( cd "$AUDIO_UPSTREAM" && sha256sum Panel.qml Model.js manifest.json 2>/dev/null ) |
    sha256sum | awk '{print $1}'
}

audio_installed_hash(){
  ( cd "$1" && sha256sum Panel.qml Model.js 2>/dev/null ) | sha256sum | awk '{print $1}'
}

plugin_drift_status(){
  [[ -d $PLUGIN_DIR ]] || { echo missing; return 0; }
  [[ -f $AUDIO_UPSTREAM/Panel.qml && -f $AUDIO_UPSTREAM/Model.js && -f $AUDIO_UPSTREAM/manifest.json ]] \
    || { echo "missing:the Omarchy audio panel source is not installed"; return 0; }
  local stamp="$PLUGIN_DIR/.levels-guard-upstream" old_up old_inst up_now cur_inst
  [[ -f $stamp ]] || { echo "unstamped:no upstream baseline recorded"; return 0; }
  old_up="$(sed -n '1p' "$stamp" 2>/dev/null)"
  old_inst="$(sed -n '2p' "$stamp" 2>/dev/null)"
  [[ -n $old_up && -n $old_inst ]] || { echo "unstamped:no upstream baseline recorded"; return 0; }
  up_now="$(audio_upstream_hash)"
  cur_inst="$(audio_installed_hash "$PLUGIN_DIR")"
  if [[ -n $up_now && $old_up != "$up_now" ]]; then
    # Only an untouched clone may be rebuilt automatically: `--refresh`
    # replaces the whole plugin dir, so local edits would be lost.
    if [[ $old_inst == "$cur_inst" ]]; then
      echo "upstream-changed:Omarchy's audio panel changed since this clone was built"
    else
      echo "upstream-changed+edits:Omarchy changed its audio panel AND this clone was edited outside mosquitOmarchy — rebuild it manually"
    fi
    return 0
  fi
  if [[ $old_inst == "$cur_inst" ]]; then echo ok
  else echo "locally-modified:plugin files were edited outside mosquitOmarchy"; fi
}

if ((STATUS_ONLY)); then guard_status; exit 0; fi
if ((PLUGIN_STATUS)); then plugin_drift_status; exit 0; fi

# Install/remove restarts the output pin and the shell; during a live session
# that can move the default sink. Apply it with live mode off.
if ! lm_guard_check "the Levels Guard setup"; then exit 1; fi

remove_key_block(){
  [[ -f $HYPR_BINDINGS ]] || return 0
  python3 - "$HYPR_BINDINGS" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
lines = p.read_text().splitlines(keepends=True)
out, skip = [], False
for line in lines:
    if '-- >>> levels-guard >>>' in line or '-- >>> mixbay-native-volume >>>' in line:
        skip = True
        continue
    if '-- <<< levels-guard <<<' in line or '-- <<< mixbay-native-volume <<<' in line:
        skip = False
        continue
    if not skip:
        out.append(line)
p.write_text(''.join(out))
PY
}

install_key_block(){
  mkdir -p "$(dirname "$HYPR_BINDINGS")"
  touch "$HYPR_BINDINGS"
  remove_key_block
  cat >>"$HYPR_BINDINGS" <<EOF
-- >>> levels-guard >>> Mixbay interface volume belongs to mosquitomixbay
hl.unbind("XF86AudioRaiseVolume")
hl.unbind("XF86AudioLowerVolume")
hl.unbind("XF86AudioMute")
hl.unbind("XF86AudioMicMute")
hl.unbind("ALT + XF86AudioRaiseVolume")
hl.unbind("ALT + XF86AudioLowerVolume")
o.bind("XF86AudioRaiseVolume", "Volume up", "$HELPER_BIN output raise", { locked = true, repeating = true })
o.bind("XF86AudioLowerVolume", "Volume down", "$HELPER_BIN output lower", { locked = true, repeating = true })
o.bind("XF86AudioMute", "Mute", "$HELPER_BIN output mute-toggle", { locked = true })
o.bind("ALT + XF86AudioRaiseVolume", "Volume up precise", "$HELPER_BIN output +1", { locked = true, repeating = true })
o.bind("ALT + XF86AudioLowerVolume", "Volume down precise", "$HELPER_BIN output -1", { locked = true, repeating = true })
o.bind("XF86AudioMicMute", "Mute microphone", "$HELPER_BIN input", { locked = true })
-- <<< levels-guard <<<
EOF
  hyprctl reload >/dev/null 2>&1 || true
}

# install_output_pin: WirePlumber only refuses to re-rank an explicit default.
# Mirroring the effective output into default.configured makes the current
# output stick, so plugging an interface cannot take it over.
install_output_pin(){
  command -v systemctl >/dev/null 2>&1 \
    || { warn "systemctl missing — default-output pin not installed"; return 1; }
  [[ -f $OUTPUT_PIN_SRC ]] \
    || { warn "default-output pin helper missing: $OUTPUT_PIN_SRC"; return 1; }
  mkdir -p "$BIN_DIR" "$(dirname "$OUTPUT_PIN_UNIT")"
  cp "$OUTPUT_PIN_SRC" "$OUTPUT_PIN_BIN"
  chmod +x "$OUTPUT_PIN_BIN"
  bash -n "$OUTPUT_PIN_BIN" || { warn "invalid default-output pin helper"; return 1; }
  cat >"$OUTPUT_PIN_UNIT" <<EOF
[Unit]
Description=Levels Guard default output pin
After=pipewire.service wireplumber.service
[Service]
Type=simple
ExecStart=$OUTPUT_PIN_BIN
Restart=always
RestartSec=2
[Install]
WantedBy=default.target
EOF
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  # restart, not just enable --now: an upgrade must run the new helper.
  systemctl --user enable levels-guard-output-pin.service >/dev/null 2>&1 || true
  systemctl --user restart levels-guard-output-pin.service >/dev/null 2>&1 \
    || { warn "default-output pin installed but could not start"; return 1; }
  ok "default output pinned (levels-guard-output-pin)"
}

remove_output_pin(){
  systemctl --user disable --now levels-guard-output-pin.service >/dev/null 2>&1 || true
  rm -f "$OUTPUT_PIN_UNIT" "$OUTPUT_PIN_BIN"
  systemctl --user daemon-reload >/dev/null 2>&1 || true
}

remove_old_plugin(){
  [[ -d $OLD_PLUGIN_DIR ]] || return 0
  if command -v omarchy-plugin-disable >/dev/null 2>&1; then
    omarchy-plugin-disable "$OLD_PLUGIN_ID" >/dev/null 2>&1 || warn "could not disable $OLD_PLUGIN_ID"
  fi
  rm -rf "$OLD_PLUGIN_DIR"
  rm -rf "$(dirname "$PLUGIN_DIR")"/.mixbay-audio.* 2>/dev/null || true
  ok "old $OLD_PLUGIN_ID removed"
}

remove_plugin(){
  [[ -d $PLUGIN_DIR ]] || return 0
  if command -v omarchy-plugin-disable >/dev/null 2>&1; then
    omarchy-plugin-disable "$PLUGIN_ID" >/dev/null 2>&1 \
      || { warn "could not disable $PLUGIN_ID"; return 1; }
  fi
  command -v omarchy-plugin-enable >/dev/null 2>&1 \
    && omarchy-plugin-enable omarchy.audio >/dev/null 2>&1 || true
  rm -rf "$PLUGIN_DIR"
  rm -rf "$(dirname "$PLUGIN_DIR")"/.levels-guard.* 2>/dev/null || true
}

install_plugin(){
  [[ -d $AUDIO_UPSTREAM ]] || { warn "Omarchy audio plugin not found at $AUDIO_UPSTREAM"; return 1; }
  local c
  for c in jq python3 sha256sum omarchy-plugin-validate omarchy-shell omarchy-plugin-enable omarchy-plugin-list; do
    command -v "$c" >/dev/null 2>&1 || { warn "$c missing — Levels Guard not installed"; return 1; }
  done
  local up_now old_up old_inst cur_inst
  up_now="$(audio_upstream_hash)"
  if [[ -e $PLUGIN_DIR ]] && (( ! REFRESH )); then
    old_up="$(sed -n '1p' "$PLUGIN_DIR/.levels-guard-upstream" 2>/dev/null)"
    old_inst="$(sed -n '2p' "$PLUGIN_DIR/.levels-guard-upstream" 2>/dev/null)"
    cur_inst="$(audio_installed_hash "$PLUGIN_DIR")"
    if [[ -z $old_up || $old_up != "$up_now" ]]; then
      warn "upstream Omarchy audio panel changed — keeping installed Levels Guard (remove $PLUGIN_DIR to refresh)"
      keep_clone
      return 0
    fi
    if [[ -z $old_inst || $old_inst != "$cur_inst" ]]; then
      warn "Levels Guard was edited locally — keeping it"
      keep_clone
      return 0
    fi
    # Upstream and files still match: the clone is good. Only its enabled
    # state or bar entry can be wrong, so repair those instead of rebuilding.
    keep_clone
    return 0
  fi

  local plugins_dir stage
  plugins_dir="$(dirname "$PLUGIN_DIR")"
  mkdir -p "$plugins_dir"
  stage="$(mktemp -d "$plugins_dir/.levels-guard.XXXXXX")"
  if ! cp -aL "$AUDIO_UPSTREAM/." "$stage/"; then
    rm -rf "$stage"; warn "could not copy the Omarchy audio panel"; return 1
  fi
  if ! python3 "$PATCH" "$stage/Panel.qml"; then
    rm -rf "$stage"; warn "could not patch the Omarchy audio panel"; return 1
  fi
  if ! jq --arg id "$PLUGIN_ID" --arg name "$PLUGIN_NAME" '
      .id = $id |
      .name = $name |
      .barWidget.displayName = $name |
      .omarchy = ((.omarchy // {}) + {clonedFrom: "omarchy.audio"})
    ' "$stage/manifest.json" >"$stage/manifest.json.tmp"; then
    rm -rf "$stage"; warn "could not rewrite the audio plugin manifest"; return 1
  fi
  mv "$stage/manifest.json.tmp" "$stage/manifest.json"
  printf '%s\n%s\n' "$up_now" "$(audio_installed_hash "$stage")" >"$stage/.levels-guard-upstream"
  if ! omarchy-plugin-validate "$stage" >/dev/null; then
    rm -rf "$stage"; warn "the patched audio plugin failed Omarchy validation"; return 1
  fi
  remove_old_plugin
  rm -rf "$PLUGIN_DIR"
  mv "$stage" "$PLUGIN_DIR"
  [[ -f "$HOME/.config/omarchy/shell.json" ]] \
    && cp -a "$HOME/.config/omarchy/shell.json" "$HOME/.config/omarchy/shell.json.levels-guard.bak"
  omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
  local i
  for (( i = 0; i < 40; i++ )); do
    omarchy-plugin-list --json 2>/dev/null |
      jq -e --arg id "$PLUGIN_ID" 'any(.[]; .id == $id)' >/dev/null 2>&1 && break
    sleep 0.05
  done
  # Adopt the stock audio panel's bar entry (or the old Mixbay clone's) in
  # place, so the guard replaces it without moving or duplicating the widget.
  local shell_json="$SHELL_JSON" user="${USER:-$(id -un)}"
  mq_normalize_bar_widget "$shell_json" "$user" audio "$PLUGIN_ID" "$OLD_PLUGIN_ID" >/dev/null 2>&1 || true
  omarchy-plugin-enable "$PLUGIN_ID" >/dev/null 2>&1 \
    || { warn "installed but could not enable $PLUGIN_ID"; return 1; }
  ensure_bar_widget --no-restart
  # The running shell caches QML components; a rescan alone keeps the old panel.
  restart_shell
  ok "Omarchy audio panel guard installed ($PLUGIN_ID)"
}

if ((UNINSTALL)); then
  info "Uninstalling Levels Guard"
  remove_key_block
  remove_output_pin
  remove_plugin || true
  rm -f "$HELPER_BIN" "$OLD_HELPER_BIN"
  hyprctl reload >/dev/null 2>&1 || true
  ok "Levels Guard removed (ui.json kept)"
  exit 0
fi

info "Installing Levels Guard"
if [[ ! -f $HELPER_SRC ]]; then warn "helper missing: $HELPER_SRC"; exit 1; fi
install_plugin || exit 1
mkdir -p "$BIN_DIR"
cp "$HELPER_SRC" "$HELPER_BIN"
chmod +x "$HELPER_BIN"
bash -n "$HELPER_BIN" || { warn "invalid helper syntax"; exit 1; }
rm -f "$OLD_HELPER_BIN"
install_key_block
ok "media-key guard installed ($HYPR_BINDINGS)"
install_output_pin || true
ok "Levels Guard ready — status: $(guard_status)"

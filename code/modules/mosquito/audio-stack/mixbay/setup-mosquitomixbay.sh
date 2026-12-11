#!/usr/bin/env bash
# =============================================================================
# mosquitOmarchy - "mosquitomixbay" (install / status)
# =============================================================================
# USB-audio control bay: Audient EVO 8 (full control via evo_raw kmod),
# EVO 4 (same protocol), SSL 12 via douze, RME CC-mode cards (oscmix GTK/Qt),
# ESI UGM192 (ALSA level 1) and user-added beta interfaces.
#
# Installs:
#   1. mosquito-mixbay + mosquito-mixbay-actions → ~/.local/bin
#      (dispatchers, same architecture as the sibling audio-plugin-manager)
#   2. mosquito-mixbay-tui → ~/.local/bin (compiled Go/Bubble Tea over the
#      shared lib/tui-kit; the ONLY interface)
#   3. Hyprland float rule for the TUI window
#   3b. mixbay-card-watcher + systemd user service (supported-card notices)
#   4. Nothing profile-specific: oscmix (RME) and the evo_raw kmod (EVO) are
#      installed on demand by the interface profile that declares them, into
#      ~/.local/share/mosquitomixbay/integrations/. Without a profile the bay
#      stays in DEMO mode.
#
# Usage:
#   ./setup-mosquitomixbay.sh        install (interactive, silent re-install)
#   ./setup-mosquitomixbay.sh -y     non-interactive install
#   ./setup-mosquitomixbay.sh --status
#   ./setup-mosquitomixbay.sh --uninstall   # userspace only; kmod + state kept
#
# The Omarchy audio panel clone and the media-key guard are owned by the
# sibling levels-guard module. Installing Mixbay alone never touches them.
# =============================================================================
set -euo pipefail
[[ -f "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/go-build-env.bash" ]] && source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/go-build-env.bash"  # contained Go caches (no ~/go)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/elevate.bash"  # mq_sudo

info()  { echo -e "\033[1;34m==>\033[0m $*"; }
ok()    { echo -e "\033[1;32m ✓\033[0m $*"; }
warn()  { echo -e "\033[1;33m !\033[0m $*"; }
die()   { warn "$*"; exit 1; }

YES=0 STATUS_ONLY=0 UNINSTALL=0 NO_FOUNDATION=0
for a in "$@"; do case "$a" in
  -y|--yes) YES=1 ;;                # accepted for the audio-stack orchestrator; nothing prompts here
  --status) STATUS_ONLY=1 ;;
  --no-foundation) NO_FOUNDATION=1 ;;
  --uninstall) UNINSTALL=1 ;;
  *) warn "unknown option ignored: $a" ;;
esac; done

# Escape a value used as a sed replacement, so a checkout path containing
# & | or \ cannot corrupt the deployed helper.
sed_escape() { printf '%s' "$1" | sed 's/[\\&|]/\\&/g'; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
mixbay_status(){
  local tui="$BIN_DIR/mosquito-mixbay-tui" disp="$BIN_DIR/mosquito-mixbay"
  [[ -x $disp && -x $tui ]] || { echo missing; return; }
  local miss=""
  grep -qF "mosquito-mixbay-tui-setup" "$HOME/.config/hypr/hyprland.lua" 2>/dev/null || miss="${miss:+$miss, }hyprland float rule"
  # The kmod is profile-owned: only expect /dev/evo* when an EVO is actually
  # in use (connected or already set up in the foundation state).
  if [[ -e /dev/evo8 || -e /dev/evo4 ]] \
     || jq -e '(.devices.evo8.installed == true) or (.devices.evo4.installed == true)' \
          "$HOME/.config/mosquitomixbay/foundation.json" >/dev/null 2>&1; then
    [[ -e /dev/evo8 || -e /dev/evo4 ]] || miss="${miss:+$miss, }evo_raw kmod (demo mode only)"
  fi
  # The foundation is per-interface now: a clean install (no card set up yet)
  # must not report it missing.
  if jq -e '.devices | to_entries | any(.value.installed == true)' \
       "$HOME/.config/mosquitomixbay/foundation.json" >/dev/null 2>&1; then
    [[ -f "$HOME/.config/wireplumber/wireplumber.conf.d/50-mixbay-interfaces.conf" ]] \
      || miss="${miss:+$miss, }audio foundation (WirePlumber/udev/rate)"
  fi
  [[ -x "$BIN_DIR/mixbay-reverse" ]] || miss="${miss:+$miss, }reverse harness (usbmon)"
  [[ -n $miss ]] && { echo "partial:missing ${miss# }"; return; }
  echo ok
}

if ((STATUS_ONLY)); then mixbay_status; exit 0; fi

# Installing or uninstalling rewrites services, udev rules and the audio
# foundation, and restarts the graph. Do it with live mode off.
if ! lm_guard_check "the Mixbay installer"; then exit 1; fi

if ((UNINSTALL)); then
  info "Uninstalling mosquitomixbay (userspace only)"
  if [[ -x "$SCRIPT_DIR/foundation/audio-foundation.sh" ]]; then
    bash "$SCRIPT_DIR/foundation/audio-foundation.sh" --remove \
      || warn "audio foundation removal reported a problem"
  fi
  integ="${XDG_DATA_HOME:-$HOME/.local/share}/mosquitomixbay/integrations"
  keep_integ=0
  if [[ -f "$integ/oscmix/setup-oscmix.sh" ]]; then
    bash "$integ/oscmix/setup-oscmix.sh" --uninstall \
      || { warn "oscmix removal reported a problem"; keep_integ=1; }
  fi
  if ((keep_integ)); then
    warn "profile integrations kept in $integ (oscmix removal failed)"
  else
    rm -rf "$integ"
    ok "profile integrations removed ($integ)"
  fi
  [[ -x "$BIN_DIR/mixbay-startup" ]] && "$BIN_DIR/mixbay-startup" --remove || true
  # Unload an active aggregate before its CLI disappears. Lock is irrelevant
  # here: uninstall is an explicit user action, not a live-session change.
  rm -f "$HOME/.config/mosquitomixbay/aggregate/lock" "$HOME/.config/mosquitomixbay/aggregate/unlocked"
  [[ -x "$BIN_DIR/mosquito-mixbay-actions" ]] && [[ -f "$HOME/.config/mosquitomixbay/aggregate/active.json" ]] \
    && "$BIN_DIR/mosquito-mixbay-actions" aggregate-deactivate >/dev/null 2>&1 || true
  systemctl --user disable --now mixbay-autostart.service mixbay-aggregate-guard.service mixbay-aggregate.service mixbay-card-watcher.service >/dev/null 2>&1 || true
  rm -f "$HOME/.config/systemd/user/mixbay-autostart.service" "$HOME/.config/systemd/user/mixbay-aggregate.service" "$HOME/.config/systemd/user/mixbay-aggregate-guard.service" "$HOME/.config/systemd/user/mixbay-card-watcher.service"
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  rm -f "${XDG_RUNTIME_DIR:-/tmp}/mosquito-mixbay-tui.pid" "${XDG_RUNTIME_DIR:-/tmp}/mosquito-mixbay.pid"
  rm -f "$BIN_DIR/mosquito-mixbay" "$BIN_DIR/mosquito-mixbay-actions" "$BIN_DIR/mosquito-mixbay-tui" "$BIN_DIR/mosquito-mixbay-compat" "$BIN_DIR/mixbay-audio-foundation" "$BIN_DIR/mixbay-audio-defaults" "$BIN_DIR/mixbay-setup-ssl12" "$BIN_DIR/mixbay-oscmix-gtk" "$BIN_DIR/mixbay-oscmix-qt" "$BIN_DIR/mixbay-startup" "$BIN_DIR/mixbay-reverse" "$BIN_DIR/mixbay-card-watcher" "$BIN_DIR/mixbay-aggregate-guard" "$BIN_DIR/move-audio"
  ok "binaries removed from $BIN_DIR"
  if [[ -f "$HOME/.config/hypr/hyprland.lua" ]]; then
    if grep -qF -- '-- >>> mosquito-mixbay-tui-setup >>>' "$HOME/.config/hypr/hyprland.lua" \
       && grep -qF -- '-- <<< mosquito-mixbay-tui-setup <<<' "$HOME/.config/hypr/hyprland.lua"; then
      sed -i '/-- >>> mosquito-mixbay-tui-setup >>>/,/-- <<< mosquito-mixbay-tui-setup <<</d' "$HOME/.config/hypr/hyprland.lua"
      hyprctl reload >/dev/null 2>&1 || true
      ok "Hyprland float rule removed"
    else
      warn "Hyprland block markers are incomplete; edit ~/.config/hypr/hyprland.lua by hand"
    fi
  fi
  rm -f "$HOME/.local/share/applications/mosquito-mixbay.desktop"
  command -v update-desktop-database >/dev/null && update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
  if [[ -f /etc/udev/rules.d/99-evo8-capture.rules || -f /usr/local/lib/mosquitomixbay/evo8-capture-enable.py ]]; then
    mq_sudo bash -c 'rm -f /etc/udev/rules.d/99-evo8-capture.rules /usr/local/lib/mosquitomixbay/evo8-capture-enable.py; udevadm control --reload-rules' \
      && ok "EVO 8 capture helper removed" \
      || warn "could not remove the EVO 8 capture helper (needs sudo)"
  fi
  # The evo_raw kernel module stays: unloading it mid-session would cut a live
  # interface, and DKMS removal needs its own reboot story. Unload by hand
  # with `sudo modprobe -r evo_raw` if the hardware is gone for good.
  [[ -e /dev/evo8 || -e /dev/evo4 ]] && warn "evo_raw kmod left in place ($(ls /dev/evo* 2>/dev/null | tr '\n' ' ')) — sudo modprobe -r evo_raw to unload it."
  # Demo state + device shadows are personal data (rehearsal levels): kept.
  ok "mosquitomixbay uninstalled — demo/device state kept under ~/.config/"
  exit 0
fi

mkdir -p "$BIN_DIR"

# -----------------------------------------------------------------------------
# 1. Deploy the dispatchers
# -----------------------------------------------------------------------------
for f in mosquito-mixbay mosquito-mixbay-actions; do
  [[ -f "$SCRIPT_DIR/$f" ]] || die "$f not found next to this script"
  tmp="$(mktemp "$BIN_DIR/.$f.XXXXXX")"
  cp "$SCRIPT_DIR/$f" "$tmp"
  chmod +x "$tmp"
  bash -n "$tmp" || { rm -f "$tmp"; die "Invalid syntax: $f"; }
  # mv replaces the inode: a running dispatcher keeps reading the old file.
  mv -f "$tmp" "$BIN_DIR/$f"
  ok "$f deployed: $BIN_DIR/$f"
done

# First-connection onboarding helper (called by mosquito-mixbay before the
# TUI). The repo root is baked in so --apply can reuse the full installer;
# the script falls back to its own location when run from the checkout.
if [[ -f "$SCRIPT_DIR/compat/interface-onboarding.sh" ]]; then
  COMPAT_TMP="$(mktemp "$BIN_DIR/.mosquito-mixbay-compat.XXXXXX")"
  sed "s|@MIXBAY_ROOT@|$(sed_escape "$SCRIPT_DIR")|g" "$SCRIPT_DIR/compat/interface-onboarding.sh" > "$COMPAT_TMP"
  chmod +x "$COMPAT_TMP"
  bash -n "$COMPAT_TMP" || { rm -f "$COMPAT_TMP"; die "Invalid syntax: mosquito-mixbay-compat"; }
  # mv replaces the inode: safe even when the caller is the running helper.
  mv -f "$COMPAT_TMP" "$BIN_DIR/mosquito-mixbay-compat"
  ok "mosquito-mixbay-compat deployed: $BIN_DIR/mosquito-mixbay-compat"
fi

# Audio foundation helper (status/apply/remove, also used by the TUI and the
# onboarding prompt). Same @MIXBAY_ROOT@ baking as the compat helper.
if [[ -f "$SCRIPT_DIR/foundation/audio-foundation.sh" ]]; then
  FOUNDATION_TMP="$(mktemp "$BIN_DIR/.mixbay-audio-foundation.XXXXXX")"
  sed "s|@MIXBAY_ROOT@|$(sed_escape "$SCRIPT_DIR")|g" "$SCRIPT_DIR/foundation/audio-foundation.sh" > "$FOUNDATION_TMP"
  chmod +x "$FOUNDATION_TMP"
  bash -n "$FOUNDATION_TMP" || { rm -f "$FOUNDATION_TMP"; die "Invalid syntax: mixbay-audio-foundation"; }
  mv -f "$FOUNDATION_TMP" "$BIN_DIR/mixbay-audio-foundation"
  ok "mixbay-audio-foundation deployed: $BIN_DIR/mixbay-audio-foundation"
fi

# Guided USB reverse-engineering harness (usbmon capture + pyusb replay).
if [[ -f "$SCRIPT_DIR/harness/mixbay-reverse.py" ]]; then
  tmp="$(mktemp "$BIN_DIR/.mixbay-reverse.XXXXXX")"
  cp "$SCRIPT_DIR/harness/mixbay-reverse.py" "$tmp"
  chmod +x "$tmp"
  python3 -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[2], "exec")' "$tmp" mixbay-reverse 2>/dev/null \
    || warn "mixbay-reverse deployed but python syntax check failed"
  mv -f "$tmp" "$BIN_DIR/mixbay-reverse"
  ok "mixbay-reverse deployed: $BIN_DIR/mixbay-reverse"
fi

# Move profile helper. The profile is installed on request (compat --apply
# move, offered by the card watcher the first time a Move is plugged), so the
# base setup does not add it to a machine that never asked for it. It DOES
# refresh an installed one: an update must not leave a stale helper behind.
if [[ -x "$BIN_DIR/move-audio" && -f "$SCRIPT_DIR/watcher/move-audio" ]]; then
  tmp="$(mktemp "$BIN_DIR/.move-audio.XXXXXX")"
  cp "$SCRIPT_DIR/watcher/move-audio" "$tmp"
  chmod +x "$tmp"
  bash -n "$tmp" || { rm -f "$tmp"; die "Invalid syntax: move-audio"; }
  mv -f "$tmp" "$BIN_DIR/move-audio"
  if "$BIN_DIR/move-audio" --self-test >/dev/null 2>&1; then
    ok "move-audio refreshed (Move profile)"
  else
    warn "move-audio refreshed but its self-test failed"
  fi
fi

# Login autostart / scratchpad helper (both enabled by default at install).
if [[ -f "$SCRIPT_DIR/startup/mixbay-startup" ]]; then
  tmp="$(mktemp "$BIN_DIR/.mixbay-startup.XXXXXX")"
  cp "$SCRIPT_DIR/startup/mixbay-startup" "$tmp"
  chmod +x "$tmp"
  bash -n "$tmp" || { rm -f "$tmp"; die "Invalid syntax: mixbay-startup"; }
  mv -f "$tmp" "$BIN_DIR/mixbay-startup"
  "$BIN_DIR/mixbay-startup" --apply || warn "could not write the Mixbay autostart line"
  ok "mixbay-startup deployed (login + scratchpad, on by default)"
fi

# SSL 12 setup wrapper: the TUI action "Set up / repair SSL 12" runs this in
# the terminal. It delegates to the douze module (one source of truth for
# clone/service/udev/PipeWire/plugin).
SSL12_SETUP_SRC="$SCRIPT_DIR/../../../Apps/douze/setup-douze.sh"
if [[ -f "$SSL12_SETUP_SRC" ]]; then
  SSL12_TMP="$(mktemp "$BIN_DIR/.mixbay-setup-ssl12.XXXXXX")"
  cat > "$SSL12_TMP" <<'EOF'
#!/usr/bin/env bash
exec bash "@SSL12_SETUP@" -y --update --restart-pipewire "$@"
EOF
  sed -i "s|@SSL12_SETUP@|$(sed_escape "$SSL12_SETUP_SRC")|" "$SSL12_TMP"
  chmod +x "$SSL12_TMP"
  mv -f "$SSL12_TMP" "$BIN_DIR/mixbay-setup-ssl12"
  ok "mixbay-setup-ssl12 deployed: $BIN_DIR/mixbay-setup-ssl12"
fi

# RME cards: oscmix (engine + GTK/Qt mixers) is profile-owned tooling now.
# The profile's setup downloads it into ~/.local/share/mosquitomixbay/
# integrations/ and deploys the launchers, so nothing oscmix-specific ships in
# this checkout.

# -----------------------------------------------------------------------------
# 2. Build the Go TUI (build-time-only Go dependency, same as siblings)
# -----------------------------------------------------------------------------
if ! command -v go >/dev/null 2>&1; then
  warn "go not found — mosquito-mixbay-tui won't be built. Install go (mise / pacman -S go) and re-run."
else
  TUI_TMP_OUT="$(mktemp "$BIN_DIR/.mosquito-mixbay-tui.XXXXXX")"
  TUI_VERSION="$(awk -F= '$1=="mixbay"{print $2; exit}' "$SCRIPT_DIR/../../../../../VERSIONS" 2>/dev/null || true)"
  [[ -n $TUI_VERSION ]] || TUI_VERSION="$(cat "$SCRIPT_DIR/../../../../../VERSION" 2>/dev/null || true)"
  [[ -n $TUI_VERSION ]] || warn "No version found — building mosquito-mixbay-tui without a version badge."
  if (cd "$SCRIPT_DIR/tui-go" && go build -ldflags "-X main.appVersion=$TUI_VERSION" -o "$TUI_TMP_OUT" .); then
    chmod +x "$TUI_TMP_OUT"
    mv -f "$TUI_TMP_OUT" "$BIN_DIR/mosquito-mixbay-tui"
    ok "mosquito-mixbay-tui built and deployed ($BIN_DIR/mosquito-mixbay-tui)"
  else
    rm -f "$TUI_TMP_OUT"
    warn "mosquito-mixbay-tui build failed — re-run after fixing the cause."
  fi
fi

# -----------------------------------------------------------------------------
# 2b. Supported-card watcher: a systemd user service listening to PipeWire card
#     events. It stays active while Mixbay is closed, so a supported interface
#     plugged in gets noticed (and can open Mixbay to install its profile).
# -----------------------------------------------------------------------------
if [[ -f "$SCRIPT_DIR/watcher/mixbay-card-watcher" ]]; then
  tmp="$(mktemp "$BIN_DIR/.mixbay-card-watcher.XXXXXX")"
  cp "$SCRIPT_DIR/watcher/mixbay-card-watcher" "$tmp"
  chmod +x "$tmp"
  bash -n "$tmp" || { rm -f "$tmp"; die "Invalid syntax: mixbay-card-watcher"; }
  mv -f "$tmp" "$BIN_DIR/mixbay-card-watcher"
  if "$BIN_DIR/mixbay-card-watcher" --self-test >/dev/null 2>&1; then
    ok "mixbay-card-watcher deployed ($BIN_DIR/mixbay-card-watcher)"
  else
    warn "mixbay-card-watcher deployed but its self-test failed"
  fi
  UNIT_DIR="$HOME/.config/systemd/user"
  mkdir -p "$UNIT_DIR"
  cat > "$UNIT_DIR/mixbay-card-watcher.service" <<'EOF'
[Unit]
Description=Mixbay supported-card watcher

[Service]
Type=simple
ExecStart=%h/.local/bin/mixbay-card-watcher
# on-failure, not always: the watcher exits 0 when pactl/jq are missing, and
# restarting it every 3 s would only hide that from the journal.
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  systemctl --user enable mixbay-card-watcher.service >/dev/null 2>&1 || true
  # Restart, not just enable: an update must load the new script in place.
  systemctl --user restart mixbay-card-watcher.service >/dev/null 2>&1 \
    && ok "card watcher service enabled (event-driven, works while Mixbay is closed)" \
    || warn "could not start mixbay-card-watcher.service — run: systemctl --user enable --now mixbay-card-watcher"
fi

# -----------------------------------------------------------------------------
# 2b2. Login autostart. The Hyprland autostart.lua line is kept for machines
#      where the Lua hook fires, but a user unit is the reliable path: the
#      event has been observed not to run on a cold UWSM/Hyprland start. Both
#      call --run, which is flocked and idempotent while a Mixbay window exists.
# -----------------------------------------------------------------------------
UNIT_DIR="$HOME/.config/systemd/user"
mkdir -p "$UNIT_DIR"
cat > "$UNIT_DIR/mixbay-autostart.service" <<'EOF'
[Unit]
Description=Mixbay login autostart
After=graphical-session.target
ConditionPathExists=%h/.local/bin/mixbay-startup

[Service]
Type=oneshot
ExecStart=%h/.local/bin/mixbay-startup --run
RemainAfterExit=yes

[Install]
WantedBy=graphical-session.target
EOF
systemctl --user daemon-reload >/dev/null 2>&1 || true
systemctl --user enable mixbay-autostart.service >/dev/null 2>&1 \
  && ok "Mixbay login autostart unit enabled" \
  || warn "autostart unit installed but not enabled"

# -----------------------------------------------------------------------------
# 2c. Aggregate devices: one service restores the active recipe at login, one
#     event-driven guard repairs links a graph editor removed. Both are inert
#     while no aggregate is active (ConditionPathExists), so they never fight
#     a normal PipeWire graph.
# -----------------------------------------------------------------------------
if [[ -f "$SCRIPT_DIR/foundation/mixbay-aggregate-guard" ]]; then
  AG_TMP="$(mktemp "$BIN_DIR/.mixbay-aggregate-guard.XXXXXX")"
  cp "$SCRIPT_DIR/foundation/mixbay-aggregate-guard" "$AG_TMP"
  chmod +x "$AG_TMP"
  bash -n "$AG_TMP" || { rm -f "$AG_TMP"; die "Invalid syntax: mixbay-aggregate-guard"; }
  mv -f "$AG_TMP" "$BIN_DIR/mixbay-aggregate-guard"
  ok "mixbay-aggregate-guard deployed: $BIN_DIR/mixbay-aggregate-guard"
fi
UNIT_DIR="$HOME/.config/systemd/user"
mkdir -p "$UNIT_DIR"
cat > "$UNIT_DIR/mixbay-aggregate.service" <<'EOF'
[Unit]
Description=Mixbay aggregate devices (restore active recipe)
After=pipewire.service wireplumber.service

[Service]
Type=oneshot
ExecStart=%h/.local/bin/mosquito-mixbay-actions aggregate-restore
RemainAfterExit=yes

[Install]
WantedBy=graphical-session.target
EOF
cat > "$UNIT_DIR/mixbay-aggregate-guard.service" <<'EOF'
[Unit]
Description=Mixbay aggregate link guard
After=mixbay-aggregate.service
ConditionPathExists=%h/.config/mosquitomixbay/aggregate/active.json

[Service]
Type=simple
ExecStart=%h/.local/bin/mixbay-aggregate-guard
Restart=on-failure
RestartSec=3

[Install]
WantedBy=graphical-session.target
EOF
systemctl --user daemon-reload >/dev/null 2>&1 || true
systemctl --user enable mixbay-aggregate.service mixbay-aggregate-guard.service >/dev/null 2>&1 || true
systemctl --user restart mixbay-aggregate.service mixbay-aggregate-guard.service >/dev/null 2>&1 \
  && ok "aggregate services enabled" \
  || warn "aggregate services installed but not started — run: systemctl --user enable --now mixbay-aggregate mixbay-aggregate-guard"

# -----------------------------------------------------------------------------
# 3. Hyprland float rule (same marked-block pattern as siblings)
# -----------------------------------------------------------------------------
HYPR_CONF="$HOME/.config/hypr/hyprland.lua"
mkdir -p "$HOME/.config/hypr"
touch "$HYPR_CONF"
# One size for every mosquito TUI: width from the column grid at the screen
# DPI, height from the opening monitor's ratio (code/lib/hypr-tui.sh). The
# scratchpad keeps its bigger panel, monitor-relative so it fits any screen.
TUI_W="$(HYPRLAND_CONFIG="$HYPR_CONF" bash "$(dirname "${BASH_SOURCE[0]}")/../../../../lib/hypr-tui.sh" width)"
# A block whose end marker is missing must never be deleted with a sed range:
# the range would run to EOF and eat the rest of hyprland.lua.
if grep -qF -- '-- >>> mosquito-mixbay-tui-setup >>>' "$HYPR_CONF"; then
  if grep -qF -- '-- <<< mosquito-mixbay-tui-setup <<<' "$HYPR_CONF"; then
    sed -i '/-- >>> mosquito-mixbay-tui-setup >>>/,/-- <<< mosquito-mixbay-tui-setup <<</d' "$HYPR_CONF"
  else
    warn "Hyprland block in $HYPR_CONF has no end marker; leaving the file untouched"
  fi
fi
if ! grep -qF -- '-- >>> mosquito-mixbay-tui-setup >>>' "$HYPR_CONF"; then
  cat >>"$HYPR_CONF" <<EOF
-- >>> mosquito-mixbay-tui-setup >>> float mosquito-mixbay-tui
-- One size for every mosquito TUI (code/lib/hypr-tui.sh): width from the
-- column grid at the screen DPI, height from the monitor ratio.
o.window("org.omarchy.mosquito-mixbay-tui", { float = true, center = true, size = { $TUI_W, "$TUI_W * monitor_h / monitor_w" } })
o.window("org.omarchy.mosquito-mixbay-scratchpad", { float = true, center = true, size = { "monitor_w*0.65", "monitor_h*0.81" } })
-- <<< mosquito-mixbay-tui-setup <<<
EOF
fi
hyprctl reload >/dev/null 2>&1 || true
grep -qF -- '-- >>> mosquito-mixbay-tui-setup >>>' "$HYPR_CONF" \
  && ok "Hyprland float rule installed ($HYPR_CONF)" \
  || warn "Hyprland float rule not installed ($HYPR_CONF)"

# -----------------------------------------------------------------------------
# 4. Profile-owned tooling (oscmix, evo_raw kmod) is not installed here.
#    Installing an interface profile runs the integration it declares:
#    oscmix for the RME cards, evo-raw for the EVO 8/4. Without a profile the
#    bay stays in DEMO mode, which is the point of the profile gateway.
# -----------------------------------------------------------------------------

# -----------------------------------------------------------------------------
# 5. EVO 8 USB capture enable is part of the evo-raw integration: the audio
#    foundation installs the udev hook when the EVO profile is set up.
# -----------------------------------------------------------------------------

# -----------------------------------------------------------------------------
# 5b. Audio foundation: deployed in step 1, but NOT applied here. A clean
#     Mixbay install leaves PipeWire/WirePlumber and the cards untouched; the
#     foundation is a per-interface step, applied when a profile is added and
#     that interface has been connected once (Settings → Audio foundation, or
#     the first-connection prompt). Re-running this installer therefore never
#     rewrites existing settings, profiles or foundation state.
# -----------------------------------------------------------------------------
if ((NO_FOUNDATION)); then
  ok "audio foundation not applied (--no-foundation)"
else
  ok "audio foundation left for a profile's first connection"
fi

# -----------------------------------------------------------------------------
# 6. Menu: lives in Setup ▸ mosquito (no Apps .desktop), like the siblings
# -----------------------------------------------------------------------------
rm -f "$HOME/.local/share/applications/mosquito-mixbay.desktop"
command -v update-desktop-database >/dev/null && update-desktop-database "$HOME/.local/share/applications" 2>/dev/null || true
ok "menu: mosquitomixbay lives in Setup ▸ mosquito (no apps .desktop)"

info "mosquitomixbay ready — run: mosquito-mixbay"
info "status: $(mixbay_status)"

#!/usr/bin/env bash
set -euo pipefail
[[ -f "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/go-build-env.bash" ]] && source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/go-build-env.bash"  # contained Go caches (no ~/go)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/elevate.bash"  # mq_sudo

info()  { echo -e "\033[1;34m==>\033[0m $*"; }
ok()    { echo -e "\033[1;32m ✓\033[0m $*"; }
warn()  { echo -e "\033[1;33m !\033[0m $*"; }
die()   { warn "$*"; exit 1; }

YES=0 STATUS_ONLY=0 UNINSTALL=0 NO_FOUNDATION=0 FROM_RELEASE=0
for a in "$@"; do case "$a" in
  -y|--yes) YES=1 ;;                # accepted for the audio-stack orchestrator; nothing prompts here
  --status) STATUS_ONLY=1 ;;
  --no-foundation) NO_FOUNDATION=1 ;;
  --uninstall) UNINSTALL=1 ;;
  --from-release) FROM_RELEASE=1 ;;  # install signed release binaries instead of building
  *) warn "unknown option ignored: $a" ;;
esac; done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
XDG_CONF="${XDG_CONFIG_HOME:-$HOME/.config}"
MIXBAY_CONF="${MIXBAY_CONFIG_DIR:-$XDG_CONF/mosquitomixbay}"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
BIN_DIR="$HOME/.local/bin"
strip_hypr_block(){
  local f="$1" tmp
  grep -qF -- '-- >>> mosquito-mixbay-tui-setup >>>' "$f" 2>/dev/null || return 0
  if ! grep -qF -- '-- <<< mosquito-mixbay-tui-setup <<<' "$f" 2>/dev/null; then
    warn "Hyprland block in $f has no end marker; leaving the file untouched"
    return 0
  fi
  tmp="$(mktemp "$f.XXXXXX")" || return 1
  if awk -v s='-- >>> mosquito-mixbay-tui-setup >>>' -v e='-- <<< mosquito-mixbay-tui-setup <<<' '
        !skip && index($0, s) { skip = 1; next }
        skip && index($0, e) { skip = 0; next }
        !skip { print }
      ' "$f" > "$tmp"; then
    mv -f "$tmp" "$f" || { rm -f "$tmp"; return 1; }
  else
    rm -f "$tmp"; return 1
  fi
}

mixbay_status(){
  local tui="$BIN_DIR/mosquito-mixbay-tui" disp="$BIN_DIR/mosquito-mixbay"
  [[ -x $disp && -x $tui ]] || { echo missing; return; }
  local miss=""
  grep -qF "mosquito-mixbay-tui-setup" "$XDG_CONF/hypr/hyprland.lua" 2>/dev/null || miss="${miss:+$miss, }hyprland float rule"
  if [[ -e /dev/evo8 || -e /dev/evo4 ]] \
     || jq -e '(.devices.evo8.installed == true) or (.devices.evo4.installed == true)' \
          "$MIXBAY_CONF/foundation.json" >/dev/null 2>&1; then
    [[ -e /dev/evo8 || -e /dev/evo4 ]] || miss="${miss:+$miss, }evo_raw kmod (demo mode only)"
  fi
  if jq -e '.devices | to_entries | any(.value.installed == true)' \
       "$MIXBAY_CONF/foundation.json" >/dev/null 2>&1; then
    [[ -f "$XDG_CONF/wireplumber/wireplumber.conf.d/50-mixbay-interfaces.conf" ]] \
      || miss="${miss:+$miss, }audio foundation (WirePlumber/udev/rate)"
  fi
  [[ -x "$BIN_DIR/mixbay-reverse" ]] || miss="${miss:+$miss, }reverse harness (usbmon)"
  [[ -n $miss ]] && { echo "partial:missing ${miss# }"; return; }
  echo ok
}

if ((STATUS_ONLY)); then mixbay_status; exit 0; fi

if ! lm_guard_check "the Mixbay installer"; then exit 1; fi

if ((UNINSTALL)); then
  info "Uninstalling mosquitomixbay (userspace only)"
  if [[ -x "$SCRIPT_DIR/foundation/audio-foundation.sh" ]]; then
    bash "$SCRIPT_DIR/foundation/audio-foundation.sh" --remove \
      || warn "audio foundation removal reported a problem"
  fi
  integ="$DATA_DIR/mosquitomixbay/integrations"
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
  rm -f "$MIXBAY_CONF/aggregate/lock" "$MIXBAY_CONF/aggregate/unlocked"
  [[ -x "$BIN_DIR/mosquito-mixbay-actions" ]] && [[ -f "$MIXBAY_CONF/aggregate/active.json" ]] \
    && "$BIN_DIR/mosquito-mixbay-actions" aggregate-deactivate >/dev/null 2>&1 || true
  systemctl --user disable --now mixbay-autostart.service mixbay-aggregate-guard.service mixbay-aggregate.service mixbay-card-watcher.service >/dev/null 2>&1 || true
  rm -f "$XDG_CONF/systemd/user/mixbay-autostart.service" "$XDG_CONF/systemd/user/mixbay-aggregate.service" "$XDG_CONF/systemd/user/mixbay-aggregate-guard.service" "$XDG_CONF/systemd/user/mixbay-card-watcher.service"
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  rm -f "${XDG_RUNTIME_DIR:-/tmp}/mosquito-mixbay-tui.pid" "${XDG_RUNTIME_DIR:-/tmp}/mosquito-mixbay.pid"
  rm -f "$BIN_DIR/mosquito-mixbay" "$BIN_DIR/mosquito-mixbay-actions" "$BIN_DIR/mosquito-mixbay-tui" "$BIN_DIR/mixbay-integration" "$BIN_DIR/mixbay-update" "$BIN_DIR/mosquito-mixbay-compat" "$BIN_DIR/mixbay-audio-foundation" "$BIN_DIR/mixbay-audio-defaults" "$BIN_DIR/mixbay-setup-ssl12" "$BIN_DIR/mixbay-oscmix-gtk" "$BIN_DIR/mixbay-oscmix-qt" "$BIN_DIR/mixbay-startup" "$BIN_DIR/mixbay-reverse" "$BIN_DIR/mixbay-card-watcher" "$BIN_DIR/mixbay-aggregate-guard" "$BIN_DIR/move-audio"
  ok "binaries removed from $BIN_DIR"
  if [[ -f "$XDG_CONF/hypr/hyprland.lua" ]]; then
    if grep -qF -- '-- >>> mosquito-mixbay-tui-setup >>>' "$XDG_CONF/hypr/hyprland.lua" \
       && grep -qF -- '-- <<< mosquito-mixbay-tui-setup <<<' "$XDG_CONF/hypr/hyprland.lua"; then
      strip_hypr_block "$XDG_CONF/hypr/hyprland.lua" && hyprctl reload >/dev/null 2>&1 || true
      ok "Hyprland float rule removed"
    else
      warn "Hyprland block markers are incomplete; edit $XDG_CONF/hypr/hyprland.lua by hand"
    fi
  fi
  rm -f "$DATA_DIR/applications/mosquito-mixbay.desktop"
  command -v update-desktop-database >/dev/null && update-desktop-database "$DATA_DIR/applications" 2>/dev/null || true
  if [[ -f /etc/udev/rules.d/99-evo8-capture.rules || -f /usr/local/lib/mosquitomixbay/evo8-capture-enable.py ]]; then
    mq_sudo bash -c 'rm -f /etc/udev/rules.d/99-evo8-capture.rules /usr/local/lib/mosquitomixbay/evo8-capture-enable.py; udevadm control --reload-rules' \
      && ok "EVO 8 capture helper removed" \
      || warn "could not remove the EVO 8 capture helper (needs sudo)"
  fi
  [[ -e /dev/evo8 || -e /dev/evo4 ]] && warn "evo_raw kmod left in place ($(ls /dev/evo* 2>/dev/null | tr '\n' ' ')) — sudo modprobe -r evo_raw to unload it."
  ok "mosquitomixbay uninstalled — demo/device state kept under $MIXBAY_CONF"
  exit 0
fi

mkdir -p "$BIN_DIR"

for f in mosquito-mixbay mosquito-mixbay-actions; do
  [[ -f "$SCRIPT_DIR/$f" ]] || die "$f not found next to this script"
  tmp="$(mktemp "$BIN_DIR/.$f.XXXXXX")"
  cp "$SCRIPT_DIR/$f" "$tmp"
  chmod +x "$tmp"
  bash -n "$tmp" || { rm -f "$tmp"; die "Invalid syntax: $f"; }
  mv -f "$tmp" "$BIN_DIR/$f"
  ok "$f deployed: $BIN_DIR/$f"
done

if [[ -f "$SCRIPT_DIR/compat/interface-onboarding.sh" ]]; then
  COMPAT_TMP="$(mktemp "$BIN_DIR/.mosquito-mixbay-compat.XXXXXX")"
  cp "$SCRIPT_DIR/compat/interface-onboarding.sh" "$COMPAT_TMP"
  chmod +x "$COMPAT_TMP"
  bash -n "$COMPAT_TMP" || { rm -f "$COMPAT_TMP"; die "Invalid syntax: mosquito-mixbay-compat"; }
  mv -f "$COMPAT_TMP" "$BIN_DIR/mosquito-mixbay-compat"
  ok "mosquito-mixbay-compat deployed: $BIN_DIR/mosquito-mixbay-compat"
fi

if [[ -f "$SCRIPT_DIR/foundation/audio-foundation.sh" ]]; then
  FOUNDATION_TMP="$(mktemp "$BIN_DIR/.mixbay-audio-foundation.XXXXXX")"
  cp "$SCRIPT_DIR/foundation/audio-foundation.sh" "$FOUNDATION_TMP"
  chmod +x "$FOUNDATION_TMP"
  bash -n "$FOUNDATION_TMP" || { rm -f "$FOUNDATION_TMP"; die "Invalid syntax: mixbay-audio-foundation"; }
  mv -f "$FOUNDATION_TMP" "$BIN_DIR/mixbay-audio-foundation"
  ok "mixbay-audio-foundation deployed: $BIN_DIR/mixbay-audio-foundation"
fi

if [[ -f "$SCRIPT_DIR/harness/mixbay-reverse.py" ]]; then
  tmp="$(mktemp "$BIN_DIR/.mixbay-reverse.XXXXXX")"
  cp "$SCRIPT_DIR/harness/mixbay-reverse.py" "$tmp"
  chmod +x "$tmp"
  python3 -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[2], "exec")' "$tmp" mixbay-reverse 2>/dev/null \
    || warn "mixbay-reverse deployed but python syntax check failed"
  mv -f "$tmp" "$BIN_DIR/mixbay-reverse"
  ok "mixbay-reverse deployed: $BIN_DIR/mixbay-reverse"
fi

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

if [[ -f "$SCRIPT_DIR/startup/mixbay-startup" ]]; then
  tmp="$(mktemp "$BIN_DIR/.mixbay-startup.XXXXXX")"
  cp "$SCRIPT_DIR/startup/mixbay-startup" "$tmp"
  chmod +x "$tmp"
  bash -n "$tmp" || { rm -f "$tmp"; die "Invalid syntax: mixbay-startup"; }
  mv -f "$tmp" "$BIN_DIR/mixbay-startup"
  "$BIN_DIR/mixbay-startup" --apply || warn "could not write the Mixbay autostart line"
  ok "mixbay-startup deployed (login + scratchpad, on by default)"
fi

SSL12_SETUP_SRC="$SCRIPT_DIR/../../../Apps/douze/setup-douze.sh"
if [[ -f "$SSL12_SETUP_SRC" ]]; then
  SSL12_TMP="$(mktemp "$BIN_DIR/.mixbay-setup-ssl12.XXXXXX")"
  cat > "$SSL12_TMP" <<'EOF'
#!/usr/bin/env bash
find_setup() {
  local actions root cand
  actions="$HOME/.local/bin/mosquitomarchy-actions"
  if [[ -e $actions ]]; then
    root="$(cd "$(dirname "$(readlink -f "$actions")")/../.." 2>/dev/null && pwd || true)"
    [[ -n $root ]] && cand="$root/code/modules/Apps/douze/setup-douze.sh"
    [[ -n ${cand:-} && -f $cand ]] && { printf '%s\n' "$cand"; return 0; }
  fi
  cand="$HOME/mosquitOmarchy/code/modules/Apps/douze/setup-douze.sh"
  [[ -f $cand ]] && { printf '%s\n' "$cand"; return 0; }
  return 1
}
setup="$(find_setup)" || { echo "setup-douze.sh not found" >&2; exit 1; }
exec bash "$setup" -y --update --restart-pipewire "$@"
EOF
  chmod +x "$SSL12_TMP"
  mv -f "$SSL12_TMP" "$BIN_DIR/mixbay-setup-ssl12"
  ok "mixbay-setup-ssl12 deployed: $BIN_DIR/mixbay-setup-ssl12"
fi


release_installed=0
if (( FROM_RELEASE )); then
  if [[ -x "$BIN_DIR/mixbay-update" ]]; then
    info "installing the latest signed Mixbay release"
    if "$BIN_DIR/mixbay-update"; then
      release_installed=1
    else
      warn "release install failed — falling back to a local build"
    fi
  else
    warn "mixbay-update is not installed yet — this first install builds from source"
  fi
fi

if (( ! release_installed )) && ! command -v go >/dev/null 2>&1; then
  warn "go not found — mosquito-mixbay-tui won't be built. Install go (mise / pacman -S go) and re-run, or re-run with --from-release once mixbay-update is installed."
elif (( ! release_installed )); then
  TUI_TMP_OUT="$(mktemp "$BIN_DIR/.mosquito-mixbay-tui.XXXXXX")"
  TUI_VERSION="$(awk -F= '$1=="mixbay"{print $2; exit}' "$SCRIPT_DIR/../../../../../VERSIONS" 2>/dev/null || true)"
  [[ -n $TUI_VERSION ]] || TUI_VERSION="$(cat "$SCRIPT_DIR/../../../../../VERSION" 2>/dev/null || true)"
  [[ -n $TUI_VERSION ]] || warn "No version found — building mosquito-mixbay-tui without a version badge."
  if (cd "$SCRIPT_DIR/tui-go" && go build -trimpath -buildvcs=false -ldflags "-X main.appVersion=$TUI_VERSION" -o "$TUI_TMP_OUT" .); then
    chmod +x "$TUI_TMP_OUT"
    mv -f "$TUI_TMP_OUT" "$BIN_DIR/mosquito-mixbay-tui"
    ok "mosquito-mixbay-tui built and deployed ($BIN_DIR/mosquito-mixbay-tui)"
    ok "sha256 $(sha256sum "$BIN_DIR/mosquito-mixbay-tui" | cut -d' ' -f1)"
  else
    rm -f "$TUI_TMP_OUT"
    warn "mosquito-mixbay-tui build failed — re-run after fixing the cause."
  fi
  for cmd in mixbay-integration mixbay-update; do
    out="$(mktemp "$BIN_DIR/.$cmd.XXXXXX")"
    if (cd "$SCRIPT_DIR/tui-go" && go build -trimpath -buildvcs=false -o "$out" "./cmd/$cmd"); then
      chmod +x "$out"
      mv -f "$out" "$BIN_DIR/$cmd"
      ok "$cmd built and deployed ($BIN_DIR/$cmd)"
    else
      rm -f "$out"
      warn "$cmd build failed"
    fi
  done
fi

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
  UNIT_DIR="$XDG_CONF/systemd/user"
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
  systemctl --user restart mixbay-card-watcher.service >/dev/null 2>&1 \
    && ok "card watcher service enabled (event-driven, works while Mixbay is closed)" \
    || warn "could not start mixbay-card-watcher.service — run: systemctl --user enable --now mixbay-card-watcher"
fi

UNIT_DIR="$XDG_CONF/systemd/user"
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

if [[ -f "$SCRIPT_DIR/foundation/mixbay-aggregate-guard" ]]; then
  AG_TMP="$(mktemp "$BIN_DIR/.mixbay-aggregate-guard.XXXXXX")"
  cp "$SCRIPT_DIR/foundation/mixbay-aggregate-guard" "$AG_TMP"
  chmod +x "$AG_TMP"
  bash -n "$AG_TMP" || { rm -f "$AG_TMP"; die "Invalid syntax: mixbay-aggregate-guard"; }
  mv -f "$AG_TMP" "$BIN_DIR/mixbay-aggregate-guard"
  ok "mixbay-aggregate-guard deployed: $BIN_DIR/mixbay-aggregate-guard"
fi
UNIT_DIR="$XDG_CONF/systemd/user"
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
cat > "$UNIT_DIR/mixbay-aggregate-guard.service" <<EOF
[Unit]
Description=Mixbay aggregate link guard
After=mixbay-aggregate.service
ConditionPathExists=$MIXBAY_CONF/aggregate/active.json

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

HYPR_CONF="$XDG_CONF/hypr/hyprland.lua"
mkdir -p "$XDG_CONF/hypr"
touch "$HYPR_CONF"
TUI_W="$(HYPRLAND_CONFIG="$HYPR_CONF" bash "$(dirname "${BASH_SOURCE[0]}")/../../../../lib/hypr-tui.sh" width)"
strip_hypr_block "$HYPR_CONF"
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



if ((NO_FOUNDATION)); then
  ok "audio foundation not applied (--no-foundation)"
else
  ok "audio foundation left for a profile's first connection"
fi

rm -f "$DATA_DIR/applications/mosquito-mixbay.desktop"
command -v update-desktop-database >/dev/null && update-desktop-database "$DATA_DIR/applications" 2>/dev/null || true
ok "menu: mosquitomixbay lives in Setup ▸ mosquito (no apps .desktop)"

info "mosquitomixbay ready — run: mosquito-mixbay"
info "status: $(mixbay_status)"

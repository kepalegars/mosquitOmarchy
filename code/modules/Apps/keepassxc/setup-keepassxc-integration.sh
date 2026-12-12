#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/gui-run.bash"  # gui-run: reopen in a terminal when launched from a file manager
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/elevate.bash"  # mq_sudo: native pkexec prompt when not root
set -euo pipefail

info() { echo -e "\033[1;34m==>\033[0m $*"; }
ok()   { echo -e "\033[1;32m ✓\033[0m $*"; }
warn() { echo -e "\033[1;33m !\033[0m $*"; }
err()  { echo -e "\033[1;31m ✗\033[0m $*" >&2; }
hr()   { printf '%.0s─' {1..70}; echo; }

KPXC_DBUS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/dbus-1/services"
KPXC_DBUS_FILE="$KPXC_DBUS_DIR/org.freedesktop.secrets.service"
KPXC_DBUS_BAK="$KPXC_DBUS_DIR/org.freedesktop.secrets.service.pre-keepassxc"
KPXC_AUTOSTART_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/autostart"
KPXC_AUTOSTART_SHADE='gnome-keyring-secrets.desktop'
KPXC_INI_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/keepassxc"
KPXC_INI="$KPXC_INI_DIR/keepassxc.ini"
KPXC_INI_BAK="$KPXC_INI.pre-keepassxc"
KPXC_PROXY="/usr/bin/keepassxc-proxy"
KPXC_CHROME_ID="oboonakemofpalcgghocfoadofidjkkk"
KPXC_EDGE_ID="pdffhmdngciaglkoonimfcmckehcpafo"

WANT_SECRET_SERVICE=0
for a in "$@"; do case "$a" in
  -y|--yes) : ;;
  --secret-service|--replace-keyring) WANT_SECRET_SERVICE=1 ;;
  --status) MODE=status ;;
  --window-rule) MODE=window-rule ;;
  --remove|--uninstall) MODE=remove ;;
  -h|--help) sed -n '2,59p' "$0"; exit 0 ;;
esac; done
MODE="${MODE:-apply}"

set_fdo_enabled(){
  local enabled="$1"
  [[ -f $KPXC_INI ]] || { mkdir -p "$KPXC_INI_DIR"; printf '\n' > "$KPXC_INI"; }
  if [[ ! -e $KPXC_INI_BAK ]]; then cp -f "$KPXC_INI" "$KPXC_INI_BAK"; fi
  python3 - "$KPXC_INI" "$enabled" <<'PY'
import configparser, pathlib, sys
p = pathlib.Path(sys.argv[1]); val = sys.argv[2]
c = configparser.ConfigParser()
c.optionxform = str
c.read(p)
if not c.has_section("FdoSecrets"):
    c.add_section("FdoSecrets")
c.set("FdoSecrets", "Enabled", val)
with open(p, "w") as fh:
    c.write(fh)
PY
}

fdo_enabled(){
  python3 - "$KPXC_INI" <<'PY' 2>/dev/null || echo no
import configparser, sys
c = configparser.ConfigParser(); c.read(sys.argv[1])
print("yes" if c.getboolean("FdoSecrets", "Enabled", fallback=False) else "no")
PY
}

set_browser_enabled(){
  [[ -f $KPXC_INI ]] || { mkdir -p "$KPXC_INI_DIR"; printf '\n' > "$KPXC_INI"; }
  if [[ ! -e $KPXC_INI_BAK ]]; then cp -f "$KPXC_INI" "$KPXC_INI_BAK"; fi
  python3 - "$KPXC_INI" <<'PY'
import configparser, pathlib, sys
p = pathlib.Path(sys.argv[1])
c = configparser.ConfigParser(); c.optionxform = str; c.read(p)
if not c.has_section("Browser"):
    c.add_section("Browser")
c.set("Browser", "Enabled", "true")
with open(p, "w") as fh:
    c.write(fh)
PY
}

set_tray_on_close(){
  [[ -f $KPXC_INI ]] || { mkdir -p "$KPXC_INI_DIR"; printf '\n' > "$KPXC_INI"; }
  if [[ ! -e $KPXC_INI_BAK ]]; then cp -f "$KPXC_INI" "$KPXC_INI_BAK"; fi
  python3 - "$KPXC_INI" <<'PY'
import configparser, pathlib, sys
p = pathlib.Path(sys.argv[1])
c = configparser.ConfigParser()
c.optionxform = str
c.read(p)
if not c.has_section("GUI"):
    c.add_section("GUI")
for k, v in (("ShowTrayIcon", "true"), ("MinimizeToTray", "true"),
             ("MinimizeOnClose", "true")):
    c.set("GUI", k, v)
with open(p, "w") as fh:
    c.write(fh)
PY
  ok "keepassxc.ini: tray icon on, minimize-to-tray on, minimize-on-close on (backup: $KPXC_INI_BAK)"
}

tray_on_close(){
  python3 - "$KPXC_INI" <<'PY' 2>/dev/null || echo no
import configparser, sys
c = configparser.ConfigParser(); c.read(sys.argv[1])
ok = all(c.getboolean("GUI", k, fallback=False) for k in ("ShowTrayIcon", "MinimizeToTray", "MinimizeOnClose"))
print("yes" if ok else "no")
PY
}

KPXC_HYPR="$HOME/.config/hypr/hyprland.lua"
ensure_window_rule(){
  mkdir -p "$(dirname "$KPXC_HYPR")"
  touch "$KPXC_HYPR"
  sed -i '/-- >>> keepassxc-window-setup >>>/,/-- <<< keepassxc-window-setup <<</d' "$KPXC_HYPR"
  cat >> "$KPXC_HYPR" <<'EOF'
-- >>> keepassxc-window-setup >>> KeePassXC is a fixed-size password window:
-- float and center it instead of tiling it. Matches the native Wayland app-id
-- and the XWayland class (StartupWMClass=keepassxc). Monitor-relative size, so
-- the panel keeps its footprint on a laptop and on a 4K screen. Managed by the
-- keepassxc module — no separate tweak to apply.
o.window("org.keepassxc.KeePassXC", { float = true, center = true, size = { "monitor_w*0.65", "monitor_h*0.73" } })
o.window({ class = "(?i)^keepassxc$" }, { float = true, center = true, size = { "monitor_w*0.65", "monitor_h*0.73" } })
-- <<< keepassxc-window-setup <<<
EOF
  hyprctl reload >/dev/null 2>&1 || true
  ok "Hyprland float/center rule installed/updated ($KPXC_HYPR)"
}

remove_window_rule(){
  [[ -f $KPXC_HYPR ]] || return 0
  sed -i '/-- >>> keepassxc-window-setup >>>/,/-- <<< keepassxc-window-setup <<</d' "$KPXC_HYPR"
  hyprctl reload >/dev/null 2>&1 || true
  ok "Hyprland float/center rule removed."
}

install_browser_manifests(){
  if [[ ! -x $KPXC_PROXY ]]; then
    warn "keepassxc-proxy not found ($KPXC_PROXY) — browser integration unavailable."
    return 0
  fi

  local ff="$HOME/.mozilla/native-messaging-hosts"
  mkdir -p "$ff"
  cat > "$ff/org.keepassxc.keepassxc_browser.json" <<EOF
{
  "allowed_extensions": ["keepassxc-browser@keepassxc.org"],
  "description": "KeePassXC integration with native messaging support",
  "name": "org.keepassxc.keepassxc_browser",
  "path": "$KPXC_PROXY",
  "type": "stdio"
}
EOF
  ok "Firefox/Zen native-messaging manifest: $ff/org.keepassxc.keepassxc_browser.json"

  local nm
  for nm in \
    "${XDG_CONFIG_HOME:-$HOME/.config}/google-chrome/NativeMessagingHosts" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/chromium/NativeMessagingHosts" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/BraveSoftware/Brave-Browser/NativeMessagingHosts" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/vivaldi/NativeMessagingHosts"; do
    mkdir -p "$nm"
    cat > "$nm/org.keepassxc.keepassxc_browser.json" <<EOF
{
  "allowed_origins": [
    "chrome-extension://$KPXC_CHROME_ID/",
    "chrome-extension://$KPXC_EDGE_ID/"
  ],
  "description": "KeePassXC integration with native messaging support",
  "name": "org.keepassxc.keepassxc_browser",
  "path": "$KPXC_PROXY",
  "type": "stdio"
}
EOF
  done
  ok "Chromium-family native-messaging manifest installed (Chrome/Chromium/Brave/Vivaldi)."
  set_browser_enabled
  ok "keepassxc.ini: [Browser] Enabled=true"
}

remove_browser_manifests(){
  local f
  for f in \
    "$HOME/.mozilla/native-messaging-hosts/org.keepassxc.keepassxc_browser.json" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/google-chrome/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/chromium/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/BraveSoftware/Brave-Browser/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json" \
    "${XDG_CONFIG_HOME:-$HOME/.config}/vivaldi/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json"; do
    [[ -f $f ]] && rm -f "$f" && ok "removed $f"
  done
}

start_gnome_keyring(){
  systemctl --user start gnome-keyring-daemon.socket >/dev/null 2>&1 || true
  systemctl --user start gnome-keyring-daemon.service >/dev/null 2>&1 || true
  if ! pgrep -x gnome-keyring-daemon >/dev/null 2>&1; then
    setsid --fork gnome-keyring-daemon --start --foreground --components=secrets >/dev/null 2>&1 &
    disown
  fi
}

restore_omarchy_keyring(){
  local changed=0
  if [[ -f $KPXC_DBUS_FILE ]] && grep -qE 'KeePassXCSecretService|Exec=/usr/bin/keepassxc' "$KPXC_DBUS_FILE" 2>/dev/null; then
    rm -f "$KPXC_DBUS_FILE"; changed=1
  fi
  if [[ -f $KPXC_DBUS_BAK ]]; then
    if grep -qE 'KeePassXCSecretService|Exec=/usr/bin/keepassxc' "$KPXC_DBUS_BAK" 2>/dev/null; then
      rm -f "$KPXC_DBUS_BAK"
    else
      mv -f "$KPXC_DBUS_BAK" "$KPXC_DBUS_FILE" 2>/dev/null || true
    fi
    changed=1
  fi
  if [[ -f "$KPXC_AUTOSTART_DIR/$KPXC_AUTOSTART_SHADE" ]]; then
    rm -f "$KPXC_AUTOSTART_DIR/$KPXC_AUTOSTART_SHADE"; changed=1
  fi
  systemctl --user unmask gnome-keyring-daemon.service >/dev/null 2>&1 || true
  systemctl --user unmask gnome-keyring-daemon.socket >/dev/null 2>&1 || true
  if [[ "$(fdo_enabled)" == yes ]]; then
    set_fdo_enabled false; changed=1
  fi
  if (( changed )); then
    ok "Omarchy's gnome-keyring secret service restored; KeePassXC FdoSecrets disabled."
    warn "Restart KeePassXC once (quit from the tray, then relaunch) so it releases 'org.freedesktop.secrets'."
  else
    ok "Omarchy's gnome-keyring secret service already in place."
  fi
  start_gnome_keyring
}

ensure_package(){
  if command -v keepassxc >/dev/null 2>&1; then
    ok "keepassxc package present ($(pacman -Q keepassxc 2>/dev/null | cut -d' ' -f2))"
    return 0
  fi
  mq_sudo -v || { err "Password required to install keepassxc."; return 1; }
  mq_sudo pacman -S --needed --noconfirm keepassxc \
    || { err "pacman failed to install keepassxc."; return 1; }
  ok "keepassxc installed"
}

write_dbus_override(){
  mkdir -p "$KPXC_DBUS_DIR"
  if [[ ! -e "$KPXC_DBUS_BAK" && -f "$KPXC_DBUS_FILE" ]]; then
    cp -f "$KPXC_DBUS_FILE" "$KPXC_DBUS_BAK"
  fi
  cat > "$KPXC_DBUS_FILE" <<'EOF'
# >>> mosquitOmarchy_KeePassXCSecretService
[D-BUS Service]
Name=org.freedesktop.secrets
Exec=/usr/bin/keepassxc
# <<< mosquitOmarchy_KeePassXCSecretService
EOF
  ok "DBus Secret Service → keepassxc (the system gnome-keyring file is untouched)"
}

write_autostart_shade(){
  mkdir -p "$KPXC_AUTOSTART_DIR"
  cat > "$KPXC_AUTOSTART_DIR/$KPXC_AUTOSTART_SHADE" <<'EOF'
# >>> mosquitOmarchy_KeePassXCSecretService
# ~/.config/autostart wins over /etc/xdg/autostart: the gnome-keyring secrets
# component never starts, so KeePassXC owns the D-Bus name alone.
[Desktop Entry]
Type=Application
Hidden=true
OnlyShowIn=
# <<< mosquitOmarchy_KeePassXCSecretService
EOF
  ok "gnome-keyring-secrets autostart shadowed with Hidden=true"
}

mask_daemon_service(){
  systemctl --user mask gnome-keyring-daemon.service > /dev/null 2>&1 \
    || warn "systemctl --user mask gnome-keyring-daemon.service failed."
  ok "gnome-keyring-daemon.service masked (user session)"
}

start_keepassxc(){
  pkill -f 'gnome-keyring-daemon' > /dev/null 2>&1 || true
  sleep 0.3
  if command -v busctl >/dev/null 2>&1; then
    busctl --user stop org.freedesktop.secrets > /dev/null 2>&1 || true
  fi
  setsid --fork /usr/bin/keepassxc >/dev/null 2>&1 &
  disown
  ok "KeePassXC started — it now owns org.freedesktop.secrets."
}

takeover_secret_service(){
  info "Opt-in: making KeePassXC the system Secret Service (REPLACES gnome-keyring)."
  info "Existing gnome-keyring secrets must be MIGRATED MANUALLY to KeePassXC."
  write_dbus_override
  set_fdo_enabled true
  ok "keepassxc.ini: [FdoSecrets] Enabled=true (backup: $KPXC_INI_BAK)"
  write_autostart_shade
  mask_daemon_service
  start_keepassxc
  info "Still to do in the KeePassXC UI: Settings → Secret Service Integration →"
  info "confirm enabled; Database → Database Settings → expose a group."
}

do_status(){
  echo "package        : $(command -v keepassxc >/dev/null && echo present || echo absent)"
  echo "fdo secrets    : $(fdo_enabled)   (secret service owned by KeePassXC when yes)"
  echo "browser integ. : $(python3 - "$KPXC_INI" <<'PY' 2>/dev/null || echo no
import configparser, sys
c = configparser.ConfigParser(); c.read(sys.argv[1])
print("yes" if c.getboolean("Browser", "Enabled", fallback=False) else "no")
PY
)"
  echo "chrome link    : $([[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/google-chrome/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json" ]] && echo manifest-present || echo absent)"
  echo "chromium link  : $([[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/chromium/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json" ]] && echo manifest-present || echo absent)"
  echo "firefox link   : $([[ -f "$HOME/.mozilla/native-messaging-hosts/org.keepassxc.keepassxc_browser.json" ]] && echo manifest-present || echo absent)"
  echo "tray on close  : $(tray_on_close)"
  echo "dbus override  : $([[ -f $KPXC_DBUS_FILE ]] && echo present || echo absent)"
  echo "gnome-keyring  : $(systemctl --user is-enabled gnome-keyring-daemon.service 2>/dev/null || echo n/a)"
  local pin
  pin="$(grep -E '^LastActiveDatabase=' "$KPXC_INI" 2>/dev/null | cut -d= -f2-)"
  echo "pinned DB      : ${pin:-<none — first KeePassXC run chooses it, then it is pinned>}"
}

do_apply(){
  hr
  if (( WANT_SECRET_SERVICE )); then
    info "KeePassXC — password manager + browser integration + SECRET SERVICE takeover."
  else
    info "KeePassXC — password manager + browser integration (Omarchy keyring left intact)."
  fi
  ensure_package

  if (( WANT_SECRET_SERVICE )); then
    takeover_secret_service
  else
    restore_omarchy_keyring
  fi

  install_browser_manifests
  set_tray_on_close
  ensure_window_rule

  if [[ ${MOSQUITOMARCHY_RESTORE:-0} == 1 ]]; then
    info "Default database pin deferred until the backup database is restored."
  elif command -v keepassxc >/dev/null 2>&1; then
    info "Pin the default database, keyed to the one KeePassXC opens at its first run…"
    bash "$(dirname "${BASH_SOURCE[0]}")/keepassxc-default-database.sh" >/dev/null 2>&1 \
      && ok "Default database pinned into keepassxc.ini (RememberLast + LastOpened)". \
      || warn "Database pin NOT set — run 'code/modules/Apps/keepassxc/keepassxc-default-database.sh FILE.kdbx' manually once your DB exists (see the README in this folder)."
  else
    warn "keepassxc missing — skipping the default-database pin."
  fi

  if ! (( WANT_SECRET_SERVICE )); then
    info "Browser link: in KeePassXC → Settings → Browser Integration, tick the"
    info "browsers you use; then in the browser click the KeePassXC-Browser icon"
    info "→ Connect and grant access."
  fi
  hr
}

pin_info(){
  echo -n ""
  local p
  p="$(dirname "${BASH_SOURCE[0]:-$0}")/keepassxc-default-database.sh"
  [[ -f $p ]] && bash "$p" --status 2>/dev/null || true
}

do_remove(){
  info "Undoing the KeePassXC module (Omarchy defaults restored)"
  restore_omarchy_keyring
  remove_browser_manifests
  remove_window_rule
  ok "KeePassXC database and settings were NEVER touched — they stay installed."
  if [[ -f "$(dirname "${BASH_SOURCE[0]}")/keepassxc-default-database.sh" ]]; then
    bash "$(dirname "${BASH_SOURCE[0]}")/keepassxc-default-database.sh" --clear \
      && ok "Default-database pin cleared (stock behaviour — no remembered .kdbx)." \
      || warn "database pin could not be cleared."
  fi
}

case $MODE in
  status) do_status ;;
  window-rule) ensure_window_rule ;;
  remove) do_remove ;;
  *)      do_apply ;;
esac

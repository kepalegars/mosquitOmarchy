#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/gui-run.bash"  # gui-run: reopen in a terminal when launched from a file manager
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/elevate.bash"  # mq_sudo: GUI password prompt, never a blind sudo hang
set -uo pipefail

readonly SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PKG="betterbird-fr-bin"
readonly PROFILE_ROOT="$HOME/.thunderbird"
readonly AUTOSTART_DIR="$HOME/.config/autostart"
readonly AUTOSTART_FILE="$AUTOSTART_DIR/betterbird.desktop"
readonly HYPR_DIALOGS="$SCRIPT_DIR/../../../lib/hypr-dialogs.sh"

G='\033[1;32m'; Y='\033[1;33m'; R='\033[1;31m'; B='\033[1;34m'; N='\033[0m'
msg(){ printf "${B}==>${N} %s\n" "$*"; }
ok(){ printf " ${G}✓${N} %s\n" "$*"; }
warn(){ printf " ${Y}!${N} %s\n" "$*" >&2; }
err(){ printf " ${R}✗${N} %s\n" "$*" >&2; }

install_betterbird(){
  if pacman -Q "$PKG" &>/dev/null; then ok "$PKG already installed"; return 0; fi
  msg "Installing $PKG (AUR) via yay"
  yay -S --needed --noconfirm "$PKG" || { err "failed to install $PKG"; return 1; }
  ok "$PKG installed"
}

profile_dirs(){
  local ini="$PROFILE_ROOT/profiles.ini" p
  if [[ -f $ini ]]; then
    while IFS= read -r p; do
      [[ $p == Path=* ]] || continue
      p="${p#Path=}"
      [[ $p == /* ]] && printf '%s\n' "$p" || printf '%s\n' "$PROFILE_ROOT/$p"
    done < "$ini"
  fi
}

ensure_profile(){
  local ini="$PROFILE_ROOT/profiles.ini"
  mapfile -t _pd < <(profile_dirs)
  ((${#_pd[@]})) && return 0
  local name="mosquitomarchy.default"
  mkdir -p "$PROFILE_ROOT/$name"
  if [[ ! -f $ini ]]; then
    cat > "$ini" <<EOF
[Profile0]
Name=default
IsRelative=1
Path=$name
Default=1

[General]
StartWithLastProfile=1
Version=2
EOF
  fi
  ok "created Betterbird profile $name"
}

configure_betterbird(){
  msg "Writing tray preferences (tray icon, close/minimise to tray, start in tray)"
  ensure_profile
  local -a dirs; mapfile -t dirs < <(profile_dirs)
  local d
  for d in "${dirs[@]}"; do
    [[ -d $d ]] || continue
    cat > "$d/user.js" <<'EOF'
// mosquitOmarchy — Betterbird system-tray configuration (managed; edits are
// overwritten on every setup run). See Betterbird "Expert Tips" for the keys.
user_pref("mail.biff.show_tray_icon", true);          // tray icon when unread mail
user_pref("mail.biff.show_tray_icon_always", true);   // ... always, so it is there to restore from
user_pref("mail.minimizeToTray", true);               // the minimise button -> tray
user_pref("mail.closeToTray", true);                  // the X button -> tray (Betterbird 153+)
user_pref("mail.startupMinimized", true);             // start minimised -> in the tray
user_pref("mail.closeToTray.startInTray", true);      // start with no main window (153+)
user_pref("mail.minimizeToTray.supportedDesktops",
          "kde,gnome,xfce,mate,hyprland,niri,lxqt");  // Hyprland is Wayland: opt in
EOF
    ok "preferences written to $d/user.js"
  done
}

setup_autostart(){
  msg "Setting up Betterbird autostart (in tray)"
  mkdir -p "$AUTOSTART_DIR"
  cat > "$AUTOSTART_FILE" <<'EOF'
[Desktop Entry]
Type=Application
Name=Betterbird
Exec=/usr/bin/betterbird
Icon=betterbird
Terminal=false
Categories=Network;Email;
StartupNotify=false
StartupWMClass=eu.betterbird.Betterbird
X-GNOME-Autostart-enabled=true
EOF
  if command -v systemctl >/dev/null 2>&1; then
    systemctl --user daemon-reload >/dev/null 2>&1 || true
    if ! pgrep -x betterbird >/dev/null 2>&1; then
      systemctl --user start 'app-betterbird@autostart.service' >/dev/null 2>&1 || true
    fi
  fi
  ok "autostart entry created at $AUTOSTART_FILE"
}

setup_hypr(){
  [[ -f $HYPR_DIALOGS ]] || { warn "hypr-dialogs.sh missing — window rule skipped"; return 0; }
  if bash "$HYPR_DIALOGS" float betterbird '^(?i)eu\.betterbird\.Betterbird$|^(?i)betterbird$'; then
    ok "Hyprland float rule applied (~80% of the screen, centered)"
  else
    warn "Hyprland float rule could not be applied"
  fi
}

status_betterbird(){
  echo "package    : $(pacman -Q "$PKG" &>/dev/null && echo installed || echo missing)"
  echo "profile dir: $PROFILE_ROOT"
  local -a dirs; mapfile -t dirs < <(profile_dirs)
  echo "profiles   : ${#dirs[@]}"
  local d have=0
  for d in "${dirs[@]}"; do [[ -f $d/user.js ]] && have=$((have+1)); done
  echo "prefs      : $have/${#dirs[@]} user.js present"
  echo "autostart  : $([[ -f $AUTOSTART_FILE ]] && echo present || echo absent)"
  if command -v systemctl >/dev/null 2>&1; then
    if systemctl --user cat 'app-betterbird@autostart.service' >/dev/null 2>&1; then
      echo "autostart unit: generated"
    else
      echo "autostart unit: missing (re-run install to regenerate)"
    fi
  fi
  [[ -f $HYPR_DIALOGS ]] && echo "hypr rules : $(bash "$HYPR_DIALOGS" status betterbird)"
}

uninstall_betterbird(){
  msg "Removing Betterbird autostart and float rule (mail data is kept)"
  rm -f "$AUTOSTART_FILE"
  [[ -f $HYPR_DIALOGS ]] && bash "$HYPR_DIALOGS" remove betterbird >/dev/null 2>&1 || true
  ok "autostart + Hyprland rules removed (profiles and mail untouched)"
}

main(){
  local arg="${1:-install}"
  case "$arg" in
    -y|--yes|install)
      install_betterbird && configure_betterbird && setup_autostart && setup_hypr
      ok "Betterbird installed and configured" ;;
    uninstall|--uninstall) uninstall_betterbird ;;
    --status) status_betterbird ;;
    -h|--help) sed -n '2,18p' "$0" ;;
    *) err "Usage: $0 [install|uninstall|--status]"; exit 1 ;;
  esac
}
main "$@"

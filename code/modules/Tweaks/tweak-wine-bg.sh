#!/usr/bin/env bash
# =============================================================================
# mosquitOmarchy — hide the blank Wine installer window, desktop-wide
# =============================================================================
# Wine/Inno Setup maps a blank "Setup" window next to the real wizard. The APM
# already hides it for its own installs (code/lib/wine-installer-bg.sh); this
# tweak installs the same helper as a small systemd user service so every Wine
# installer gets that behaviour, whoever started it.
#
# The helper only moves a generic/empty-titled window whose class also owns a
# titled wizard window, so a lone "Setup" window, an error dialog or an
# unrelated app is never hidden. It scans only while an installer runs.
#
# Usage:
#   ./tweak-wine-bg.sh              # install + enable (idempotent)
#   ./tweak-wine-bg.sh --status
#   ./tweak-wine-bg.sh --remove     # disable + remove the helper/unit
# =============================================================================
set -uo pipefail

G='\033[1;32m'; B='\033[1;34m'; Y='\033[1;33m'; R='\033[1;31m'; N='\033[0m'
msg(){ printf "${B}==>${N} %s\n" "$*"; }
ok(){  printf " ${G}✓${N} %s\n" "$*"; }
warn(){ printf "${Y} !${N} %s\n" "$*" >&2; }
err(){ printf "${R} ✗${N} %s\n" "$*" >&2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HELPER_SRC="$(cd "$SCRIPT_DIR/../../lib" && pwd)/wine-installer-bg.sh"
REAL_HOME="$HOME"
BIN_DIR="$REAL_HOME/.local/bin"
HELPER_DST="$BIN_DIR/mosquitomarchy-wine-bg"
UNIT_DIR="${XDG_CONFIG_HOME:-$REAL_HOME/.config}/systemd/user"
UNIT="$UNIT_DIR/mosquitomarchy-wine-bg.service"

STATUS_ONLY=false REMOVE=false
while (( $# )); do
  case "$1" in
    --status) STATUS_ONLY=true ;;
    --remove|--uninstall) REMOVE=true ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) err "Unknown option: $1"; exit 1 ;;
  esac
  shift
done

if $STATUS_ONLY; then
  if [[ -x $HELPER_DST && -f $UNIT ]] && systemctl --user is-enabled -q mosquitomarchy-wine-bg.service 2>/dev/null; then
    ok "installed and enabled ($UNIT)"
  else
    printf 'not installed\n'
  fi
  exit 0
fi

if $REMOVE; then
  systemctl --user disable --now mosquitomarchy-wine-bg.service >/dev/null 2>&1 || true
  rm -f "$UNIT" "$HELPER_DST"
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  ok "service and helper removed (the APM keeps its own copy)"
  exit 0
fi

[[ -f $HELPER_SRC ]] || { err "helper missing: $HELPER_SRC"; exit 1; }
mkdir -p "$BIN_DIR" "$UNIT_DIR"
install -m 0755 "$HELPER_SRC" "$HELPER_DST" || { err "could not install $HELPER_DST"; exit 1; }

cat > "$UNIT" <<'EOF'
[Unit]
Description=Hide the blank Wine/Inno Setup background windows
PartOf=graphical-session.target

[Service]
Type=simple
ExecStart=%h/.local/bin/mosquitomarchy-wine-bg
Restart=always
RestartSec=3

[Install]
WantedBy=graphical-session.target
EOF

systemctl --user daemon-reload >/dev/null 2>&1 || true
if systemctl --user enable --now mosquitomarchy-wine-bg.service >/dev/null 2>&1; then
  ok "blank Wine installer window hidden for every installer (service enabled)"
else
  warn "unit written but could not enable it now — it starts at next login"
fi

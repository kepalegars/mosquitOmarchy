#!/usr/bin/env bash
set -euo pipefail

ENV_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/environment.d"
FILE="$ENV_DIR/90-chromium-google-api-key.conf"
MARK="mosquitomarchy-chromium-google-api-key"

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m ✓\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m !\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m ✗\033[0m %s\n' "$*" >&2; }

status(){
  info "Chromium Google API key fix — status"
  printf '    file  : %s\n' "$FILE"
  if [[ -f $FILE ]] && grep -qFx 'GOOGLE_API_KEY=no' "$FILE"; then
    printf '    state : applied\n'
  else
    printf '    state : absent\n'
  fi
  printf '    note  : logout/login needed for GUI apps to inherit the variable\n'
}

apply(){
  mkdir -p "$ENV_DIR"
  if [[ -f $FILE ]] && grep -qF "$MARK" "$FILE" && grep -qFx 'GOOGLE_API_KEY=no' "$FILE"; then
    ok "Already applied — dummy API key is set in $(basename "$FILE")."
    return 0
  fi
  cat > "$FILE" <<EOF
# $MARK
# Unbranded Chromium shows "Google API keys are missing" in every window when
# no key is configured; any value other than its "dummytoken" sentinel counts
# as configured. This is a dummy value — no Google service is activated.
GOOGLE_API_KEY=no
EOF
  ok "Dummy API key written to $FILE."
  warn "Log out and back in (or reboot) for Chromium and its webapps to pick it up."
}

remove(){
  if [[ ! -f $FILE ]]; then
    ok "Nothing to remove — $FILE does not exist."
    return 0
  fi
  if ! grep -qF "$MARK" "$FILE"; then
    warn "$FILE exists but is not ours — left untouched."
    return 0
  fi
  rm -f "$FILE"
  ok "Removed $FILE — the infobar returns after the next login."
}

case "${1:-apply}" in
  apply|--apply|-y)           apply ;;
  --status|status)            status ;;
  --remove|--uninstall|remove) remove ;;
  -h|--help)                  sed -n '2,/^set -euo pipefail/p' "$0" | sed 's/^# \{0,1\}//; /^set -euo pipefail/d' ;;
  *) err "Unknown option: $1 (apply --status --remove)"; exit 1 ;;
esac

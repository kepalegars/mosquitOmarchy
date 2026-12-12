#!/usr/bin/env bash
set -euo pipefail

BIN="$HOME/.local/bin"
LIB="$(cd "$(dirname "${BASH_SOURCE[0]}")/../lib" && pwd)"
# shellcheck source=../lib/wine-runtime-daw.bash
source "$LIB/wine-runtime-daw.bash"

ok()  { echo -e "\033[32m ●\033[0m $*"; }
warn() { echo -e "\033[1;33m !\033[0m $*"; }

status() {
  local dir
  dir="$(mosquitomarchy_nspa_wine_dir)"
  echo "ableton wine:   $([[ -n $dir ]] && echo "present ($dir)" || echo ABSENT)"
  echo "reaper launcher: $(mosquitomarchy_daw_wrapper_runtime "$BIN/reaper-launch")" \
       "(the path cockos-reaper.desktop execs)"
  echo "bitwig wrapper: $(mosquitomarchy_daw_wrapper_runtime "$BIN/bitwig-studio")"
  echo "native live:    $(mosquitomarchy_daw_wrapper_runtime "$BIN/ableton-live-native")" \
       "(the path ableton-live-12.desktop should exec)"
  [[ -f $BIN/reaper ]] && echo "obsolete:        ~/.local/bin/reaper still exists and is launched by nothing — remove it"
  return 0
}

case "${1:-apply}" in
  --remove)
    rm -f "$BIN/reaper-launch" "$BIN/bitwig-studio" "$BIN/reaper" "$BIN/ableton-live-native"
    data="${XDG_DATA_HOME:-$HOME/.local/share}"
    live="$data/ableton-live-12/push3_opt/push3"
    entry="$data/applications/ableton-live-12.desktop"
    if [[ -x $live/AbletonLive12 && -f $entry ]]; then
      sed -i "s|^Exec=.*|Exec=\"$live/AbletonLive12\" %U|" "$entry"
    fi
    ok "wrappers removed — REAPER/Bitwig/native Live use the stock wine again"
    ;;
  --status|status)
    status
    ;;
  apply)
    if [[ -f $BIN/reaper ]]; then
      rm -f "$BIN/reaper"
      ok "removed the obsolete ~/.local/bin/reaper (nothing launched it)"
    fi
    if mosquitomarchy_apply_daw_wine_runtime; then
      ok "REAPER + Bitwig + native Live now launch through the ableton wine runtime (dcomp fix)"
    else
      warn "ableton wine runtime missing under ~/.local/opt — wrappers left alone."
      warn "DComp VST3 editors (Serum 2) will crash on open until it is installed."
      exit 1
    fi
    ;;
  -h|--help) sed -n '2,30p' "$0" ;;
  *) echo "usage: $0 <apply|--status|--remove>"; exit 1 ;;
esac

#!/usr/bin/env bash
set -euo pipefail

APPS="$HOME/.local/share/applications"
LIVE="$HOME/.local/bin/ableton-live"
WRAPPER="$HOME/.local/bin/ableton-live-fx"

usage() { sed -n '2,26p' "$0"; exit 0; }

do_status() {
  echo "launcher          : $LIVE (upstream, untouched)"
  echo "wrapper           : $( [[ -x $WRAPPER ]] && echo present || echo absent)"
  echo "menu entries      : $( grep -Hn "^Exec=" "$APPS"/*ableton* 2>/dev/null | grep -c 'ableton-live-fx' || true) file(s) wrapped"
}

do_remove() {
  local f
  for f in "$APPS"/*ableton*.desktop; do
    [[ -f $f ]] || continue
    if grep -q 'ableton-live-fx' "$f"; then
      sed -i 's#^Exec=/home/[^[:space:]]*/ableton-live-fx#Exec='"$HOME"'/.local/bin/ableton-live#' "$f"
      ok "restored Exec in $(basename "$f")"
    fi
  done
  update-desktop-database "$APPS" 2>/dev/null || true
  rm -f "$WRAPPER"
  ok "stock launcher restored — drag the Live window once for the session fix"
}

ok()  { echo -e "\033[32m ●\033[0m $*"; }
info(){ echo -e "\033[34m==>\033[0m $*"; }

case "${1:-apply}" in
  -h|--help|-h*) usage 0 ;;
  status) do_status ;;
  remove|--remove) do_remove ;;
  apply)
    [[ -x $LIVE ]] || { echo "✗ ableton-live launcher not found: $LIVE"; exit 1; }
    mkdir -p "$(dirname "$WRAPPER")"
    cat > "$WRAPPER" <<'WRAP'
#!/usr/bin/env bash
# Launch Live with the Full Screen fix: WINE_WIN32_FULLSCREEN_CLASS=off
# (ableton-linux's documented cure for the shifted Full Screen content).
exec env WINE_WIN32_FULLSCREEN_CLASS=off \
  "$HOME/.local/bin/ableton-live" "$@"
WRAP
    chmod +x "$WRAPPER"
    f=""
    for f in "$APPS"/io.github.shibco.ableton-linux.auz.desktop \
             "$APPS"/io.github.shibco.ableton-linux.protocol.desktop; do
      [[ -f $f ]] || continue
      if grep -q '^Exec=/home/.*/ableton-live ' "$f"; then
        sed -i 's#^Exec=/home/[^[:space:]]*/ableton-live #Exec='"$HOME"'/.local/bin/ableton-live-fx #' "$f"
        ok "wrapped $(basename "$f")"
      fi
    done
    update-desktop-database "$APPS" 2>/dev/null || true
    if [[ -f "$APPS/ableton-live.desktop" ]] && ! grep -q 'ableton-live-fx' "$APPS/ableton-live.desktop"; then
      sed -i 's#^Exec=/home/[^[:space:]]*/ableton-live #Exec='"$HOME"'/.local/bin/ableton-live-fx #; s#^Exec=/home/[^[:space:]]*/ableton-live$#Exec='"$HOME"'/.local/bin/ableton-live-fx#' "$APPS/ableton-live.desktop" || true
      ok "wrapped ableton-live.desktop (generic)"
    fi
    ok "Full Screen fix installed: every ableton-live launch now sets WINE_WIN32_FULLSCREEN_CLASS=off"
    ;;
  *) usage; exit 1 ;;
esac

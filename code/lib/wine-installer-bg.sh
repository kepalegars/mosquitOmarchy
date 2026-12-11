#!/usr/bin/env bash
# wine-installer-bg.sh — hide the blank background windows Wine/Inno Setup maps
# next to the real installer wizard.
#
# Two modes:
#   wine-installer-bg.sh <stop-file>   the APM: run for one installer, stop when
#                                      the file appears (a SIGKILLed installer
#                                      is capped at 2 h).
#   wine-installer-bg.sh               the desktop-wide service: run forever and
#                                      only scan while an installer runs.
# It polls the current Hyprland session (the title is set after the window maps,
# so a window rule cannot catch it).
#
# Inno Setup extracts itself to an executable whose WM_CLASS ends in ".tmp" and
# maps a plain background window ("Setup", "Installazione", "Installation"…)
# beside the real wizard ("Setup - <product>", "Installazione di <product>"…).
# Some builds also leave an empty-titled window. Those blanks are the immovable
# black rectangles; the wizard, the language picker and error dialogs must stay
# visible.
#
# The rule is per class: a blank/generic window is hidden only when the same
# class owns a non-generic window, so an installer whose only window is titled
# "Setup" is never hidden. An unrelated app's window is never touched: its class
# does not look like an installer.
set -u
stop_file="${1:-}"
daemon=0
[[ -n $stop_file ]] || daemon=1
command -v hyprctl >/dev/null 2>&1 || exit 0
command -v jq >/dev/null 2>&1 || exit 0

# A systemd user service starts without the compositor's environment. Pick the
# newest live socket; when the compositor restarts, the next scan rediscovers it.
discover_signature() {
  local sock
  sock="$(ls -t "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"/hypr/*/.socket.sock 2>/dev/null | head -1)"
  [[ -n $sock ]] || return 1
  export HYPRLAND_INSTANCE_SIGNATURE="$(basename "$(dirname "$sock")")"
}
[[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] || discover_signature >/dev/null 2>&1 || true

# A long-lived wineserver (a DAW runtime) is not an installer. Only a real
# installer process pays for the polling: Inno Setup runs from a
# ...\Temp\is-XXXX.tmp\ directory, and other installers are named Setup/Install.
installer_active() {
  pgrep -fi '\.tmp[\\/]|[\\/](setup|install|unins)[^ ]*\.(exe|tmp)' >/dev/null 2>&1
}

# A SIGKILLed installer never writes the stop file: cap the watcher so it
# cannot keep polling a dead session forever.
deadline=$(( SECONDS + 7200 ))
while :; do
  if [[ -n $stop_file ]] && { [[ -e $stop_file ]] || (( SECONDS >= deadline )); }; then break; fi
  # Idle daemon: a blank Wine window only exists while an installer runs, so a
  # per-second process check costs nothing and avoids polling Hyprland 10 times
  # a second 24/7. A long-lived wineserver alone does not start a scan.
  if (( daemon )) && ! installer_active; then sleep 1; continue; fi
  clients="$(hyprctl clients -j 2>/dev/null)" || { discover_signature >/dev/null 2>&1 || true; sleep 1; continue; }
  while IFS= read -r addr; do
    [[ -n $addr ]] || continue
    hyprctl eval "hl.dispatch(hl.dsp.window.move({ window = \"address:$addr\", workspace = \"special:wine-bg\", follow = false }))" >/dev/null 2>&1 || true
  done < <(printf '%s' "$clients" | jq -r '
    def generic:
      ascii_downcase | gsub("^\\s+|\\s+$"; "")
      | test("^(|setup|setup wizard|install|installer|installation|installation wizard|installazione|installazione guidata|installateur|assistant|assistant d\u0027installation|instalación|instalador|wine)$");
    . as $all
    | .[]
    | . as $w
    | (.class // "" | ascii_downcase) as $c
    | select($c | test("\\.tmp$|setup|install"))
    | select(($w.title // "") | generic)
    | select(
        [ $all[]
          | select((.class // "" | ascii_downcase) == $c and .address != $w.address)
          | (.title // "")
          | select(generic | not)
        ] | length > 0
      )
    | .address' 2>/dev/null)
  sleep 0.1
done

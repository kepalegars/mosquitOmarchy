#!/usr/bin/env bash
set -u
stop_file="${1:-}"
daemon=0
[[ -n $stop_file ]] || daemon=1
command -v hyprctl >/dev/null 2>&1 || exit 0
command -v jq >/dev/null 2>&1 || exit 0

discover_signature() {
  local sock
  sock="$(ls -t "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"/hypr/*/.socket.sock 2>/dev/null | head -1)"
  [[ -n $sock ]] || return 1
  export HYPRLAND_INSTANCE_SIGNATURE="$(basename "$(dirname "$sock")")"
}
[[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] || discover_signature >/dev/null 2>&1 || true

installer_active() {
  pgrep -fi '\.tmp[\\/]|[\\/](setup|install|unins)[^ ]*\.(exe|tmp)' >/dev/null 2>&1
}

deadline=$(( SECONDS + 7200 ))
while :; do
  if [[ -n $stop_file ]] && { [[ -e $stop_file ]] || (( SECONDS >= deadline )); }; then break; fi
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

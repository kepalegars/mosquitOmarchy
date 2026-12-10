#!/usr/bin/env bash
# External GUI placement: the mixer must land on the focused monitor's own
# workspace block (31-40 here), not on the lowest empty global id (1), which
# belongs to the laptop. Same setup as the login test: a fake hyprctl.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home/.local/bin" "$TMP/home/.local/state/omarchy/monitors" "$TMP/bin" "$TMP/runtime"

printf '0\teDP-1\tLenovo Group Limited 0x403D\n3\tHDMI-A-1\tiiyama Corporation PL3270Q\n' \
  > "$TMP/home/.local/state/omarchy/monitors/workspaces"

cat >"$TMP/bin/hyprctl" <<'SH'
#!/usr/bin/env bash
case "${1:-}" in
  clients)
    printf '[{"class":"org.omarchy.mosquito-mixbay-scratchpad","address":"0x1","workspace":{"id":null,"name":"special:scratchpad"}},{"class":"reaper","address":"0x2","workspace":{"id":31,"name":"31"}}'
    [[ -f ${STARTUP_TEST_STATE:?}/spawned ]] \
      && printf ',{"class":"oscmix-gtk","address":"0xnew","workspace":{"id":0,"name":""}}'
    printf ']\n'
    ;;
  monitors)
    printf '[{"name":"eDP-1","focused":false},{"name":"HDMI-A-1","focused":true}]\n'
    ;;
  dispatch)
    printf '%s\n' "$*" >> "${STARTUP_TEST_DISPATCH:?}"
    printf 'ok\n'
    ;;
esac
SH
cat >"$TMP/bin/fakemixer" <<'SH'
#!/usr/bin/env bash
: > "${STARTUP_TEST_STATE:?}/spawned"
SH
chmod +x "$TMP/bin/hyprctl" "$TMP/bin/fakemixer"

STARTUP_TEST_STATE="$TMP" STARTUP_TEST_DISPATCH="$TMP/dispatch.log" \
HOME="$TMP/home" XDG_RUNTIME_DIR="$TMP/runtime" PATH="$TMP/bin:$PATH" \
  bash "$HERE/startup/mixbay-startup" --external fakemixer

grep -qF 'workspace = "32"' "$TMP/dispatch.log" \
  || { echo "mixer not placed on the focused monitor's block: $(cat "$TMP/dispatch.log")" >&2; exit 1; }
echo "mixbay-startup external: ok"

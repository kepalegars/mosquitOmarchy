#!/usr/bin/env bash
# Wires 11.16 has no WINED3D_DCOMP_FORCE_FULL_REDRAW, and forcing Live's class
# onto the offscreen path leaves black client areas because this runtime lacks
# the expose-restore patch. Its own dirty-rect overflow warning names the fix.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
S="$ROOT/code/modules/Apps/ableton/wires/setup-ableton-wires.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
eval "$(sed -n '/^fix_launch_env(){/,/^}/p' "$S")"
WIRES_ROOT="$tmp/root"
WORK=Ableton-X11
mkdir -p "$WIRES_ROOT/Plugs/ableton-live-12"
launch="$WIRES_ROOT/Plugs/ableton-live-12/Ableton-X11.launch"
cat > "$launch" <<'EOF'
WIRES_WORK=Ableton-X11
export WINED3D_DCOMP_FORCE_FULL_REDRAW=1
export WINE_X11_FORCE_OFFSCREEN_CLASS=Ableton\ Live\ Window\ Class
export WINE_D3D_CONFIG=csmt=0x1
EOF
fix_launch_env
grep -qx 'export WIRES_REDRAW_BUFFER=256' "$launch" || { echo 'fail: redraw buffer not raised' >&2; exit 1; }
grep -qx 'export WINE_DCOMP_SKIP_UNCHANGED=0' "$launch" || { echo 'fail: composed frames are still skipped' >&2; exit 1; }
grep -qx 'export WINE_X11_FORCE_OFFSCREEN_CLASS=off' "$launch" || { echo 'fail: offscreen class path still forced' >&2; exit 1; }
grep -q 'WINED3D_DCOMP_FORCE_FULL_REDRAW' "$launch" && { echo 'fail: dead knob kept' >&2; exit 1; }
cp "$launch" "$launch.before"
fix_launch_env
cmp -s "$launch" "$launch.before" || { echo 'fail: second run changed the file' >&2; exit 1; }
echo 'ok: the launch environment targets the black-region causes'

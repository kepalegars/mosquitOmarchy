#!/usr/bin/env bash
# Live runs Windows plugins in the Wires prefix, so that prefix must hold the
# vendor support data and registry keys the plugins load by absolute path.
# A missing HeartCore or iZotope CorePath is the "plugin files cannot be found"
# failure, not a broken plugin install.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
S="$ROOT/code/modules/Apps/ableton/wires/setup-ableton-wires.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
eval "$(sed -n '/^vendor_data_usable(){/,/^}/p' "$S")"

mkdir -p "$tmp/kilo"
vendor_data_usable "$tmp/kilo" ProgramData/Kilohearts && {
  echo 'fail: accepted Kilohearts data without HeartCore' >&2; exit 1; }
touch "$tmp/kilo/HeartCore.core_64"
vendor_data_usable "$tmp/kilo" ProgramData/Kilohearts || {
  echo 'fail: rejected complete Kilohearts data' >&2; exit 1; }

mkdir -p "$tmp/iz/Ozone 12/Cores"
vendor_data_usable "$tmp/iz" "Program Files/iZotope" && {
  echo 'fail: accepted iZotope data without a core DLL' >&2; exit 1; }
touch "$tmp/iz/Ozone 12/Cores/iZOzone12Core.dll"
vendor_data_usable "$tmp/iz" "Program Files/iZotope" || {
  echo 'fail: rejected complete iZotope data' >&2; exit 1; }

grep -q 'ProgramData/Kilohearts' "$S" || {
  echo 'fail: Kilohearts support data is not linked' >&2; exit 1; }
grep -q 'Program Files/iZotope' "$S" || {
  echo 'fail: iZotope support data is not linked' >&2; exit 1; }
grep -q "HKLM\\\\Software\\\\iZotope" "$S" || {
  echo 'fail: the iZotope CorePath registry is not shared' >&2; exit 1; }
echo 'ok: the Wires prefix gets the vendor data its plugins load'

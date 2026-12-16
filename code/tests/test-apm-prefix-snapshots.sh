#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/cfg"
mkdir -p "$HOME" "$XDG_CONFIG_HOME"

# shellcheck source=/dev/null
source "$ROOT/code/modules/mosquito/audio-stack/apm/lib-audio-plugin-manager-core.sh"

# Empty-vendor Windows plugins stay last, ungrouped, before Native plugins.
manifest='{"created":"2026-12-16T19:07:03+01:00","prefix":"/home/u/.wine-vst",
 "scope":"plugins","plugins":[
 {"name":"Zed","vendor":"Zeta","formats":["vst3"],"key":"Zed.vst3"},
 {"name":"Loose","vendor":"","formats":["vst3"],"key":"Loose.vst3"},
 {"name":"Alpha","vendor":"Alpha","formats":["vst2","vst3"],"key":"Alpha.vst3"},
 {"name":"NativeOne","vendor":"Native","formats":["vst3"],"key":"Native/NativeOne.vst3"}
 ]}'
log="$(prefix_backup_log_text "$manifest")"
line_of() { printf '%s\n' "$log" | grep -nxF -- "$1" | cut -d: -f1; }
alpha="$(line_of '### Alpha')"
zeta="$(line_of '### Zeta')"
loose="$(line_of '- Loose [v3]')"
native="$(line_of '## Native plugins')"
[[ -n $alpha && -n $zeta && -n $loose && -n $native ]] || {
  echo "fail: missing expected log rows:\n$log" >&2; exit 1; }
(( alpha < zeta && zeta < loose && loose < native )) || {
  echo "fail: empty-vendor plugin not last before Native plugins:\n$log" >&2; exit 1; }
printf '%s\n' "$log" | grep -q '^### $' && {
  echo "fail: empty vendor rendered a heading:\n$log" >&2; exit 1; }

# Duplicate snapshot names are scoped to their prefix; blank labels stay allowed.
dir="$TMP/prefix-backups"
export APM_PREFIX_BACKUP_DIR="$dir"
prefix="$HOME/.wine-vst"
mkdir -p "$dir" "$prefix/drive_c"
jq -nc --arg prefix "$prefix" '{prefix:$prefix,label:"taken"}' \
  > "$dir/.wine-vst-20261216-190703-taken.json"
prefix_backup_label_taken "$prefix" "taken" || {
  echo "fail: existing snapshot label not found" >&2; exit 1; }
prefix_backup_label_taken "$prefix" "other" && {
  echo "fail: different label reported as taken" >&2; exit 1; }
prefix_backup_label_taken "$HOME/.wine-other" "taken" && {
  echo "fail: label leaked across prefixes" >&2; exit 1; }
prefix_backup_label_taken "$prefix" "" && {
  echo "fail: blank label reported as taken" >&2; exit 1; }

if out="$(prefix_backup_create "$prefix" taken plugins 2>&1)"; then
  echo "fail: duplicate label accepted" >&2; exit 1
fi
grep -qF 'already exists' <<<"$out" || {
  echo "fail: duplicate label error unclear: $out" >&2; exit 1; }

if out="$(APM_PREFIX_BACKUP_DIR="$dir" bash "$ROOT/code/modules/mosquito/audio-stack/apm/mosquito-audio-plugin-manager-actions" \
    prefix-backup-label-check "$prefix" taken 2>&1)"; then
  echo "fail: label-check action accepted duplicate" >&2; exit 1
fi
grep -qF 'already exists' <<<"$out" || {
  echo "fail: label-check action error unclear: $out" >&2; exit 1; }

echo 'ok: empty-vendor plugins sort last; duplicate snapshot labels are rejected per prefix'

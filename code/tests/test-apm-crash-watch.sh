#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APM="$ROOT/code/modules/mosquito/audio-stack/apm"
ACTIONS="$APM/mosquito-audio-plugin-manager-actions"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home" VST_STATE_DIR="$TMP/state"
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME YABRIDGE_DEBUG_FILE
mkdir -p "$HOME/.local/state/audio-plugin-manager" "$HOME/.config" "$VST_STATE_DIR" \
         "$HOME/.local/opt/wine-d2d1-nspa-11.13/bin" \
         "$HOME/.wine-vst/drive_c/Program Files/Steinberg/VSTPlugins/Vendor"
printf '#!/bin/sh\n' > "$HOME/.local/opt/wine-d2d1-nspa-11.13/bin/wine"
chmod +x "$HOME/.local/opt/wine-d2d1-nspa-11.13/bin/wine"

# shellcheck source=/dev/null
source "$APM/lib-audio-plugin-manager-core.sh"
load_prefs
log="$(crash_log_path)"
[[ "$log" == "$HOME/.local/state/audio-plugin-manager/yabridge.log" ]] || {
  echo "fail: unexpected crash log path $log" >&2; exit 1; }

cat > "$log" <<'LINES'
[FabFilter Pro-C 2-1a2b3c] The Wine host process has exited unexpectedly
[FabFilter Pro-C 2-deadbeef] The Wine host process has exited unexpectedly (again)
[Tape MELLO-FI-1a2b3c] The Wine host process has exited unexpectedly
2026-12-16T12:34:56.789 [Keyscape-xyz] The Wine host process has exited unexpectedly
The Wine host process has exited unexpectedly
[NoHyphen] The Wine host process has exited unexpectedly
[Ignored-1] normal log line
LINES

out="$(crash_watch_counts_json "$log")"
printf '%s\n' "$out" | jq -e '
  .["FabFilter Pro-C 2"] == 2 and
  .["Tape MELLO-FI"] == 1 and
  .["Keyscape"] == 1 and
  .["unknown plugin"] == 2 and
  (keys | length) == 4
' >/dev/null || { echo "fail: crash counts = $out" >&2; exit 1; }

out="$(crash_watch_status_json)"
printf '%s\n' "$out" | jq -e '
  .enabled == true and .log_size > 0 and .total == 6 and
  .crashes["FabFilter Pro-C 2"] == 2
' >/dev/null || { echo "fail: crash status = $out" >&2; exit 1; }

APM_CRASH_COUNTS_LOADED=0
APM_CRASH_COUNTS=()
[[ "$(crash_count_for_name 'FabFilter Pro-C 2')" == 2 ]] || { echo "fail: hyphenated plugin count" >&2; exit 1; }
[[ "$(crash_count_for_name 'fabfilter pro-c 2')" == 2 ]] || { echo "fail: case-insensitive count" >&2; exit 1; }
[[ "$(crash_count_for_name 'Tape MELLO-FI')" == 1 ]] || { echo "fail: middle hyphen stripped" >&2; exit 1; }
[[ "$(crash_count_for_name 'Not Installed')" == 0 ]] || { echo "fail: missing plugin count" >&2; exit 1; }

# Newest 8 MiB only: the old record and a crash-text fragment cut by the
# boundary must be ignored; the complete line inside the window counts.
limit=8388608
frag='The Wine host process has exited unexpectedly'
valid='[NewPlugin-9] The Wine host process has exited unexpectedly'
filler=$(( limit - ${#frag} - 1 - ${#valid} - 1 ))
{
  printf '[OldPlugin-1] The Wine host process has exited unexpectedly\n'
  printf '[Partial-1] %s\n' "$frag"
  head -c "$filler" /dev/zero | tr '\0' '\n'
  printf '%s\n' "$valid"
} > "$log"
[[ "$(stat -c %s "$log")" -gt "$limit" ]] || { echo "fail: truncated fixture not large enough" >&2; exit 1; }
out="$(crash_watch_counts_json "$log")"
printf '%s\n' "$out" | jq -e '.["NewPlugin"] == 1 and (keys | length) == 1' >/dev/null || {
  echo "fail: truncated crash log counts = $out" >&2; exit 1; }

# Absent log: empty status, no crash rows, zero per-plugin count.
rm -f "$log"
out="$(crash_watch_status_json)"
printf '%s\n' "$out" | jq -e '.total == 0 and .crashes == {} and .log_size == 0 and .enabled == true' >/dev/null || {
  echo "fail: absent log status = $out" >&2; exit 1; }
[[ "$(crash_watch_counts_json "$log")" == '{}' ]] || { echo "fail: absent log counts" >&2; exit 1; }
APM_CRASH_COUNTS_LOADED=0
APM_CRASH_COUNTS=()
[[ "$(crash_count_for_name 'FabFilter Pro-C 2')" == 0 ]] || { echo "fail: absent log plugin count" >&2; exit 1; }

# Actions: status, detail, plugin list, clear.
cat > "$log" <<'LINES'
[FabFilter Pro-C 2-1a2b3c] The Wine host process has exited unexpectedly
[FabFilter Pro-C 2-deadbeef] The Wine host process has exited unexpectedly
LINES
printf 'MZ' > "$HOME/.wine-vst/drive_c/Program Files/Steinberg/VSTPlugins/Vendor/FabFilter Pro-C 2.dll"

"$ACTIONS" crash-status-json | jq -e '.total == 2 and .crashes["FabFilter Pro-C 2"] == 2' >/dev/null || {
  echo "fail: crash-status-json action" >&2; exit 1; }
"$ACTIONS" status-json | jq -e '.crash_log_on == true and .crash_log_size > 0' >/dev/null || {
  echo "fail: status-json crash fields" >&2; exit 1; }
"$ACTIONS" plugin-detail 'vst:vst2:/x/FabFilter Pro-C 2.dll' | jq -e '.text | contains("Wine host crashes: 2")' >/dev/null || {
  echo "fail: plugin-detail crash count" >&2; exit 1; }
"$ACTIONS" plugin-detail 'vst:vst2:/x/Other.dll' | jq -e '.text | contains("Wine host crashes: 0")' >/dev/null || {
  echo "fail: plugin-detail zero count" >&2; exit 1; }
"$ACTIONS" list-plugin-folders | jq -e '
  select(.kind == "plugin" and .display == "FabFilter Pro-C 2") | .crashes == 2
' >/dev/null || { echo "fail: list-plugin-folders crash count" >&2; exit 1; }

# Generated DAW wrapper exports the log when on and strips it when off.
fakebin="$TMP/fake-daw"
cat > "$fakebin" <<'DAW'
#!/bin/sh
printf 'debug=%s\n' "${YABRIDGE_DEBUG_FILE:-unset}"
DAW
chmod +x "$fakebin"
# shellcheck source=/dev/null
source "$ROOT/code/lib/wine-runtime-daw.bash"
wrapper="$TMP/reaper-wrapper"
mosquitomarchy_write_daw_wrapper "$wrapper" "$fakebin" noscale ""
grep -qF 'YABRIDGE_DEBUG_FILE=' "$wrapper" || { echo "fail: wrapper lacks crash log export" >&2; exit 1; }
wrapper_sets_crash_log "$wrapper" || { echo "fail: wrapper_sets_crash_log check" >&2; exit 1; }
out="$(env YABRIDGE_DEBUG_FILE=/inherited "$wrapper")"
[[ "$out" == "debug=$HOME/.local/state/audio-plugin-manager/yabridge.log" ]] || {
  echo "fail: wrapper did not enable crash log: $out" >&2; exit 1; }

"$ACTIONS" set-crash-log off
grep -qx 'CRASH_LOG="off"' "$HOME/.config/audio-plugin-manager/prefs" || {
  echo "fail: set-crash-log off did not save prefs" >&2; exit 1; }
"$ACTIONS" status-json | jq -e '.crash_log_on == false' >/dev/null || {
  echo "fail: status-json did not report crash log off" >&2; exit 1; }
out="$(env YABRIDGE_DEBUG_FILE=/inherited "$wrapper")"
[[ "$out" == "debug=unset" ]] || { echo "fail: wrapper kept crash log while off: $out" >&2; exit 1; }

"$ACTIONS" set-crash-log on
"$ACTIONS" crash-clear-log | jq -e '.cleared == true' >/dev/null || { echo "fail: crash-clear-log action" >&2; exit 1; }
[[ ! -e "$log" ]] || { echo "fail: crash-clear-log left the log" >&2; exit 1; }
"$ACTIONS" status-json | jq -e '.crash_log_on == true and .crash_log_size == 0' >/dev/null || {
  echo "fail: status-json after clear" >&2; exit 1; }
out="$(env -u YABRIDGE_DEBUG_FILE "$wrapper")"
[[ "$out" == "debug=$HOME/.local/state/audio-plugin-manager/yabridge.log" ]] || {
  echo "fail: wrapper after re-enable: $out" >&2; exit 1; }
[[ -d "$HOME/.local/state/audio-plugin-manager" ]] || { echo "fail: log dir missing" >&2; exit 1; }

echo 'ok: crash watch parses tagged/untagged/truncated logs, shows counts, and follows the wrapper toggle'

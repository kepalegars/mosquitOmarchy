#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
mkdir -p "$HOME/.config/REAPER"

# shellcheck source=/dev/null
source "$ROOT/code/modules/mosquito/audio-stack/apm/lib-audio-plugin-manager-core.sh"

cfg="$HOME/.config/REAPER"
vst="$cfg/reaper-vstplugins64.ini"
clap="$cfg/reaper-clap-linux-x86_64.ini"
cat > "$vst" <<'EOF'
[vstcache]
Dagon.vst3=002BEA13067EDD01,1049508591{ABCDEF,Dagon (Mercurial Tones)
THE_PITCH_2_MINI.vst3=005C5C94057EDD01,174244450{ABCDEF,THE_PITCH 2 MINI
Keyscape.so=00BE2EB7CD6DDD01,1265857646,Keyscape (Spectrasonics)
FabFilter_Micro.vst3=809A4F83C56DDD01,1543484030{751A,Micro (FabFilter)
Serum2.vst3=809D1996CC6DDD01,0,<SHELL>
Serum2.vst3<1769899111=809D1996CC6DDD01,1769899111{5653,Serum 2 FX (Xfer Records)
[xvst3_compat]
5653547A63690067617465206D2F7330=6473702067316D7320207A636931
EOF
cat > "$clap" <<'EOF'
[Airwindows Consolidated.clap]
_=0092360ED26DDD010092360ED26DDD01
com.airwindows.consolidated=0|Airwindows Consolidated (Airwindows)

[Parrot.clap]
_=808C5EEABD30DD010085817DCA81DD01
com.DarkpalaceAudio.parrot=0|Parrot (Darkpalace Studio)
EOF
chmod 640 "$vst"
chmod 600 "$clap"

out="$(reaper_forget_json \
  "/x/Dagon.vst3" \
  "/x/THE_PITCH 2 MINI.vst3" \
  "/x/Keyscape.dll" \
  "/x/Serum2.vst3" \
  "/x/Airwindows Consolidated.clap")"
printf '%s\n' "$out" | jq -e '.running == false and .changed == 2 and .removed > 0' >/dev/null || {
  echo "fail: unexpected result $out" >&2; exit 1; }

grep -qxF '[vstcache]' "$vst" || { echo "fail: vst header removed" >&2; exit 1; }
grep -qxF '[xvst3_compat]' "$vst" || { echo "fail: unrelated section header removed" >&2; exit 1; }
grep -q '^5653547A' "$vst" || { echo "fail: unrelated cache line removed" >&2; exit 1; }
grep -q '^FabFilter_Micro.vst3=' "$vst" || { echo "fail: unrelated plugin removed" >&2; exit 1; }
for gone in Dagon THE_PITCH_2_MINI Keyscape.so Serum2.vst3; do
  grep -q "^${gone}" "$vst" && { echo "fail: stale key survived: $gone" >&2; exit 1; }
done
[[ "$(stat -c %a "$vst")" == 640 ]] || { echo "fail: vst cache mode changed" >&2; exit 1; }

grep -qxF '[Parrot.clap]' "$clap" || { echo "fail: unrelated CLAP section removed" >&2; exit 1; }
grep -q '^com.DarkpalaceAudio.parrot=' "$clap" || { echo "fail: unrelated CLAP row removed" >&2; exit 1; }
grep -q 'Airwindows Consolidated' "$clap" && { echo "fail: stale CLAP section survived" >&2; exit 1; }
[[ "$(stat -c %a "$clap")" == 600 ]] || { echo "fail: clap cache mode changed" >&2; exit 1; }

# REAPER running: change nothing and ask for an FX-browser rescan.
before_vst="$(cat "$vst")"
before_clap="$(cat "$clap")"
(
  reaper_real_daw_running() { return 0; }
  out="$(reaper_forget_json "/x/FabFilter Micro.vst3" "/x/Parrot.clap")"
  printf '%s\n' "$out" | jq -e '.running == true and .changed == 0 and (.message | contains("press F5 in the FX browser"))' >/dev/null || {
    echo "fail: running guard result $out" >&2; exit 1; }
)
[[ "$(cat "$vst")" == "$before_vst" && "$(cat "$clap")" == "$before_clap" ]] || {
  echo "fail: cache changed while REAPER was running" >&2; exit 1; }

# Missing cache files are a no-op, not an error.
mkdir -p "$TMP/nocache"
out="$(HOME="$TMP/nocache" reaper_forget_json "/x/Anything.vst3")"
printf '%s\n' "$out" | jq -e '.running == false and .changed == 0 and .removed == 0' >/dev/null || {
  echo "fail: missing cache result $out" >&2; exit 1; }

# Action wiring uses the same logic.
mkdir -p "$TMP/action/.config/REAPER"
cp -p "$vst" "$TMP/action/.config/REAPER/reaper-vstplugins64.ini"
printf 'ActionTest.vst3=1234\n' >> "$TMP/action/.config/REAPER/reaper-vstplugins64.ini"
HOME="$TMP/action" bash "$ROOT/code/modules/mosquito/audio-stack/apm/mosquito-audio-plugin-manager-actions" \
  reaper-forget "/x/ActionTest.vst3" | jq -e '.changed == 1' >/dev/null || {
  echo "fail: reaper-forget action did not rewrite the cache" >&2; exit 1; }
grep -q '^ActionTest.vst3=' "$TMP/action/.config/REAPER/reaper-vstplugins64.ini" && {
  echo "fail: action left the stale key" >&2; exit 1; }

echo 'ok: REAPER cache drops removed plugins, keeps unrelated lines/modes, and respects the running guard'

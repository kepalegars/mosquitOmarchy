#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home/.local/bin" "$TMP/bin" "$TMP/runtime"

cat >"$TMP/bin/hyprctl" <<'SH'
#!/usr/bin/env bash
case "${1:-}" in
  clients)
    if [[ -f ${STARTUP_TEST_STATE:?}/mapped ]]; then
      printf '[{"class":"org.omarchy.mosquito-mixbay-scratchpad","address":"0x1"}]'
    else
      printf '[]'
    fi
    ;;
  monitors) printf '[]' ;;
  dispatch)
    if [[ ${2:-} == *exec_cmd* ]]; then
      : > "${STARTUP_TEST_STATE:?}/mapped"
      # Force the direct-terminal fallback so the test can observe the spawn.
      exit 1
    fi
    printf 'ok\n'
    ;;
esac
SH
cat >"$TMP/bin/foot" <<'SH'
#!/usr/bin/env bash
printf '%q ' "$@" >> "${STARTUP_TEST_LOG:?}"
printf '\n' >> "${STARTUP_TEST_LOG:?}"
SH
chmod +x "$TMP/bin/hyprctl" "$TMP/bin/foot"

STARTUP_TEST_STATE="$TMP" STARTUP_TEST_LOG="$TMP/foot.log" \
HOME="$TMP/home" XDG_RUNTIME_DIR="$TMP/runtime" XDG_CONFIG_HOME="$TMP/home/.config" XDG_STATE_HOME="$TMP/home/.local/state" XDG_DATA_HOME="$TMP/home/.local/share" PATH="$TMP/bin:$PATH" \
  bash "$HERE/startup/mixbay-startup" --run

[[ -s $TMP/foot.log ]] || { echo "startup did not spawn a terminal" >&2; exit 1; }
grep -q 'mosquito-mixbay' "$TMP/foot.log" \
  || { echo "terminal did not launch Mixbay: $(cat "$TMP/foot.log")" >&2; exit 1; }

before="$(wc -l <"$TMP/foot.log")"
STARTUP_TEST_STATE="$TMP" STARTUP_TEST_LOG="$TMP/foot.log" \
HOME="$TMP/home" XDG_RUNTIME_DIR="$TMP/runtime" XDG_CONFIG_HOME="$TMP/home/.config" XDG_STATE_HOME="$TMP/home/.local/state" XDG_DATA_HOME="$TMP/home/.local/share" PATH="$TMP/bin:$PATH" \
  bash "$HERE/startup/mixbay-startup" --run
[[ $(wc -l <"$TMP/foot.log") -eq $before ]] \
  || { echo "startup spawned a duplicate terminal" >&2; exit 1; }
echo "mixbay-startup: ok"

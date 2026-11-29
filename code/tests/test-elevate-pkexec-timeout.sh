#!/usr/bin/env bash
# pkexec must always be bounded, and a pending prompt must be cancelled on
# failure or when the action ends — otherwise polkit keeps a dead request.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export XDG_RUNTIME_DIR="$TMP" HOME="$TMP" MQ_TEST_LOG="$TMP/log" TMP

mkdir -p "$TMP/bin"
cat > "$TMP/bin/timeout" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$MQ_TEST_LOG"
[[ ${1:-} == -k ]] && shift 2
shift
exec "$@"
SH
cat > "$TMP/bin/pkexec" <<'SH'
#!/usr/bin/env bash
exit 0
SH
chmod +x "$TMP/bin/timeout" "$TMP/bin/pkexec"
export PATH="$TMP/bin:$PATH"
source "$ROOT/code/lib/elevate.bash"

# 1. Every pkexec goes through timeout with the configured deadline.
MQ_PKEC_TIMEOUT=7 mq_pkexec true
line="$(cat "$MQ_TEST_LOG")"
[[ $line == *'-k 5s 7 pkexec true'* ]] || { echo "fail: no timeout on pkexec ($line)" >&2; exit 1; }

# 2. A failed prime cancels the still-pending helper instead of orphaning it.
sleep 30 & pid=$!
_MQ_PENDING_PKEC_PID=$pid
_mq_cancel_pending_pkexec
sleep 0.2
! kill -0 "$pid" 2>/dev/null || { echo 'fail: pending pkexec survived cancel' >&2; exit 1; }

# 3. Ending the action cancels it too ("even when closed").
(
  trap - EXIT   # do not inherit the test's own tmp cleanup
  sleep 30 & echo $! > "$TMP/pid"
  _MQ_PENDING_PKEC_PID="$(cat "$TMP/pid")"
  _mq_install_pkexec_cleanup
)
sleep 0.2
pid="$(cat "$TMP/pid")"
! kill -0 "$pid" 2>/dev/null || { echo 'fail: pending pkexec survived action exit' >&2; exit 1; }

# 4. A dead polkit socket must be reported, not turned into a bogus "Wrong".
cat > "$TMP/bin/systemctl" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *LoadState*) echo loaded ;;
  *ActiveState*) echo failed ;;
esac
SH
chmod +x "$TMP/bin/systemctl"
: > "$TMP/not-setuid-helper"
export MQ_POLKIT_HELPER="$TMP/not-setuid-helper"
export DBUS_SESSION_BUS_ADDRESS='unix:path=/tmp/none' DISPLAY=':0'
MQ_POLKIT_WARNED=""
err="$(mq_polkit_agent_usable 2>&1)" && { echo 'fail: dead polkit socket reported as usable' >&2; exit 1; }
[[ $err == *'A reboot might be required'* ]] || { echo "fail: no reboot hint ($err)" >&2; exit 1; }

echo 'ok: pkexec bounded, pending prompt cancelled, dead polkit reported'

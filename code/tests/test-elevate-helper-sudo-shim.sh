#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export XDG_RUNTIME_DIR="$TMP" MQ_ROOT_HELPER_NO_ELEVATE=1

# A fingerprint sudo stack: mq_sudo_prime takes the polkit/helper path, so
# sudo's own timestamp is never primed.
printf 'auth sufficient pam_fprintd.so\n' > "$TMP/pam-sudo"
export MQ_PAM_SUDO="$TMP/pam-sudo"

# Real sudo, which must NOT be called by the package install.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/sudo" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${FAKE_SUDO_LOG:?}"
exit 1
SH
chmod +x "$TMP/bin/sudo"
export PATH="$TMP/bin:$PATH" FAKE_SUDO_LOG="$TMP/sudo.log"

source "$ROOT/code/lib/elevate.bash"
mq_polkit_agent_usable() { return 0; }   # the test runs without a desktop agent

mq_sudo_prime || { echo 'fail: helper prime failed' >&2; exit 1; }
[[ ${MQ_PRIME_KIND:-} == helper ]] || { echo "fail: primed via ${MQ_PRIME_KIND:-nothing}" >&2; exit 1; }

# A module's package install (yay -> sudo pacman) must reach the helper, not
# the real sudo, so no second fingerprint prompt appears.
before="$(cat "$FAKE_SUDO_LOG" 2>/dev/null || true)"
bash -c 'sudo touch "$1"' _ "$TMP/ok" || { echo 'fail: shimmed sudo failed' >&2; exit 1; }
[[ -e $TMP/ok ]] || { echo 'fail: command not run through the helper' >&2; exit 1; }
after="$(cat "$FAKE_SUDO_LOG" 2>/dev/null || true)"
[[ $after == "$before" ]] || { echo "fail: real sudo was called: $after" >&2; exit 1; }

# -n keeps its meaning (callers use it to probe for a cached credential).
if bash -c 'sudo -n true' 2>/dev/null; then
  echo 'fail: -n must keep real sudo semantics' >&2
  exit 1
fi
grep -qx -- '-n true' "$FAKE_SUDO_LOG" || { echo 'fail: -n not forwarded to real sudo' >&2; exit 1; }

# -v is answered from the live helper instead of prompting again.
bash -c 'sudo -v' || { echo 'fail: sudo -v not answered' >&2; exit 1; }

echo 'ok: sudo shim routes package installs through the authorized helper'

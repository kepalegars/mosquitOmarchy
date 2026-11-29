#!/usr/bin/env bash
# A cancelled/failed elevation must be reported, not swallowed: the caller
# aborts the whole install/uninstall instead of continuing without root.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export XDG_RUNTIME_DIR="$TMP" HOME="$TMP" MQ_PAM_SUDO="$TMP/no-fprintd"
printf 'auth sufficient pam_unix.so\n' > "$MQ_PAM_SUDO"

mkdir -p "$TMP/bin"
cat > "$TMP/bin/sudo" <<'SH'
#!/usr/bin/env bash
exit 1
SH
cat > "$TMP/bin/pkexec" <<'SH'
#!/usr/bin/env bash
exit 1
SH
chmod +x "$TMP/bin/sudo" "$TMP/bin/pkexec"
export PATH="$TMP/bin:$PATH"

source "$ROOT/code/lib/elevate.bash"
if mq_elevate_once; then
  echo 'fail: elevation was reported successful after sudo and pkexec failed' >&2
  exit 1
fi

# A fresh process: mq_elevate_once exported its primed flags in this shell.
unset MQ_ELEVATED_ONCE MQ_SUDO_PRIMED MQ_PRIME_KIND

# The backend gate must surface a structured failure and a non-zero exit.
out="$(XDG_RUNTIME_DIR="$TMP" HOME="$TMP" MQ_PAM_SUDO="$MQ_PAM_SUDO" PATH="$PATH" \
  "$ROOT/code/main tui/mosquitomarchy-actions" apply reaper 2>&1 || true)"
[[ $out == *'"error":"elevation_failed"'* ]] || {
  echo "fail: backend gave no structured elevation failure: $out" >&2
  exit 1
}

echo 'ok: failed elevation aborts and is reported'

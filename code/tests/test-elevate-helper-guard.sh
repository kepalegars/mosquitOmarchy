#!/usr/bin/env bash
# Regression: the root helper must still run valid requests, but a broken FIFO
# (instant empty reads) must not leave it spinning forever at 100 % CPU.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'kill -9 ${hp:-} ${wp:-} 2>/dev/null || true; rm -rf "$TMP"' EXIT

# 1. A normal NUL-terminated argv list is executed.
mkdir "$TMP/mq"
printf '%s\n' "$$" > "$TMP/mq/owner"
mkfifo "$TMP/mq/req" "$TMP/mq/resp"
: > "$TMP/mq/ready"
bash "$ROOT/code/lib/mq-root-helper.sh" "$TMP/mq" >/dev/null 2>&1 &
hp=$!
printf 'bash\0-c\0touch %s\0\0' "$TMP/ok" > "$TMP/mq/req"
for _ in $(seq 1 50); do
  [[ -e $TMP/ok ]] && break
  sleep 0.1
done
[[ -e $TMP/ok ]] || { echo 'fail: valid request not executed' >&2; exit 1; }
kill "$hp" 2>/dev/null || true
wait "$hp" 2>/dev/null || true

# 2. Empty records used to make `read` return instantly and the loop spin.
mkdir "$TMP/mq2"
printf '%s\n' "$$" > "$TMP/mq2/owner"
mkfifo "$TMP/mq2/req" "$TMP/mq2/resp"
: > "$TMP/mq2/ready"
bash "$ROOT/code/lib/mq-root-helper.sh" "$TMP/mq2" >/dev/null 2>&1 &
hp=$!
(
  for _ in $(seq 1 500); do
    printf '\0' > "$TMP/mq2/req" 2>/dev/null || break
  done
) >/dev/null 2>&1 &
wp=$!
gone=0
for _ in $(seq 1 100); do
  kill -0 "$hp" 2>/dev/null || { gone=1; break; }
  sleep 0.1
done
(( gone )) || { echo 'fail: helper survived a broken FIFO' >&2; exit 1; }
kill "$wp" 2>/dev/null || true
hp=""
wp=""

echo 'ok: root helper runs valid requests and exits on instant empty reads'

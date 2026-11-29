#!/bin/bash
# mq-root-helper — privileged executor for mosquitOmarchy.
#
# Started ONCE (by pkexec, so the user sees the native Omarchy polkit prompt),
# it then executes every root command of a run through a pair of FIFOs — so the
# whole install/update/uninstall keeps a single, clean pkexec prompt instead of
# one per step. Behaviour is unchanged: these are the exact same commands
# mq_sudo would have run as root.
#
# Protocol (dir = $XDG_RUNTIME_DIR/mq-root):
#   <dir>/req   NUL-separated argv, terminated by an empty field
#   <dir>/resp  the command's stdout+stderr, then "#__MQ_RC__# <code>"
#   <dir>/ready created once the FIFOs are open
#   <dir>/owner the PID that started the helper; the helper exits when it dies
set -u

dir="${1:?mq-root-helper: missing runtime dir}"
owner="$(cat "$dir/owner" 2>/dev/null || echo 0)"
# Absolute ceiling: a recycled owner PID must not keep a root helper alive forever.
deadline=$(( $(date +%s) + 12*3600 ))
empty_reads=0

# O_RDWR on both FIFOs: never blocks on open and never sees a spurious EOF.
exec 3<>"$dir/req" 4<>"$dir/resp"
: > "$dir/ready"

while :; do
  # Bounded on every iteration: no read can keep this loop alive forever.
  (( $(date +%s) < deadline )) || break
  [[ $owner =~ ^[0-9]+$ ]] && (( owner > 0 )) && ! kill -0 "$owner" 2>/dev/null && break

  args=()
  # The empty field ends one argv list. A partial list is discarded: a dead
  # writer must never run a truncated command as root.
  complete=0
  start=$SECONDS
  while IFS= read -r -d '' -t 30 a <&3; do
    if [[ -z $a ]]; then complete=1; break; fi
    args+=("$a")
  done
  # An instant request with no argv (empty record, EOF or read error) means a
  # broken FIFO: bail out instead of spinning at 100% CPU.
  if (( ${#args[@]} == 0 && SECONDS - start < 1 )); then
    (( ++empty_reads >= 3 )) && break
  else
    empty_reads=0
  fi
  if (( complete && ${#args[@]} )); then
    "${args[@]}" >&4 2>&4
    printf '\n#__MQ_RC__# %d\n' "$?" >&4
  fi
done

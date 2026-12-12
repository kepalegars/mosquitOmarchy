#!/bin/bash
set -u

dir="${1:?mq-root-helper: missing runtime dir}"
owner="$(cat "$dir/owner" 2>/dev/null || echo 0)"
deadline=$(( $(date +%s) + 12*3600 ))
empty_reads=0

exec 3<>"$dir/req" 4<>"$dir/resp"
: > "$dir/ready"

while :; do
  (( $(date +%s) < deadline )) || break
  [[ $owner =~ ^[0-9]+$ ]] && (( owner > 0 )) && ! kill -0 "$owner" 2>/dev/null && break

  args=()
  complete=0
  start=$SECONDS
  while IFS= read -r -d '' -t 30 a <&3; do
    if [[ -z $a ]]; then complete=1; break; fi
    args+=("$a")
  done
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

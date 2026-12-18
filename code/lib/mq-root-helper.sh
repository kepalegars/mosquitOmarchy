#!/bin/bash
set -u

dir="${1:?mq-root-helper: missing runtime dir}"
read -r owner owner_start < "$dir/owner" 2>/dev/null || { owner=0; owner_start=""; }
owner="${owner:-0}"
deadline=$(( $(date +%s) + 12*3600 ))
empty_reads=0

proc_starttime(){
  local pid="$1"
  [[ $pid =~ ^[0-9]+$ && -r /proc/$pid/stat ]] || return 1
  awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$pid/stat" 2>/dev/null
}

exec 3<>"$dir/req" 4<>"$dir/resp"
: > "$dir/ready"

while :; do
  (( $(date +%s) < deadline )) || break
  if [[ $owner =~ ^[0-9]+$ ]] && (( owner > 0 )); then
    kill -0 "$owner" 2>/dev/null || break
    if [[ -n $owner_start ]]; then
      cur="$(proc_starttime "$owner")" || break
      [[ $cur == "$owner_start" ]] || break
    fi
  fi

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
  if (( complete && ${#args[@]} >= 1 )); then
    nonce="${args[0]}"
    if ((${#args[@]} > 1)); then
      "${args[@]:1}" >&4 2>&4
      rc=$?
    else
      rc=1
    fi
    printf '\n#__MQ_RC__#%s# %d\n' "$nonce" "$rc" >&4
  fi
done

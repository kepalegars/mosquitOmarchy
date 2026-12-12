#!/usr/bin/env bash
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACTIONS="$SCRIPT_DIR/../main tui/mosquitomarchy-actions"
FAIL=0
[[ ${1:-} == --fail ]] && FAIL=1

rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/mosquitomarchy/query-cache"

cover(){ # op tree -> prints the unknown keys, returns the count
  local op=$1 tree=$2 key flag line total=0 unknown=0 out
  flag="${op}_unknown"
  [[ $op == install ]] && flag=need_unknown
  [[ $op == uninstall ]] && flag=freed_unknown
  while IFS=$'\t' read -r key line; do
    [[ -n $key ]] || continue
    [[ $line == *'"disabled":true'* ]] && continue
    total=$((total + 1))
    out="$(bash "$ACTIONS" space "$op" "$key" 2>/dev/null)" || {
      printf '  ?? %s (backend error)\n' "$key"
      unknown=$((unknown + 1))
      continue
    }
    if [[ $out == *"\"$flag\":true"* ]]; then
      printf '  %s\n' "$key"
      unknown=$((unknown + 1))
    fi
  done < <(bash "$ACTIONS" "$tree" 2>/dev/null | python3 -c '
import json, sys
for line in sys.stdin:
    line = line.strip()
    if not line:
        continue
    try:
        row = json.loads(line)
    except ValueError:
        continue
    key = row.get("key")
    if key:
        print(key, json.dumps(row), sep="\t")
')
  printf '%s: %d row(s), %d unknown\n' "$op" "$total" "$unknown"
  return "$unknown"
}

rc=0
printf 'Setup install estimates\n'
cover install setup || rc=$?
printf '\nUninstall estimates\n'
cover uninstall uninstall-tree || rc=$?
((FAIL && rc)) && exit 1
exit 0

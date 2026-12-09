#!/usr/bin/env bash
# List the Setup/Uninstall rows whose disk estimate is still unknown.
#
# A row counts as unknown when the backend cannot prove a size
# (need_unknown for install, freed_unknown for uninstall). Rows that install
# only config/scripts and themes are KNOWN zero on purpose, so they are not
# listed even though the confirm shows the bananas stand-in.
#
#   ./code/dev/space-coverage.sh             # report only
#   ./code/dev/space-coverage.sh --fail      # exit 1 when a row is unknown
#
# Run it after touching _space_pkgs or module-sizes.tsv so the coverage does
# not regress silently.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ACTIONS="$SCRIPT_DIR/../main tui/mosquitomarchy-actions"
FAIL=0
[[ ${1:-} == --fail ]] && FAIL=1

# The TUI's own query cache (mq_cached, 10 min) would report the tree from
# before an edit; clear it so the coverage reflects the current code.
rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/mosquitomarchy/query-cache"

cover(){ # op tree -> prints the unknown keys, returns the count
  local op=$1 tree=$2 key flag line total=0 unknown=0 out
  flag="${op}_unknown"
  [[ $op == install ]] && flag=need_unknown
  [[ $op == uninstall ]] && flag=freed_unknown
  while IFS=$'\t' read -r key line; do
    [[ -n $key ]] || continue
    # Setup greys the preinstalls/modules already present: nothing to install.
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

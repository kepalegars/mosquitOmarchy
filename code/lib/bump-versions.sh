#!/usr/bin/env bash
# Bump VERSIONS/VERSION for the staged changes of a commit.
# Usage: bump-versions.sh <repo-root> <commit-message-file>
set -euo pipefail

ROOT="$1"
MSG_FILE="$2"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/versioning.bash"

level="$(version_bump_level_from_message "$(cat "$MSG_FILE")")"
declare -A ids=()
while IFS= read -r p; do
  [[ -n $p ]] || continue
  for id in $(version_ids_for_path "$ROOT" "$p"); do
    ids[$id]=1
  done
done < <(git -C "$ROOT" diff --cached --name-only --diff-filter=ACMRD 2>/dev/null)

((${#ids[@]})) || exit 0
version_bump_files "$ROOT" "$level" "${!ids[@]}"
git -C "$ROOT" add VERSIONS
[[ -f $ROOT/VERSION ]] && git -C "$ROOT" add VERSION
exit 0

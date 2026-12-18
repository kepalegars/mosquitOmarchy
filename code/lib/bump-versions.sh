#!/usr/bin/env bash
# Bump VERSIONS/VERSION for the commit just made and amend it in.
# Called by .githooks/post-commit.
set -euo pipefail
ROOT="${1:-$(git rev-parse --show-toplevel)}"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/versioning.bash"

[[ -n ${MOSQUITOMARCHY_VERSION_AMEND:-} ]] && exit 0
git -C "$ROOT" rev-parse --verify HEAD >/dev/null 2>&1 || exit 0
# Merge commits must not re-bump modules changed on the merged branch.
[[ $(git -C "$ROOT" rev-list --parents -n1 HEAD | wc -w) -le 2 ]] || exit 0
git_dir="$(git -C "$ROOT" rev-parse --git-dir)"
case "$git_dir" in /*) ;; *) git_dir="$ROOT/$git_dir" ;; esac
for f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply; do
  [[ -e $git_dir/$f ]] && exit 0
done

changed="$(git -C "$ROOT" diff-tree --root --no-commit-id --name-only -r --diff-filter=ACMRD HEAD)"
[[ -n $changed ]] || exit 0
# Initial commits, manual VERSIONS edits and our own amended commits carry VERSIONS.
printf '%s\n' "$changed" | grep -qx 'VERSIONS' && exit 0

declare -A ids=()
while IFS= read -r p; do
  [[ -n $p ]] || continue
  for id in $(version_ids_for_path "$ROOT" "$p"); do ids[$id]=1; done
done <<< "$changed"
((${#ids[@]})) || exit 0

msg="$(git -C "$ROOT" log -1 --format=%B HEAD)"
level="$(version_bump_level_from_message "$msg")"
if ! git -C "$ROOT" diff --quiet HEAD -- VERSIONS VERSION; then
  echo "version hook: VERSIONS/VERSION have local edits; not bumping" >&2
  exit 0
fi
version_bump_files "$ROOT" "$level" "${!ids[@]}"

idx="$(mktemp)"
trap 'rm -f "$idx"' EXIT
GIT_INDEX_FILE="$idx" git -C "$ROOT" read-tree HEAD
GIT_INDEX_FILE="$idx" git -C "$ROOT" add VERSIONS
[[ -f $ROOT/VERSION ]] && GIT_INDEX_FILE="$idx" git -C "$ROOT" add VERSION
if MOSQUITOMARCHY_VERSION_AMEND=1 GIT_INDEX_FILE="$idx" git -C "$ROOT" commit --amend --no-edit --no-verify -q; then
  git -C "$ROOT" add VERSIONS
  [[ -f $ROOT/VERSION ]] && git -C "$ROOT" add VERSION
else
  git -C "$ROOT" checkout HEAD -- VERSIONS VERSION 2>/dev/null || true
  echo "version hook: could not amend the commit with the version bump" >&2
fi

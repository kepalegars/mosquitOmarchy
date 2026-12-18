#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" GUI_RUN_EXEC=1 MOSQUITOMARCHY_LIB_ONLY=1
mkdir -p "$HOME"

source "$ROOT/mosquitomarchy-setup.sh"

ver() { awk -F= -v id="$1" '$1 == id { print $2; exit }' "$ROOT/VERSIONS"; }

[[ "$(cat "$ROOT/VERSION")" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ $(module_version mosquitomarchy) == "$(cat "$ROOT/VERSION")" ]]
[[ $(module_version mixbay) == "$(ver mixbay)" ]]
[[ $(module_version touchpad) == "$(ver touchpad)" ]]
[[ $(module_version aria2) == "$(ver aria2)" ]]
[[ $(module_version some-stock-theme) == 1.0.0 ]]
module_version_into live-mode; [[ $MV == "$(ver live-mode)" ]]

declare -A seen=()
while IFS='=' read -r id ver || [[ -n $id ]]; do
  [[ $id == \#* || -z $id ]] && continue
  [[ $ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "bad version for $id: $ver" >&2; exit 1; }
  [[ -z ${seen[$id]:-} ]] || { echo "duplicate version id: $id" >&2; exit 1; }
  seen[$id]=1
done < "$ROOT/VERSIONS"

declare -A expected=([default]=1)
for row in "${MODULES[@]:-}" "${FIXES[@]:-}" "${TWEAKS[@]:-}"; do
  id="${row%%:*}"
  expected[$id]=1
  [[ -n ${seen[$id]:-} ]] || { echo "no VERSION for $id" >&2; exit 1; }
done
while IFS= read -r f; do
  pkg="$(sed -n 's/^tui_main "\([^"]*\)".*/\1/p' "$f" | head -n1)"
  [[ -n $pkg ]] || continue
  expected[$pkg]=1
  [[ -n ${seen[$pkg]:-} ]] || { echo "no VERSION for TUI $pkg" >&2; exit 1; }
done < <(tui_scripts)
for id in "${!seen[@]}"; do
  [[ -n ${expected[$id]:-} ]] || { echo "dead VERSION id: $id" >&2; exit 1; }
done

# Mapping covers every module family and shared files.
[[ $(version_ids_for_path "$ROOT" code/modules/mosquito/audio-stack/apm/x) == audio-plugin-manager ]]
[[ $(version_ids_for_path "$ROOT" code/modules/mosquito/audio-stack/setup-audio-stack.sh) == audio ]]
[[ $(version_ids_for_path "$ROOT" code/modules/Fixes/fix-bluetooth.sh) == bluetooth ]]
[[ $(version_ids_for_path "$ROOT" code/modules/Tweaks/tweak-wine-bg.sh) == wine-bg ]]
[[ $(version_ids_for_path "$ROOT" code/modules/Tweaks/colors-unifier.py) == colors-unifier ]]
[[ $(version_ids_for_path "$ROOT" code/modules/TUIs/setup-caligula.sh) == caligula-git ]]
[[ $(version_ids_for_path "$ROOT" code/modules/TUIs/setup-caligula-menu.sh) == apps ]]
[[ $(version_ids_for_path "$ROOT" code/modules/Apps/ableton/wires/x) == "ableton-wires-wl ableton-wires-x11" ]]
[[ $(version_ids_for_path "$ROOT" "code/main tui/update/x") == mosquitomarchy-update ]]
[[ $(version_ids_for_path "$ROOT" "code/main tui/go/x.go") == mosquitomarchy ]]
[[ -z $(version_ids_for_path "$ROOT" README.md) ]]
[[ -z $(version_ids_for_path "$ROOT" code/tests/test-script-versions.sh) ]]

# Semver importance rules.
[[ $(version_bump_semver 1.0.2 patch) == 1.0.3 ]]
[[ $(version_bump_semver 1.0.2 minor) == 1.1.0 ]]
[[ $(version_bump_semver 1.0.2 major) == 2.0.0 ]]
[[ $(version_bump_level_from_message "APM: fix thing") == patch ]]
[[ $(version_bump_level_from_message "fix: bug") == patch ]]
[[ $(version_bump_level_from_message "feat: new screen") == minor ]]
[[ $(version_bump_level_from_message "minor: small feature") == minor ]]
[[ $(version_bump_level_from_message "major: rewrite") == major ]]
[[ $(version_bump_level_from_message "feat!: break") == major ]]
[[ $(version_bump_level_from_message $'feat: x\n\nBREAKING CHANGE: y') == major ]]
[[ $(version_bump_level_from_message $'feat: x\n\nVersion-Bump: major') == major ]]

# End-to-end: the post-commit hook bumps only affected ids and amends the commit.
REPO="$TMP/repo"
mkdir -p "$REPO/code/lib" "$REPO/.githooks" "$REPO/code/modules/mosquito/audio-stack/apm" \
  "$REPO/code/main tui/go" "$REPO/code/modules/Fixes" "$REPO/code/modules/Tweaks"
cp "$ROOT/VERSIONS" "$ROOT/VERSION" "$REPO/"
cp "$ROOT/code/lib/versioning.bash" "$ROOT/code/lib/bump-versions.sh" "$REPO/code/lib/"
cp "$ROOT/.githooks/post-commit" "$REPO/.githooks/"
git -C "$REPO" init -q
git -C "$REPO" config user.email test@example.com
git -C "$REPO" config user.name test
git -C "$REPO" config core.hooksPath .githooks
git -C "$REPO" add -A
git -C "$REPO" commit -q --no-verify -m init

old_apm="$(awk -F= '$1=="audio-plugin-manager"{print $2}' "$REPO/VERSIONS")"
old_mgr="$(cat "$REPO/VERSION")"
echo x > "$REPO/code/modules/mosquito/audio-stack/apm/new.sh"
git -C "$REPO" add code/modules/mosquito/audio-stack/apm/new.sh
git -C "$REPO" commit -q -m "major: rework APM"
[[ $(awk -F= '$1=="audio-plugin-manager"{print $2}' "$REPO/VERSIONS") == "$(version_bump_semver "$old_apm" major)" ]]
[[ $(git -C "$REPO" show HEAD:VERSIONS | awk -F= '$1=="audio-plugin-manager"{print $2}') == "$(version_bump_semver "$old_apm" major)" ]]
[[ $(cat "$REPO/VERSION") == "$old_mgr" ]]
[[ -z $(git -C "$REPO" status --porcelain) ]]

echo y > "$REPO/code/main tui/go/x.go"
git -C "$REPO" add "code/main tui/go/x.go"
git -C "$REPO" commit -q -m "fix: tui detail"
[[ $(cat "$REPO/VERSION") == "$(version_bump_semver "$old_mgr" patch)" ]]
[[ $(awk -F= '$1=="mosquitomarchy"{print $2}' "$REPO/VERSIONS") == "$(cat "$REPO/VERSION")" ]]
[[ $(git -C "$REPO" show HEAD:VERSION) == "$(cat "$REPO/VERSION")" ]]
[[ -z $(git -C "$REPO" status --porcelain) ]]

echo z > "$REPO/code/modules/Tweaks/tweak-wine-bg.sh"
git -C "$REPO" add code/modules/Tweaks/tweak-wine-bg.sh
git -C "$REPO" commit -q -m "feat: better bg hide"
old_bg="$(awk -F= '$1=="wine-bg"{print $2}' "$ROOT/VERSIONS")"
[[ $(awk -F= '$1=="wine-bg"{print $2}' "$REPO/VERSIONS") == "$(version_bump_semver "$old_bg" minor)" ]]
[[ $(git -C "$REPO" show HEAD:VERSIONS | awk -F= '$1=="wine-bg"{print $2}') == "$(version_bump_semver "$old_bg" minor)" ]]
[[ -z $(git -C "$REPO" status --porcelain) ]]

echo w > "$REPO/code/modules/Fixes/fix-bluetooth.sh"
git -C "$REPO" add code/modules/Fixes/fix-bluetooth.sh
git -C "$REPO" commit -q -m "Bluetooth: tweak params"
old_bt="$(awk -F= '$1=="bluetooth"{print $2}' "$ROOT/VERSIONS")"
[[ $(awk -F= '$1=="bluetooth"{print $2}' "$REPO/VERSIONS") == "$(version_bump_semver "$old_bt" patch)" ]]

echo 'ok: per-script versions are complete, unique and auto-bumped on commit'

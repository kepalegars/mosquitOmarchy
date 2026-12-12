#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

if grep -qE '\[\[ -x "[^"]*_DIR/setup-[^"]*\.sh" \]\]' mosquitomarchy-setup.sh; then
  echo 'fail: an uninstall guard still tests -x on a setup script' >&2
  exit 1
fi

[[ -x code/modules/Apps/keepassxc/keepassxc-default-database.sh ]]
[[ -x code/modules/Apps/zen/setup-zen.sh ]]
grep -q 'bash "$(dirname "${BASH_SOURCE\[0\]}")/keepassxc-default-database.sh" --clear' \
  code/modules/Apps/keepassxc/setup-keepassxc-integration.sh

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/home/.config/omarchy/extensions" "$tmp/home/.config/hypr" \
  "$tmp/home/.local/bin" "$tmp/home/.local/share/applications"
out="$(HOME="$tmp/home" XDG_CONFIG_HOME="$tmp/home/.config" \
  GUI_RUN_EXEC=1 MOSQUITOMARCHY_NO_GUI=1 \
  bash code/modules/VMs/omarchy-vm/setup-omarchy-vm.sh --remove 2>&1)" || {
  printf '%s\n' "$out" >&2
  echo 'fail: Omarchy VM --remove exited non-zero' >&2
  exit 1
}
grep -q 'setup-omarchy-vm: removed' <<<"$out"

echo 'ok: uninstall paths are executable and do not need VM dependencies'

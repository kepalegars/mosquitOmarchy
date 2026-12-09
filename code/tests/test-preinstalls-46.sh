#!/usr/bin/env bash
# Preinstalls list matches a fresh Omarchy 4.6: the packages upstream removes,
# plus the launchers the region ships (Game Vibes, Google, ChatGPT…), never a
# package that left the ISO (moonlight-qt) and never a core launcher.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home" XDG_DATA_HOME="$TMP/data" GUI_RUN_EXEC=1 MOSQUITOMARCHY_LIB_ONLY=1
mkdir -p "$HOME" "$XDG_DATA_HOME/applications"
printf 'global\n' >"$TMP/region"
export OMARCHY_REGION_FILE="$TMP/region"

source "$ROOT/mosquitomarchy-setup.sh"

[[ -d /usr/share/omarchy/applications ]] || { echo 'skip: no Omarchy install'; exit 0; }

pkgs="$(stock_preinstalls)"
grep -qx fantasi <<<"$pkgs" || { echo 'fail: fantasi (4.6) missing'; exit 1; }
grep -qx flowtunes <<<"$pkgs" || { echo 'fail: flowtunes (4.6) missing'; exit 1; }
! grep -qx moonlight-qt <<<"$pkgs" || { echo 'fail: moonlight-qt left the 4.6 ISO'; exit 1; }

launchers="$(stock_preinstall_launchers)"
for want in 'Game Vibes' 'Google Maps' 'ChatGPT'; do
  grep -qxF "$want" <<<"$launchers" || { echo "fail: default launcher missing: $want"; exit 1; }
done
for core in foot omarchy-browser omarchy-terminal omarchy-launch-editor omarchy-agent; do
  ! grep -qxF "$core" <<<"$launchers" || { echo "fail: core launcher listed: $core"; exit 1; }
done

[[ "$(preinstall_label 'desktop:Game Vibes')" == 'Game Vibes' ]]

# A shipped launcher is removable by deleting its .desktop; the remover must
# accept the desktop: entry and leave no package to pacman.
printf '[Desktop Entry]\nExec=omarchy-launch-webapp https://example.com\n' \
  >"$XDG_DATA_HOME/applications/Game Vibes.desktop"
preinstall_present 'desktop:Game Vibes' || { echo 'fail: launcher not seen as present'; exit 1; }
preinstall_removable 'desktop:Game Vibes' || { echo 'fail: launcher not removable'; exit 1; }
run_remove_preinstalls 'desktop:Game Vibes' >/dev/null
[[ ! -e "$XDG_DATA_HOME/applications/Game Vibes.desktop" ]] ||
  { echo 'fail: launcher .desktop survived removal'; exit 1; }
preinstall_present 'desktop:Game Vibes' && { echo 'fail: launcher still reported present'; exit 1; }

# A module that writes the same launcher in place (whatsapp-native owns
# WhatsApp.desktop) must not be mistaken for the stock app.
printf '[Desktop Entry]\nExec=/home/u/.local/bin/whatsapp %%U\n' \
  >"$XDG_DATA_HOME/applications/WhatsApp.desktop"
preinstall_present 'desktop:WhatsApp' && { echo 'fail: module launcher seen as stock'; exit 1; }
preinstall_removable 'desktop:WhatsApp' && { echo 'fail: module launcher seen as removable'; exit 1; }

# Setup lists the MISSING stock apps (installable) and greys the present ones;
# Uninstall and the backup exclusion list carry only what is on the machine.
printf '[Desktop Entry]\nName=Google Maps\nExec=omarchy-launch-webapp https://maps.google.com\n' \
  >"$XDG_DATA_HOME/applications/Google Maps.desktop"
ACTIONS="$ROOT/code/main tui/mosquitomarchy-actions"
setup_tree="$(bash "$ACTIONS" setup 2>/dev/null)"
grep -F '"key":"preinstall:desktop:Game Vibes"' <<<"$setup_tree" | grep -q '"disabled":true' &&
  { echo 'fail: missing preinstall greyed in Setup'; exit 1; }
grep -F '"key":"preinstall:desktop:Google Maps"' <<<"$setup_tree" | grep -q '"disabled":true' ||
  { echo 'fail: present preinstall selectable in Setup'; exit 1; }
bash "$ACTIONS" uninstall-tree 2>/dev/null | grep -Fq '"key":"preinstall:desktop:Google Maps"' ||
  { echo 'fail: present preinstall missing from Uninstall'; exit 1; }
bash "$ACTIONS" uninstall-tree 2>/dev/null | grep -Fq '"key":"preinstall:desktop:Game Vibes"' &&
  { echo 'fail: absent preinstall listed in Uninstall'; exit 1; }
bash "$ACTIONS" backup-options 2>/dev/null | grep -Fq '"key":"preinstall:desktop:Game Vibes"' &&
  { echo 'fail: absent preinstall listed in the backup/restore list'; exit 1; }

# Installing a shipped launcher restores its .desktop from Omarchy's install;
# a name outside the stock list is refused rather than handed to pacman.
rm -f "$XDG_DATA_HOME/applications/Game Vibes.desktop"
mq_sudo(){ "$@"; }   # no root in the test: the launcher path needs none
install_preinstalls 'desktop:Game Vibes' >/dev/null
grep -Fq 'Exec=omarchy-games-vibes-launch' "$XDG_DATA_HOME/applications/Game Vibes.desktop" ||
  { echo 'fail: install_preinstalls did not restore the launcher'; exit 1; }
install_preinstalls 'not-a-stock-entry' >/dev/null 2>&1
[[ ! -e "$XDG_DATA_HOME/applications/not-a-stock-entry.desktop" ]] ||
  { echo 'fail: install_preinstalls accepted a non-stock entry'; exit 1; }

echo 'ok: preinstalls follow a fresh Omarchy 4.6 (packages + region launchers)'

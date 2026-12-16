#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export XDG_CONFIG_HOME="$TMP/home/.config"
export XDG_DATA_HOME="$TMP/home/.local/share"
export XDG_RUNTIME_DIR="$TMP/runtime"
unset DBUS_SESSION_BUS_ADDRESS XDG_STATE_HOME
mkdir -p "$XDG_CONFIG_HOME/xdg-desktop-portal" "$XDG_DATA_HOME/dbus-1/services" "$TMP/bin" "$XDG_RUNTIME_DIR"

# shellcheck source=/dev/null
source "$ROOT/code/lib/file-manager-defaults.bash"

# Wiring from the mosquitOmarchy uninstall dispatcher.
for id in luciole strata flea; do
  grep -q "^un_${id}()" "$ROOT/mosquitomarchy-setup.sh"
done
[[ $(grep -c 'restore_omarchy_folio_file_manager' "$ROOT/mosquitomarchy-setup.sh") -ge 3 ]] || {
  echo "fail: uninstall dispatcher does not restore Folio" >&2; exit 1; }

cat > "$XDG_CONFIG_HOME/mimeapps.list" <<'EOF'
[Default Applications]
inode/directory=com.thisisgm.flea.desktop
text/plain=omarchy-launch-editor.desktop

[Added Associations]
inode/directory=dev.noctalia.luciole.desktop
EOF
cat > "$XDG_CONFIG_HOME/xdg-desktop-portal/hyprland-portals.conf" <<'EOF'
[preferred]
default=hyprland;gtk
org.freedesktop.impl.portal.Secret=gnome-keyring
org.freedesktop.impl.portal.FileChooser=strata;flea;gtk;
EOF
cat > "$XDG_DATA_HOME/dbus-1/services/org.freedesktop.FileManager1.service" <<'EOF'
[D-BUS Service]
Name=org.freedesktop.FileManager1
Exec=/usr/bin/luciole --file-manager-service
EOF
cat > "$XDG_DATA_HOME/dbus-1/services/io.github.lgse.Strata.FileManager1.service" <<'EOF'
[D-BUS Service]
Name=org.freedesktop.FileManager1
Exec=/usr/bin/strata --gapplication-service
EOF
cat > "$XDG_DATA_HOME/dbus-1/services/unrelated.service" <<'EOF'
[D-BUS Service]
Name=org.example.Keep
Exec=/usr/bin/true
EOF

# Another default-changing file-manager module is still installed: leave it alone.
printf '#!/bin/sh\n' > "$TMP/bin/strata"
chmod +x "$TMP/bin/strata"
PATH="$TMP/bin:$PATH" restore_omarchy_folio_file_manager
grep -q 'FileChooser=strata;flea;gtk;' "$XDG_CONFIG_HOME/xdg-desktop-portal/hyprland-portals.conf"
grep -q 'inode/directory=com.thisisgm.flea.desktop' "$XDG_CONFIG_HOME/mimeapps.list"
[[ -f $XDG_DATA_HOME/dbus-1/services/org.freedesktop.FileManager1.service ]]
rm -f "$TMP/bin/strata"

# All default-changing modules are gone: restore native Omarchy Folio.
restore_omarchy_folio_file_manager
grep -qx 'org.freedesktop.impl.portal.FileChooser=folio;gtk' \
  "$XDG_CONFIG_HOME/xdg-desktop-portal/hyprland-portals.conf"
grep -qx 'org.freedesktop.impl.portal.Secret=gnome-keyring' \
  "$XDG_CONFIG_HOME/xdg-desktop-portal/hyprland-portals.conf"
[[ $(grep -c '^inode/directory=' "$XDG_CONFIG_HOME/mimeapps.list") -eq 1 ]]
grep -qx 'inode/directory=folio.desktop' "$XDG_CONFIG_HOME/mimeapps.list"
grep -qx 'text/plain=omarchy-launch-editor.desktop' "$XDG_CONFIG_HOME/mimeapps.list"
! grep -qE '(flea|luciole|strata)' "$XDG_CONFIG_HOME/mimeapps.list"
[[ ! -e $XDG_DATA_HOME/dbus-1/services/org.freedesktop.FileManager1.service ]]
[[ ! -e $XDG_DATA_HOME/dbus-1/services/io.github.lgse.Strata.FileManager1.service ]]
[[ -f $XDG_DATA_HOME/dbus-1/services/unrelated.service ]]
[[ "$(xdg-mime query default inode/directory)" == folio.desktop ]]

echo 'ok: uninstalling the last file-manager module restores Omarchy Folio defaults'

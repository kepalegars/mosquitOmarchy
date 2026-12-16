#!/usr/bin/env bash

# Restore Omarchy's native Folio defaults once no mosquitOmarchy file manager
# that takes over the desktop remains installed.
restore_omarchy_folio_file_manager() {
  local bin
  for bin in luciole strata flea; do
    command -v "$bin" >/dev/null 2>&1 && return 0
  done

  local changed=0
  local config_dir="${XDG_CONFIG_HOME:-$HOME/.config}"
  local data_dir="${XDG_DATA_HOME:-$HOME/.local/share}"
  local mime="$config_dir/mimeapps.list"

  if [[ -f $mime ]]; then
    local tmp
    tmp="$(mktemp)" || return 0
    if sed -E '/^inode\/directory=.*(flea|luciole|strata)\.desktop;?$/d' "$mime" > "$tmp"; then
      if ! cmp -s "$mime" "$tmp"; then
        mv "$tmp" "$mime" && changed=1
      else
        rm -f "$tmp"
      fi
    else
      rm -f "$tmp"
    fi
  fi
  if [[ -f /usr/share/applications/folio.desktop ]] || command -v folio >/dev/null 2>&1; then
    if xdg-mime default folio.desktop inode/directory >/dev/null 2>&1; then
      changed=1
    fi
  fi

  local portal="$config_dir/xdg-desktop-portal/hyprland-portals.conf"
  if [[ ! -f $portal && -f /usr/share/omarchy/config/xdg-desktop-portal/hyprland-portals.conf ]]; then
    install -Dm644 /usr/share/omarchy/config/xdg-desktop-portal/hyprland-portals.conf "$portal" \
      && changed=1
  fi
  if [[ -f $portal ]]; then
    if python3 - "$portal" <<'PY'
import pathlib
import sys

p = pathlib.Path(sys.argv[1])
key = "org.freedesktop.impl.portal.FileChooser="
out = []
found = False
for line in p.read_text().splitlines():
    if line.startswith(key):
        found = True
        vals = [v for v in line[len(key):].split(";")
                if v and v not in ("flea", "luciole", "strata")]
        if "folio" not in vals:
            vals.insert(0, "folio")
        out.append(key + ";".join(vals))
    else:
        out.append(line)
if not found:
    row = key + "folio;gtk"
    if "[preferred]" in out:
        out.insert(out.index("[preferred]") + 1, row)
    else:
        out[:0] = ["[preferred]", row]
p.write_text("\n".join(out).rstrip() + "\n")
PY
    then
      changed=1
    fi
  fi

  local svc_dir="$data_dir/dbus-1/services" f
  if [[ -d $svc_dir ]]; then
    for f in "$svc_dir"/*.service; do
      [[ -f $f ]] || continue
      if grep -qiE '(luciole|strata|flea)' "$f" 2>/dev/null; then
        rm -f "$f" && changed=1
      fi
    done
  fi

  if (( changed )); then
    command -v gdbus >/dev/null 2>&1 \
      && timeout 5 gdbus call --session --dest org.freedesktop.DBus \
        --object-path /org/freedesktop/DBus \
        --method org.freedesktop.DBus.ReloadConfig >/dev/null 2>&1 || true
    command -v systemctl >/dev/null 2>&1 \
      && systemctl --user restart xdg-desktop-portal.service >/dev/null 2>&1 || true
    if declare -F ok >/dev/null 2>&1; then
      ok "Omarchy native Folio restored as the default file manager"
    fi
  fi
  return 0
}

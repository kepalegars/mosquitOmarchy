#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/gui-run.bash"  # gui-run: reopen in a terminal when launched from a file manager
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../lib/elevate.bash"  # mq_sudo: native pkexec prompt when not root
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_HOME="${HOME}"
HYPR="$REAL_HOME/.config/hypr/hyprland.lua"
APPS_DIR="$REAL_HOME/.local/share/applications"
FR_PKG_DESKTOP="$APPS_DIR/org.gnome.FileRoller.desktop"
START="-- >>> extracto-setup >>>"
END="-- <<< extracto-setup <<<"

MIME_TYPES=(
  application/zip
  application/x-7z-compressed
  application/x-rar
  application/x-rar-compressed
  application/vnd.rar
  application/x-iso9660-image
  application/x-archive
  application/x-cpio
  application/x-tar
  application/gzip
  application/x-bzip2
  application/x-bzip
  application/x-xz
  application/x-zstd
  application/x-lz4
  application/x-compress
  application/x-compressed-tar
  application/x-xz-c
)

msg()  { echo "==> $*"; }
ok()   { echo "  ok $*"; }
warn() { echo "  !  $*"; }
err()  { echo "  xx $*" >&2; }

YES=0 STATUS_ONLY=0 REMOVE=0
while (( $# )); do a="$1"; case "$a" in
  -y|--yes) YES=1 ;;
  --status) STATUS_ONLY=1 ;;
  --remove) REMOVE=1 ;;
  -h|--help) sed -n '2,37p' "$0"; exit 0 ;;
  *) echo "Unknown option: $a (supported: -y --status --remove)" >&2; exit 1 ;;
esac; shift; done

have() { command -v "$1" >/dev/null 2>&1; }
has_block() { grep -qF -- "$1" "$2" 2>/dev/null; }

unbind_file_roller_defaults() {
  python3 - "${MIME_TYPES[@]}" <<'PY'
import pathlib, sys

WANTED = set(sys.argv[1:])
APPS = ("org.gnome.FileRoller.desktop", "org.gnome.file-roller.desktop")
GROUPS = ("[Default Applications]", "[Added Associations]")

# xdg-mime picks one of these depending on its version and XDG_DATA_HOME.
candidates = [
    pathlib.Path.home()/".config/mimeapps.list",
    pathlib.Path.home()/".local/share/applications/mimeapps.list",
]
changed = []
for path in candidates:
    if not path.is_file():
        continue
    lines = path.read_text(encoding="utf-8").splitlines()
    group, dropped = None, 0
    kept, ours, kept_count = [], {}, {}
    for line in lines:
        stripped = line.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            group = stripped
            kept.append(line)
            continue
        is_ours = False
        if group in GROUPS and "=" in stripped:
            mime, apps = stripped.split("=", 1)
            names = [a for a in apps.split(";") if a]
            # Ours only if: an archive type this script registered, AND
            # file-roller standing alone. Either check failing -> hands off.
            is_ours = (
                mime in WANTED
                and bool(names)
                and all(a in APPS for a in names)
            )
        if is_ours:
            dropped += 1
            ours[group] = ours.get(group, 0) + 1
        else:
            kept.append(line)
            if group is not None and stripped:
                kept_count[group] = kept_count.get(group, 0) + 1
    if not dropped:
        continue
    # Drop a group header ONLY if every one of its entries was ours. If we
    # removed some and kept others, the header must stay or the survivors end
    # up outside any section, which is not a valid mimeapps.list.
    dead = {g for g, n in ours.items() if kept_count.get(g, 0) == 0}
    final, i = [], 0
    while i < len(kept):
        if kept[i].strip() in dead:
            i += 1
            while i < len(kept) and not kept[i].strip():
                i += 1
            continue
        final.append(kept[i])
        i += 1
    path.write_text("\n".join(final).rstrip("\n") + "\n", encoding="utf-8")
    changed.append(f"{path} — {dropped} file-roller association(s) removed")

# Emitted with the module's own two-space "  ok " prefix so this line lines up
# with every other status line instead of printing a bare "ok " at column 0.
for c in changed:
    print(f"  ok {c}")
if not changed:
    print("  ok no file-roller association left to clear")
PY
}

hand_back_to_nautilus() {
  if ! have xdg-mime; then
    warn "xdg-mime not found — archive handlers left as they are."
    return
  fi
  local n=0 t
  for t in "${MIME_TYPES[@]}"; do
    xdg-mime default org.gnome.Nautilus.desktop "$t" 2>/dev/null && n=$((n + 1))
  done
  ok "archive double-click handed back to Nautilus ($n types)"
}

show_status() {
  msg "extracto status:"
  if have file-roller; then
    ok "file-roller present ($(file-roller --version 2>/dev/null | head -1))"
  else
    warn "file-roller NOT installed — Nautilus has no archive support."
  fi
  for b in 7z unrar bsdtar; do
    have "$b" && ok "backend: $b" || warn "backend missing: $b"
  done
  if [[ -f $HYPR ]] && has_block "$START" "$HYPR"; then
    ok "hyprland block present"
  else
    warn "hyprland block absent"
  fi
  if [[ -f $FR_PKG_DESKTOP ]] && grep -q '^NoDisplay=true' "$FR_PKG_DESKTOP"; then
    if grep -q '^Exec=' "$FR_PKG_DESKTOP"; then
      ok "file-roller menu entry hidden (NoDisplay override, Exec intact)"
    else
      warn "override present but has no Exec= — Open With would do nothing"
    fi
  else
    warn "file-roller package entry not hidden (menu shows a second archive entry)"
  fi
  if grep -q 'File[Rr]oller' "$REAL_HOME/.config/mimeapps.list" \
                   "$REAL_HOME/.local/share/applications/mimeapps.list" 2>/dev/null; then
    warn "file-roller is pinned as default in the user config — re-run to clear"
  else
    ok "archive types handed to Nautilus; file-roller not pinned"
  fi
  if have xdg-mime; then
    printf '    %-34s -> %s\n' "application/zip (resolved)" \
      "$(xdg-mime query default application/zip 2>/dev/null || echo -)"
  fi
}

if [[ $STATUS_ONLY == 1 ]]; then show_status; exit 0; fi

if [[ $REMOVE == 1 ]]; then
  msg "Removing extracto glue (packages are left in place — remove them manually if unwanted)…"
  if [[ -f $HYPR ]] && has_block "$START" "$HYPR"; then
    sed -i "\|${START#--}|,/${END#--}/d" "$HYPR"
    hyprctl reload >/dev/null 2>&1 || true
    ok "hyprland block removed"
  fi
  for legacy_script in "$REAL_HOME/.local/share/nautilus/scripts/Extract with password" \
                       "$REAL_HOME/.local/share/nautilus/scripts/Extract-with-password"; do
    if [[ -f $legacy_script ]]; then
      rm -f "$legacy_script"
      ok "legacy Nautilus script removed ($(basename "$legacy_script"))"
    fi
  done
  if [[ -f $FR_PKG_DESKTOP ]] && grep -qE '^(Hidden|NoDisplay)=true' "$FR_PKG_DESKTOP"; then
    rm -f "$FR_PKG_DESKTOP"
    command -v update-desktop-database >/dev/null && update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
    ok "file-roller package entry un-hidden"
  fi
  unbind_file_roller_defaults
  hand_back_to_nautilus
  msg "extracto glue removed."
  exit 0
fi

msg "== 1/4 Packages (file-roller + 7zip + unrar) =="
if have file-roller && have 7z && have unrar; then
  ok "already installed: file-roller + 7zip + unrar (nothing to do)"
else
  mq_sudo pacman -S --needed --noconfirm file-roller 7zip unrar || {
    warn "some archive packages failed to install — continuing with what is there."
  }
fi

if ! have file-roller; then
  err "file-roller is not available; Nautilus archive support cannot be restored."
  exit 1
fi
ok "file-roller: $(command -v file-roller)"

msg "== 2/4 Archive types handed back to Nautilus =="
unbind_file_roller_defaults
hand_back_to_nautilus

if pin=$(grep -l 'File[Rr]oller' "$REAL_HOME/.config/mimeapps.list" \
                    "$REAL_HOME/.local/share/applications/mimeapps.list" 2>/dev/null); then
  warn "still pinned in: $(tr '\n' ' ' <<<"$pin")"
else
  ok "no file-roller association in the user config"
fi

msg "== 3/4 Hyprland rule (float + center file-roller) =="
if [[ -f $HYPR ]]; then
  sed -i "\|${START#--}|,/${END#--}/d" "$HYPR"
  cat >> "$HYPR" <<'EOF'
-- >>> extracto-setup >>> Archive manager window. file-roller is a GTK4 dialog
-- (and its "Create archive" sheet is a second window): float + center it so an
-- archive is not squeezed into a tiled slot, exempt it from the default window
-- opacity so contents stay legible over other windows, and no blur (the dialog
-- draws its own drop area). This is a per-class rule; nothing else is forced.
o.window({ class = "^(File-roller|file-roller|org.gnome.FileRoller)$" }, { tag = "-default-opacity", float = true, center = true, size = { "monitor_w*0.59", "monitor_h*0.65" }, opaque = true, no_blur = true })
-- <<< extracto-setup <<<
EOF
  hyprctl reload >/dev/null 2>&1 || true
  ok "hyprland rule installed/updated ($HYPR)"
else
  warn "hyprland config not found at $HYPR — skipped."
fi

msg "== 4/4 Hide file-roller's package menu entry (no desktop entry of our own) =="
FR_SRC_DESKTOP="/usr/share/applications/org.gnome.FileRoller.desktop"
mkdir -p "$APPS_DIR"
if [[ -f $FR_SRC_DESKTOP ]]; then
  awk '
    /^\[Desktop Entry\]$/ { print; print "NoDisplay=true"; next }
    /^NoDisplay=/ { next }
    { print }
  ' "$FR_SRC_DESKTOP" > "$FR_PKG_DESKTOP"
  command -v update-desktop-database >/dev/null && update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
  if grep -q '^Exec=' "$FR_PKG_DESKTOP" && grep -q '^NoDisplay=true' "$FR_PKG_DESKTOP"; then
    ok "file-roller menu entry hidden — Exec/MimeType kept, so Open With still works"
  else
    warn "override written but looks incomplete (check $FR_PKG_DESKTOP)"
  fi
else
  warn "package desktop file not found at $FR_SRC_DESKTOP — nothing to hide."
fi

msg "== Done =="
ok "file-roller + 7zip + unrar present"
ok "Nautilus: right-click an archive → Extract Here (and Create Archive)"
ok "double-clicking an archive is handled by Nautilus"
echo
msg "Password-protected archives:"
echo "  • right-click the archive → Extract Here; file-roller asks for the password."
echo "  • RAR goes through unrar, zip-AES / 7z / ISO through 7z — both apply it."
echo
echo "Done. Run './setup-extracto.sh --status' to verify."

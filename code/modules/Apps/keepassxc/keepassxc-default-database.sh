#!/usr/bin/env bash
set -euo pipefail

GLOBALS="$HOME/.config/keepassxc/keepassxc.ini"

ok()   { echo -e "\033[32m ●\033[0m $*"; }
info(){ echo -e "\033[1;34m==>\033[0m $*"; }
warn(){ echo -e "\033[1;33m !\033[0m $*" >&2; }
err() { echo -e "\033[1;31m ✗\033[0m $*" >&2; }

status() {
  info "pinned in $GLOBALS:"
  grep -E 'LastOpenedDatabases|LastActiveDatabase|RememberLast(Databases|KeyFiles)' "$GLOBALS" 2>/dev/null | sed 's/^/  /' \
    || echo "  (nothing pinned — stock behaviour)"
  [[ -f "$GLOBALS.pre-keepassxc" ]] && info "backup present: $GLOBALS.pre-keepassxc"
  true
}

clear_pinned() {
  local tmp; tmp=$(mktemp)
  sed '/^LastOpenedDatabases=/d; /^LastActiveDatabase=/d' "$GLOBALS" > "$tmp"
  mv "$tmp" "$GLOBALS"
  rm -f "$HOME/.config/autostart/mosquitomarchy-keepassxc.desktop"
  ok "database pin removed (stock no-default-database behaviour restored; login autostart removed)"
}

mode="${1:-apply}"
case "$mode" in
  --status|-h|--help|--clear)
    case "$mode" in
      --status) status ;;
      --clear)  [[ -f $GLOBALS ]] && clear_pinned || err "no ini: $GLOBALS" ;;
      *) sed -n '2,28p' "$0" ;;
    esac
    exit 0 ;;
esac

TARGET="${1:-}"
if [[ -z ${TARGET:-} ]]; then
  t="$(find "$HOME" -maxdepth 5 -name '*.kdbx' -not -path '*/.Trash/*' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1)"
  [[ -n $t ]] || { err "no .kdbx found in $HOME (depth ≤ 5); pass a path: $0 FILE.kdbx"; exit 1; }
  TARGET="${t#* }"
fi
TARGET="$(readlink -f -- "$TARGET")"
[[ -f "$TARGET" ]] || { err "database file missing: $TARGET"; exit 1; }
info "Pinning the DEFAULT database: $TARGET"

if pgrep -x keepassxc >/dev/null 2>&1; then
  info "keepassxc is running — closing it so the ini can be edited safely…"
  pkill -x keepassxc 2>/dev/null || true
  for _ in {1..25}; do
    pgrep -x keepassxc >/dev/null 2>&1 || break
    sleep 0.2
  done
  if pgrep -x keepassxc >/dev/null 2>&1; then
    err "keepassxc did not close; database settings were not changed. Close it and rerun this helper."
    exit 1
  fi
fi


python3 - "$GLOBALS" "$TARGET" <<'PY'
import re, sys
path, db_path = sys.argv[1], sys.argv[2]
with open(path, "r", encoding="utf-8") as fh:
    data = fh.read()
if "[General]" not in data:
    if not data.endswith("\n"):
        data += "\n"
    data = "[General]\n" + data
lines, out, in_gen = data.split("\n"), [], False
for line in lines:
    if line.strip() == "[General]":
        in_gen = True
        out.append(line)
        out.extend([
            "RememberLastDatabases = true",
            "RememberLastKeyFiles = true",
            "LastOpenedDatabases = " + db_path,
            "LastActiveDatabase = " + db_path,
        ])
        continue
    if in_gen:
        if re.match(r"^RememberLast(Bw|KeyFiles|Databases)\s*=", line):
            continue
        if re.match(r"^Last(OpenedDatabases|ActiveDatabase)\s*=", line):
            continue
        if line.startswith("["):
            in_gen = False
    out.append(line)
with open(path, "w", encoding="utf-8") as fh:
    fh.write("\n".join(out) + "\n")
PY
ok "remember-last-databases + LastOpenedDatabases/LastActiveDatabase pinned to:"
info "$TARGET"

mkdir -p "$HOME/.config/autostart"
cat > "$HOME/.config/autostart/mosquitomarchy-keepassxc.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=KeePassXC (mosquitomarchy default DB)
Comment=Open the pinned database at login; unlock once per session
Exec=keepassxc "$TARGET"
Terminal=false
X-GNOME-Autostart-enabled=true
StartupNotify=false
Categories=Utility;
DESK
chmod 0644 "$HOME/.config/autostart/mosquitomarchy-keepassxc.desktop"
ok "Autostart installed: keepassxc opens "$TARGET" at login (unlock once, then no more prompts)"

info "Open KeePassXC once (unlock it), then every web app (browser extension + FdoSecrets)"
info "uses THAT database. The 'create a new database' prompt disappears."

#!/usr/bin/env bash
# Wrap the ableton-live launcher with WINE_WIN32_FULLSCREEN_CLASS=off
# (ableton-linux's documented cure for the shifted Full Screen content).
set -euo pipefail

APPS="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
LIVE="$HOME/.local/bin/ableton-live"
WRAPPER="$HOME/.local/bin/ableton-live-fx"

usage() {
  cat <<EOF
Usage: $0 [apply|status|remove|--help]
  apply   install the wrapper and rewrite ableton-live .desktop entries (default)
  status  show wrapper and rewritten menu entries
  remove  restore stock ableton-live entries and remove the wrapper
EOF
}

ok()  { echo -e "\033[32m ●\033[0m $*"; }
info(){ echo -e "\033[34m==>\033[0m $*"; }

rewrite_desktops() { # <apply|remove> [desktop files...]
  local mode="$1"; shift
  (($#)) || return 0
  python3 - "$mode" "$LIVE" "$WRAPPER" "$@" <<'PY'
import os, re, sys, tempfile
mode, live, wrapper = sys.argv[1:4]
files = sys.argv[4:]

def quote_exec(path):
    if re.search(r'[^A-Za-z0-9_@%+=:,./-]', path):
        return '"' + path.replace('\\', '\\\\').replace('"', '\\"').replace('$', '\\$').replace('`', '\\`') + '"'
    return path

def split_exec(line):
    value = line[len('Exec='):]
    if value.startswith('"'):
        i = 1
        buf = []
        while i < len(value):
            if value[i] == '\\' and i + 1 < len(value):
                buf.append(value[i + 1]); i += 2; continue
            if value[i] == '"':
                return ''.join(buf), value[i + 1:]
            buf.append(value[i]); i += 1
        return None, None
    m = re.match(r'([^ \t]+)(.*)$', value)
    if not m:
        return None, None
    return m.group(1), m.group(2)

changed = []
for path in files:
    if not os.path.isfile(path):
        continue
    try:
        with open(path, encoding='utf-8', errors='surrogateescape') as f:
            lines = f.readlines()
    except OSError:
        continue
    out = []
    edited = False
    for line in lines:
        stripped = line.rstrip('\n')
        if stripped.startswith('Exec='):
            exe, tail = split_exec(stripped)
            if exe:
                base = os.path.basename(exe)
                if mode == 'apply':
                    target = exe == live or base == 'ableton-live'
                    if target and exe != wrapper:
                        new = 'Exec=' + quote_exec(wrapper) + (tail or '')
                        if new != stripped:
                            edited = True
                            line = new + '\n'
                else:
                    target = exe == wrapper or base == 'ableton-live-fx'
                    if target:
                        new = 'Exec=' + quote_exec(live) + (tail or '')
                        if new != stripped:
                            edited = True
                            line = new + '\n'
        out.append(line)
    if not edited:
        continue
    st = os.stat(path)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix='.ableton-fx-')
    try:
        os.fchmod(fd, st.st_mode & 0o7777)
        with os.fdopen(fd, 'w', encoding='utf-8', errors='surrogateescape') as f:
            f.writelines(out)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    changed.append(os.path.basename(path))
for name in changed:
    print(name)
PY
}

refresh_desktop_db() {
  command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database "$APPS" 2>/dev/null || true
}

do_status() {
  echo "launcher          : $LIVE (upstream, untouched)"
  echo "wrapper           : $( [[ -x $WRAPPER ]] && echo present || echo absent)"
  local n=0
  if compgen -G "$APPS/*ableton*.desktop" >/dev/null; then
    n=$(grep -l 'ableton-live-fx' "$APPS"/*ableton*.desktop 2>/dev/null | wc -l)
  fi
  echo "menu entries      : $n file(s) wrapped"
}

do_remove() {
  local -a files=()
  local f
  for f in "$APPS"/*ableton*.desktop; do
    if [[ -f $f ]]; then files+=("$f"); fi
  done
  if ((${#files[@]})); then
    local out name
    out="$(rewrite_desktops remove "${files[@]}")"
    while IFS= read -r name; do
      if [[ -n $name ]]; then ok "restored Exec in $name"; fi
    done <<<"$out"
  fi
  refresh_desktop_db
  rm -f "$WRAPPER"
  ok "stock launcher restored — drag the Live window once for the session fix"
}

case "${1:-apply}" in
  -h|--help|-h*) usage ;;
  status) do_status ;;
  remove|--remove) do_remove ;;
  apply)
    [[ -x $LIVE ]] || { echo "✗ ableton-live launcher not found: $LIVE"; exit 1; }
    files=()
    f=""
    out=""
    name=""
    mkdir -p "$(dirname "$WRAPPER")"
    cat > "$WRAPPER" <<'WRAP'
#!/usr/bin/env bash
# Launch Live with the Full Screen fix: WINE_WIN32_FULLSCREEN_CLASS=off
# (ableton-linux's documented cure for the shifted Full Screen content).
exec env WINE_WIN32_FULLSCREEN_CLASS=off \
  "$HOME/.local/bin/ableton-live" "$@"
WRAP
    chmod +x "$WRAPPER"
    files=()
    for f in "$APPS"/*ableton*.desktop; do
      if [[ -f $f ]]; then files+=("$f"); fi
    done
    if [[ -f "$APPS/ableton-live.desktop" ]] && [[ ! " ${files[*]-} " == *" $APPS/ableton-live.desktop "* ]]; then
      files+=("$APPS/ableton-live.desktop")
    fi
    if ((${#files[@]})); then
      out="$(rewrite_desktops apply "${files[@]}")"
      while IFS= read -r name; do
        if [[ -n $name ]]; then ok "wrapped $name"; fi
      done <<<"$out"
    fi
    refresh_desktop_db
    ok "Full Screen fix installed: every ableton-live launch now sets WINE_WIN32_FULLSCREEN_CLASS=off"
    ;;
  *) usage >&2; exit 1 ;;
esac

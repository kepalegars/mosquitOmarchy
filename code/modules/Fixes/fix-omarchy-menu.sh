#!/bin/bash
set -euo pipefail

echo "=== Fix Omarchy menu (blank rows / empty Apps) ==="

CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
PLUGINS="$CONFIG_HOME/omarchy/plugins"
SHELL_JSON="$CONFIG_HOME/omarchy/shell.json"
MENU_DIR="${MOSQUITOMARCHY_MENU_DIR:-$CONFIG_HOME/omarchy/extensions}"
MENU="$MENU_DIR/omarchy-menu.jsonc"

removed_any=0
clone_ids=()
if command -v omarchy >/dev/null 2>&1; then
  while IFS= read -r id; do
    [[ -n $id ]] || continue
    clone_ids+=("$id")
    echo "  • Removing cloned menu plugin: $id"
    omarchy plugin remove "$id" --yes >/dev/null 2>&1 || { rm -rf "$PLUGINS/$id"; }
    removed_any=1
  done < <(
    for mf in "$PLUGINS"/*/manifest.json; do
      [[ -f $mf ]] || continue
      if grep -Eq '"clonedFrom"[[:space:]]*:[[:space:]]*"omarchy\.menu"' "$mf" 2>/dev/null; then
        basename "$(dirname "$mf")"
      fi
    done
  )
  if (( removed_any )); then
    echo "  ✓ Menu plugin clones removed."
  else
    echo "  • No menu plugin clone found — nothing to remove."
  fi

  if omarchy plugin enable omarchy.menu >/dev/null 2>&1; then
    echo "  ✓ Stock omarchy.menu enabled."
  else
    echo "  ! Could not enable omarchy.menu via plugin command." >&2
  fi

  if [[ -f $SHELL_JSON && ${#clone_ids[@]} -gt 0 ]]; then
    changed=false
    for pattern in "${clone_ids[@]}"; do
      if grep -qF "\"$pattern\"" "$SHELL_JSON" 2>/dev/null; then
        changed=true
        break
      fi
    done
    if [[ $changed == true ]]; then
      cp "$SHELL_JSON" "$SHELL_JSON.bak.fix-menu-$(date +%s)"
      python3 - "$SHELL_JSON" "${clone_ids[@]}" <<'PY'
import json, os, sys
path, ids = sys.argv[1], sys.argv[2:]
with open(path, encoding="utf-8") as f:
    text = f.read()
updated = text
for cid in ids:
    updated = updated.replace(json.dumps(cid), json.dumps("omarchy.menu")).replace('"' + cid + '"', '"omarchy.menu"')
if updated != text:
    tmp = path + ".fix-menu.tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(updated)
    os.chmod(tmp, os.stat(path).st_mode & 0o7777)
    os.replace(tmp, path)
PY
      echo "  ✓ Bar reference repainted to omarchy.menu (backup kept)."
    fi
  fi

  if omarchy restart shell >/dev/null 2>&1; then
    echo "  ✓ Omarchy shell restarted."
  else
    echo "  ! omarchy restart shell failed — run it manually." >&2
    exit 1
  fi
else
  echo "  ! omarchy command not found — cannot repair from here." >&2
  exit 1
fi

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
if [[ -f $MENU ]]; then
  menu_ok=1
  python3 - "$MENU" >/dev/null 2>&1 <<'PY' || menu_ok=0
import json, re, sys
t = open(sys.argv[1], encoding="utf-8").read()
t = re.sub(r'^\s*//[^\n]*', '', t, flags=re.M)
t = re.sub(r',(\s*[}\]])', r'\1', t)
json.loads(t)
PY
  has_launcher=1
  grep -qE '"(setup\.mosquito\.manager|install\.mosquitomarchy)"' "$MENU" || has_launcher=0
  if (( !menu_ok || !has_launcher )); then
    newest="$(ls -1t "$MENU".bak* 2>/dev/null | head -1)"
    if (( !menu_ok )) && [[ -n $newest ]]; then
      cp -f "$newest" "$MENU"
      echo "  ✓ omarchy-menu.jsonc restored from $(basename "$newest")"
      grep -qE '"(setup\.mosquito\.manager|install\.mosquitomarchy)"' "$MENU" && has_launcher=1
    fi
    if [[ -f "$REPO/mosquitomarchy-setup.sh" ]] && (( !has_launcher )); then
      ( export GUI_RUN_EXEC=1 MOSQUITOMARCHY_LIB_ONLY=1 MOSQUITOMARCHY_MENU_DIR="$MENU_DIR"
        # shellcheck source=/dev/null
        source "$REPO/mosquitomarchy-setup.sh"; install_menu_entry ) >/dev/null 2>&1 \
        && echo "  ✓ mosquitOmarchy menu entry re-registered" \
        || echo "  ! Could not re-register the mosquitOmarchy menu entry" >&2
    fi
  else
    echo "  • omarchy-menu.jsonc is valid and lists mosquitOmarchy."
  fi
fi

sleep 2
if omarchy-shell shell ping >/dev/null 2>&1 || omarchy shell shell ping >/dev/null 2>&1; then
  echo "  ✓ Shell is healthy again."
else
  echo "  ! Shell not reachable yet — wait a few seconds and re-open the menu." >&2
fi
desktops=$( { find /usr/share/applications "$DATA_HOME/applications" -name '*.desktop' 2>/dev/null || true; } | wc -l )
echo "  • $desktops .desktop entries present (Apps should list them again)."
echo "Fix Omarchy menu done. Open the menu to confirm."

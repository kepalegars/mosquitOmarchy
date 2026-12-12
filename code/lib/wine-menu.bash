#!/usr/bin/env bash

MQ_WM_APPS="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
MQ_WM_DD="${XDG_DATA_HOME:-$HOME/.local/share}/desktop-directories"
MQ_WM_ROOT="$MQ_WM_APPS/wine"
MQ_WM_PROGRAMS="$MQ_WM_ROOT/Programs"

mosquitomarchy_wine_menu_refresh() {
  command -v update-desktop-database >/dev/null 2>&1 \
    && update-desktop-database "$MQ_WM_APPS" >/dev/null 2>&1
  return 0
}

mosquitomarchy_wine_menu_publisher_name() {
  local rel="${1#"$MQ_WM_ROOT"}"
  printf 'wine%s.directory' "${rel//\//-}"
}
mosquitomarchy_wine_menu_publisher_file() {
  local rel="${1#"$MQ_WM_ROOT"/}"
  [[ -n $rel && $rel != "$1" ]] || return 1
  printf '%s/%s' "$MQ_WM_DD" "$(mosquitomarchy_wine_menu_publisher_name "$1")"
}

mosquitomarchy_wine_menu_prune() {
  local d="$1" pub pruned=0
  while [[ -n $d && $d == "$MQ_WM_ROOT"* && $d != "$MQ_WM_ROOT" ]]; do
    [[ -d $d ]] || { d="$(dirname "$d")"; continue; }
    if [[ -n $(find "$d" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null) ]]; then
      break
    fi
    if pub="$(mosquitomarchy_wine_menu_publisher_file "$d")" && [[ -f $pub ]]; then
      rm -f "$pub" && pruned=$((pruned + 1))
    fi
    rmdir "$d" 2>/dev/null || break
    pruned=$((pruned + 1))
    d="$(dirname "$d")"
  done
  printf '%s' "$pruned"
}

mosquitomarchy_wine_menu_is_launcher() {
  local f="$1"
  [[ -f $f ]] || return 1
  grep -qiE '^[[:space:]]*NoDisplay[[:space:]]*=[[:space:]]*true' "$f" && return 1
  return 0
}

mosquitomarchy_wine_menu_remove() {
  (($#)) || return 0
  local f pat removed=0
  [[ -d $MQ_WM_PROGRAMS ]] || return 0
  while IFS= read -r -d '' f; do
    mosquitomarchy_wine_menu_is_launcher "$f" || continue
    for pat in "$@"; do
      if printf '%s' "$f" | grep -qiE "$pat" || grep -qiE "$pat" "$f" 2>/dev/null; then
        rm -f "$f" && { printf 'removed %s\n' "${f#"$MQ_WM_APPS"/}"; removed=1; }
        mosquitomarchy_wine_menu_prune "$(dirname "$f")" >/dev/null
        break
      fi
    done
  done < <(find "$MQ_WM_PROGRAMS" -type f -name '*.desktop' -print0 2>/dev/null)
  ((removed)) && mosquitomarchy_wine_menu_refresh
  return 0
}

mosquitomarchy_wine_menu_remove_for_prefix() {
  (($#)) || return 0
  local f pfx removed=0
  [[ -d $MQ_WM_PROGRAMS ]] || return 0
  while IFS= read -r -d '' f; do
    mosquitomarchy_wine_menu_is_launcher "$f" || continue
    for pfx in "$@"; do
      if grep -qF "WINEPREFIX=$pfx" "$f" 2>/dev/null; then
        rm -f "$f" && { printf 'removed %s\n' "${f#"$MQ_WM_APPS"/}"; removed=1; }
        mosquitomarchy_wine_menu_prune "$(dirname "$f")" >/dev/null
        break
      fi
    done
  done < <(find "$MQ_WM_PROGRAMS" -type f -name '*.desktop' -print0 2>/dev/null)
  ((removed)) && mosquitomarchy_wine_menu_refresh
  return 0
}

mosquitomarchy_wine_menu_prune_orphans() {
  [[ -d $MQ_WM_DD ]] || return 0
  local live="" f d name
  while IFS= read -r -d '' d; do
    [[ -n $(find "$d" -mindepth 1 -print -quit 2>/dev/null) ]] || continue
    live+=" $(mosquitomarchy_wine_menu_publisher_name "$d")"
  done < <(find "$MQ_WM_ROOT" -mindepth 1 -type d -print0 2>/dev/null)
  while IFS= read -r -d '' f; do
    name="$(basename "$f")"
    [[ $live == *" $name "* ]] && continue
    rm -f "$f" && printf 'removed %s\n' "${f#"$HOME/.local/share/"}"
  done < <(find "$MQ_WM_DD" -maxdepth 1 -type f -name 'wine*.directory' -print0 2>/dev/null)
  return 0
}

mosquitomarchy_wine_menu_sweep() {
  local d
  if (($#)); then
    mosquitomarchy_wine_menu_remove_for_prefix "$@"
  fi
  if [[ -d $MQ_WM_ROOT ]]; then
    while IFS= read -r -d '' d; do
      mosquitomarchy_wine_menu_prune "$d" >/dev/null
    done < <(find "$MQ_WM_ROOT" -mindepth 1 -type d -print0 2>/dev/null)
    [[ -n $(find "$MQ_WM_ROOT" -mindepth 1 -print -quit 2>/dev/null) ]] || rmdir "$MQ_WM_ROOT" 2>/dev/null
  fi
  mosquitomarchy_wine_menu_prune_orphans
  mosquitomarchy_wine_menu_refresh
  return 0
}


mosquitomarchy_wine_menu_disable_publishing() {
  local pfx="${1:?prefix required}" wine_bin="${2:-wine}"
  [[ -d $pfx ]] || return 0
  WINEPREFIX="$pfx" "$wine_bin" reg add 'HKCU\Software\Wine\DllOverrides' \
    /v winemenubuilder.exe /t REG_SZ /d '' /f >/dev/null 2>&1
}

mosquitomarchy_wine_menu_report() {
  local f
  [[ -d $MQ_WM_PROGRAMS ]] || return 0
  while IFS= read -r -d '' f; do
    mosquitomarchy_wine_menu_is_launcher "$f" || continue
    printf '%s\n' "${f#"$MQ_WM_APPS"/}"
  done < <(find "$MQ_WM_PROGRAMS" -type f -name '*.desktop' -print0 2>/dev/null)
  return 0
}

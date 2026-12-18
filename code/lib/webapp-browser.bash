#!/usr/bin/env bash

mq_webapp_browser_config(){
  printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/mosquitomarchy/webapp-browser"
}

mq_webapp_is_chromium(){
  case "${1:-}" in
    chromium*|google-chrome*|brave*|microsoft-edge*|opera*|vivaldi*|helium*) return 0 ;;
    *) return 1 ;;
  esac
}

mq_webapp_desktop_exec(){
  local desktop="${1:-}" dir entry line found="" tok="" quote="" ch i len idx n
  local -a toks=()
  MQ_WEBAPP_EXEC=""
  [[ -n $desktop ]] || return 1
  IFS=: read -ra _mq_wb_dirs <<<"${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for dir in "${_mq_wb_dirs[@]}"; do
    entry="$dir/applications/$desktop"
    [[ -f $entry ]] || continue
    while IFS= read -r line || [[ -n $line ]]; do
      line=${line%$'\r'}
      [[ $line == Exec=* ]] || continue
      found=${line#Exec=}
      break
    done <"$entry"
    [[ -n $found ]] && break
  done
  [[ -n $found ]] || return 1

  len=${#found}
  for ((i = 0; i < len; i++)); do
    ch=${found:i:1}
    if [[ -n $quote ]]; then
      if [[ $ch == "$quote" ]]; then
        quote=""
      elif [[ $quote == '"' && $ch == '\\' && $((i + 1)) -lt $len ]]; then
        i=$((i + 1)); tok+=${found:i:1}
      else
        tok+=$ch
      fi
    else
      case $ch in
        ' '|$'\t')
          [[ -n $tok ]] && { toks+=("$tok"); tok=""; } ;;
        '"'|"'") quote=$ch ;;
        '\\')
          if ((i + 1 < len)); then i=$((i + 1)); tok+=${found:i:1}; fi ;;
        *) tok+=$ch ;;
      esac
    fi
  done
  [[ -n $tok ]] && toks+=("$tok")

  n=${#toks[@]}
  idx=0
  if ((n)) && [[ ${toks[0]##*/} == env ]]; then
    idx=1
    while ((idx < n)) && [[ ${toks[idx]} == *=* ]]; do idx=$((idx + 1)); done
  fi
  ((idx < n)) || return 1
  MQ_WEBAPP_EXEC=${toks[idx]}
  [[ -n $MQ_WEBAPP_EXEC ]] && command -v "$MQ_WEBAPP_EXEC" >/dev/null 2>&1
}

mq_webapp_browser_desktop(){
  local d="" conf
  conf="$(mq_webapp_browser_config)"
  [[ -r $conf ]] && d="$(head -n1 "$conf" 2>/dev/null | tr -d '[:space:]')"
  if [[ -n $d ]] && mq_webapp_is_chromium "$d" && mq_webapp_desktop_exec "$d"; then
    printf '%s\n' "$d"
    return 0
  fi
  d=""
  if command -v omarchy-cmd-default-browser >/dev/null 2>&1; then
    d="$(omarchy-cmd-default-browser 2>/dev/null || true)"
  fi
  if [[ -n $d ]] && mq_webapp_is_chromium "$d" && mq_webapp_desktop_exec "$d"; then
    printf '%s\n' "$d"
    return 0
  fi
  d=google-chrome.desktop
  mq_webapp_desktop_exec "$d" || { d=chromium.desktop; mq_webapp_desktop_exec "$d" || d=""; }
  printf '%s\n' "$d"
}

mq_webapp_browser(){
  local d
  d="$(mq_webapp_browser_desktop)"
  [[ -n $d ]] || return 1
  mq_webapp_desktop_exec "$d" || return 1
  command -v "$MQ_WEBAPP_EXEC" 2>/dev/null || return 1
}

mq_webapp_browser_desktops(){
  local dir entry base line name
  local -A seen=()
  IFS=: read -ra _mq_wb_dirs <<<"${XDG_DATA_HOME:-$HOME/.local/share}:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
  for dir in "${_mq_wb_dirs[@]}"; do
    for entry in "$dir/applications"/*.desktop; do
      [[ -f $entry ]] || continue
      base=${entry##*/}
      mq_webapp_is_chromium "$base" || continue
      grep -q '^NoDisplay=true' "$entry" 2>/dev/null && continue
      mq_webapp_desktop_exec "$base" || continue
      [[ -n ${seen[$MQ_WEBAPP_EXEC]:-} ]] && continue
      seen[$MQ_WEBAPP_EXEC]=1
      name=""
      while IFS= read -r line || [[ -n $line ]]; do
        line=${line%$'\r'}
        [[ $line == Name=* ]] && { name=${line#Name=}; break; }
      done <"$entry"
      printf '%s\t%s\n' "$base" "${name:-$base}"
    done
  done
}

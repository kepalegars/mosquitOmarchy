KB_CONF="${KB_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/hypr/bindings.lua}"
KB_DEF_DIR="${KB_DEF_DIR:-/usr/share/omarchy/default/hypr/bindings}"
KB_BEGIN='-- >>> mosquitOmarchy_Keybindings'
KB_END='-- <<< mosquitOmarchy_Keybindings'
KB_CHANGED=0
KB_CONFLICT_WHERE=""
KB_CONFLICT_OVERRIDABLE=0
declare -A KB_OURS=()   # combo -> membership marker (kept for callers)
declare -A KB_LABEL=() KB_CMD=() KB_TYPE=()
KB_OWN_ORDER=()         # combos in insertion order

kb_lua_escape(){
  local s=${1//\\/\\\\}
  printf '%s' "${s//\"/\\\"}"
}

_kb_scan_lua_string(){ # KB_SCAN_IN: characters after the opening quote
  local s="$KB_SCAN_IN" out="" i=0 c n=${#KB_SCAN_IN}
  while ((i < n)); do
    c=${s:i:1}
    if [[ $c == '\' ]] && (( i + 1 < n )); then
      i=$((i + 1)); out+="${s:i:1}"
    elif [[ $c == '"' ]]; then
      KB_SCAN_VALUE="$out"
      KB_SCAN_REST="${s:i+1}"
      return 0
    else
      out+="$c"
    fi
    i=$((i + 1))
  done
  return 1
}

kb_load_ours(){
  KB_OWN_ORDER=()
  KB_OURS=()
  KB_LABEL=()
  KB_CMD=()
  KB_TYPE=()
  KB_CHANGED=0
  [[ -f "$KB_CONF" ]] || return 0
  local block line key label cmd type rest
  block="$(awk -v b="$KB_BEGIN" -v e="$KB_END" '
    index($0,b) { inside=1; next }
    index($0,e) { inside=0; next }
    inside { print }
  ' "$KB_CONF" 2>/dev/null || true)"
  [[ -z "$block" ]] && return 0
  while IFS= read -r line; do
    line=${line#"${line%%[![:space:]]*}"}
    [[ $line == o.bind\(\"* ]] || continue
    KB_SCAN_IN=${line#o.bind(\"}
    _kb_scan_lua_string || continue
    key="$KB_SCAN_VALUE"
    rest=${KB_SCAN_REST#"${KB_SCAN_REST%%[![:space:]]*}"}
    [[ $rest == ,* ]] || continue
    rest=${rest:1}; rest=${rest#"${rest%%[![:space:]]*}"}
    [[ $rest == \"* ]] || continue
    KB_SCAN_IN=${rest:1}
    _kb_scan_lua_string || continue
    label="$KB_SCAN_VALUE"
    rest=${KB_SCAN_REST#"${KB_SCAN_REST%%[![:space:]]*}"}
    [[ $rest == ,* ]] || continue
    rest=${rest:1}; rest=${rest#"${rest%%[![:space:]]*}"}
    if [[ $rest == \"* ]]; then
      KB_SCAN_IN=${rest:1}
      _kb_scan_lua_string || continue
      cmd="$KB_SCAN_VALUE"; type=cmd
    elif [[ $rest == \{* ]]; then
      local after=${rest#*launch}
      [[ $after != "$rest" ]] || continue
      after=${after#*=}; after=${after#"${after%%[![:space:]]*}"}
      [[ $after == \"* ]] || continue
      KB_SCAN_IN=${after:1}
      _kb_scan_lua_string || continue
      cmd="$KB_SCAN_VALUE"; type=launch
    else
      continue
    fi
    [[ -n "$key" ]] || continue
    KB_OURS["$key"]=1
    KB_LABEL["$key"]="$label"
    KB_CMD["$key"]="$cmd"
    KB_TYPE["$key"]="$type"
    KB_OWN_ORDER+=("$key")
  done <<< "$block"
  return 0
}

kb_friendly_default(){ # combo → the Omarchy default label it would replace, if any
  rg -N -i -F "o.bind(\"$1\"" "$KB_DEF_DIR"/*.lua 2>/dev/null \
    | sed -n 's/.*o\.bind("[^"]*", *"\([^"]*\)".*/\1/p' | head -1 || true
  return 0
}

kb_bound_elsewhere(){ # <combo> — sets KB_CONFLICT_WHERE / KB_CONFLICT_OVERRIDABLE
  local combo="$1" file line label
  KB_CONFLICT_WHERE=""
  KB_CONFLICT_OVERRIDABLE=0
  for file in "$(dirname "$KB_CONF")"/*.lua; do
    [[ -f "$file" ]] || continue
    if [[ "$file" == "$KB_CONF" ]]; then
      line="$(sed -e "/$KB_BEGIN/,/$KB_END/d" \
        -e '/^[[:space:]]*--/d' "$file" 2>/dev/null \
        | rg -N -i -F "o.bind(\"$combo\"" 2>/dev/null | head -1 || true)"
    else
      line="$(sed -e '/^[[:space:]]*--/d' "$file" 2>/dev/null \
        | rg -N -i -F "o.bind(\"$combo\"" 2>/dev/null | head -1 || true)"
    fi
    if [[ -n "$line" ]]; then
      if [[ "$file" == "$KB_CONF" ]]; then
        local bind_ln begin_ln
        bind_ln="$(grep -n -F "$line" "$file" 2>/dev/null | head -1 | cut -d: -f1 || true)"
        begin_ln="$(grep -n -F -- "$KB_BEGIN" "$file" 2>/dev/null | head -1 | cut -d: -f1 || true)"
        if [[ -n "$bind_ln" && -n "$begin_ln" ]] && ((bind_ln < begin_ln)); then
          KB_CONFLICT_OVERRIDABLE=1
        fi
      fi
      label="$(printf '%s' "$line" | sed -n 's/.*o\.bind("[^"]*", *"\([^"]*\)".*/\1/p')"
      [[ -n "$label" ]] || label="$(printf '%s' "$line" | sed -n 's/.*o\.bind("[^"]*", *\([^,]*\),.*/\1/p' | tr -d ' ')"
      [[ "$label" == nil ]] && label=""
      KB_CONFLICT_WHERE="$(printf '%s (%s)' "${file##*/}" "${label:-$combo}")"
      return 0
    fi
  done
  kb_load_ours
  local k
  for k in "${!KB_OURS[@]}"; do
    if [[ "${k^^}" == "$combo" ]]; then
      label="${KB_LABEL[$k]:-}"
      KB_CONFLICT_OVERRIDABLE=1  # kb_ensure replaces our own binding
      KB_CONFLICT_WHERE="$(printf 'managed by mosquitOmarchy (currently: %s)' "${label:-$k}")"
      return 0
    fi
  done
  line="$(rg -N -i -F "o.bind(\"$combo\"" "$KB_DEF_DIR"/*.lua 2>/dev/null | head -1 || true)"
  if [[ -n "$line" ]]; then
    label="$(printf '%s' "$line" | sed -n 's/.*o\.bind("[^"]*", *"\([^"]*\)".*/\1/p')"
    KB_CONFLICT_OVERRIDABLE=1  # defaults load before our block
    KB_CONFLICT_WHERE="$(printf 'Omarchy default (%s)' "${label:-$combo}")"
  fi
  return 0
}

kb_render_ours(){
  local k label cmd type def ek el ec
  for k in "${KB_OWN_ORDER[@]}"; do
    label="${KB_LABEL[$k]:-}"
    cmd="${KB_CMD[$k]:-}"
    type="${KB_TYPE[$k]:-cmd}"
    def="$(kb_friendly_default "$k")"
    if [[ -n "$def" ]]; then
      printf -- '-- %s  (replaces the Omarchy default "%s")\n' "$label" "$def"
    else
      printf -- '-- %s\n' "$label"
    fi
    ek="$(kb_lua_escape "$k")"
    el="$(kb_lua_escape "$label")"
    ec="$(kb_lua_escape "$cmd")"
    printf 'hl.unbind("%s")\n' "$ek"
    if [[ "$type" == launch ]]; then
      printf 'o.bind("%s", "%s", { launch = "%s" })\n' "$ek" "$el" "$ec"
    else
      printf 'o.bind("%s", "%s", "%s", { locked = true, repeating = true })\n' "$ek" "$el" "$ec"
    fi
  done
  return 0
}

kb_write_block(){
  local body dir tmp bl el
  body="$(kb_render_ours)"
  dir="$(dirname "$KB_CONF")"
  [[ -d "$dir" ]] || mkdir -p "$dir" || return 1
  if [[ ! -f "$KB_CONF" ]]; then
    cat > "$KB_CONF" <<'INIT' || return 1
-- Keep only your personal keybinding overrides here. Add new bindings or
-- unbind defaults before replacing them.
--   omarchy menu keybindings --print
INIT
  fi
  if grep -qF -- "$KB_BEGIN" "$KB_CONF"; then
    bl="$(grep -n -F -- "$KB_BEGIN" "$KB_CONF" 2>/dev/null | head -1 | cut -d: -f1 || true)"
    el="$(grep -n -F -- "$KB_END" "$KB_CONF" 2>/dev/null | head -1 | cut -d: -f1 || true)"
    if [[ -z $bl || -z $el ]] || ((bl >= el)); then
      printf 'keybindings: %s has an incomplete managed block — left untouched\n' "$KB_CONF" >&2
      return 1
    fi
  fi
  tmp="$(mktemp "${KB_CONF}.XXXXXX")" || return 1
  chmod --reference="$KB_CONF" "$tmp" 2>/dev/null || true
  if grep -qF -- "$KB_BEGIN" "$KB_CONF"; then
    if ! KB_BODY="$body" awk -v b="$KB_BEGIN" -v e="$KB_END" '
      !done && index($0,b) { print b; print ENVIRON["KB_BODY"]; inside=1; next }
      inside && index($0,e) { inside=0; done=1; print e; next }
      inside { next }
      { print }
    ' "$KB_CONF" > "$tmp"; then
      rm -f "$tmp"; return 1
    fi
  else
    if ! { cat "$KB_CONF"; printf '\n%s\n%s\n%s\n' "$KB_BEGIN" "$body" "$KB_END"; } > "$tmp"; then
      rm -f "$tmp"; return 1
    fi
  fi
  mv -f "$tmp" "$KB_CONF" || { rm -f "$tmp"; return 1; }
}

kb_ensure(){ # <combo> <label> <cmd> <type> — idempotent; replaces on label/cmd change
  local key="$1" label="$2" cmd="$3" type="$4" found=0 k
  kb_load_ours
  if [[ -n "${KB_OURS[$key]+x}" ]] \
     && [[ "${KB_LABEL[$key]:-}" == "$label" && "${KB_CMD[$key]:-}" == "$cmd" && "${KB_TYPE[$key]:-}" == "$type" ]]; then
    return 0   # exact match: nothing to do
  fi
  KB_OURS["$key"]=1
  KB_LABEL["$key"]="$label"
  KB_CMD["$key"]="$cmd"
  KB_TYPE["$key"]="$type"
  for k in "${KB_OWN_ORDER[@]}"; do
    if [[ "$k" == "$key" ]]; then found=1; fi
  done
  if ((found == 0)); then KB_OWN_ORDER+=("$key"); fi
  kb_write_block || return 1
  KB_CHANGED=1
}

kb_remove(){ # combo…
  local want=("$@")
  ((${#want[@]})) || return 0
  kb_load_ours
  local k w drop removed=0
  local -a keep=()
  for k in "${KB_OWN_ORDER[@]}"; do
    drop=0
    for w in "${want[@]}"; do
      if [[ "$k" == "$w" ]]; then drop=1; fi
    done
    if ((drop)); then
      unset 'KB_OURS[$k]' 'KB_LABEL[$k]' 'KB_CMD[$k]' 'KB_TYPE[$k]'
      removed=$((removed + 1))
    else
      keep+=("$k")
    fi
  done
  if ((removed == 0)); then
    warn "None of the given combos are managed — nothing to remove."
    return 0
  fi
  if (( ${#keep[@]} == 0 )); then
    kb_reset || return 1
  else
    KB_OWN_ORDER=("${keep[@]}")
    kb_write_block || return 1
  fi
  KB_CHANGED=1
}

kb_reset(){
  [[ -f "$KB_CONF" ]] || return 0
  grep -qF -- "$KB_BEGIN" "$KB_CONF" 2>/dev/null || return 0
  if ! grep -qF -- "$KB_END" "$KB_CONF" 2>/dev/null; then
    printf 'keybindings: %s has an incomplete managed block — left untouched\n' "$KB_CONF" >&2
    return 1
  fi
  local tmp
  tmp="$(mktemp "${KB_CONF}.XXXXXX")" || return 1
  chmod --reference="$KB_CONF" "$tmp" 2>/dev/null || true
  if awk -v b="$KB_BEGIN" -v e="$KB_END" '
    !done && index($0,b) { inside=1; next }
    inside && index($0,e) { inside=0; done=1; next }
    inside { next }
    { print }
  ' "$KB_CONF" > "$tmp"; then
    mv -f "$tmp" "$KB_CONF" || { rm -f "$tmp"; return 1; }
  else
    rm -f "$tmp"; return 1
  fi
  KB_CHANGED=1
}

kb_reload(){
  hyprctl reload >/dev/null 2>&1 || true
  local errs
  errs="$(hyprctl configerrors 2>/dev/null | tr -d '[:space:]')"
  if [[ -n "${errs:-}" ]]; then
    err "hyprctl configerrors: ${errs}"
    return 1
  fi
  ok "Hyprland reloaded without configuration errors."
}

kb_free_keys(){
  local taken
  taken="$( {
    local file
    for file in "$(dirname "$KB_CONF")"/*.lua; do
      [[ -f "$file" ]] || continue
      sed -e '/^[[:space:]]*--/d' -e "/$KB_BEGIN/,/$KB_END/d" "$file" 2>/dev/null || true
    done
    cat "$KB_DEF_DIR"/*.lua 2>/dev/null || true
    printf '%s\n' "${KB_OWN_ORDER[@]}"
  } | rg -o 'o\.bind\("[^"]+"' -N --no-filename 2>/dev/null \
    | sed 's/o\.bind("//; s/"$//' | sort -u || true)"
  local c cand
  for c in {A..Z} {0..9} F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12; do
    cand="SUPER + $c"
    grep -qix -F "$cand" <<<"$taken" 2>/dev/null || printf '%s\n' "$cand"
  done
  return 0
}

kb_count(){
  kb_load_ours
  echo "${#KB_OWN_ORDER[@]}"
}

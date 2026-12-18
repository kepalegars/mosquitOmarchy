#!/usr/bin/env bash
# Sourced by lib-audio-plugin-manager-core.sh — state log, locking and prefix discovery.

state_compatible() {
  [[ -f $STATE_FILE ]] || return 1
  _state_machine_id="${_state_machine_id:-$(jq -r .machine "$STATE_FILE" 2>/dev/null)}"
  [[ $_state_machine_id == "$MACHINE_ID" ]]
}

_state_lock_fd=""
_state_lock_depth=0
state_lock() {
  if ((_state_lock_depth > 0)); then
    _state_lock_depth=$((_state_lock_depth + 1))
    return 0
  fi
  mkdir -p "$STATE_DIR" 2>/dev/null || return 0
  if ! exec {_state_lock_fd}>>"$STATE_DIR/.state.lock"; then
    _state_lock_fd=""
    return 0
  fi
  if command -v flock >/dev/null 2>&1; then
    flock "$_state_lock_fd" 2>/dev/null || true
  fi
  _state_lock_depth=1
  return 0
}
state_unlock() {
  ((_state_lock_depth > 0)) || return 0
  _state_lock_depth=$((_state_lock_depth - 1))
  ((_state_lock_depth == 0)) || return 0
  if [[ -n ${_state_lock_fd:-} ]]; then
    if command -v flock >/dev/null 2>&1; then
      flock -u "$_state_lock_fd" 2>/dev/null || true
    fi
    exec {_state_lock_fd}>&-
    _state_lock_fd=""
  fi
  return 0
}

declare -gA _state_keys_all=()
declare -gA _state_files_all=()
_state_bulk_loaded=

state_bulk_load() {
  [[ -n $_state_bulk_loaded ]] && return 0
  _state_bulk_loaded=1
  state_compatible || return 0
  local k f
  while IFS=$'\t' read -r k f; do
    [[ -n $k ]] || continue
    _state_keys_all["$k"]=1
    _state_files_all["$k"]+="${f}"$'\n'
  done < <(jq -r '.plugins | to_entries[] | .key as $k | .value.files[]? | [$k, .] | @tsv' \
             "$STATE_FILE" 2>/dev/null)

  local _rk
  state_lock
  while IFS= read -r _rk; do
    [[ -n $_rk ]] || continue
    local _rf
    _rf="$(plugin_path_for_key "$_rk" 2>/dev/null || true)"
    [[ -n $_rf ]] || continue
    jq -S --arg k "$_rk" --arg f "$_rf" '.plugins[$k].files = [$f]' "$STATE_FILE" > "$STATE_FILE.tmp.$$" \
      && mv "$STATE_FILE.tmp.$$" "$STATE_FILE"
    _state_keys_all["$_rk"]=1
    _state_files_all["$_rk"]+="${_rf}"$'\n'
  done < <(jq -r '.plugins | to_entries[] | select((.value.files // []) | length == 0) | .key' \
             "$STATE_FILE" 2>/dev/null)
  state_unlock
  return 0
}

plugin_path_for_key(){
  local want="$1" f
  while IFS=$'\t' read -r f _t; do
    [[ -n $f ]] || continue
    [[ "$(plugin_key "$f")" == "$want" ]] || continue
    [[ -e $f ]] || continue
    printf '%s\n' "$f"
    return 0
  done < <(scan_plugins)
  local e
  while IFS=$'\t' read -r e _fmt _loc _en; do
    [[ -n $e ]] || continue
    if [[ "$want" == "native/$(native_plugin_label "$e")" ]]; then
      printf 'native:%s\n' "$e"
      return 0
    fi
  done < <(scan_native_plugins)
  return 1
}

state_bulk_has() { state_bulk_load; [[ -n ${_state_keys_all["$1"]:-} ]]; }

state_init() {
  state_lock
  if ! state_compatible; then
    if [[ -f $STATE_FILE ]]; then
      warn "state log belongs to another machine — starting fresh ($STATE_FILE)"
    fi
    local tmp
    tmp="$(mktemp)"
    printf '{"machine":%s,"plugins":{},"history":[]}\n' \
      "$(jq -cn --arg m "$MACHINE_ID" '$m')" > "$tmp" \
      && chmod 600 "$tmp" 2>/dev/null \
      && mv -f "$tmp" "$STATE_FILE" || rm -f "$tmp"
  fi
  state_unlock
  return 0
}

state_plugin_prefix() {
  local key="$1"
  state_compatible || return 0
  jq -r --arg k "$key" '.plugins[$k].prefix // empty' "$STATE_FILE" 2>/dev/null
}

state_plugin_files() {
  local key="$1"
  state_compatible || return 0
  jq -r --arg k "$key" '.plugins[$k].files[]?' "$STATE_FILE" 2>/dev/null
}

state_plugin_standalones() {
  local key="$1"
  state_compatible || return 0
  jq -r --arg k "$key" '.plugins[$k].standalones[]?' "$STATE_FILE" 2>/dev/null
}

state_list_keys() {
  state_compatible || return 0
  jq -r '.plugins | keys[]' "$STATE_FILE" 2>/dev/null
}

state_list_standalones() {
  state_compatible || return 0
  jq -r '.plugins[].standalones[]?' "$STATE_FILE" 2>/dev/null
}

state_has() {
  local key="$1"
  state_compatible || return 1
  jq -e --arg k "$key" '.plugins | has($k)' "$STATE_FILE" >/dev/null 2>&1
}

state_set_prefix() {
  local key="$1" prefix="$2" tmp
  state_lock
  state_compatible || state_init
  tmp=$(mktemp)
  jq --arg k "$key" --arg p "$prefix" \
    '.plugins[$k].prefix = $p' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
  state_unlock
}

state_add_history() {
  local key="$1" from="$2" to="$3" tmp
  state_lock
  state_compatible || state_init
  tmp=$(mktemp)
  jq --arg k "$key" --arg f "$from" --arg t "$to" --arg at "$(date '+%Y-%m-%d %H:%M')" \
    '.history += [{"plugin":$k,"from":$f,"to":$t,"at":$at}]' "$STATE_FILE" > "$tmp" \
    && mv "$tmp" "$STATE_FILE"
  state_unlock
}

state_history_text() {

  state_compatible || return 0
  jq -r '.history[] | "\(.plugin)  :  \(.from) → \(.to)"' "$STATE_FILE" 2>/dev/null
}

state_register_install() {
  local key="$1" prefix="$2" tmp
  local -a files=() all=()
  local item f seen=""
  shift 2
  for item in "$@"; do files+=("${item%%$'\t'*}"); done
  state_lock
  state_compatible || state_init
  if state_compatible; then
    while IFS= read -r f; do [[ -n $f ]] && all+=("$f"); done <<< "$(state_plugin_files "$key")"
  fi
  all+=("${files[@]}")
  tmp=$(mktemp)
  jq -S --arg k "$key" --arg p "$prefix" \
    --argjson files "$(printf '%s\n' "${all[@]}" | grep -v '^$' | jq -R . | jq -s 'unique')" \
    '.plugins[$k] = {prefix:$p, files:$files}' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
  state_unlock
}

state_register_batch(){
  (($#)) || return 0
  local tmp payload
  state_lock
  state_compatible || state_init
  payload="$(printf '%s\n' "$@" \
    | jq -R 'split("\t") | {key:.[0], prefix:.[1], file:.[2]}' \
    | jq -sc .)" || { state_unlock; return 1; }
  tmp="$(mktemp)"
  if ! jq -S --argjson entries "$payload" '
    reduce $entries[] as $e (.;
      .plugins[$e.key] = {
        prefix: $e.prefix,
        files: (((.plugins[$e.key].files // []) + [$e.file]) | unique)
      })' "$STATE_FILE" > "$tmp"; then
    rm -f "$tmp"
    state_unlock
    return 1
  fi
  mv "$tmp" "$STATE_FILE"
  state_unlock
}

state_register_standalone() {
  local key="$1" exe="$2" tmp
  local -a cur=() all=()
  local f seen=""
  state_lock
  state_compatible || state_init
  if state_compatible; then
    while IFS= read -r f; do [[ -n $f ]] && all+=("$f"); done <<< "$(state_plugin_standalones "$key")"
  fi
  all+=("$exe")
  tmp=$(mktemp)
  jq -S --arg k "$key" \
    --argjson list "$(printf '%s\n' "${all[@]}" | grep -v '^$' | jq -R . | jq -s 'unique')" \
    '.plugins[$k].standalones = $list' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
  state_unlock
}

state_forget_standalone(){
  local base="${1##*/}" stem="${1##*/}" tmp
  stem="${stem%.exe}"
  state_lock
  state_init
  if [[ ! -f $STATE_FILE ]]; then state_unlock; return 0; fi
  tmp=$(mktemp)
  jq -S --arg k "$stem" 'if .plugins[$k] then (.plugins[$k].standalones // []) as $all
      | (.plugins[$k].standalones) = [$all[] | select((split("/") | last | sub("\\.exe$"; "")) != $k)]
      | (if ((.plugins[$k].standalones // []) | length) == 0 then .plugins[$k] |= del(.standalones) else . end)
    else . end' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
  state_unlock
}

state_remove() {
  local key="$1" tmp
  state_lock
  if ! state_compatible; then state_unlock; return 0; fi
  tmp=$(mktemp)
  jq --arg k "$key" 'del(.plugins[$k])' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
  state_unlock
}

state_clear_files() {
  local key="$1" tmp
  state_lock
  state_compatible || state_init
  tmp=$(mktemp)
  jq --arg k "$key" '.plugins[$k].files = []' "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
  state_unlock
}

purge_missing_keys() {
  local k base f slug
  for k in "$@"; do
    while IFS=$'\t' read -r base f; do
      [[ -n $f ]] || continue
      slug="$APPS_DIR/$DESKTOP_SLUG-$(basename "${base%.exe}" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      rm -f "$slug"
    done <<< "$(state_plugin_standalones "$k" 2>/dev/null)"
    state_remove "$k" >/dev/null 2>&1 || true
  done
}

keep_missing_keys() {
  local k
  for k in "$@"; do
    state_clear_files "$k"
  done
}

scan_prefixes() {
  local p
  for p in "$HOME"/.wine*; do
    [[ -d "$p/drive_c" ]] && printf '%s\n' "$p"
  done
  for p in "$HOME"/.local/share/mosquitomarchy/runtime/wires/root/Works/*/environment; do
    [[ -d "$p/drive_c" ]] && printf '%s\n' "$p"
  done
}

WINE_PREFIXES=()
while IFS= read -r p; do
  [[ -n $p ]] && WINE_PREFIXES+=("$p")
done < <(scan_prefixes | sort -u)

# Prefixes APM actually tracks: those named in the state log (the "current log"
# the menu talks about). Falls back to the default prefix when nothing is
# tracked yet, so a fresh install still has somewhere to go. Prefixes found on
# disk that no plugin references (e.g. a ~/.wine-foo for an unrelated app or a
# wires environment) are deliberately left out of the wine menu.
apm_state_prefixes() {
  local k p
  local -A seen=()
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    p="$(state_plugin_prefix "$k")"
    p="${p%/}"
    [[ -n $p && -d $p/drive_c && -z ${seen[$p]:-} ]] || continue
    seen[$p]=1
    printf '%s\n' "$p"
  done <<< "$(state_list_keys)"
  if ((${#seen[@]} == 0)); then
    p="$(default_prefix)"
    p="${p%/}"
    [[ -n $p && -d $p/drive_c ]] && printf '%s\n' "$p"
  fi
}

default_prefix() {
  if [[ -n ${DEFAULT_PREFIX:-} && -d ${DEFAULT_PREFIX:-} ]]; then
    printf '%s\n' "$DEFAULT_PREFIX"; return 0
  fi
  local k p
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    p="$(state_plugin_prefix "$k")"
    if [[ -n $p ]]; then printf '%s\n' "$p"; return 0; fi
  done <<< "$(state_list_keys)"
  printf '%s\n' "$HOME/.wine-vst"
}


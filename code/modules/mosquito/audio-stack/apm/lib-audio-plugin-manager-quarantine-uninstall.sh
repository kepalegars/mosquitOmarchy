#!/usr/bin/env bash
# Sourced by lib-audio-plugin-manager-core.sh — install, uninstall and quarantine flows.

is_manager_installer() {
  local f="${1,,}"
  case "$f" in
    *kilohearts*|*kilo*hearts*|*collectivemusic*)
      return 0 ;;
  esac
  return 1
}

state_mark_manager(){
  local stem="$1" tmp
  state_lock
  state_init
  tmp=$(mktemp)
  jq -S --arg s "$stem" '.managers = ((.managers // {}) | .[$s] = true)' "$STATE_FILE" > "$tmp" \
    && mv "$tmp" "$STATE_FILE"
  state_unlock
}

is_manager_exe(){
  local f="${1:-}" base stem
  [[ -n $f ]] || return 1
  state_compatible || return 1
  base="${f##*/}"; stem="${base%.*}"
  jq -e --arg s "$stem" '.managers[$s] // empty' "$STATE_FILE" >/dev/null 2>&1
}

is_plugin_manager_exe(){
  is_manager_exe "${1:-}" && return 0
  local low="${1##*/}"; low="${low,,}"
  case "$low" in
    *mercurial*|*software*center*|*kilohearts*|*collectivemusic*) return 0 ;;
  esac
  return 1
}

apm_ensure_webview2(){
  local prefix="$1" exe="${2:-}" low src pfx ver dst win
  low="${exe,,}"
  case "$low" in
    *mercurial*|*software*center*) ;;
    *) return 0 ;;
  esac
  local -a candidates=(
    "$prefix/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application/"*
    "$prefix/drive_c/Program Files/Microsoft/EdgeWebView/Application/"*
  )
  for pfx in "$HOME"/.wine*/drive_c; do
    candidates+=("$pfx/Program Files (x86)/Microsoft/EdgeWebView/Application/"* \
                 "$pfx/Program Files/Microsoft/EdgeWebView/Application/"*)
  done
  for src in "${candidates[@]}"; do
    [[ -f $src/msedgewebview2.exe ]] || continue
    if [[ $src != "$prefix/drive_c/"* ]]; then
      ver="${src##*/}"
      dst="$prefix/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application/$ver"
      mkdir -p "$(dirname "$dst")"
      [[ -e $dst || -L $dst ]] || ln -s "$src" "$dst" || true
      src="$dst"
    fi
    win="C:\\${src#"$prefix/drive_c/"}"
    export WEBVIEW2_BROWSER_EXECUTABLE_FOLDER="${win//\//\\}"
    msg "WebView2 runtime ready for $(basename "$exe") in $(basename "$prefix")"
    return 0
  done
  warn "no WebView2 runtime in any wine prefix — $(basename "$exe") will report it missing"
}

is_sonible_installer() {
  local f="$1" low
  low="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
  case "$low" in
    *sonible*|*smartchain*|*smart\ chain*|*smarteq*|*smart:eq*|*smart_eq*) return 0 ;;
  esac
  return 1
}

installer_uses_isskin() {
  local f="$1"
  [[ -f $f ]] || return 1
  grep -a -i -q -m1 'isskin' -- "$f" 2>/dev/null
}

needs_isskin_runtime() {
  is_sonible_installer "$1" && return 0
  installer_uses_isskin "$1"
}

ensure_mfc42() {
  local prefix="$1"
  if ls "$prefix"/drive_c/windows/syswow64/mfc42u.dll \
        "$prefix"/drive_c/windows/system32/mfc42u.dll >/dev/null 2>&1; then
    ok "MFC42u already present in $prefix"
    return 0
  fi
  command -v winetricks >/dev/null 2>&1 || {
    warn "winetricks is not installed — cannot add the ISSKIN runtime (MFC42). Install it (pacman -S winetricks) and retry."
    return 1
  }
  msg "Pre-installation patch: installing the ISSKIN runtime (winetricks mfc42) into $prefix"
  if WINEPREFIX="$prefix" winetricks -q mfc42 >/dev/null 2>&1 \
     || WINEPREFIX="$prefix" winetricks mfc42; then
    ok "ISSKIN runtime applied (MFC42/MFC42u present in $prefix)"
  else
    warn "winetricks mfc42 failed — the installer may still hit the ISSKINU.DLL error."
  fi
}

match_installed_plugin() {
  local installer="$1" dir base tok
  base="$(basename -- "$installer")"; base="${base%.*}"
  dir="$(basename -- "$(dirname -- "$installer")")"
  local -a toks=()
  _mt_add_tokens() {
    local raw="$1" t
    raw="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | tr -c '[:alnum:]' ' ')"
    for t in $raw; do
      case "$t" in
        install|installer|setup|win|windows|win64|win32|x64|x86|amd64|no|password|exe|v|version|r2r|rls|mac|linux|dmg|zip|audio|plugins?|vst|vst3|vst2|clap) continue ;;
      esac
      [[ "$t" =~ ^[0-9]+([.][0-9]+)*$ ]] && continue
      (( ${#t} >= 4 )) && toks+=("$t")
    done
  }
  _mt_add_tokens "$base"
  _mt_add_tokens "$dir"
  ((${#toks[@]})) || return 0
  local -a sorted
  mapfile -t sorted < <(printf '%s\n' "${toks[@]}" | awk '{print length, $0}' | sort -rn | cut -d' ' -f2- | awk '!seen[$0]++')
  local f low best=0
  local -a hits=()
  while IFS= read -r f; do
    low="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
    for tok in "${sorted[@]}"; do
      (( ${#tok} > best )) || continue
      if [[ $low == *"$tok"* ]]; then
        hits+=("$f")
        [[ ${#tok} -gt best ]] && best=${#tok}
        break
      fi
    done
  done < <(list_shared_plugin_files)
  for f in "${hits[@]:-}"; do
    [[ -n $f ]] || continue
    low="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
    for tok in "${sorted[@]}"; do
      [[ ${#tok} == "$best" ]] || continue
      [[ $low == *"$tok"* ]] && { printf '%s\n' "$f"; break; }
    done
  done | sort -u
}

fix_sonible_runtime_deps() {
  local prefix="$1" src p dir other
  [[ -d $prefix/drive_c ]] || return 0
  local -a runtimes=()
  while IFS= read -r src; do
    [[ -n $src ]] && runtimes+=("$src")
  done < <(find "$prefix/drive_c/windows/system32" "$prefix/drive_c/windows/syswow64" \
             -maxdepth 1 -iname 'sonible_*.dll' -printf '%p\n' 2>/dev/null | sort -u)
  ((${#runtimes[@]})) || return 0
  local -a targets=()
  while IFS= read -r p; do
    [[ -n $p ]] && targets+=("$p")
  done < <(list_shared_plugin_files | grep -i sonible | sort -u)
  for p in "${targets[@]:-}"; do
    [[ -n $p ]] || continue
    dir="$(dirname "$p")"
    [[ -d $dir ]] || continue
    for src in "${runtimes[@]}"; do
      if [[ ! -e "$dir/$(basename "$src")" ]]; then
        cp -f -- "$src" "$dir/" && ok "sonible runtime → $dir/$(basename "$src")"
      fi
    done
  done
  while IFS= read -r other; do
    [[ -n $other && -d $other/drive_c/windows/system32 ]] || continue
    for src in "${runtimes[@]}"; do
      [[ -e "$other/drive_c/windows/system32/$(basename "$src")" ]] && continue
      cp -f -- "$src" "$other/drive_c/windows/system32/" && \
        ok "sonible runtime → $other/drive_c/windows/system32/"
    done
  done < <(
    {
      printf '%s\n' "$HOME/.wine" "$HOME/.wine-ableton"
      for p in "${WINE_PREFIXES[@]:-}"; do printf '%s\n' "$p"; done
      default_prefix 2>/dev/null || true
    } | grep -vxF -- "$prefix" | sort -u
  )
}

apm_wine_runtime_file() { printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/wine-runtime"; }

apm_wine_runtime() {
  local v
  v="$(cat "$(apm_wine_runtime_file)" 2>/dev/null || true)"
  case "$v" in system|ableton) printf '%s\n' "$v" ;; *) printf 'ableton\n' ;; esac
}

apm_set_wine_runtime() {
  local v="${1:-ableton}"
  case "$v" in system|ableton) ;; *) return 1 ;; esac
  mkdir -p "$(dirname "$(apm_wine_runtime_file)")"
  printf '%s\n' "$v" > "$(apm_wine_runtime_file)"
  ok "Wine runtime for wine plugins: $v"
}

apm_nspa_wine() {
  local p
  for p in "$HOME"/.local/opt/wine-d2d1-nspa-*/bin/wine; do
    [[ -x $p ]] && printf '%s\n' "$p"
  done | sort -V | tail -1
}

apm_wine() {
  local rt bin prefix="${1:-}"
  rt="$(apm_wine_runtime)"
  [[ $rt == system && $prefix == "$HOME/.wine-vst" ]] && rt=ableton
  if [[ $rt == ableton ]]; then
    bin="$(apm_nspa_wine)"
    [[ -n $bin ]] && { printf '%s\n' "$bin"; return 0; }
  fi
  printf '%s\n' "wine"
}

declare -gA _apm_seen_installers=() _apm_installer_sizes=()
apm_seed_manager_installers(){
  local dir="${XDG_DOWNLOAD_DIR:-$HOME/Downloads}" f
  _apm_seen_installers=(); _apm_installer_sizes=()
  [[ -d $dir ]] || return 0
  while IFS= read -r f; do
    [[ -n $f ]] && _apm_seen_installers["$f"]=2
  done < <(find "$dir" -maxdepth 4 -type f \( -iname '*.exe' -o -iname '*.msi' \) -print 2>/dev/null)
}
apm_intercept_new_installer(){
  local prefix="$1" dir="${XDG_DOWNLOAD_DIR:-$HOME/Downloads}" f base size stage
  local staging="${XDG_CACHE_HOME:-$HOME/.cache}/audio-plugin-manager/manager-installers"
  local -a ready=()
  [[ -d $dir ]] || return 0
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    local state="${_apm_seen_installers["$f"]:-}"
    [[ $state == 2 ]] && continue
    size="$(stat -c %s "$f" 2>/dev/null || echo 0)"
    if [[ -z $state ]]; then
      _apm_seen_installers["$f"]=1
      _apm_installer_sizes["$f"]="$size"
      continue
    fi
    [[ ${_apm_installer_sizes["$f"]:-} == "$size" ]] || { _apm_installer_sizes["$f"]="$size"; continue; }
    ready+=("$f")
  done < <(find "$dir" -maxdepth 4 -type f \( -iname '*.exe' -o -iname '*.msi' \) -print 2>/dev/null)
  for f in "${ready[@]}"; do
    base="$(basename "$f")"
    mkdir -p "$staging"
    stage="$staging/$base"
    [[ -e $stage ]] && stage="$staging/$$-$base"
    mv "$f" "$stage" || continue
    msg "intercepted installer: $base — installing it through the manager"
    install_plugin "$stage" "$prefix" || warn "installer failed: $base"
    rm -f "$stage"
  done
}

watch_for_plugins(){
  local exe="$1" prefix="$2" _p_secs=2 pid before after shortcuts_before shortcuts_after
  apm_ensure_webview2 "$prefix" "$exe"
  before="$(plugin_group_rows 2>/dev/null | cut -f9 | sort -u)"
  shortcuts_before="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"
  apm_seed_manager_installers
  msg "Open it, install what you want, then close it. Nothing is touched before you close it."
  WINEPREFIX="$prefix" "$(apm_wine "$prefix")" "$exe" &
  pid=$!
  local -a _tree=("$pid")
  local _t
  for _t in "${_tree[@]}"; do
    local _kids
    _kids="$(pgrep -P "$_t" 2>/dev/null || true)"
    [[ -n $_kids ]] && _tree+=($_kids)
  done
  local _w alive
  if kill -0 "${_tree[0]}" 2>/dev/null; then
    msg "manager still running (pid ${_tree[0]}) — watching its downloads and plugin folder"
  fi
  while :; do
    alive=0
    for _w in "${_tree[@]}"; do
      if kill -0 "$_w" 2>/dev/null; then alive=1; break; fi
    done
    ((alive)) || break
    apm_intercept_new_installer "$prefix" || true
    sleep 1
  done
  after="$(plugin_group_rows 2>/dev/null | cut -f9 | sort -u)"
  local added
  added="$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep -c . || true)"
  msg "manager closed — registering what it installed"
  adopt_plugins_silent "$prefix" || true
  ok "registered $added plugin(s) from the manager"
  shortcuts_after="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"
  apm_remove_new_shortcuts "$prefix" "$shortcuts_before" "$shortcuts_after"
  return 0
}

adopt_plugins_silent(){
  local -a out=()
  mapfile -t out < <(adopt_plugin_rows "${1:-}")
  ((${#out[@]})) || return 0
  printf '%s\n' "${out[@]}"
  apm_yabridge_sync
  return 0
}

adopt_plugin_rows(){
  local pfx_override="${1:-}"
  local _f key pfx first variants k
  local -A known=()
  local -a pending=() names=()
  local _tmp="${TMPDIR:-/tmp}/apm-adopt.$$"
  plugin_group_rows > "$_tmp" 2>/dev/null || { rm -f "$_tmp"; return 0; }

  pfx="${pfx_override:-$(default_prefix)}"
  while IFS= read -r k; do [[ -n $k ]] && known["$k"]=1; done < <(state_list_keys)

  while IFS=$'\t' read -r _sk _gk _label grp _formats _enabled value variants key; do
    [[ -n $key ]] || continue
    [[ -n ${known[$key]:-} ]] && continue
    known["$key"]=1
    local rowpfx="$pfx"
    case "$value" in native:*) rowpfx="" ;; esac
    first=""
    while IFS= read -r _f; do
      [[ -n $_f ]] || continue
      bare="$_f"
      case "$_f" in vst:*:*) bare="${_f#vst:*:}" ;; native:*) bare="${_f#native:}" ;; esac
      [[ -n $first ]] || first="$bare"
      k="$(plugin_group_key_for "$_f" "$bare")"
      pending+=("$(printf '%s\t%s\t%s' "$k" "$rowpfx" "$bare")")
    done <<< "$(printf '%s' "$variants" | tr ';' '\n')"
    names+=("${first##*/}")
  done < "$_tmp"
  rm -f "$_tmp"

  if ((${#pending[@]})); then state_register_batch "${pending[@]}"; fi
  for k in "${names[@]}"; do ok "registered from the manager: $k"; done
  return 0
}

is_wine_version_mismatch(){
  [[ "$1" == *"version mismatch"* ]] && return 0
  return 1
}

other_wine_runtime(){
  local here other
  here="$(apm_wine)"
  other="$(command -v wine 2>/dev/null || true)"
  [[ -n $other && $other != "$here" ]] && { printf '%s\n' "$other"; return 0; }
  local alt; alt="$(apm_nspa_wine)"
  [[ -n $alt && -x $alt && $alt != "$here" ]] && { printf '%s\n' "$alt"; return 0; }
  printf '%s\n' "$here"
}

fingerprint_of(){
  local f="$1"
  printf '%s:%s:%s' "$(stat -c '%Y:%s' -- "$f" 2>/dev/null || echo 0)" \
    "$(md5sum -- "$f" 2>/dev/null | cut -d' ' -f1)"
}


apm_installer_bg_watch_start(){
  local helper="$HOME/.local/bin/mosquito-wine-installer-bg"
  [[ -x $helper ]] || return 0
  _apm_bg_stop="$(mktemp 2>/dev/null)" || return 0
  rm -f "$_apm_bg_stop"
  setsid "$helper" "$_apm_bg_stop" >/dev/null 2>&1 &
  _apm_bg_pid=$!
}
apm_installer_bg_watch_stop(){
  [[ -n ${_apm_bg_stop:-} ]] && { : > "$_apm_bg_stop" 2>/dev/null || true; rm -f "$_apm_bg_stop" 2>/dev/null || true; }
  [[ -n ${_apm_bg_pid:-} ]] && kill "$_apm_bg_pid" 2>/dev/null || true
  _apm_bg_pid=""; _apm_bg_stop=""
}

install_manager_app(){
  local file="$1" prefix="$2" exe name stem slug cand icon
  msg "This installer ships a manager, not a plugin — installing the manager."

  local src="$file" base="${file##*/}" stem dst_dir dst vendor
  stem="$(basename "$base" .exe)"
  vendor="${stem% Installer}"
  [[ $vendor == "$stem" ]] && vendor="$stem"
  dst_dir="$prefix/drive_c/ProgramData/$vendor"
  mkdir -p "$dst_dir" 2>/dev/null || true
  dst="$dst_dir/$base"
  if cp -a "$src" "$dst" 2>/dev/null; then
    ok "installer copied into the prefix: ${dst#"$prefix"/}"
  else
    warn "could not copy the installer into the prefix — using it where it is."
    dst="$src"
  fi
  file="$dst"

  if needs_isskin_runtime "$file"; then
    ensure_mfc42 "$prefix"
  fi

  local shortcuts_before shortcuts_after
  shortcuts_before="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"

  msg "Wait for it to open, install what you want, then close it. Nothing is touched before that."
  local -a _pids=()
  apm_installer_bg_watch_start
  WINEPREFIX="$prefix" "$(apm_wine "$prefix")" "$file" &
  local _pid=$!
  _pids+=("$_pid")
  local _tail
  _tail="$(pgrep -P "$_pid" 2>/dev/null || true)"
  [[ -n $_tail ]] && _pids+=($_tail)
  local _p
  for _p in "${_pids[@]}"; do
    wait "$_p" 2>/dev/null || true
  done
  apm_installer_bg_watch_stop
  msg "Open it, install what you want, then close it. Nothing is touched before you close it."
  local _p _desc
  for _p in "${_pids[@]}"; do
    [[ -n $_p ]] || continue
    if kill -0 "$_p" 2>/dev/null; then
      _desc="installer (pid $_p)"
      msg "$_desc is still running — waiting for it to close."
      while kill -0 "$_p" 2>/dev/null; do sleep 1; done
    fi
  done
  msg "the installer closed — looking at what it brought."
  shortcuts_after="$(apm_shortcuts_snapshot "$prefix" 2>/dev/null || true)"
  apm_remove_new_shortcuts "$prefix" "$shortcuts_before" "$shortcuts_after"
  adopt_plugins_silent "$prefix" || true
  exe=""
  local _before_exes _after_exes
  _before_exes="$(mktemp)"; _after_exes="$(mktemp)"
  find "$prefix/drive_c" -maxdepth 8 -type f -iname '*.exe' 2>/dev/null | sort > "$_before_exes"
  find "$prefix/drive_c" -maxdepth 8 -type f -iname '*.exe' 2>/dev/null | sort > "$_after_exes"
  local _cand_all="$_after_exes"
  if [[ -f "${_prefix_before_exes:-}" ]]; then
    _cand_all="$(comm -13 "$_prefix_before_exes" "$_after_exes")"
  fi
  local _mgr_in_prefix
  _mgr_in_prefix="$(find "$prefix/drive_c/ProgramData" -maxdepth 3 -type f -iname '*.exe' 2>/dev/null \
    | grep -iE 'kilohearts|collective' | head -1)"
  if [[ -n $_mgr_in_prefix ]]; then
    exe="$_mgr_in_prefix"
  fi
  while IFS= read -r cand; do
    [[ -n $cand ]] || continue
    is_uninstaller "$(basename "$cand")" && continue
    is_native_win_app "$(basename "$cand")" && continue
    if [[ ${cand,,} == *kilohearts* || ${cand,,} == *collective* ]]; then exe="$cand"; break; fi
    [[ -n $exe ]] || exe="$cand"
  done < <(printf '%s\n' "$_cand_all")
  rm -f "$_before_exes" "$_after_exes"
  if [[ -z $exe ]]; then
    warn "No manager executable could be identified in the prefix — open it from there by hand."
    printf 'manager-note: nothing was registered, so nothing is listed under "Launch a standalone executable".\n'
    return 0
  fi
  name="$(basename "$exe")"; stem="${name%.exe}"
  state_register_standalone "$stem" "$exe"
  state_mark_manager "$stem"
  ok "manager installed into the prefix and tracked: $stem"
  printf 'installed-manager: %s\n' "$exe"
  printf 'manager-exe: %s\n' "$exe"
  printf 'manager-note: %s is a plugin MANAGER, not a plugin.\n' "$stem"
  printf 'manager-note: It is listed under "Launch a standalone executable" and is opened from there.\n'
  printf 'manager-note: Opening it from here keeps the plugins folder watched, so every\n'
  printf 'manager-note: vst2/vst3 it installs is registered as it appears.\n'
  printf 'manager-note: There is deliberately no Omarchy menu entry for it: launching it\n'
  printf 'manager-note: from the menu would drop the watcher.\n'
  return 0
}

apm_kinetic_scroll_suspend() {
  command -v hyprctl >/dev/null 2>&1 || return 0
  hyprctl plugin list 2>/dev/null | grep -q 'hypr-kinetic-scroll' || return 0
  hyprctl eval 'hl.plugin.kinetic_scroll.disable_default()' >/dev/null 2>&1 || return 0
  APM_KINETIC_SUSPENDED=1
  trap 'apm_kinetic_scroll_resume' EXIT
}
apm_kinetic_scroll_resume() {
  [[ ${APM_KINETIC_SUSPENDED:-0} == 1 ]] || return 0
  hyprctl eval 'hl.plugin.kinetic_scroll.enable_default()' >/dev/null 2>&1 || true
  APM_KINETIC_SUSPENDED=0
  trap - EXIT
}

install_plugin() {
  local file="$1" wine_prefix="${2:-$(default_prefix)}" f dst base snap
  apm_ensure_webview2 "$wine_prefix" "$file"

  # Only wine installers reach this function; native plugins never do.
  # shortcut: the snapshot is taken before the installer window opens, and a
  # failed snapshot never blocks the install.
  if [[ ${BACKUP_BEFORE_INSTALL:-yes} == yes && -d $wine_prefix/drive_c ]]; then
    msg "Snapshotting $(basename "$wine_prefix") before the install…" >&2
    if snap="$(APM_BACKUP_FORCE=1 prefix_backup_create "$wine_prefix" "before-install")"; then
      msg "snapshot kept: $(basename "$snap")" >&2
    else
      warn "could not snapshot the prefix before the install — continuing" >&2
    fi
  fi

  if is_manager_installer "$file"; then
    local _mrc=0
    _prefix_before_exes="$(mktemp)" || _prefix_before_exes=/dev/null
    find "$wine_prefix/drive_c" -maxdepth 8 -type f -iname '*.exe' 2>/dev/null | sort > "$_prefix_before_exes" || true
    apm_kinetic_scroll_suspend
    if install_manager_app "$file" "$wine_prefix"; then
      _mrc=0
    else
      _mrc=1
    fi
    apm_kinetic_scroll_resume
    rm -f "${_prefix_before_exes:-}" || true
    unset _prefix_before_exes || true
    return "$_mrc"
  fi


  local before after before_pfx after_pfx before_state shortcuts_before shortcuts_after
  before="$(mktemp)"; after="$(mktemp)"
  before_pfx="$(mktemp)"; after_pfx="$(mktemp)"
  before_state="$(mktemp)"
  list_shared_plugin_files > "$before" 2>/dev/null || true
  list_prefix_plugin_files "$wine_prefix" > "$before_pfx" 2>/dev/null || true
  while IFS= read -r _bf; do
    [[ -n $_bf ]] || continue
    printf '%s\t%s\n' "$_bf" "$(fingerprint_of "$_bf")"
  done < <(cat "$before" "$before_pfx" 2>/dev/null | sort -u) > "$before_state"
  shortcuts_before="$(apm_shortcuts_snapshot "$wine_prefix" 2>/dev/null || true)"

  if needs_isskin_runtime "$file"; then
    ensure_mfc42 "$wine_prefix"
  fi

  msg "Running $file through wine (prefix: $wine_prefix — the installer shows its own window)…"
  apm_kinetic_scroll_suspend
  local wine_rc=0 wine_out=""
  apm_installer_bg_watch_start
  wine_out="$(WINEPREFIX="$wine_prefix" "$(apm_wine "$wine_prefix")" "$file" 2>&1)" || wine_rc=$?
  apm_installer_bg_watch_stop
  apm_kinetic_scroll_resume
  [[ -n $wine_out ]] && printf '%s\n' "$wine_out" >&2
  if ((wine_rc != 0)); then
    warn "wine exited with code $wine_rc — the installer did not run, so nothing was installed."
    if is_wine_version_mismatch "$wine_out"; then
      local other other_ver
      other="$(other_wine_runtime)"
      other_ver="$("$other" --version 2>/dev/null | head -1)"
      msg "wine version mismatch — the other build is $(basename "$other") ($other_ver)."
      msg "Retrying the same installer with it, just for this run (your setting is unchanged)."
      if WINEPREFIX="$wine_prefix" "$other" "$file"; then
        wine_rc=0
      else
        warn "it also failed with $(basename "$other") — this prefix is held by a third build."
        [[ -n $before_state && $before_state != /dev/null ]] && rm -f "$before_state"
  rm -f "$before" "$after" "$before_pfx" "$after_pfx"
        return 1
      fi
    else
      [[ -n $before_state && $before_state != /dev/null ]] && rm -f "$before_state"
  rm -f "$before" "$after" "$before_pfx" "$after_pfx"
      return 1
    fi
  fi

  list_shared_plugin_files > "$after" 2>/dev/null || true
  list_prefix_plugin_files "$wine_prefix" > "$after_pfx" 2>/dev/null || true
  shortcuts_after="$(apm_shortcuts_snapshot "$wine_prefix" 2>/dev/null || true)"
  apm_remove_new_shortcuts "$wine_prefix" "$shortcuts_before" "$shortcuts_after"

  local -a auxfiles=()
  while IFS= read -r f; do [[ -n $f ]] && auxfiles+=("$f"); done < <(
    {
      comm -13 "$before" "$after"
      comm -13 "$before_pfx" "$after_pfx"
    } 2>/dev/null | grep -i '\.aux$' | sort -u
  )
  if ((${#auxfiles[@]})); then
    msg "Detected ${#auxfiles[@]} new .aux file(s)"
    for f in "${auxfiles[@]}"; do rm -f "$f" && ok "deleted $(basename "$f")"; done
  fi

  local -a newfiles=()
  while IFS= read -r f; do [[ -n $f ]] && newfiles+=("$f"); done < <(
    comm -13 "$before" "$after" 2>/dev/null | grep -iE '\.(dll|vst3|clap)$' | sort -u
  )

  if ((${#newfiles[@]} == 0)); then
    local -a cand=() f_pkg b size
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      case "$f" in
        *"/Temp/"*|*"/temp/"*|*"is-"*.tmp*|*"IS-"*.tmp*) continue;;
        *"/drive_c/windows/"*|*"/drive_c/Windows/"*) continue;;
        *"/drive_c/ProgramData/"*"/Temp/"*) continue;;
        *"/drive_c/users/"*"/Temp/"*) continue;;
      esac
      b="$(basename -- "$f")"
      case "${b,,}" in
        ntdll.dll|kernel32.dll|user32.dll|gdi32.dll|advapi32.dll|shell32.dll|ole32.dll|oleaut32.dll|combase32.dll|comdlg32.dll|version.dll|setupapi.dll|wininet.dll|ws2_32.dll|winmmbase.dll|winmm.dll|msvcrt.dll|msvcp140.dll|msvcp100.dll|msvcp120.dll|msvcp71.dll|msvcrt90.dll|api-ms-win-*|ucrtbase.dll|vcruntime140*.dll) continue;;
      esac
      if [[ $f == *"/drive_c/ProgramData/"* && ${b,,} == *.dll ]] && \
         ! dll_exports_plugin_entry "$f"; then
        continue
      fi
      if [[ -d $f ]]; then
        cand+=("$f")
        continue
      fi
      size=$(stat -c '%s' -- "$f" 2>/dev/null || echo 0)
      (( size > 450000 )) || continue
      cand+=("$f")
    done < <(comm -13 "$before_pfx" "$after_pfx" 2>/dev/null | grep -iE '\.(dll|vst3|clap)$' | sort -u)

    if ((${#cand[@]} > 0)); then
      msg "Detected ${#cand[@]} new plugin file(s) inside the prefix (outside the shared folders):"
      printf '    %s\n' "${cand[@]}" >&2
      local -a deps=()
      for f_pkg in "${cand[@]}"; do
        base="$(basename "$f_pkg")"
        case "${f_pkg##*.}" in
          vst3|VST3) dst="$VST_VST3";;
          clap|CLAP) dst="$VST_CLAP";;
          dll|DLL)
            if dll_exports_plugin_entry "$f_pkg"; then
              dst="$VST_VST2"
            else
              if is_redistributable_runtime "$base"; then
                deps+=("$base")
              else
                mkdir -p "$VST_VST3"
                cp -a "$f_pkg" "$VST_VST3/" 2>/dev/null || true
                ok "$base (suite companion, needed beside the plugin) → $VST_VST3/"
              fi
              continue
            fi ;;
          *) dst="$VST_VST2";;
        esac
        mkdir -p "$dst"
        cp -a "$f_pkg" "$dst/" 2>/dev/null || true
        ok "$base recovered from the prefix → $dst/"
        newfiles+=("$dst/$base")
      done
      if ((${#deps[@]} > 0)); then
        warn "not registering ${#deps[@]} runtime dependenc(y/ies) as plugins: ${deps[*]}"
        msg "  (they are libraries the plugin loads, not plugins -- left in the prefix on purpose)"
      fi
    fi
  fi

  local -a rewritten=()
  while IFS= read -r _af; do
    [[ -n $_af ]] || continue
    local _old
    _old="$(awk -F'\t' -v k="$_af" '$1==k {print $2; exit}' "$before_state" 2>/dev/null)"
    [[ -n $_old ]] || continue
    [[ "$_old" == "$(fingerprint_of "$_af")" ]] && continue
    rewritten+=("$_af")
  done < <(cat "$after" "$after_pfx" 2>/dev/null | sort -u)
  rm -f "$before" "$after" "$before_pfx" "$after_pfx" "$before_state"
  if ((${#newfiles[@]} == 0)) && ((${#rewritten[@]})); then
    msg "The installer rewrote ${#rewritten[@]} existing plugin file(s) — treating this as an upgrade:"
    local _rw
    for _rw in "${rewritten[@]}"; do
      ok "updated: ${_rw##*/}"
      newfiles+=("$_rw")
    done
  fi

  if ((${#newfiles[@]} == 0)); then
    if ((wine_rc == 0)); then
      local -a _same=()
      while IFS= read -r f; do [[ -n $f ]] && _same+=("$f"); done < <(match_installed_plugin "$file")
      if ((${#_same[@]})); then
        msg "The installer replaced the existing files in place — same build, nothing to merge."
        for f in "${_same[@]}"; do
          ok "reinstalled: ${f##*/}"
          newfiles+=("$f")
        done
      fi
    fi
  fi
  if ((${#newfiles[@]} == 0)); then
    local -a matched=()
    while IFS= read -r f; do [[ -n $f ]] && matched+=("$f"); done < <(match_installed_plugin "$file")
    if ((${#matched[@]})); then
      warn "The installer wrote into files that were ALREADY there — nothing new was installed."
      for f in "${matched[@]}"; do
        warn "  already present: $(basename "$f")"
      done
      warn "If you are RE-INSTALLING an existing version, that is expected — but it is reported as"
      warn "a failure on purpose: an install that adds no file has not installed this plugin."
      register_standalones_from_prefix "$wine_prefix"
      return 1
    fi
  fi

  if ((${#newfiles[@]} == 0)); then
    warn "No new VST file detected in $VST_VST2, $VST_VST3 or $VST_CLAP — the install likely did not complete (or was cancelled)."
    register_standalones_from_prefix "$wine_prefix"
    return 1
  fi
  for f in "${newfiles[@]}"; do
    base="$(basename "$f")"
    case "${f##*.}" in vst3|VST3) dst="$VST_VST3";; clap|CLAP) dst="$VST_CLAP";; *) dst="$VST_VST2";; esac
    rel="${f#$dst/}"; rel="${rel%/*}"
    if [[ $rel == "$f" ]]; then
      rel=""
      mkdir -p "$dst"
      if [[ -d "$f" ]]; then cp -a "$f" "$dst/"; else cp -n "$f" "$dst/"; fi
      ok "$base → $dst/"
    else
      ok "$base → $dst/$rel (already in the shared folder)"
    fi
  done
  local -a _pending=()
  for _f in "${newfiles[@]}"; do
    _pending+=("$(printf '%s\t%s\t%s' "$(plugin_key "$_f")" "$wine_prefix" "$_f")")
  done
  unset _f
  state_register_batch "${_pending[@]}"
  register_standalones_from_prefix "$wine_prefix"
  apm_ensure_rx_external_editors "$wine_prefix"
  post_install
  for f in "${newfiles[@]}"; do
    if apm_plugin_needs_msvc_atomic_wait "$f"; then
      fix_install_msvc_runtime "$wine_prefix"
      break
    fi
  done
  hide_wine_menu_entries "$wine_prefix"
  apm_prefix_release_idle "$wine_prefix" || true
  local fix_rec
  fix_rec="$(known_plugin_record "$file" 2>/dev/null || true)"
  if [[ -z $fix_rec ]]; then
    msg "$(basename "$file") is not in the plugin knowledge base -- no fix offered"
  else
    msg "no fix applied automatically: the fixes page is offered instead"
  fi
  ensure_daw_runtime_for_known_plugin "$fix_rec"
  local installed_value
  case "${newfiles[0]}" in
    "$VST_VST3"/*) installed_value="vst:vst3:${newfiles[0]}" ;;
    "$VST_CLAP"/*) installed_value="vst:clap:${newfiles[0]}" ;;
    *)             installed_value="vst:vst2:${newfiles[0]}" ;;
  esac
  printf 'installed-plugin: %s\n' "$installed_value"
  propose_fixes_after_install "$installed_value"
}

ensure_daw_runtime_for_known_plugin() {
  local rec="$1" token want active
  [[ -n $rec ]] || return 0
  token="$(known_plugin_field "$rec" 1)"
  want="$(known_plugin_field "$rec" 3)"
  [[ $want == ableton ]] || return 0

  local helper="$HOME/mosquitOmarchy/code/lib/wine-runtime-daw.bash"
  if [[ ! -f $helper ]]; then
    helper="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/wine-runtime-daw.bash"
  fi
  if [[ ! -f $helper ]]; then
    warn "$token: its editor needs the ableton wine runtime, but the shared runtime helper is missing — REAPER/Bitwig/native Live will keep the system wine and the editor may crash on open."
    return 0
  fi

  msg "$token: its editor is a DirectComposition surface and needs the ableton wine runtime."
  active="$(apm_wine_runtime 2>/dev/null || echo system)"
  if [[ $active == system ]]; then
    warn "the plugin manager's runtime is 'system' (no DComp) — switching it to 'ableton' so installs and scans use the same wine the editor needs."
    apm_set_wine_runtime ableton || warn "could not write the runtime choice; change it in Settings."
  fi

  # shellcheck source=../../lib/wine-runtime-daw.bash
  if source "$helper" && mosquitomarchy_apply_daw_wine_runtime; then
    ok "REAPER + Bitwig + native Live launchers now use the patched runtime — the $token editor will open."
  else
    warn "no wine-d2d1-nspa runtime under ~/.local/opt: REAPER/Bitwig/native Live keep the system wine and the $token editor will crash on open. Run the Ableton setup, or code/lib/daw-wine-runtime-install.sh."
  fi
}

register_standalones_from_prefix() {
  local prefix="$1"
  [[ -d "$prefix/drive_c" ]] || return 0
  local f e key
  for f in "$prefix/drive_c/Program Files" "$prefix/drive_c/Program Files (x86)"; do
    [[ -d "$f" ]] || continue
    while IFS= read -r e; do
      [[ -n $e ]] || continue
      is_uninstaller "$(basename "$e")" && continue
      is_native_win_app "$(basename "$e")" && continue
      key="$(basename "$e")"; key="${key%.exe}"
      state_register_standalone "$key" "$e"
    done < <(find "$f" -maxdepth 6 -type f -iname '*.exe' 2>/dev/null)
  done
}

apm_ensure_rx_external_editors() {
  local prefix="$1" e f low ver target pfx_q exe_q
  [[ -d $prefix/drive_c ]] || return 0
  local -a found=()
  for e in "$prefix/drive_c/Program Files" "$prefix/drive_c/Program Files (x86)"; do
    [[ -d $e ]] || continue
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      low="${f,,}"
      [[ $low =~ rx[[:space:]]+([0-9]+)[[:space:]]+audio[[:space:]]+editor\.exe$ ]] || continue
      found+=("$f")
    done < <(find "$e" -maxdepth 6 -type f -iname '*Audio Editor.exe' 2>/dev/null)
  done
  ((${#found[@]})) || return 0
  WINEPREFIX="$prefix" WINEDEBUG=-all wine reg add 'HKCU\Software\Wine\Drivers' \
    /v Audio /t REG_SZ /d alsa /f >/dev/null 2>&1 || true
  mkdir -p "$BIN_DIR" 2>/dev/null || return 0
  local exe
  for exe in "${found[@]}"; do
    low="${exe,,}"
    [[ $low =~ rx[[:space:]]+([0-9]+)[[:space:]]+audio[[:space:]]+editor\.exe$ ]] || continue
    ver="${BASH_REMATCH[1]}"
    target="$BIN_DIR/rx${ver}-external-editor"
    printf -v pfx_q '%q' "$prefix"
    printf -v exe_q '%q' "$exe"
    cat > "$target" <<EOF
#!/usr/bin/env bash
# Generated by mosquito Audio Plugin Manager — REAPER external editor for RX ${ver}.
# REAPER appends the temporary audio file path as the last argument.
set -euo pipefail
pfx=$pfx_q
exe=$exe_q
args=()
for f in "\$@"; do
  if [[ -e \$f ]]; then
    w="\$(WINEPREFIX="\$pfx" WINEDEBUG=-all winepath -w "\$f" 2>/dev/null)" || w="\$f"
    args+=("\$w")
  else
    args+=("\$f")
  fi
done
cd "\$(dirname "\$exe")"
exec env WINEPREFIX="\$pfx" WINEDEBUG=-all wine "\$exe" "\${args[@]}"
EOF
    chmod 755 "$target"
    ok "REAPER external editor: $target"
  done
}

open_folder_path() {
  local dir="$1"
  if [[ ! -d $dir ]]; then
    dir="$(dirname "$dir")"
  fi
  [[ -n $dir ]] || return 1
  local mode
  mode="$(cat "${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/file-picker" 2>/dev/null || echo default)"
  if [[ $mode == superfile ]] && command -v spf >/dev/null 2>&1 && command -v xdg-terminal-exec >/dev/null 2>&1; then
    setsid nohup xdg-terminal-exec spf "$dir" >/dev/null 2>&1 < /dev/null &
    disown 2>/dev/null || true
    return 0
  fi
  local opener=""
  if command -v nautilus >/dev/null 2>&1; then opener="nautilus --new-window"
  elif command -v dolphin >/dev/null 2>&1; then opener="dolphin"
  elif command -v thunar >/dev/null 2>&1; then opener="thunar"
  else opener="xdg-open"
  fi
  [[ -n $opener ]] || return 1
  setsid nohup $opener "$dir" >/dev/null 2>&1 < /dev/null &
  disown 2>/dev/null || true
  return 0
}

reaper_real_daw_running() {
  local pid exe
  while IFS= read -r pid; do
    [[ -n $pid ]] || continue
    exe="$(readlink -f "/proc/$pid/exe" 2>/dev/null || true)"
    [[ -n $exe ]] || continue
    [[ "$(basename "$(dirname "$exe")")" == "REAPER" ]] && return 0
  done < <(pgrep -x reaper 2>/dev/null || true)
  return 1
}

reaper_cache_names_for() {
  local p="$1" base stem
  base="$(basename -- "${p%/}")"
  base="${base%.hidden}"
  base="${base%.disabled}"
  printf '%s\n' "$base" "${base// /_}"
  case "${base,,}" in
    *.dll)
      stem="${base%.*}"
      printf '%s\n' "$stem.so" "${stem// /_}.so"
      ;;
  esac
}

reaper_filter_cache_file() { # <vst|clap> <file> <names> -> "changed removed"
  local kind="$1" file="$2" names="$3" tmp mode before after
  tmp="$(mktemp "${file}.tmp.XXXXXX")" || { printf '0 0\n'; return 0; }
  if [[ $kind == clap ]]; then
    REAPER_NAMES="$names" awk '
      BEGIN {
        n = split(ENVIRON["REAPER_NAMES"], arr, "\n")
        for (i = 1; i <= n; i++) if (arr[i] != "") want[tolower(arr[i])] = 1
      }
      function target(line,   s) {
        s = line
        if (s !~ /^\[/) return 0
        sub(/^\[/, "", s)
        sub(/\].*$/, "", s)
        return (tolower(s) in want)
      }
      /^\[/ { skip = target($0); if (!skip) print; next }
      { if (!skip) print }
    ' "$file" > "$tmp" || { rm -f "$tmp"; printf '0 0\n'; return 0; }
  else
    REAPER_NAMES="$names" awk '
      BEGIN {
        n = split(ENVIRON["REAPER_NAMES"], arr, "\n")
        for (i = 1; i <= n; i++) if (arr[i] != "") want[tolower(arr[i])] = 1
      }
      {
        line = $0
        if (line ~ /^[[:space:]]*$/ || line ~ /^\[/) { print; next }
        key = line
        sub(/=.*/, "", key)
        sub(/<.*/, "", key)
        if (!(tolower(key) in want)) print
      }
    ' "$file" > "$tmp" || { rm -f "$tmp"; printf '0 0\n'; return 0; }
  fi
  if cmp -s "$file" "$tmp"; then
    rm -f "$tmp"
    printf '0 0\n'
    return 0
  fi
  before="$(wc -l < "$file" 2>/dev/null || echo 0)"
  after="$(wc -l < "$tmp" 2>/dev/null || echo 0)"
  mode="$(stat -c %a "$file" 2>/dev/null || echo 644)"
  if ! chmod "$mode" "$tmp" || ! mv -f "$tmp" "$file"; then
    rm -f "$tmp"
    printf '0 0\n'
    return 0
  fi
  printf '1 %s\n' "$((before - after))"
}

reaper_forget_json() { # <plugin path>... -> JSON summary
  local p names="" res file files_json='[]' cfg="$HOME/.config/REAPER"
  local changed=0 removed=0
  local -a files=()
  for p in "$@"; do
    [[ -n $p ]] || continue
    names+="$(reaper_cache_names_for "$p")"$'\n'
  done
  if reaper_real_daw_running; then
    jq -nc --arg message "press F5 in the FX browser" \
      '{running:true,changed:0,removed:0,files:[],message:$message}'
    return 0
  fi
  for file in "$cfg/reaper-vstplugins64.ini" "$cfg/reaper-clap-linux-x86_64.ini"; do
    [[ -f $file ]] || continue
    case "$file" in
      *reaper-clap-*) res="$(reaper_filter_cache_file clap "$file" "$names")" ;;
      *)              res="$(reaper_filter_cache_file vst "$file" "$names")" ;;
    esac
    removed=$((removed + ${res##* }))
    if [[ ${res%% *} == 1 ]]; then
      changed=$((changed + 1))
      files+=("$file")
    fi
  done
  if ((${#files[@]})); then
    files_json="$(printf '%s\n' "${files[@]}" | jq -R . | jq -sc .)"
  fi
  jq -nc --argjson changed "$changed" --argjson removed "$removed" \
    --argjson files "$files_json" --arg message "" \
    '{running:false,changed:$changed,removed:$removed,files:$files,message:$message}'
}

uninstall_plugin() {
  local -a options=()
  local line f label key st=0

  while IFS= read -r line; do
    f="${line#*:}"; label="${line%%$'\t'*}"
    label="$(plugin_group_label "$f")"
    options+=("[$label]  ${f##*/}"$'\t'"${line#*$'\t'}")
  done < <(
    while IFS=$'\t' read -r f type; do
      [[ -n $f ]] || continue
      label="$(plugin_group_label "$f")"
      printf '%s\t%s:%s\n' "$label" "$type" "$f"
    done <<< "$(scan_plugins)" | sort -t $'\t' -k1,1 -k2,2
  )
  local wine_folder line_parts
  while IFS= read -r wine_folder; do
    [[ -n $wine_folder ]] || continue
    options+=("$(basename "$wine_folder")  (windows folder)"$'\t'"win:$wine_folder")
  done <<< "$(scan_wine_programs)"
  if ((${#options[@]} == 0)); then ui_info "No plugin to uninstall — nothing installed yet."; return 0; fi
  local pick
  pick=$(ui_select --plain "Uninstall which plugin?" "${options[@]}") || return 0
  ui_confirm "Remove '$(basename "${pick#*:}")'? (files go to $(apm_quarantine_root), nothing is destroyed)" || { ok "kept"; return 0; }
  uninstall_target "$pick"
}

quarantine_vst_file() {
  local abs="$1" qdir="$2" rel
  rel="$(plugin_rel "$abs")"
  if [[ -e $abs ]]; then
    mkdir -p "$qdir/VST/$(dirname "$rel")"
    if cp -a "$abs" "$qdir/VST/$rel" 2>/dev/null; then
      rm -f "$abs" 2>/dev/null
      ok "quarantined: $rel"
    else
      warn "could NOT quarantine $rel — keeping it in place"
    fi
  fi
}

uninstall_target() {
  local pick="$1"
  local kind="${pick%%:*}"
  local target="${pick#*:}"

  local qdir="${APM_QUARANTINE_DIR:-$(apm_quarantine_root)/$(date +%Y%m%d-%H%M%S)-uninstall}"
  mkdir -p "$qdir"
  export APM_QUARANTINE_DIR="$qdir"

  local -a had_source=()
  local f t
  while IFS=$'\t' read -r f t; do
    [[ -n $f ]] || continue
    if wine_source_of "$f" >/dev/null 2>&1; then had_source+=("$f"); fi
  done <<< "$(scan_plugins)"

  local winedir=""
  if [[ $kind == win ]]; then
    winedir="$target"
  else
    local src
    src="$(wine_source_of "$target")" 2>/dev/null || true
    [[ -n $src ]] && winedir="$(dirname "$src")"
  fi

  local wine_prefix="" p
  if [[ -n ${winedir:-} ]]; then
    for p in "${WINE_PREFIXES[@]:-}"; do
      [[ -n $p && $winedir == "$p"/drive_c/* ]] && { wine_prefix="$p"; break; }
    done
    [[ -n $wine_prefix ]] || wine_prefix="$(wine_owner_prefix_of "$winedir" 2>/dev/null || true)"
  fi
  [[ -n $wine_prefix ]] || wine_prefix="$(default_prefix)"

  local unins=""
  if [[ -n ${winedir:-} ]]; then
    unins="$(find "$winedir" -maxdepth 1 -type f \( -iname 'unins*.exe' -o -iname 'uninstall*.exe' \) 2>/dev/null | head -1 || true)"
  fi
  if [[ -n $unins ]]; then
    if [[ -z ${APM_SEEN_UNINSTALLERS:-} || $APM_SEEN_UNINSTALLERS != *"|$unins|"* ]]; then
      if [[ ${BACKUP_BEFORE_UNINSTALL:-no} == yes && -n $winedir && -n $wine_prefix && -d $wine_prefix/drive_c ]]; then
        prefix_backup_before_uninstall "$wine_prefix" "$(prefix_backup_uninstall_plugin_name "$pick")"
      fi
      msg "Running uninstaller: $(basename "$unins")"
      if [[ -n $wine_prefix ]]; then
        WINEPREFIX="$wine_prefix" "$(apm_wine "$wine_prefix")" "$unins" /VERYSILENT /NORESTART >/dev/null 2>&1 \
          || warn "(uninstaller exit code ignored)"
      else
        warn "could not determine the wine prefix for $(basename "$winedir") — uninstaller skipped"
      fi
      APM_SEEN_UNINSTALLERS="${APM_SEEN_UNINSTALLERS:-}|$unins|"
      export APM_SEEN_UNINSTALLERS
      sleep 1
    fi
  fi

  if [[ -n $winedir && -d $winedir ]]; then
    if [[ -z ${APM_SEEN_FOLDERS:-} || $APM_SEEN_FOLDERS != *"|$winedir|"* ]]; then
      if cp -a "$winedir" "$qdir/" 2>/dev/null; then
        ok "windows folder → quarantine"
        APM_SEEN_FOLDERS="${APM_SEEN_FOLDERS:-}|$winedir|"
        export APM_SEEN_FOLDERS
      fi
    fi
  fi

  local f vendor orphan src
  local -a matched_files=()
  declare -A done_file=()
  vendor="$(basename "$target")"
  local tclean="${target%.hidden}"
  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    orphan=no
    for i in "${had_source[@]}"; do
      [[ $i == "$f" ]] || continue
      src="$(wine_source_of "$f" 2>/dev/null || true)"
      [[ -z $src ]] && orphan=yes
      break
    done
    local matched=no src_cur
    if [[ $orphan == yes ]]; then
      matched=yes
    elif [[ $kind == win ]]; then
      src_cur="$(wine_source_of "$f" 2>/dev/null || true)"
      [[ -n $src_cur && $src_cur == "$winedir"/* ]] && matched=yes
    elif [[ ${f%.hidden} == "$tclean" ]]; then
      matched=yes
    fi
    if [[ $matched == yes ]]; then
      matched_files+=("$f")
      local dir stem
      dir="$(dirname "$f")"
      stem="$(basename "$f")"; stem="${stem%.*}"
      local s base ext
      while IFS= read -r s; do
        [[ -n $s ]] || continue
        [[ -n ${done_file[$s]:-} ]] && continue
        done_file[$s]=1
        base="$(basename "$s")"
        ext="${base##*.}"; ext="${ext,,}"
        if [[ $ext == aux || $base == "$stem".* ]]; then
          quarantine_vst_file "$s" "$qdir"
        fi
      done < <(find "$dir" -maxdepth 1 -type f 2>/dev/null)
    fi
  done <<< "$(scan_plugins)"

  local de
  [[ -d "$HOME/.local/share/applications" ]] &&
  find "$HOME/.local/share/applications" -path '*wine*' -iname '*.desktop' 2>/dev/null |
    while IFS= read -r de; do
      if grep -qi "$(basename "$target")" "$de" 2>/dev/null; then
        mkdir -p "$qdir/desktop"; cp "$de" "$qdir/desktop/"
        rm -f "$de"
        ok "hidden menu entry: $(basename "$de")"
      fi
    done || true
  if [[ -n ${winedir:-} ]]; then
    local wprefix=""
    for wprefix in "${WINE_PREFIXES[@]:-}"; do
      [[ -n $winedir && $winedir == "$wprefix"/drive_c/* ]] && break
      wprefix=""
    done
    [[ -n $wprefix ]] && hide_wine_menu_entries "$wprefix"
  fi

  local -a drop_keys=()
  declare -A drop_seen=()
  local k ka
  if [[ $kind != win ]]; then
    for ka in "$(plugin_key "$target" 2>/dev/null || true)" "$(basename "${target%.*}")"; do
      [[ -n $ka && -z ${drop_seen[$ka]:-} ]] && { drop_seen[$ka]=1; drop_keys+=("$ka"); }
    done
    for f in "${matched_files[@]:-}"; do
      [[ -n $f ]] || continue
      ka="$(plugin_key "$f" 2>/dev/null || true)"
      [[ -n $ka && -z ${drop_seen[$ka]:-} ]] && { drop_seen[$ka]=1; drop_keys+=("$ka"); }
    done
    if [[ $kind == vst3 ]]; then
      local k3; k3="$(plugin_rel "$target")"; k3="${k3%.*}"
      for ka in "$(plugin_rel "$target")" "$(dirname "$k3")/$(basename "$k3")"; do
        [[ -n $ka && -z ${drop_seen[$ka]:-} ]] && { drop_seen[$ka]=1; drop_keys+=("$ka"); }
      done
    fi
  else
    while IFS= read -r k; do
      [[ -n $k ]] || continue
      if [[ $k == "$vendor" || $k == "$vendor/"* ]]; then
        [[ -z ${drop_seen[$k]:-} ]] && { drop_seen[$k]=1; drop_keys+=("$k"); }
      fi
    done < <(state_list_keys)
    for f in "${matched_files[@]:-}"; do
      [[ -n $f ]] || continue
      ka="$(plugin_key "$f" 2>/dev/null || true)"
      [[ -n $ka && -z ${drop_seen[$ka]:-} ]] && { drop_seen[$ka]=1; drop_keys+=("$ka"); }
    done
  fi
  for k in "${drop_keys[@]:-}"; do
    [[ -n $k ]] || continue
    state_has "$k" || continue
    state_remove "$k"
    ok "state log: removed '$k'"
  done

  remove_vst_dir "$target"
  reaper_forget_json "$target" >/dev/null 2>&1 || true
  post_install "${APM_DEFER_SYNC:-}"
  if [[ -n ${APM_SEEN_FOLDERS:-} && $APM_SEEN_FOLDERS == *"|$winedir|"* ]]; then
    ok "Done"
  else
    ok "Done — see $qdir"
  fi

  if [[ -n ${winedir:-} && -d $winedir ]] && wine_program_folder_dead "$winedir"; then
    rm -rf "$winedir"
    ok "windows folder removed (kept in quarantine): $(basename "$winedir")"
  fi
}

toggle_vst_plugin_hidden() {
  local entry="$1" new
  plugin_is_managed "$entry" || { err "not a Windows plugin in the wine prefix: $entry"; return 1; }
  [[ -e $entry ]] || { err "not found: $entry"; return 1; }
  if [[ $entry == *.hidden ]]; then
    new="${entry%.hidden}"
    mv "$entry" "$new" || { err "could not show $entry"; return 1; }
    ok "shown: $(basename "$new")"
  else
    new="$entry.hidden"
    mv "$entry" "$new" || { err "could not hide $entry"; return 1; }
    ok "hidden: $(basename "$entry")"
  fi
  reaper_forget_json "$entry" >/dev/null 2>&1 || true
  post_install
  printf '%s\n' "$new"
}

remove_vst_dir() {
  local d
  for d in "$VST_VST2" "$VST_VST3" "$VST_CLAP"; do
    while IFS= read -r sub; do
      [[ "$(basename "$sub")" == *"$(basename "$1")"* ]] || continue
      if [[ -z "$(find "$sub" -type f 2>/dev/null)" ]]; then rmdir "$sub" 2>/dev/null || true; fi
    done < <(find "$d" -maxdepth 1 -mindepth 1 -type d 2>/dev/null)
  done
}

plugin_prefix_label() {
  local k="$1"
  printf '%s\n' "${k##*/}"
}

manage_prefixes() {
  state_init
  local -a keys=() options=() pick target
  local k prefix label
  while IFS= read -r k; do
    [[ -n $k ]] && keys+=("$k")
  done <<< "$(state_list_keys)"

  if ((${#keys[@]} == 0)); then
    while IFS= read -r wd; do
      [[ -n $wd ]] || continue
      keys+=("win:$(basename "$wd")")
    done <<< "$(scan_wine_programs)"
    if ((${#keys[@]} == 0)); then
      if ((${#WINE_PREFIXES[@]} == 0)); then
        ui_info "No prefix to manage — nothing installed yet."
      else
        ui_info "No plugin to manage — nothing installed yet."
      fi
      return 0
    fi
  fi

  for k in "${keys[@]}"; do
    if [[ $k == win:* ]]; then
      options+=("$(plugin_prefix_label "${k#win:}")  (windows folder)"$'\t'"$k")
    else
      prefix="$(state_plugin_prefix "$k")"
      label="$(plugin_prefix_label "$k")"
      options+=("$label   →  $(basename "$prefix")"$'\t'"$k")
    fi
  done
  options+=("🕘  Management history"$'\t'"history")

  while :; do
    pick=$(ui_select --plain "Manage prefixes — move a plugin to another prefix:" "${options[@]}") || return 0
    if [[ $pick == history ]]; then
      local h
      h="$(state_history_text)"
      if [[ -z $h ]]; then ui_info "No previous moves — management history is empty."
      else msg "Prefix management history:"; printf '%s\n' "$h"; fi
      [[ -t 0 ]] && read -rp "Press Enter to return…" || sleep 1
      continue
    fi

    local cur="${prefix:-}"
    if [[ $pick == win:* ]]; then
      warn "This is a Windows program folder (not tracked in the state log) — moving not supported. Track it by installing via the manager."
      continue
    fi
    local cur_prefix
    cur_prefix="$(state_plugin_prefix "$pick")"
    [[ -n $cur_prefix ]] || { warn "No prefix known for '$pick' — reinstall it to track it."; continue; }

    local -a targets=()
    local tp t
    while IFS= read -r tp; do
      [[ $tp != "$cur_prefix" ]] || continue
      targets+=("$(basename "$tp")"$'\t'"$tp")
    done < <(apm_state_prefixes)
    targets+=("New prefix"$'\t'"new")
    target=$(ui_select --plain "Move '$(plugin_prefix_label "$pick")' to which prefix? (currently $(basename "$cur_prefix"))" "${targets[@]}") || continue
    if [[ $target == new ]]; then
      local newname newp
      newname=$(ui_input "Name of the new prefix (e.g. 'early' → ~/.wine-early):" "") || continue
      [[ -n $newname ]] || { warn "Empty name — cancelled."; continue; }
      newname="$(printf '%s' "$newname" | tr ' ' '-' | tr -cd '[:alnum:]-' | tr '[:upper:]' '[:lower:]')"
      newp="$HOME/.wine-$newname"
      if [[ ! -d "$newp/drive_c" ]]; then
        msg "Creating wine prefix: $newp"
        WINEPREFIX="$newp" wineboot -u >/dev/null 2>&1 || warn "(wineboot returned a non-zero code — continuing)"
      fi
      WINE_PREFIXES+=("$newp")
      target="$newp"
    fi
    if [[ $target == "$cur_prefix" ]]; then ok "same prefix — nothing to do."; continue; fi
    ui_confirm "Move '$(plugin_prefix_label "$pick")' from $(basename "$cur_prefix") to $(basename "$target")?" || { ok "kept in $(basename "$cur_prefix")"; continue; }
    move_plugin "$pick" "$cur_prefix" "$target"
    if [[ $pick != win:* ]]; then
      prefix="$(state_plugin_prefix "$pick")"
    fi
  done
}

move_plugin() {
  local k="$1" from="$2" to="$3"
  local f src dstdir moved=no
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    src="$(wine_source_of "$f")" 2>/dev/null || true
    [[ -z $src || $src != "$from"* ]] && continue
    if [[ -d "$to/drive_c/Program Files" ]]; then dstdir="$to/drive_c/Program Files"; else dstdir="$to/drive_c/Program Files (x86)"; fi
    local wfolder
    wfolder="$(dirname "$src")"
    if [[ -d $wfolder ]]; then
      cp -a "$wfolder" "$dstdir/" 2>/dev/null && moved=yes
    fi
  done <<< "$(state_plugin_files "$k")"
  state_set_prefix "$k" "$to"
  state_add_history "$k" "$from" "$to"
  ok "$(plugin_prefix_label "$k") moved: $(basename "$from") → $(basename "$to")${moved:+ (windows folder copied)}"
}

executable_list() {
  local f
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    [[ -e $f ]] || continue
    is_uninstaller "$(basename "$f")" && continue
    is_native_win_app "$(basename "$f")" && continue
    printf '%s\t%s\n' "$(basename "$f")" "$f"
  done <<< "$(state_list_standalones | sort -u)"
}

launch_standalone() {
  local list pick
  list="$(executable_list)"
  if [[ -z $list ]]; then ui_info "No standalone executable registered yet — install a plugin via the manager first."; return 0; fi
  pick=$(ui_select --plain "Launch a standalone executable (via wine)?" "$list") || { ui_info "No standalone picked."; return 0; }
  local pfx
  pfx="$(default_prefix)"
  case "$pick" in */drive_c/*) pfx="${pick%%/drive_c/*}" ;; esac
  if is_manager_exe "$pick"; then
    msg "Opening the plugin manager — what it installs is tracked when it closes."
    watch_for_plugins "$pick" "$pfx"
    return 0
  fi
  msg "Launching wine $pick"
  setsid wine start /unix "$pick" >/dev/null 2>&1 &
  ok "launched (standalone window may open)"
}

manage_executables() {
  local pick
  while :; do
    local -a entries=()
    local f base slug shown
    while IFS=$'\t' read -r f junk; do
      [[ -n $f ]] || continue
      is_plugin_manager_exe "$f" && continue
      base="$(basename "$f")"
      slug="$APPS_DIR/$DESKTOP_SLUG-$(basename "${base%.exe}" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      shown=hide
      [[ -f $slug ]] && shown=show
      entries+=("$([ $shown = show ] && echo '✓' || echo '○')  $base"$'\t'"$f")
    done <<< "$(executable_list)"
    local -a regen=()
    while IFS=$'\t' read -r f junk; do
      [[ -n $f ]] || continue
      local rbase="${f##*/}" rstem
      rstem="$(printf '%s' "$rbase" | sed 's/\.[eE][xX][eE]$//')"
      local rslug="$APPS_DIR/$DESKTOP_SLUG-$(printf '%s' "$rstem" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      [[ -f $rslug ]] || continue
      if grep -qE '^Name=.*\.[eE][xX][eE]$' "$rslug" || ! grep -q '^Icon=' "$rslug"; then
        regen+=("$f")
      fi
    done <<< "$(executable_list)"
    local f
    for f in ${regen[@]+"${regen[@]}"}; do
      local rbase="${f##*/}" rstem
      rstem="$(printf '%s' "$rbase" | sed 's/\.[eE][xX][eE]$//')"
      local rslug="$APPS_DIR/$DESKTOP_SLUG-$(printf '%s' "$rstem" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      [[ -f $rslug ]] || continue
      local ricon
      ricon="$(standalone_icon_for "$f")"
      sed -i "s@^Name=.*@Name=$rstem@" "$rslug"
      if ! grep -q '^Icon=' "$rslug"; then
        sed -i "s@^StartupNotify=@Icon=$ricon\nStartupNotify=@" "$rslug"
      fi
      ok "repaired the menu entry: $rstem"
    done

    if ((${#entries[@]} == 0)); then ui_info "No standalone executable registered yet — install a plugin via the manager first."; return 0; fi
    pick=$(ui_select --plain "Toggle which executables appear in the menu — keep picking to toggle several, Escape to finish:" "${entries[@]}") || return 0

    mkdir -p "$APPS_DIR"
    slug="$APPS_DIR/$DESKTOP_SLUG-$(basename "${pick%.exe}" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
    if [[ -f $slug ]]; then
      rm -f "$slug"
      ok "hidden: $(basename "$pick")"
    else
      icon="$(standalone_icon_for "$pick")"
      cat > "$slug" <<EOF
[Desktop Entry]
Name=$(basename "${pick%.exe}")
Comment=VST standalone (managed by mosquito Audio Plugin Manager)
Exec=uwsm app -- mosquito-audio-plugin-manager launch "$pick"
Icon=$icon
Terminal=false
Type=Application
Categories=AudioVideo;Audio;
StartupNotify=false
EOF
      ok "shown in menu: $(basename "${pick%.exe}")"
    fi
  done
}

status_report() {
  local plist line f type label verdict acc
  yabridge_ensure || true
  plist=$(scan_plugins)
  if [[ -z $plist ]]; then
    warn "No plugin found in the wine prefix's VST2/VST3/CLAP folders or ~/.vst"
    if state_compatible && jq -e '.plugins | length > 0' "$STATE_FILE" >/dev/null 2>&1; then
      msg "State log ($STATE_FILE) still lists:"
      printf '  %s\n' "$(state_list_keys)"
    fi
    return 0
  fi
  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    label="$(plugin_label "$f")"
    verdict="✓ installed"
    [[ $type == so ]] && verdict="✓ (native .so)"
    printf '%-14s %-28s %-22s %s\n' "[$type]" "$label" "$(basename "$f")" "$verdict"
  done <<< "$plist"
}

plugin_list() {
  local -a rows=()
  local f type key prefix pfx grp label sortkey name
  while IFS=$'\t' read -r sortkey grp name val; do
    rows+=("[$grp]  $name"$'\t'"$val")
  done < <(
    while IFS=$'\t' read -r f type; do
      [[ -n $f ]] || continue
      [[ $type == vst2 && $HIDE_VST2 == true ]] && continue
      if [[ $type == vst2 && $HIDE_32BIT == true ]]; then
        file -b "$f" 2>/dev/null | grep -q '^PE32 executable' && continue
      fi
      key="$(plugin_key "$f")"
      label="$(plugin_label "$f")"
grp="${key%/*}"; [[ $key == "$grp" ]] && grp="${label#vst/}"; grp="${grp#vst3/}"; grp="${grp#clap/}"
      grp="$(basename "$grp")"
      prefix="$(state_plugin_prefix "$key")"
      if [[ -n $prefix ]]; then pfx=" - $(basename "$prefix")"; else pfx=""; fi
      name="${key##*/}${pfx}"
      case "$PLUGIN_SORT_MODE" in
        name)   sortkey="$name" ;;
        format) sortkey="$type" ;;
        date)   sortkey="$(printf '%020d' "$(stat -c %Y "$f" 2>/dev/null || echo 0)")" ;;
        *)      sortkey="$grp" ;;   # vendor (default)
      esac
      printf '%s\t%s\t%s\t%s:%s\n' "$sortkey" "$grp" "$name" "$type" "$f"
    done <<< "$(scan_plugins)" | sort -t $'\t' -k1,1 -k3,3
  )

  local readme pick
  readme=$'📖  Readme\treadme'
  local prompt="Installed plugins (grouped) — Readme is last:"
  if ((${#rows[@]} == 0)); then
    prompt="No plugin found in the wine prefix's VST2/VST3/CLAP folders or ~/.vst — the Readme below explains where DAWs must point:"
  fi
  while :; do
    pick=$(ui_select --plain "$prompt" "${rows[@]}" "$readme") || return 0
    if [[ $pick == readme ]]; then
      ui_info $'Where to point your DAW plugin folders:\n\n  vst\t→ '$VST_VST2$'\n  vst3\t→ '$VST_VST3$'\n  clap\t→ '$VST_CLAP$'\n'
      continue
    fi
    local kind="${pick%%:*}" target="${pick#*:}"
    ui_info "$(basename "$target")  (${kind})"$'\n\n'"$target"
    continue
  done
}

install_native_plugin_from_file() {
  local src="$1" work="" cleanup_work="" archive=false

  case "${src,,}" in
    *.zip|*.tar.gz|*.tgz|*.tar|*.run) archive=true ;;
  esac

  if $archive; then
    work="$(mktemp -d)"; cleanup_work="$work"
    case "${src,,}" in
      *.zip) unzip -oq "$src" -d "$work" 2>/dev/null || { err "could not extract $src"; rm -rf "$work"; return 1; } ;;
      *.run)
        local skip
        skip="$(grep -a -m1 -o 'skip="[0-9]*"' "$src" 2>/dev/null | tr -dc '0-9')"
        [[ -n $skip ]] || { err "not a Makeself archive: $src"; rm -rf "$work"; return 1; }
        tail -n "+$((skip + 1))" "$src" | tar -xzf - -C "$work" 2>/dev/null \
          || { err "could not extract Makeself payload: $src"; rm -rf "$work"; return 1; }
        ;;
      *)     tar -xf "$src" -C "$work" 2>/dev/null || { err "could not extract $src"; rm -rf "$work"; return 1; } ;;
    esac
    local installer
    installer="$(find "$work" -type f \( -iname '*.exe' -o -iname '*.msi' \) -print -quit 2>/dev/null)"
    if [[ -n $installer ]]; then
      err "archive contains a Windows installer ($(basename "$installer")) — extract it and install the plugin manually"
      rm -rf "$work"
      return 1
    fi
  fi

  if ! $archive; then
    local climb="$src"
    while [[ $climb != / && $climb != . && -n $climb ]]; do
      case "${climb,,}" in
        *.lv2|*.clap|*.vst3) src="$climb"; break ;;
      esac
      [[ $climb == */* ]] || break
      climb="${climb%/*}"
    done
  fi

  local -a found=()
  if $archive; then
    mapfile -t found < <(find "$work" -maxdepth 4 \
      \( -iname '*.lv2' -o -iname '*.clap' -o -iname '*.vst3' -o -iname '*.so' \) \
      -print 2>/dev/null | sort)
  else
    found=("$src")
  fi
  if (( ${#found[@]} == 0 )); then
    err "no .lv2/.clap/.vst3 bundle or Linux VST .so found in $src"
    [[ -n $cleanup_work ]] && rm -rf "$cleanup_work"
    return 1
  fi

  local entry lower dest_dir dest kind key installed=0 failed=0
  local res stem label="" vst2_dest=""
  local -a pending=()
  for entry in "${found[@]}"; do
    lower="${entry,,}"
    case "$lower" in
      *.vst3/*|*.clap/*|*.lv2/*) [[ $lower == *.so ]] && continue ;;
    esac
    if [[ $lower == *.vst3 ]]; then
      [[ -d $entry ]] || continue
      [[ -n $(find "$entry" -maxdepth 2 -mindepth 1 -type d -iname '*-linux' -print -quit 2>/dev/null) ]] || continue
    fi
    if [[ $lower == *.clap ]]; then
      [[ -f $entry ]] || continue
      file -b "$entry" 2>/dev/null | grep -q '^ELF ' || continue
    fi
    case "$lower" in
      *.lv2)  dest_dir="${NATIVE_LV2_DIRS_USER[0]:-$HOME/.lv2}";  kind=LV2  ;;
      *.clap) dest_dir="${NATIVE_CLAP_DIRS_USER[0]:-$HOME/.clap}"; kind=CLAP ;;
      *.vst3) dest_dir="${NATIVE_VST3_DIRS_USER[0]:-$HOME/.vst3}"; kind=VST3 ;;
      *.so)
        [[ -f $entry ]] || continue
        grep -aqE 'VSTPluginMain|GetPluginFactory' "$entry" 2>/dev/null || continue
        dest_dir="${NATIVE_VST2_DIRS_USER[0]:-$HOME/.vst}"; kind=VST2
        ;;
      *) continue ;;
    esac
    if [[ $kind == CLAP || $kind == VST2 ]]; then
      [[ -f $entry ]] || continue
    else
      [[ -d $entry ]] || continue
    fi
    mkdir -p "$dest_dir"
    dest="$dest_dir/$(basename "$entry")"
    if [[ -e $dest ]]; then
      warn "$kind plugin already installed: $dest (uninstall it first to replace)"
      failed=$(( failed + 1 ))
      continue
    fi
    if ! cp -a "$entry" "$dest"; then
      warn "copy failed: $entry -> $dest"
      failed=$(( failed + 1 ))
      continue
    fi
    if [[ $kind == VST2 ]]; then
      stem="$(basename "$dest" .so)"
      while IFS= read -r res; do
        [[ -n $res ]] || continue
        cp -a "$res" "$dest_dir/" 2>/dev/null \
          && ok "resources installed: $(basename "$res") -> $dest_dir" \
          || warn "could not copy resources: $res"
      done < <(find "$(dirname "$entry")" -maxdepth 1 -mindepth 1 -type d \
                -iname "${stem}.*" -print 2>/dev/null | sort)
      if command -v patchelf >/dev/null 2>&1; then
        patchelf --clear-execstack "$dest" >/dev/null 2>&1 \
          || warn "could not clear the executable stack on $dest"
      fi
      vst2_dest="$dest"
    fi
    [[ -n $label ]] || label="$(basename "$dest")"
    label="${label%.*}"
    ok "$kind plugin installed: $(basename "$dest") -> $dest_dir"
    if [[ $kind == VST2 ]]; then key="$(plugin_group_key_for "vst:so:$dest" "$dest")"; else key="$(plugin_group_key_for "native:$dest" "$dest")"; fi
    pending+=("$(printf '%s\t%s\t%s' "$key" "" "$dest")")
    printf '%s\n' "$dest"
    installed=$(( installed + 1 ))
  done

  if (( installed > 0 )) && $archive; then
    local -a presets=()
    mapfile -t presets < <(find "$work" -maxdepth 3 -type d -iname '*preset*' -print 2>/dev/null | sort)
    if ((${#presets[@]})); then
      local preset_home="${XDG_DATA_HOME:-$HOME/.local/share}/${label:-plugin}/presets"
      mkdir -p "$preset_home"
      for res in "${presets[@]}"; do
        cp -a "$res" "$preset_home/" 2>/dev/null \
          && ok "presets installed: $(basename "$res") -> $preset_home" \
          || warn "could not copy presets: $res"
      done
      if [[ -n $vst2_dest ]]; then
        local link="${NATIVE_VST2_DIRS_USER[0]:-$HOME/.vst}/${label}_Presets"
        [[ -e $link || -L $link ]] || ln -s "$preset_home" "$link" 2>/dev/null || true
      fi
    fi
  fi

  [[ -n $cleanup_work ]] && rm -rf "$cleanup_work"
  if (( installed == 0 )); then
    err "no plugin installed from $src ($failed already present or unsupported)"
    return 1
  fi
  state_register_batch "${pending[@]}"
  return 0
}

uninstall_native_plugin() {
  local entry="$1" d owned=1
  for d in "${NATIVE_LV2_DIRS_USER[@]}" "${NATIVE_CLAP_DIRS_USER[@]}" \
           "${NATIVE_VST3_DIRS_USER[@]}" "${NATIVE_VST2_DIRS_USER[@]}"; do
    [[ $entry == "$d"/* ]] && { owned=0; break; }
  done
  if (( owned != 0 )); then
    err "not a user-installed plugin (installed via pacman -- use your package manager): $entry"
    return 1
  fi
  [[ -e $entry ]] || { err "not found: $entry"; return 1; }
  local qbase qdir
  qbase="$(apm_quarantine_root)"
  qdir="$qbase/$(date +%Y%m%d-%H%M%S)-uninstall"
  mkdir -p "$qdir"
  mv "$entry" "$qdir/" || { err "could not quarantine $entry"; return 1; }
  reaper_forget_json "$entry" >/dev/null 2>&1 || true
  ok "quarantined: $(basename "$entry") -> $qdir (files go to $qbase, nothing is destroyed)"
}

toggle_native_plugin_enabled() {
  local entry="$1" new
  case "$entry" in
    "$HOME"/.lv2/*|"$HOME"/.clap/*|"$HOME"/.vst3/*|"$HOME"/.vst/*) ;;
    *) err "not a user-installed plugin (installed via pacman -- use your package manager): $entry"; return 1 ;;
  esac
  [[ -e $entry ]] || { err "not found: $entry"; return 1; }
  if [[ $entry == *.disabled ]]; then
    new="${entry%.disabled}"
    mv "$entry" "$new" || { err "could not enable $entry"; return 1; }
    ok "enabled: $(basename "$new")"
    printf '%s\n' "$new"
  else
    new="$entry.disabled"
    mv "$entry" "$new" || { err "could not disable $entry"; return 1; }
    reaper_forget_json "$entry" >/dev/null 2>&1 || true
    ok "disabled: $(basename "$entry")"
    printf '%s\n' "$new"
  fi
}

reconcile() {
  local -a missing=() missing_keys=()
  local k f there
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    local -a files=()
    while IFS= read -r f; do [[ -n $f ]] && files+=("$f"); done <<< "$(state_plugin_files "$k")"
    ((${#files[@]})) || continue
    there=0
    for f in "${files[@]}"; do [[ -e $f ]] && there=1 && break; done
    ((there)) || { missing_keys+=("$k"); missing+=("$(plugin_prefix_label "$k")  ($k)"); }
  done <<< "$(state_list_keys)"
if ((${#missing[@]})); then
    local choice
    choice=$(ui_select --plain $'Listed in the log but NOT on this computer:\n'"$(printf '  • %s\n' "${missing[@]}")"$'\nWhat do you want to do?' $'add to log'$'\t''keep these in the shared log (stop nagging)' $'remove everywhere'$'\t''remove them from the log and this computer') || { ui_info "kept in the log (nothing changed)."; choice=""; }
    if [[ $choice == "add to log" ]]; then
      keep_missing_keys "${missing_keys[@]}"
      ui_info "kept in the log: ${#missing[@]} plugin(s) will stop being flagged here."
    elif [[ $choice == "remove everywhere" ]]; then
      if ui_confirm "Really remove ${#missing[@]} plugin(s) from the log EVERYWHERE? Their files are already gone on this computer. This also clears their generated menu entries." 2; then
        purge_missing_keys "${missing_keys[@]}"
        ui_info "removed everywhere: ${#missing[@]} plugin(s)."
      else
        ui_info "kept in the log (nothing changed)."
      fi
    else
      ui_info $'kept in the log (nothing changed):\n'"$(printf '  • %s\n' "$choice")"
    fi
  fi

  local -a orphans=()
  local f t
  while IFS=$'\t' read -r f t; do
    [[ -n $f ]] || continue
    state_has "$(plugin_key "$f")" && continue
    orphans+=("$f")
  done <<< "$(scan_plugins)"
  ((${#orphans[@]})) && reconcile_tick_to_add "${orphans[@]}"
}

reconcile_tick_to_add() {
  local -a candidates=("$@") chosen=()
  local pick f shown
  while :; do
    local -a rows=()
    for f in "${candidates[@]}"; do
      shown=○
      for i in "${chosen[@]}"; do [[ $i == "$f" ]] && shown=✓ && break; done
      rows+=("$shown  $(basename "$f")  ($(plugin_group_label "$f"))"$'\t'"$f")
    done
    pick=$(ui_select --plain "Found on disk but not tracked — tick the ones to add (Escape to finish):" "${rows[@]}") || break
    if [[ " ${chosen[*]} " == *" $pick "* ]]; then
      local -a tmp=()
      for i in "${chosen[@]}"; do [[ $i != "$pick" ]] && tmp+=("$i"); done
      chosen=("${tmp[@]}")
    else
      chosen+=("$pick")
    fi
  done

  local f src prefix owner
  for f in "${chosen[@]}"; do
    prefix="$(default_prefix)"
    src="$(wine_source_of "$f" 2>/dev/null)" || src=""
    owner="$(wine_owner_prefix_of "$src" 2>/dev/null)" || owner=""
    [[ -n $owner ]] && prefix="$owner"
    state_register_install "$(plugin_key "$f")" "$prefix" "$f"
    ok "added to the manager: $(basename "$f")"
  done
}

cleanup() {
  local -a kept=() registered=() desktops=() deduped=()

  local -a missing=()
  local k
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    local -a files=()
    local f there=0
    while IFS= read -r f; do [[ -n $f ]] && files+=("$f"); done <<< "$(state_plugin_files "$k")"
    ((${#files[@]})) || continue
    for f in "${files[@]}"; do [[ -e $f ]] && there=1 && break; done
    ((there)) || missing+=("$k")
  done <<< "$(state_list_keys)"
  if ((${#missing[@]})); then
    local mk
    for mk in "${missing[@]}"; do kept+=("$(plugin_prefix_label "$mk")  ($mk)"); done
    keep_missing_keys "${missing[@]}"
    ok "Cleanup: kept ${#kept[@]} missing plugin(s) in the log (stop nagging — nothing deleted)"
  fi

  local -a orphans=()
  while IFS=$'\t' read -r f t; do
    [[ -n $f ]] || continue
    state_has "$(plugin_key "$f")" && continue
    orphans+=("$f")
  done <<< "$(scan_plugins)"
  if ((${#orphans[@]})); then
    local pf prefix src owner
    for pf in "${orphans[@]}"; do
      prefix="$(default_prefix)"
      src="$(wine_source_of "$pf" 2>/dev/null)" || src=""
      owner="$(wine_owner_prefix_of "$src" 2>/dev/null)" || owner=""
      [[ -n $owner ]] && prefix="$owner"
      state_register_install "$(plugin_key "$pf")" "$prefix" "$pf"
      registered+=("$(basename "$pf")  ($(plugin_group_label "$pf"))")
    done
    ok "Cleanup: registered ${#registered[@]} untracked plugin(s) into the log (files kept)"
  fi
  if ((${#registered[@]})); then apm_yabridge_sync; fi

  if state_compatible; then
    local tmp_dup
    state_lock
    tmp_dup=$(mktemp)
    if jq -S '
        . as $root |
        (.plugins | to_entries | [.[].value.files[]? | select(. != null)]) as $all |
        (reduce $all[] as $fp ({}; .[$fp // ""] = ((.[$fp // ""]) + 1))) as $counts |
        .plugins |= with_entries(
          .key as $k |
          .value.files |= [ .[] | select(. != null)
            | . as $fp |
            if ($counts[$fp // ""] // 0) <= 1 then $fp
            else
              (($root.plugins | to_entries | sort_by(.key) | map(select((.value.files // []) | index($fp))) | .[0].key)) as $owner |
              if $k == $owner then $fp else empty end
            end
          ]
        )
      ' "$STATE_FILE" > "$tmp_dup" 2>/dev/null; then
      if ! cmp -s "$tmp_dup" "$STATE_FILE"; then
        mv "$tmp_dup" "$STATE_FILE"
        deduped+=("cross-key duplicate file reference")
        ok "Cleanup: deduplicated a file tracked under several keys (log only)"
      else
        rm -f "$tmp_dup"
      fi
    else
      rm -f "$tmp_dup"
    fi
    state_unlock
  fi

  mkdir -p "$APPS_DIR" 2>/dev/null || true
  while IFS= read -r k; do
    [[ -n $k ]] || continue
    local base f slug
    while IFS=$'\t' read -r base f; do
      [[ -n $base ]] || continue
      [[ -e $base ]] && continue
      slug="$APPS_DIR/$DESKTOP_SLUG-$(basename "${base%.exe}" | tr ' ' '-' | tr -cd '[:alnum:]-').desktop"
      if [[ -f $slug ]]; then
        rm -f "$slug"
        desktops+=("$(basename "$slug")")
      fi
    done <<< "$(state_plugin_standalones "$k" 2>/dev/null)"
  done <<< "$(state_list_keys)"
  ((${#desktops[@]})) && ok "Cleanup: removed ${#desktops[@]} dangling menu entr(y/ies) (exe gone)"

  if ((${#kept[@]} == 0 && ${#registered[@]} == 0 && ${#deduped[@]} == 0 && ${#desktops[@]} == 0)); then
    ok "Cleanup: everything already consistent"
  fi

  if [[ ! -t 1 ]]; then
    jq -nc \
      --argjson kept "$(printf '%s\n' "${kept[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      --argjson registered "$(printf '%s\n' "${registered[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      --argjson desktops "$(printf '%s\n' "${desktops[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      --argjson deduped "$(printf '%s\n' "${deduped[@]:-}" | grep -v '^$' | jq -Rs 'split("\n") | map(select(. != ""))')" \
      '{kept:$kept,registered:$registered,desktops:$desktops,deduped:$deduped}'
  fi
}

empty_quarantine() {
  local -a dirs=( "$(apm_quarantine_root)" )
  local legacy; legacy="$(apm_legacy_quarantine_root)"
  [[ $legacy == "${dirs[0]}" ]] || dirs+=("$legacy")
  local -a reports=()
  local d remains bytes
  for d in "${dirs[@]}"; do
    [[ -d $d ]] || continue
    remains="$(find "$d" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)"
    bytes="$(du -sb -- "$d" 2>/dev/null | awk '{print $1}')" || bytes=0
    if (( remains == 0 )); then
      ok "already empty: $d"
      reports+=("$(jq -nc --arg dir "$d" --argjson removed 0 --argjson bytes "${bytes:-0}" '{dir:$dir,removed:0,bytes:$bytes}')")
      continue
    fi
    rm -rf "$d"/* 2>/dev/null
    rm -rf "$d"/.[!.]* "$d"/..?* 2>/dev/null
    local word=entries; (( remains == 1 )) && word=entry
    ok "quarantine emptied: $d ($remains $word permanently deleted, ${bytes:-0} bytes)"
    reports+=("$(jq -nc --arg dir "$d" --argjson removed "$remains" --argjson bytes "${bytes:-0}" '{dir:$dir,removed:'"$remains"',bytes:'"${bytes:-0}"'}')")
  done
  if [[ ! -t 1 ]]; then
    if ((${#reports[@]} == 0)); then
      jq -nc '{dirs:[]}'
    else
      printf '{"dirs":[%s]}\n' "$(IFS=,; echo "${reports[*]}")"
    fi
  fi
}

suppress_launch_osd() {
  command -v omarchy-shell >/dev/null 2>&1 || return 0
  ( for _ in 1 2 3 4; do sleep 1; omarchy-shell -q osd close >/dev/null 2>&1; done ) &
}


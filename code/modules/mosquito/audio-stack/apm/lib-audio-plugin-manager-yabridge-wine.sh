#!/usr/bin/env bash
# Sourced by lib-audio-plugin-manager-core.sh — yabridge runtime and Wine prefix helpers.

YABRIDGE_SRC="${YABRIDGE_SRC:-$HOME/.local/opt/yabridge-master}"
YABRIDGE_DST="${YABRIDGE_DST:-$HOME/.local/share/yabridge}"
YABRIDGE_URL="${YABRIDGE_URL:-https://github.com/robbert-vdh/yabridge}"
YABRIDGE_STATE="$STATE_DIR/yabridge-driver.json"
YABRIDGE_LOCK="$STATE_DIR/yabridge-driver.lock"
YABRIDGE_LOG="$STATE_DIR/yabridge-build.log"
YABRIDGE_STATEVERSION=1
YABRIDGE_POLL="${YABRIDGE_POLL:-21600}"
# Local patches applied on top of the upstream master checkout after every
# `git reset --hard` (see yabridge-apply-patches). Kept in the repo so a
# deployed copy of this lib still finds them.
YABRIDGE_PATCH_DIR="${YABRIDGE_PATCH_DIR:-$SCRIPT_DIR/patches}"
[[ -d $YABRIDGE_PATCH_DIR ]] || \
  YABRIDGE_PATCH_DIR="$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm/patches"

yabridge_artifacts() {
  printf '%s\n' \
    libyabridge-chainloader-vst2.so libyabridge-chainloader-vst3.so \
    libyabridge-chainloader-clap.so libyabridge-vst2.so libyabridge-vst3.so \
    libyabridge-clap.so yabridge-host.exe yabridge-host.exe.so
}

yabridge_commit() { [[ -f $YABRIDGE_STATE ]] || return 0; jq -r '.commit // ""' "$YABRIDGE_STATE" 2>/dev/null || true; }
yabridge_built_date() { [[ -f $YABRIDGE_STATE ]] || return 0; jq -r '.date // 0' "$YABRIDGE_STATE" 2>/dev/null || true; }
yabridge_checked() { [[ -f $YABRIDGE_STATE ]] || return 0; jq -r '.checked // 0' "$YABRIDGE_STATE" 2>/dev/null || true; }

yabridge_installed() {
  [[ -f "$YABRIDGE_DST/libyabridge-chainloader-vst2.so" ]] || return 1
  local a
  for a in $(yabridge_artifacts); do
    [[ -e "$YABRIDGE_DST/$a" ]] || return 1
  done
  return 0
}

yabridge_patch_files() {
  [[ -d $YABRIDGE_PATCH_DIR ]] || return 0
  find "$YABRIDGE_PATCH_DIR" -maxdepth 1 -type f -name '*.patch' | sort
}

yabridge_patch_id() {
  local f list=()
  while IFS= read -r f; do list+=("$f"); done < <(yabridge_patch_files)
  ((${#list[@]})) || { printf 'none'; return 0; }
  sha256sum "${list[@]}" 2>/dev/null | sha256sum | awk '{print $1}'
}

yabridge_patch_state() {
  [[ -f $YABRIDGE_STATE ]] || { printf 'none'; return 0; }
  jq -r '.patch // "none"' "$YABRIDGE_STATE" 2>/dev/null || printf 'none'
}

# Applies every patch on top of the freshly reset checkout. A patch that no
# longer applies (upstream refactor or the fix got merged) is skipped with a
# warning instead of failing the build; the state still records the current
# patch id so yabridge_ensure doesn't rebuild in a loop. Update or drop the
# patch file when that happens.
yabridge_apply_patches() {
  local f
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    if ! git -C "$YABRIDGE_SRC" apply --check "$f" 2>/dev/null; then
      warn "yabridge: $(basename "$f") no longer applies — building upstream without it"
      continue
    fi
    if git -C "$YABRIDGE_SRC" apply "$f"; then
      ok "yabridge: applied $(basename "$f")"
    else
      warn "yabridge: could not apply $(basename "$f") — building upstream without it"
    fi
  done < <(yabridge_patch_files)
  return 0
}

yabridge_distro_shadowing() {
  [[ -e /usr/bin/yabridge-host.exe || -e /usr/lib/libyabridge-vst2.so ]]
}

yabridge_pin_yabridgectl() {
  local cfg="${YABRIDGE_CFG:-$HOME/.config/yabridgectl/config.toml}"
  mkdir -p "$(dirname "$cfg")" 2>/dev/null || return 0
  [[ -f $cfg ]] || : > "$cfg"
  if ! grep -qF "yabridge_home = \"$YABRIDGE_DST\"" "$cfg" 2>/dev/null && \
     ! grep -qF "yabridge_home = '$YABRIDGE_DST'" "$cfg" 2>/dev/null; then
    local quoted
    quoted="$(printf '%s' "$YABRIDGE_DST" | sed 's/\\/\\\\/g; s/"/\\"/g')"
    {
      printf 'yabridge_home = "%s"\n' "$quoted"
      grep -v "^yabridge_home" "$cfg" || true
    } > "$cfg.tmp" && mv "$cfg.tmp" "$cfg"
  fi
  command -v yabridgectl >/dev/null 2>&1 || return 0
  local d
  while IFS= read -r d; do
    [[ -n $d && ! -d $d ]] || continue
    yabridgectl rm "$d" >/dev/null 2>&1 || true
  done < <(yabridgectl list 2>/dev/null)
  for d in "$VST_VST2" "$VST_VST3" "$VST_CLAP"; do
    mkdir -p "$d"
    yabridgectl list 2>/dev/null | grep -qxF "$d" && continue
    yabridgectl add "$d" >/dev/null 2>&1 || true
  done
}

apm_yabridge_sync() {
  yabridge_pin_yabridgectl
  command -v yabridgectl >/dev/null 2>&1 || return 0
  if yabridgectl sync >/dev/null 2>&1; then
    ok "yabridgectl sync OK"
  else
    warn "yabridgectl sync failed — see $YABRIDGE_LOG"
  fi
}

yabridge_write_state() {
  local commit="$1" checked="${2:-$(date +%s)}" built="${3:-}" patch="${4:-$(yabridge_patch_id)}"
  [[ -n $built ]] || built="$(date +%s)"
  jq -nc --arg commit "$commit" --argjson date "$built" \
    --argjson checked "$checked" --argjson version "$YABRIDGE_STATEVERSION" \
    --arg src "$YABRIDGE_SRC" --arg dst "$YABRIDGE_DST" --arg patch "$patch" \
    '{version:$version, commit:$commit, date:$date, checked:$checked, src:$src, dst:$dst, patch:$patch}' \
    > "$YABRIDGE_STATE"
}

yabridge_touch_check() {
  [[ -f $YABRIDGE_STATE ]] || return 0
  jq --argjson checked "$(date +%s)" '.checked = $checked' "$YABRIDGE_STATE" > "$YABRIDGE_STATE.tmp" \
    && mv "$YABRIDGE_STATE.tmp" "$YABRIDGE_STATE"
}

yabridge_build() {
  local ok=1
  local build_prefix="${YABRIDGE_BUILD_PREFIX:-${XDG_CACHE_HOME:-$HOME/.cache}/mosquito-audio-plugin-manager/yabridge-build-prefix}"
  exec 9>"$YABRIDGE_LOCK"
  if ! flock -w 10 9; then
    if ! pgrep -x meson >/dev/null 2>&1 && ! pgrep -x ninja >/dev/null 2>&1; then
      WINEPREFIX="$build_prefix" wineserver -k >/dev/null 2>&1 || true
      flock -w 10 9 || { warn "yabridge: build lock is held — skipping."; return 1; }
    else
      warn "yabridge: another build is running — skipping."
      return 1
    fi
  fi

  msg "yabridge: syncing master ($YABRIDGE_URL)"
  if [[ ! -d "$YABRIDGE_SRC/.git" ]]; then
    mkdir -p "$(dirname "$YABRIDGE_SRC")"
    git clone --depth 1 --branch master "$YABRIDGE_URL" "$YABRIDGE_SRC" >>"$YABRIDGE_LOG" 2>&1 || {
      err "yabridge: could not clone the repository"; ok=0; }
  else
    git -C "$YABRIDGE_SRC" fetch origin master --depth 1 >>"$YABRIDGE_LOG" 2>&1 && \
      git -C "$YABRIDGE_SRC" reset --hard FETCH_HEAD >>"$YABRIDGE_LOG" 2>&1 || {
      warn "yabridge: could not refresh the clone — building what we have"; }
  fi

  local commit patch_id
  commit="$(git -C "$YABRIDGE_SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
  patch_id="$(yabridge_patch_id)"
  if [[ $ok == 1 && $(yabridge_commit) == "$commit" && $(yabridge_patch_state) == "$patch_id" ]] && yabridge_installed; then
    ok "yabridge: already built at $commit"
    yabridge_write_state "$commit" "$(date +%s)" "" "$patch_id"
    return 0
  fi

  [[ $ok == 1 ]] && yabridge_apply_patches

  if [[ $ok == 1 ]]; then
    msg "yabridge: building master ($commit) — this takes a couple of minutes the first time"
    if ! command -v meson >/dev/null 2>&1 || ! command -v ninja >/dev/null 2>&1; then
      msg "yabridge: installing the build tools (meson, ninja)"
      if declare -F mq_sudo >/dev/null 2>&1 && \
         mq_sudo pacman -S --needed --noconfirm meson ninja >>"$YABRIDGE_LOG" 2>&1; then
        ok "yabridge: build tools installed"
      else
        err "yabridge: meson and ninja are required to build yabridge (sudo pacman -S meson ninja)"
        return 1
      fi
    fi
    mkdir -p "$YABRIDGE_DST"
    rm -rf "$YABRIDGE_SRC/build"
    if ( cd "$YABRIDGE_SRC" && \
         WINEPREFIX="$build_prefix" WINEDLLOVERRIDES='mscoree,mshtml=' \
         meson setup build --buildtype=release --cross-file=cross-wine.conf \
           --unity=on --unity-size=1000 >>"$YABRIDGE_LOG" 2>&1 && \
         WINEPREFIX="$build_prefix" WINEDLLOVERRIDES='mscoree,mshtml=' \
         ninja -C build >>"$YABRIDGE_LOG" 2>&1 ); then
      WINEPREFIX="$build_prefix" wineserver -k >/dev/null 2>&1 || true
      ok "yabridge: build finished"
    else
      WINEPREFIX="$build_prefix" wineserver -k >/dev/null 2>&1 || true
      err "yabridge: build failed — see $YABRIDGE_LOG"
      return 1
    fi
  fi

  msg "yabridge: installing into $YABRIDGE_DST"
  local a
  for a in $(yabridge_artifacts); do
    cp -af "$YABRIDGE_SRC/build/$a" "$YABRIDGE_DST/" 2>/dev/null || { err "yabridge: missing artifact $a"; ok=0; }
  done
  chmod 755 "$YABRIDGE_DST"/libyabridge-*.so "$YABRIDGE_DST"/*.exe "$YABRIDGE_DST"/*.exe.so 2>/dev/null
  if [[ $ok == 1 ]]; then
    yabridge_pin_yabridgectl
    ok "yabridge: installed master revision ${commit:0:8}"
    yabridge_write_state "$commit" "$(date +%s)" "" "$patch_id"
    return 0
  fi
  return 1
}

yabridge_ensure() {
  local force="${1:-}"
  if yabridge_distro_shadowing; then
    warn "yabridge: the distro package shadows the fixed build at $YABRIDGE_DST"
    warn "  remove it: sudo pacman -R yabridge   (yabridgectl can stay)"
  fi
  [[ -n $STATE_DIR && -d $STATE_DIR ]] || return 0
  command -v git >/dev/null 2>&1 || { warn "yabridge: git is required to track master"; return 0; }

  yabridge_pin_yabridgectl

  if [[ $force != force ]]; then
    local now; now="$(date +%s)"
    local last; last="$(yabridge_checked)"
    if (( now - last < YABRIDGE_POLL )); then
      if yabridge_installed && [[ $(yabridge_patch_state) == "$(yabridge_patch_id)" ]]; then return 0; fi
    fi
  fi

  local head
  head="$(git ls-remote "$YABRIDGE_URL" refs/heads/master 2>/dev/null | awk '{print $1}')"
  if [[ -z $head ]]; then
    if yabridge_installed && [[ $(yabridge_patch_state) == "$(yabridge_patch_id)" ]]; then return 0; fi
    warn "yabridge: could not reach GitHub — rebuilding from the local clone"
    head="$(git -C "$YABRIDGE_SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
    [[ $head == unknown || $(yabridge_commit) != "$head" || $(yabridge_patch_state) != "$(yabridge_patch_id)" ]] || return 0
  fi
  if [[ $(yabridge_commit) == "$head" && $(yabridge_patch_state) == "$(yabridge_patch_id)" ]] && yabridge_installed; then
    yabridge_touch_check
    ok "yabridge: master is current ($(printf '%s' "${head:0:8}"))"
    return 0
  fi

  yabridge_build || return 1
  yabridge_pin_yabridgectl
  return 0
}

yabridge_state_json() {
  local commit built_date distro="no"
  commit="$(yabridge_commit)"
  built_date="$(yabridge_built_date)"
  yabridge_distro_shadowing && distro="yes"
  jq -nc --arg dir "$YABRIDGE_DST" --arg commit "$commit" --arg built "$built_date" \
    --arg installed "$(yabridge_installed && echo yes || echo no)" --arg distro "$distro" \
    '{dir:$dir, commit:$commit, built:$built, installed:$installed, distro:$distro}'
}

purge_aax() {
  local pf root n=0
  local -A seen=()
  local -a prefixes=("${WINE_PREFIXES[@]:-}" "$(default_prefix)" \
    "$HOME/.wine" "$HOME/.wine-ableton" "$HOME/.wine-vst")
  for pf in "${prefixes[@]}"; do
    [[ -n $pf && -z ${seen[$pf]:-} ]] || continue
    seen[$pf]=1
    [[ -d $pf/drive_c ]] || continue
    for root in "$pf/drive_c/Program Files/Common Files/Avid/Audio/Plug-Ins" \
                "$pf/drive_c/Program Files (x86)/Common Files/Avid/Audio/Plug-Ins"; do
      [[ -d $root ]] || continue
      if rm -rf "$root" 2>/dev/null; then
        n=$((n + 1))
        rmdir "$(dirname "$root")" "$(dirname "$(dirname "$root")")" 2>/dev/null || true
      else
        warn "could not remove AAX folder: $root"
      fi
    done
  done
  if ((n)); then ok "AAX components removed (no Pro Tools)"; fi
  return 0
}

post_install() {
  local defer_sync="${1:-${APM_DEFER_SYNC:-}}"
  if [[ $defer_sync != defer-sync && $defer_sync != 1 ]]; then
    purge_aax
    apm_clean_shared_leftovers
    apm_fix_xln_vst3_path
    if ! yabridge_ensure force; then
      warn "yabridge: runtime not installed — the plugin is in the shared folder but no DAW will load it until this is fixed (see $YABRIDGE_LOG)"
    fi
    local pf
    for pf in "${WINE_PREFIXES[@]:-}"; do
      fix_sonible_runtime_deps "$pf"
    done
    fix_sonible_runtime_deps "$(default_prefix)"
  fi

  if [[ $defer_sync != defer-sync && $defer_sync != 1 ]]; then
    apm_yabridge_sync
  fi
  return 0
}

apm_shortcuts_snapshot() {
  local prefix="$1" d
  {
    for d in "$prefix"/drive_c/users/*/Desktop "$HOME/Desktop"; do
      [[ -d $d ]] || continue
      find -L "$d" -maxdepth 1 -type f \
        \( -iname '*.lnk' -o -iname '*.desktop' -o -iname '*.url' \) -printf '%p\n' 2>/dev/null
    done
    for d in "$prefix"/drive_c/users/*/AppData/Roaming/Microsoft/Windows/'Start Menu' \
             "$prefix"/drive_c/ProgramData/Microsoft/Windows/'Start Menu'; do
      [[ -d $d ]] || continue
      find -L "$d" -type f \
        \( -iname '*.lnk' -o -iname '*.desktop' -o -iname '*.url' \) -printf '%p\n' 2>/dev/null
    done
  } | sort -u
}

apm_remove_new_shortcuts() {
  local prefix="$1" before="$2" after="$3" f d
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    if rm -f -- "$f"; then
      ok "installer shortcut removed: $(basename "$f")"
    else
      warn "could not remove installer shortcut: $f"
    fi
  done < <(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") 2>/dev/null)
  for d in "$prefix"/drive_c/users/*/AppData/Roaming/Microsoft/Windows/'Start Menu' \
           "$prefix"/drive_c/ProgramData/Microsoft/Windows/'Start Menu'; do
    [[ -d $d ]] || continue
    find "$d" -mindepth 2 -type d -empty -delete 2>/dev/null || true
  done
}

hide_wine_menu_entries() {
  local pfx="${1:-}" line n=0
  [[ -n $pfx ]] || return 0
  declare -F mosquitomarchy_wine_menu_remove_for_prefix >/dev/null || return 0
  while IFS= read -r line; do
    n=$((n + 1)); ok "hid launcher entry: ${line#removed }"
  done < <(mosquitomarchy_wine_menu_remove_for_prefix "$pfx")
  mosquitomarchy_wine_menu_sweep
  return 0
}

wine_source_of() {
  local base="${1##*/}" lower="${1##*/}"
  lower="${lower,,}"
  _wine_source_index
  local hit="${_WINE_SOURCE_INDEX[$lower]:-}"
  [[ -n $hit ]] && { printf '%s\n' "$hit"; return 0; }
  return 1
}

wine_owner_prefix_of(){
  local src="$1" prefix real
  [[ -n $src ]] || return 1
  prefix="${src%%/drive_c/*}"
  [[ $prefix != "$src" ]] || return 1
  real="$(readlink -f "$src" 2>/dev/null || printf '%s' "$src")"
  [[ $real == "$prefix/drive_c/"* ]] || return 1
  printf '%s\n' "$prefix"
}

declare -A _WINE_SOURCE_INDEX=()
_WINE_SOURCE_INDEX_READY=""
_wine_source_index(){
  [[ -n $_WINE_SOURCE_INDEX_READY ]] && return 0
  _WINE_SOURCE_INDEX_READY=1
  local p f base lower
  for p in "${WINE_PREFIXES[@]}"; do
    [[ -d $p ]] || continue
    while IFS= read -r f; do
      [[ -n $f ]] || continue
      base="${f##*/}"
      [[ $base == *.orig ]] && continue
      case "${base,,}" in
        *.dll|*.vst3|*.clap|*.so) ;;
        *) continue ;;
      esac
      lower="${base,,}"
      [[ -n ${_WINE_SOURCE_INDEX[$lower]:-} ]] && continue
      _WINE_SOURCE_INDEX[$lower]="$f"
    done < <(find -L "$p/drive_c/Program Files" "$p/drive_c/Program Files (x86)" \
      -type f \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' -o -iname '*.so' \) \
      2>/dev/null)
  done
  return 0
}

_WINE_PROGRAM_FOLDERS_CACHED=""
WINE_PROGRAM_FOLDERS=()
wine_program_folders() {
  if [[ -z $_WINE_PROGRAM_FOLDERS_CACHED ]]; then
    WINE_PROGRAM_FOLDERS=()
    local d
    while IFS= read -r d; do [[ -n $d ]] && WINE_PROGRAM_FOLDERS+=("$d"); done < <(scan_wine_programs)
    _WINE_PROGRAM_FOLDERS_CACHED=1
  fi
  if ((${#WINE_PROGRAM_FOLDERS[@]})); then
    printf '%s\n' "${WINE_PROGRAM_FOLDERS[@]}"
  fi
  return 0
}

wine_parent_map() {
  _wine_source_index
  local value src parent plug_stem plug_mtime fm diff plug_vendor plug_vendor_lc wf_base
  local -a folders=()
  local wf
  while IFS= read -r wf; do [[ -n $wf ]] && folders+=("$wf"); done < <(wine_program_folders)
  local -A dat_text=() folder_mtime=()
  for wf in "${folders[@]}"; do
    dat_text["$wf"]="$(tr -d '\0' < "$wf/unins000.dat" 2>/dev/null || true)"
    folder_mtime["$wf"]="$(stat -c %Y "$wf/unins000.exe" 2>/dev/null || stat -c %Y "$wf" 2>/dev/null || echo 0)"
  done

  while IFS= read -r value; do
    [[ -n $value ]] || continue
    local key="${value##*/}"; key="${key,,}"
    src="${_WINE_SOURCE_INDEX[$key]:-}"
    parent=""
    if [[ -n $src ]]; then
      for wf in "${folders[@]}"; do
        case "$src" in "$wf"/*) parent="win:$wf"; break ;; esac
      done
    fi
    if [[ -z $parent && -n $src ]]; then
      plug_stem="${src##*/}"; plug_stem="${plug_stem%%.*}"
      plug_mtime="$(stat -c %Y "$src" 2>/dev/null || echo 0)"
      for wf in "${folders[@]}"; do
        [[ -n $plug_stem && ${dat_text[$wf]} == *"${plug_stem}"* ]] && { parent="win:$wf"; break; }
        fm="${folder_mtime[$wf]}"
        diff=$(( plug_mtime > fm ? plug_mtime - fm : fm - plug_mtime ))
        (( plug_mtime > 0 && fm > 0 && diff < 3600 )) && { parent="win:$wf"; break; }
      done
    fi
    if [[ -z $parent && -n $src ]]; then
      plug_vendor="${src%/*}"; plug_vendor="${plug_vendor##*/}"; plug_vendor="${plug_vendor,,}"
      for wf in "${folders[@]}"; do
        wf_base="${wf##*/}"; wf_base="${wf_base,,}"
        [[ -n $plug_vendor && $wf_base == "$plug_vendor"* ]] && { parent="win:$wf"; break; }
      done
    fi
    printf '%s\t%s\n' "$value" "$parent"
  done
}

wine_program_parent_of() {
  local src wf dat plug_stem plug_mtime fm diff plug_vendor plug_vendor_lc wf_base key
  _wine_source_index
  key="${1##*/}"; key="${key,,}"
  src="${_WINE_SOURCE_INDEX[$key]:-}"
  [[ -n $src ]] || return 0
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    case "$src" in "$wf"/*) printf 'win:%s\n' "$wf"; return 0 ;; esac
  done < <(wine_program_folders)
  plug_stem="$(basename "$src")"; plug_stem="${plug_stem%%.*}"
  plug_mtime="$(stat -c %Y "$src" 2>/dev/null || echo 0)"
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    dat="$wf/unins000.dat"
    if [[ -f $dat ]] && tr -d '\0' < "$dat" 2>/dev/null | grep -qiF "${plug_stem}"; then
      printf 'win:%s\n' "$wf"; return 0
    fi
    fm="$(stat -c %Y "$wf/unins000.exe" 2>/dev/null || stat -c %Y "$wf" 2>/dev/null || echo 0)"
    diff=$(( plug_mtime > fm ? plug_mtime - fm : fm - plug_mtime ))
    if (( plug_mtime > 0 && fm > 0 && diff < 3600 )); then
      printf 'win:%s\n' "$wf"; return 0
    fi
  done < <(wine_program_folders)
  plug_vendor="$(basename "$(dirname "$src")")"
  plug_vendor_lc="${plug_vendor,,}"
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    wf_base="$(basename "$wf")"
    if [[ "${wf_base,,}" == "$plug_vendor_lc" ]]; then
      printf 'win:%s\n' "$wf"; return 0
    fi
  done < <(wine_program_folders)
  return 0
}

wine_program_rows_json() {
  local wf
  while IFS= read -r wf; do
    [[ -n $wf ]] || continue
    jq -nc --arg display "$(basename "$wf")" --arg value "win:$wf" \
      '{display:$display,value:$value,kind:"folder",parent:""}'
  done < <(wine_program_folders)
}


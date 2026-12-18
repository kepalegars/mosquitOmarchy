#!/usr/bin/env bash
# Sourced by lib-audio-plugin-manager-core.sh — plugin/native scanning, metadata and grouping.

is_uninstaller() {
  local b="${1,,}"
  [[ $b == unins* || $b == uninstall* || $b == *unins000* || $b == uninstaller* ]]
}

standalone_slug(){
  local base="${1##*/}" stem
  stem="$(printf '%s' "$base" | sed 's/\.[eE][xX][eE]$//')"
  printf '%s/%s-%s.desktop' "$APPS_DIR" "$DESKTOP_SLUG" \
    "$(printf '%s' "$stem" | tr ' ' '-' | tr -cd '[:alnum:]-')"
}

standalone_icon_warm(){ standalone_icon_for "$1" >/dev/null; }

toggle_executable_menu(){
  local exe="$1" base stem slug icon
  if is_plugin_manager_exe "$exe"; then
    warn "plugin managers are opened from \"Launch a standalone executable\", where what they install is tracked — no menu entry"
    return 1
  fi
  base="${exe##*/}"
  stem="$(printf '%s' "$base" | sed 's/\.[eE][xX][eE]$//')"
  mkdir -p "$APPS_DIR"
  slug="$(standalone_slug "$exe")"
  if [[ -f $slug ]]; then
    rm -f "$slug"
    printf 'hidden: %s\n' "$stem"
    return 0
  fi
  icon="$(standalone_icon_for "$exe")"
  cat > "$slug" <<EOF
[Desktop Entry]
Name=$stem
Comment=VST standalone (managed by mosquito Audio Plugin Manager)
Exec=uwsm app -- mosquito-audio-plugin-manager launch "$exe"
Icon=$icon
Terminal=false
Type=Application
Categories=AudioVideo;Audio;
StartupNotify=false
EOF
  printf 'shown in menu: %s\n' "$stem"
}

standalone_icon_for() {
  local exe="$1" name stem out cache src
  name="$(basename "$exe")"; stem="${name%.exe}"
  cache="$HOME/.local/share/icons/audio-plugin-manager"
  mkdir -p "$cache" 2>/dev/null || true
  out="$cache/${stem// /-}.png"
  if [[ -s $out ]]; then printf '%s' "$out"; return 0; fi

  src=""
  local cand exe_dir vendor
  exe_dir="$(dirname "$exe")"
  vendor="$(basename "$(dirname "$exe_dir")")"
  for cand in \
      "$exe_dir/PlugIn.ico" "$exe_dir/Plugin.ico" "$exe_dir"/*.ico \
      "$(dirname "$exe_dir")/PlugIn.ico" "$(dirname "$exe_dir")"/*.ico \
      "$VST_VST3/$vendor/PlugIn.ico" "$VST_VST3/$vendor/Plugin.ico" \
      "$VST_VST2/$vendor/PlugIn.ico" \
      "$VST_CLAP/$vendor/PlugIn.ico" "$VST_VST3/$vendor"/*.ico; do
    [[ -f $cand ]] || continue
    src="$cand"; break
  done
  if [[ -n $src && -f $src ]] && command -v convert >/dev/null 2>&1; then
    if convert "$src[0]" -resize 128x128 "$out" 2>/dev/null && [[ -s $out ]]; then
      cp -f "$out" "$cache/${stem// /-}-64.png" 2>/dev/null || true
      printf '%s' "$out"
      return 0
    fi
  fi
  fallback_music_note
}

fallback_music_note() {
  local cache="$HOME/.local/share/icons/audio-plugin-manager"
  local out="$cache/audio-plugin-manager-placeholder.png"
  if [[ -s $out ]]; then printf '%s' "$out"; return 0; fi
  mkdir -p "$cache" 2>/dev/null || true
  if command -v convert >/dev/null 2>&1; then
    local font=""
    font="$(convert -list font 2>/dev/null | sed -n 's/^  Font: //p' | head -1)"
    if [[ -z $font ]]; then
      font="$(fc-match monospace --format '%{family[0]}' 2>/dev/null || true)"
    fi
    if [[ -n $font ]]; then
      convert -size 128x128 xc:none \
        -fill '#c678dd' -font "$font" -pointsize 104 \
        -gravity center -annotate +0-6 $'\u266b' "$out" 2>/dev/null || true
      if [[ -s $out ]]; then
        cp -f "$out" "$cache/audio-plugin-manager-placeholder-64.png" 2>/dev/null || true
        printf '%s' "$out"
        return 0
      fi
    fi
  fi
  printf '%s' "audio-headphones"
}

sort_mode_for_page(){
  local page="${1:-plugins}" f line
  f="$PREFS_FILE.sort"
  [[ -r $f ]] || { printf '%s\n' "vendor"; return 0; }
  while IFS= read -r line; do
    [[ $line == "$page|"* ]] || continue
    printf '%s\n' "${line#*|}"
    return 0
  done < "$f"
  printf '%s\n' "vendor"
}

save_sort_for_page(){
  local page="${1:-plugins}" mode="${2:-vendor}" f line
  f="$PREFS_FILE.sort"
  mkdir -p "$(dirname "$f")" 2>/dev/null || true
  local tmp="$f.tmp.$$"
  : > "$tmp"
  if [[ -r $f ]]; then
    while IFS= read -r line; do
      [[ -n $line ]] || continue
      [[ $line == "$page|"* ]] && continue
      printf '%s\n' "$line" >> "$tmp"
    done < "$f"
  fi
  printf '%s|%s\n' "$page" "$mode" >> "$tmp"
  mv -f "$tmp" "$f"
  PLUGIN_SORT_MODE="$mode"
}

apply_page_sort(){
  PLUGIN_SORT_MODE="$(sort_mode_for_page "${1:-plugins}")"
}

is_native_win_app() {
  local b="${1,,}" stem
  b="$(basename "$b")"
  stem="${b%.exe}"
  case "$stem" in
    iexplore|iexplorer|wmplayer|wordpad|write|notepad|mspaint|calc|magnify|osk|cmd|powershell|pwsh|regedit|explorer|rundll32|taskmgr|control|cmd.exe|\
    *witch*|*edge*|*webview2*|*copilot*|*guitarpro*|guitar*pro*|gp[0-9]*|crashpad*|unins[0-9]*|\
    *" plugin scanner"*|*"plugin scanner"*|*pluginscanner*|*plugin_scanner*|*_helper.exe|*" helper.exe")
      return 0 ;;
  esac
  return 1
}

is_runtime_dep_dll() {
  local low
  low="${1##*/}"
  low="${low,,}"
  case "$low" in
    sonible_*.dll|iz*.dll|*onnx*.dll|*openxr*.dll|*openal32.dll|*msvcp*.dll|*vcruntime*.dll|\
    *vc_redist*.dll|*api-ms-win-*.dll|*ucrtbase.dll|*crashpad*.dll|*libmmd.dll|\
    *mfc*.dll|*concrt*.dll|*vcomp*.dll|*firewall*.dll) return 0 ;;
  esac
  return 1
}

scan_plugins() {
  local f ext base
  find "$VST_VST2" "$VST_VST3" "$VST_CLAP" \
    -type f \( \
    -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \
    -o -iname '*.dll.hidden' -o -iname '*.vst3.hidden' -o -iname '*.clap.hidden' \
    \) 2>/dev/null | while IFS= read -r f; do
    is_runtime_dep_dll "$f" && continue
    base="${f%.hidden}"
    ext="${base##*.}"; ext="${ext,,}"
    case "$ext" in
      dll)   printf '%s\tvst2\n' "$f" ;;
      vst3|clap)
        file -b "$base" 2>/dev/null | grep -q '^ELF ' && continue
        printf '%s\t%s\n' "$f" "$ext" ;;
    esac  done
  return 0
}

scan_wine_programs() {
  local p d
  for p in "${WINE_PREFIXES[@]}"; do
    for d in "$p/drive_c/Program Files"/* "$p/drive_c/Program Files (x86)"/*; do
      [[ -d "$d" ]] || continue
      find "$d" -maxdepth 1 -type f \( -iname 'unins*.exe' -o -iname 'uninstall*.exe' \) \
        2>/dev/null | grep -q . || continue
      wine_program_folder_dead "$d" && continue
      printf '%s\n' "$d"
    done
  done
}

wine_program_folder_dead() {
  local f base
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    base="$(basename "$f")"
    case "$base" in
      unins*.exe|unins*.dat|uninst*.exe|uninst*.dat|*.log|desktop.ini) continue ;;
    esac
    return 1 # still holds real payload
  done < <(find "$1" -type f 2>/dev/null)
  return 0
}

plugin_rel() {
  local f="$1" d
  for d in "vst:$VST_VST2" "vst3:$VST_VST3" "clap:$VST_CLAP" \
           "vst:$HOME/.vst" "vst3:$HOME/.vst3" "clap:$HOME/.clap" "lv2:$HOME/.lv2"; do
    case "$f" in
      "${d#*:}"/*) printf '%s/%s\n' "${d%%:*}" "${f#"${d#*:}"/}"; return 0 ;;
    esac
  done
  printf '%s\n' "$f"
}

plugin_is_managed() {
  case "$1" in
    "$VST_VST2"/*|"$VST_VST3"/*|"$VST_CLAP"/*) return 0 ;;
  esac
  return 1
}

plugin_label() {
  local rel
  rel="$(plugin_rel "$1")"
  printf '%s\n' "${rel%/*}"
}

plugin_group_label() {
  local f="$1" rel
  rel="$(plugin_label "$f")"
  case "$rel" in
    vst/*|vst3/*|clap/*) rel="${rel#*/}" ;;
  esac
  printf '%s\n' "${rel:-/}"
}

plugin_key() {
  local f="$1" rel base
  f="${f%.hidden}"
  if ! plugin_is_managed "$f"; then
    base="$(basename "$f")"; base="${base%.*}"
    printf 'native/%s\n' "$base"
    return 0
  fi
  rel="$(plugin_rel "$f")"
  case "$rel" in
    *.vst3/*) rel="${rel%%.vst3/*}.vst3" ;;
    *.clap/*)  rel="${rel%%.clap/*}.clap" ;;
  esac
  base="$(basename "$rel")"; base="${base%.*}"
  case "$rel" in
    vst/*|vst3/*|clap/*) rel="${rel#*/}" ;;
  esac
  case "$rel" in
    */*) printf '%s\n' "${rel%/*}/$base" ;;
    *)   printf '%s\n' "$base" ;;
  esac
}


APM_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

apm_resolve_known_plugins_file() {
  local c
  for c in "${APM_KNOWN_PLUGINS_FILE:-}" "$APM_DIR/known-plugins.tsv" \
           "$HOME/.local/bin/known-plugins.tsv" \
           "$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm/known-plugins.tsv"; do
    [[ -n $c && -r $c ]] && { printf '%s\n' "$c"; return 0; }
  done
  return 1
}
KNOWN_PLUGINS_FILE="$(apm_resolve_known_plugins_file || true)"
KNOWN_PLUGINS_TABLE_MISSING=false
[[ -n $KNOWN_PLUGINS_FILE ]] || KNOWN_PLUGINS_TABLE_MISSING=true

recommended_prefix_for_plugins() {
  if [[ $KNOWN_PLUGINS_TABLE_MISSING == true ]]; then
    printf 'audio-plugin-manager: known-plugins.tsv not found next to %s nor in the checkout; no plugin will be recognised\n' "$APM_DIR" >&2
    return 0
  fi
  [[ -r $KNOWN_PLUGINS_FILE ]] || return 0
  local line
  while IFS= read -r line; do
    [[ -n $line ]] || continue
    case "$line" in '#'*) continue ;; esac
    printf '%s\n' "$line"
  done < "$KNOWN_PLUGINS_FILE"
}

apm_clean_shared_leftovers() {
  local root f
  for root in "$VST_VST2" "$VST_VST3" "$VST_CLAP"; do
    [[ -d $root ]] || continue
    while IFS= read -r -d '' f; do
      rm -f -- "$f" && ok "Windows folder metadata removed: $(plugin_rel "$f")"
    done < <(find "$root" -mindepth 2 -maxdepth 2 -type f \
      \( -iname 'desktop.ini' -o -iname 'PlugIn.ico' \) -print0 2>/dev/null)
  done
  return 0
}

is_redistributable_runtime(){
  case "${1,,}" in
    mfc*|msvcr*.dll|msvcp*.dll|vcruntime*.dll|ucrtbase.dll|msvcp*.dll|api-ms-win-*|    concrt*.dll|d3dcompiler_*.dll|dxil.dll|directx*.dll|*.ocx|comdlg32.dll|    gdi*.dll|ole*.dll|comctl*.dll|msvcp*.dll) return 0 ;;
  esac
  return 1
}

dll_exports_plugin_entry() {
  local f="$1"
  [[ -f $f ]] || return 1
  command -v objdump >/dev/null 2>&1 || return 0
  objdump -p "$f" 2>/dev/null \
    | grep -qE '(VSTPluginMain|GetPluginFactory|GetEffectProcessorFactory)'
}

known_plugin_record() {
  local f="$1" low row pat
  low="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
  while IFS='|' read -r pat _; do
    [[ -n $pat ]] || continue
    case "$low" in
      *"$pat"*)
        recommended_prefix_for_plugins |
        awk -F'|' -v want="$pat" '$1==want{print; exit}'
        return 0 ;;
    esac
  done < <(recommended_prefix_for_plugins)
  return 1
}

known_plugin_field() {
  local rec="$1" n="$2"
  [[ -n $rec && -n $n ]] || return 1
  printf '%s' "$rec" | awk -F'|' -v n="$n" '{ print $n; exit }'
}

recommended_runtime_for() {
  local rec
  rec="$(known_plugin_record "$1" 2>/dev/null)" || return 1
  known_plugin_field "$rec" 3
}

known_plugin_needs32() {
  local rec
  rec="$(known_plugin_record "$1" 2>/dev/null)" || return 1
  known_plugin_field "$rec" 4
}

recommended_prefix_for() {
  local rec pfx
  rec="$(known_plugin_record "$1" 2>/dev/null)" || return 1
  pfx="$(known_plugin_field "$rec" 2)"
  [[ -n $pfx ]] || return 1
  case "$pfx" in
    /*) printf '%s\n' "$pfx" ;;
    *)  printf '%s/%s\n' "$HOME" "$pfx" ;;
  esac
}

is_known_plugin() {
  recommended_prefix_for "$1" >/dev/null 2>&1 && return 0
  is_sonible_installer "$1" && return 0
  return 1
}

list_shared_plugin_files() {
  local f
  while IFS= read -r f; do
    [[ -n $f ]] || continue
    is_runtime_dep_dll "$f" && continue
    printf '%s\n' "$f"
  done < <(find "$VST_VST2" "$VST_VST3" "$VST_CLAP" \
    -type f \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \) \
    -printf '%p\n' 2>/dev/null | sort)
}

list_prefix_plugin_files() {
  local prefix="$1" base link
  [[ -d $prefix/drive_c ]] || return 0
  {
    find "$prefix/drive_c" \
      -type f \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \) \
      -printf '%p\n' 2>/dev/null
    for base in "$prefix/drive_c/ProgramData" \
                "$prefix/drive_c/Program Files" \
                "$prefix/drive_c/Program Files (x86)"; do
      [[ -d $base ]] || continue
      while IFS= read -r -d '' link; do
        local target
        target="$(readlink -f "$link" 2>/dev/null || true)"
        [[ -n $target && $target != / && $target != "$prefix/drive_c" ]] || continue
        find -L "$link" -maxdepth 12 -type f \
          \( -iname '*.dll' -o -iname '*.vst3' -o -iname '*.clap' \) \
          -printf '%p\n' 2>/dev/null
      done < <(find "$base" -mindepth 1 -maxdepth 1 -type l -print0 2>/dev/null)
    done
  } | sort -u
}

apm_drive_alias_log() { printf '%s/drive-aliases.log' "$APM_CONFIG_DIR"; }

apm_drive_mount_source() {
  local target="$1" real src
  real="$(readlink -f "$target" 2>/dev/null || true)"
  [[ -n $real ]] || real="$target"
  command -v findmnt >/dev/null 2>&1 || return 0
  src="$(findmnt -n -o SOURCE --target "$real" 2>/dev/null | head -1)"
  printf '%s\n' "${src%%[*}"
}

apm_letter_referenced() {
  local prefix="$1" letter="$2" f
  local -a files=("$prefix/system.reg" "$prefix/user.reg" "$STATE_FILE")
  for f in "${files[@]}"; do
    [[ -f $f ]] || continue
    grep -qiE "(^|[^[:alnum:]])${letter}:\\\\" "$f" 2>/dev/null && return 0
  done
  return 1
}

apm_drive_alias_rows() {
  local prefix="$1" dd
  dd="$prefix/dosdevices"
  [[ -d $dd ]] || return 0
  local -A group=() remove=()
  local p l t real dev keeper best rank other
  local -a letters
  for p in "$dd"/[a-z]:; do
    [[ -L $p ]] || continue
    l="${p##*/}"; l="${l%:}"
    case "$l" in c|z) continue ;; esac
    if [[ ! -e $p ]]; then
      remove["$p"]="target is missing"
      continue
    fi
    real="$(readlink -f "$p" 2>/dev/null || true)"
    [[ -n $real ]] || { remove["$p"]="target is missing"; continue; }
    group["$real"]+=" $l"
  done
  for t in "${!group[@]}"; do
    read -r -a letters <<< "${group[$t]}"
    ((${#letters[@]} > 1)) || continue
    dev="$(apm_drive_mount_source "$t")"
    keeper=""; best=99
    for l in "${letters[@]}"; do
      rank=3
      [[ -L "$dd/$l::" && -e "$dd/$l::" ]] && rank=2
      if [[ -n $dev && -L "$dd/$l::" && -e "$dd/$l::" && \
            "$(readlink -f "$dd/$l::" 2>/dev/null)" == "$dev" ]]; then
        rank=1
      fi
      apm_letter_referenced "$prefix" "$l" && rank=0
      if (( rank < best )) || { (( rank == best )) && [[ $l < $keeper ]]; }; then
        best=$rank; keeper=$l
      fi
    done
    for l in "${letters[@]}"; do
      [[ $l == "$keeper" ]] && continue
      apm_letter_referenced "$prefix" "$l" && continue
      remove["$dd/$l:"]="duplicate of ${keeper^^}:"
      [[ -L "$dd/$l::" ]] && remove["$dd/$l::"]="duplicate of ${keeper^^}:"
    done
  done
  for p in "${!remove[@]}"; do
    printf '%s|%s\n' "$p" "${remove[$p]}"
  done | sort
}

apm_prefix_busy() {
  local prefix="$1" pid
  command -v pgrep >/dev/null 2>&1 || return 1
  for pid in $(pgrep -x wineserver 2>/dev/null); do
    [[ -r /proc/$pid/environ ]] || continue
    cat "/proc/$pid/environ" 2>/dev/null | tr '\0' '\n' | grep -qx "WINEPREFIX=$prefix" && return 0
  done
  return 1
}

apm_prefix_clients() {
  local prefix="$1" pid comm envfile
  while IFS= read -r envfile; do
    [[ -n $envfile ]] || continue
    pid="${envfile#/proc/}"; pid="${pid%/environ}"
    [[ $pid == "$$" ]] && continue
    comm="$(cat "/proc/$pid/comm" 2>/dev/null || true)"
    case "${comm,,}" in
      wineserver|services.exe|winedevice.exe|plugplay.exe|svchost.exe|rpcss.exe|explorer.exe|conhost.exe|wineboot.exe) continue ;;
    esac
    printf '%s\n' "$pid"
  done < <(grep -laF "WINEPREFIX=$prefix" /proc/[0-9]*/environ 2>/dev/null)
}

apm_prefix_blocked() { [[ -n "$(apm_prefix_clients "$1")" ]]; }

apm_prefix_release_idle() {
  local prefix="$1" pid n=0
  apm_prefix_blocked "$prefix" && return 1
  for pid in $(pgrep -x wineserver 2>/dev/null); do
    [[ -r /proc/$pid/environ ]] || continue
    if cat "/proc/$pid/environ" 2>/dev/null | tr '\0' '\n' | grep -qx "WINEPREFIX=$prefix"; then
      kill -TERM "$pid" 2>/dev/null || true
      n=$((n + 1))
    fi
  done
  (( n )) || return 0
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    apm_prefix_busy "$prefix" || return 0
    sleep 0.2
  done
  return 1
}

apm_prune_drive_aliases() {
  local prefix="$1" apply="${2:-}" p reason n=0
  [[ -d $prefix/dosdevices ]] || return 0
  if apm_prefix_busy "$prefix"; then
    if apm_prefix_release_idle "$prefix"; then
      ok "$(basename "$prefix"): stale wineserver closed before cleanup"
    else
      warn "$(basename "$prefix") is in use — drive-letter cleanup skipped."
      return 0
    fi
  fi
  while IFS='|' read -r p reason; do
    [[ -n $p ]] || continue
    if [[ $apply != apply ]]; then
      n=$((n + 1))
      continue
    fi
    local target; target="$(readlink "$p" 2>/dev/null || true)"
    if ! rm -f -- "$p"; then
      warn "could not remove $p"
      continue
    fi
    n=$((n + 1))
    ok "removed redundant drive mapping ${p##*/} (${reason})"
    mkdir -p "$(dirname "$(apm_drive_alias_log)")" 2>/dev/null || true
    printf '%s\t%s\t%s -> %s\n' "$(date '+%Y-%m-%d %H:%M')" \
      "$(basename "$prefix")" "${p##*/}" "$target" \
      >> "$(apm_drive_alias_log)" 2>/dev/null || true
  done < <(apm_drive_alias_rows "$prefix")
  [[ $apply == apply && $n -gt 0 ]] && \
    msg "$(basename "$prefix"): $n redundant drive mapping(s) removed (log: $(apm_drive_alias_log))"
  return 0
}

apm_drive_aliases_total() {
  local pf n total=0
  while IFS= read -r pf; do
    [[ -d "$pf/dosdevices" ]] || continue
    n="$(apm_drive_alias_rows "$pf" | wc -l)"
    total=$((total + n))
  done < <(apm_state_prefixes)
  printf '%s\n' "$total"
}

apm_drive_aliases_blocked_total() {
  local pf n total=0
  while IFS= read -r pf; do
    [[ -d "$pf/dosdevices" ]] || continue
    apm_prefix_blocked "$pf" || continue
    n="$(apm_drive_alias_rows "$pf" | wc -l)"
    total=$((total + n))
  done < <(apm_state_prefixes)
  printf '%s\n' "$total"
}

apm_drive_aliases_blocked_names() {
  local pf n out=""
  while IFS= read -r pf; do
    [[ -d "$pf/dosdevices" ]] || continue
    apm_prefix_blocked "$pf" || continue
    n="$(apm_drive_alias_rows "$pf" | wc -l)"
    (( n > 0 )) || continue
    out="${out}${out:+, }$(basename "$pf")"
  done < <(apm_state_prefixes)
  printf '%s\n' "$out"
}

apm_cleanup_drive_aliases_json() {
  local pf p reason n=0 pending removed="" skipped="" fragment target
  while IFS= read -r pf; do
    [[ -d "$pf/dosdevices" ]] || continue
    if apm_prefix_busy "$pf" && ! apm_prefix_release_idle "$pf"; then
      pending="$(apm_drive_alias_rows "$pf" | wc -l)"
      if (( pending > 0 )); then
        fragment="$(printf '{"prefix":"%s","pending":%d,"reason":"in use"}' "$(basename "$pf")" "$pending")"
        skipped="${skipped}${skipped:+,}$fragment"
        warn "$(basename "$pf") is in use — $pending drive mapping(s) left for later."
      fi
      continue
    fi
    while IFS='|' read -r p reason; do
      [[ -n $p ]] || continue
      [[ -e $p || -L $p ]] || continue
      target="$(readlink "$p" 2>/dev/null || true)"
      if ! rm -f -- "$p"; then
        warn "could not remove $p"
        continue
      fi
      n=$((n + 1))
      fragment="$(printf '{"prefix":"%s","link":"%s","target":"%s","reason":"%s"}' \
        "$(basename "$pf")" "${p##*/}" \
        "$(printf '%s' "$target" | sed 's/\\/\\\\/g; s/"/\\"/g')" \
        "$reason")"
      removed="${removed}${removed:+,}$fragment"
      mkdir -p "$(dirname "$(apm_drive_alias_log)")" 2>/dev/null || true
      printf '%s\t%s\t%s -> %s\n' "$(date '+%Y-%m-%d %H:%M')" \
        "$(basename "$pf")" "${p##*/}" "$target" \
        >> "$(apm_drive_alias_log)" 2>/dev/null || true
    done < <(apm_drive_alias_rows "$pf")
  done < <(apm_state_prefixes)
  printf '{"removed":[%s],"count":%d,"skipped":[%s]}\n' "$removed" "$n" "$skipped"
}

apm_temp_cleanup_log() { printf '%s/prefix-temp-cleanup.log' "$APM_CONFIG_DIR"; }
apm_cleanup_prefix_temps_json() {
  local pf d u p count total=0 removed="" skipped="" fragment
  while IFS= read -r pf; do
    [[ -d $pf/drive_c ]] || continue
    if apm_prefix_busy "$pf" && ! apm_prefix_release_idle "$pf"; then
      fragment="$(printf '{"prefix":"%s","reason":"in use"}' "$(basename "$pf")")"
      skipped="${skipped}${skipped:+,}$fragment"
      warn "$(basename "$pf") is in use — its temp was left alone."
      continue
    fi
    count=0
    local -a dirs=("$pf/drive_c/windows/temp")
    while IFS= read -r u; do
      dirs+=("$u/AppData/Local/Temp")
    done < <(find "$pf/drive_c/users" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null)
    for d in "${dirs[@]}"; do
      [[ -d $d ]] || continue
      while IFS= read -r -d '' p; do
        rm -rf -- "$p" 2>/dev/null && count=$((count + 1)) || warn "could not remove $p"
      done < <(find "$d" -mindepth 1 -maxdepth 1 -print0 2>/dev/null)
    done
    ((count == 0)) && continue
    total=$((total + count))
    fragment="$(printf '{"prefix":"%s","count":%d}' "$(basename "$pf")" "$count")"
    removed="${removed}${removed:+,}$fragment"
    mkdir -p "$(dirname "$(apm_temp_cleanup_log)")" 2>/dev/null || true
    printf '%s\t%s\t%d entries removed\n' "$(date '+%Y-%m-%d %H:%M')" "$(basename "$pf")" "$count" \
      >> "$(apm_temp_cleanup_log)" 2>/dev/null || true
  done < <(apm_state_prefixes)
  printf '{"removed":[%s],"count":%d,"skipped":[%s]}\n' "$removed" "$total" "$skipped"
}

NATIVE_LV2_DIRS_USER=("$HOME/.lv2")
NATIVE_LV2_DIRS_SYSTEM=("/usr/lib/lv2" "/usr/local/lib/lv2")
NATIVE_CLAP_DIRS_USER=("$HOME/.clap")
NATIVE_CLAP_DIRS_SYSTEM=("/usr/lib/clap" "/usr/local/lib/clap")
NATIVE_VST3_DIRS_USER=("$HOME/.vst3")
NATIVE_VST3_DIRS_SYSTEM=("/usr/lib/vst3" "/usr/local/lib/vst3")
NATIVE_VST2_DIRS_USER=("$HOME/.vst")
NATIVE_VST2_DIRS_SYSTEM=("/usr/lib/vst" "/usr/local/lib/vst")

is_lv2_plugin_bundle() {
  local manifest="$1/manifest.ttl" body
  [[ -f $manifest ]] || return 1
  body="$(<"$manifest")" 2>/dev/null || return 1
  [[ $body == *"lv2:"*"Plugin"* ]]
}

is_native_vst3_bundle() {
  local entry="$1" so
  [[ -d $entry ]] || return 1
  for so in "$entry"/Contents/*/*.so; do
    [[ -f $so ]] || continue
    file -b "$so" 2>/dev/null | grep -q '^ELF ' && return 0
  done
  return 1
}

scan_native_plugins() {
  local dir entry base fmt loc enabled name

  _scan_one() {
    local dir="$1" fmt="$2" loc="$3" pattern="$4"
    [[ -d $dir ]] || return 0
    local entry
    for entry in "$dir"/$pattern "$dir"/$pattern.disabled; do
      [[ -e $entry ]] || continue
      [[ -L $entry ]] && continue
      base="$(basename "$entry")"
      enabled=true
      [[ $base == *.disabled ]] && enabled=false
      if [[ $fmt == lv2 ]]; then
        is_lv2_plugin_bundle "$entry" || continue
      fi
      if [[ $fmt == vst3 ]]; then
        is_native_vst3_bundle "$entry" || continue
      fi
      if [[ $fmt == clap ]]; then
        file -b "$entry" 2>/dev/null | grep -q '^ELF ' || continue
      fi
      if [[ $fmt == so ]]; then
        case "$entry" in "$HOME/.vst/yabridge"/*) continue ;; esac
        file -b "$entry" 2>/dev/null | grep -q '^ELF ' || continue
      fi
      printf '%s\t%s\t%s\t%s\n' "$entry" "$fmt" "$loc" "$enabled"
    done
  }

  for dir in "${NATIVE_LV2_DIRS_USER[@]}"; do _scan_one "$dir" lv2 user "*.lv2"; done
  for dir in "${NATIVE_LV2_DIRS_SYSTEM[@]}"; do _scan_one "$dir" lv2 system "*.lv2"; done
  for dir in "${NATIVE_CLAP_DIRS_USER[@]}"; do _scan_one "$dir" clap user "*.clap"; done
  for dir in "${NATIVE_CLAP_DIRS_SYSTEM[@]}"; do _scan_one "$dir" clap system "*.clap"; done
  for dir in "${NATIVE_VST3_DIRS_USER[@]}"; do _scan_one "$dir" vst3 user "*.vst3"; done
  for dir in "${NATIVE_VST3_DIRS_SYSTEM[@]}"; do _scan_one "$dir" vst3 system "*.vst3"; done
  for dir in "${NATIVE_VST2_DIRS_USER[@]}"; do _scan_one "$dir" so user "*.so"; done
  for dir in "${NATIVE_VST2_DIRS_SYSTEM[@]}"; do _scan_one "$dir" so system "*.so"; done
  return 0
}

native_plugin_label() {
  local entry="$1" base
  base="$(basename "$entry")"
  base="${base%.disabled}"
  base="${base%.lv2}"; base="${base%.clap}"; base="${base%.vst3}"; base="${base%.so}"
  printf '%s\n' "$base"
}

plugin_group_key_for(){
  local value="$1" path="$2"
  case "$value" in
    native:*) printf 'native/%s\n' "$(native_plugin_label "$path")" ;;
    vst:so:*) printf 'native/%s\n' "$(basename "$path" .so)" ;;
    *)        plugin_key "$path" ;;
  esac
}

native_plugin_list_rows() {
  local entry fmt loc enabled label sortkey
  while IFS=$'\t' read -r entry fmt loc enabled; do
    [[ -n $entry ]] || continue
    label="$(native_plugin_label "$entry")"
    case "$PLUGIN_SORT_MODE" in
      format) sortkey="$fmt" ;;
      date)   sortkey="$(printf '%020d' "$(stat -c %Y "$entry" 2>/dev/null || echo 0)")" ;;
      *)      sortkey="$label" ;;   # "vendor" has no real meaning here (no wine prefix) -- falls back to name, same as "name" mode
    esac
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$sortkey" "$label" "$fmt" "$loc" "$enabled" "$entry"
  done < <(scan_native_plugins) | sort -t $'\t' -k1,1 -k2,2
}

all_plugin_list_rows() {
  local f type key prefix pfx grp label sortkey name enabled

  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    [[ $type == vst2 && $HIDE_VST2 == true ]] && continue
    if [[ $type == vst2 && $HIDE_32BIT == true ]]; then
      file -b "${f%.hidden}" 2>/dev/null | grep -q '^PE32 executable' && continue
    fi
    key="$(plugin_key "$f")"
    label="$(plugin_label "$f")"
    grp="${key%/*}"; [[ $key == "$grp" ]] && grp="${label#VST2/}"; grp="${grp#VST3/}"; grp="${grp#CLAP/}"
    grp="$(basename "$grp")"
    prefix="$(state_plugin_prefix "$key")"
    if [[ -n $prefix ]]; then pfx=" - $(basename "$prefix")"; else pfx=""; fi
    name="${key##*/}${pfx}"
    enabled=true
    [[ $f == *.hidden ]] && enabled=false
    case "$PLUGIN_SORT_MODE" in
      name)   sortkey="$name" ;;
      format) sortkey="$type" ;;
      date)   sortkey="$(printf '%020d' "$(stat -c %Y "${f%.hidden}" 2>/dev/null || echo 0)")" ;;
      *)      sortkey="$grp" ;;
    esac
    printf '%s\t%s\tvst\t%s\t%s\tvst:%s:%s\n' "$sortkey" "$name" "$type" "$enabled" "$type" "$f"
  done <<< "$(scan_plugins)"

  local entry fmt loc nenabled
  while IFS=$'\t' read -r entry fmt loc nenabled; do
    [[ -n $entry ]] || continue
    label="$(native_plugin_label "$entry")"
    case "$PLUGIN_SORT_MODE" in
      format) sortkey="$fmt" ;;
      date)   sortkey="$(printf '%020d' "$(stat -c %Y "$entry" 2>/dev/null || echo 0)")" ;;
      *)      sortkey="$label" ;;
    esac
    printf '%s\t%s\tnative\t%s\t%s\tnative:%s\n' "$sortkey" "$label" "$fmt" "$nenabled" "$entry"
  done < <(scan_native_plugins)
}

all_plugin_list_rows_sorted() {
  all_plugin_list_rows | sort -t $'\t' -k1,1 -k2,2
}

plugin_group_rows() {
  local f type key grp label sortkey enabled fmt
  local -A g_label=() g_formats=() g_first=() g_enabled=() g_any=() g_variants=()
  local -a order=() sort_args=(-t "$(printf '\t')")
  case "$PLUGIN_SORT_MODE" in
    vendor) sort_args+=(-k2,2 -k1,1) ;;          # folder, then label
    date)   sort_args+=(-r -k1,1) ;;             # newest install first
    *)      sort_args+=(-k1,1) ;;                # global name / format
  esac

_apm_cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/mosquito-audio-plugin-manager"
  local _apm_fp _apm_rc _apm_rtmp _apm_rname
  _apm_fp="$(plugin_scan_fingerprint)"
  if [[ -n $_apm_fp ]]; then
    _apm_rc="$_apm_cache_dir/groups-$_apm_fp.tsv"
    if [[ -s $_apm_rc ]]; then
      plugin_group_rows_emit "$_apm_rc" | sort "${sort_args[@]}"
      return 0
    fi
  fi

  local _apm_body="${TMPDIR:-/tmp}/apm-groups-body.$$"
  plugin_group_rows_build > "$_apm_body"
  if [[ -n $_apm_fp && -s $_apm_body ]]; then
    mkdir -p "$_apm_cache_dir" 2>/dev/null || true
    _apm_rtmp="$_apm_cache_dir/groups-$_apm_fp.tsv.$$"
    if cp "$_apm_body" "$_apm_rtmp" 2>/dev/null; then
      mv -f "$_apm_rtmp" "$_apm_rc" 2>/dev/null || rm -f "$_apm_rtmp"
      _apm_rname="groups-$_apm_fp.tsv"
      find "$_apm_cache_dir" -maxdepth 1 -name 'groups-*.tsv' \
        ! -name "$_apm_rname" ! -newer "$_apm_rc" \
        -exec rm -f {} + 2>/dev/null || true
    else
      rm -f "$_apm_rtmp"
    fi
  fi
  plugin_group_rows_emit "$_apm_body" | sort "${sort_args[@]}"
  rm -f "$_apm_body"
  return 0
}

plugin_scan_fingerprint() {
  local -a roots=("$VST_VST2" "$VST_VST3" "$VST_CLAP")
  local d
  for d in "${NATIVE_LV2_DIRS_USER[@]}" "${NATIVE_LV2_DIRS_SYSTEM[@]}" \
           "${NATIVE_CLAP_DIRS_USER[@]}" "${NATIVE_CLAP_DIRS_SYSTEM[@]}" \
           "${NATIVE_VST3_DIRS_USER[@]}" "${NATIVE_VST3_DIRS_SYSTEM[@]}"; do
    [[ -n $d ]] && roots+=("$d")
  done
  {
    find "${roots[@]}" -maxdepth 6 \( -type f -o -type l \) -printf '%T@|%s|%p\n' 2>/dev/null
    printf 'h2=%s h32=%s g=7\n' "${HIDE_VST2:-false}" "${HIDE_32BIT:-false}"
  } | sort | md5sum | cut -c1-16
}

plugin_group_rows_emit() {
  local src="$1" k label grp formats enabled value variants key date
  while IFS=$'\t' read -r label grp formats enabled value variants key date; do
    [[ -n $key ]] || continue
    case "$PLUGIN_SORT_MODE" in
      format) gkey="-"; skey="$formats|$label" ;;
      name)   gkey="-"; skey="$label" ;;
      date)   gkey="-"; skey="$date|$label" ;;
      *)      gkey="$grp"; skey="$label" ;;
    esac
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$skey" "$gkey" "$label" "$grp" "$formats" "$enabled" "$value" "$variants" "$key"
  done < "$src"
}

vendor_for_known_plugin(){
  local name="${1%.*}"
  local base="${1##*/}"
  local stem="$name"
  stem="$(printf '%s' "$name" | sed -E 's/[0-9].*$//; s/[[:space:]]+$//')"
  local rec
  rec="$(known_plugin_record "$1" 2>/dev/null || true)"
  if [[ -z $rec && -n $stem && $stem != "$name" ]]; then
    rec="$(known_plugin_record "$stem" 2>/dev/null || true)"
  fi
  [[ -n $rec ]] || return 1
  local vendor=""
  vendor="$(awk -F'|' -v n="$stem" 'tolower($1)==tolower(n) {
      for (i = 1; i <= NF; i++) if ($i ~ /^vendor=/) {
        sub(/^vendor=/, "", $i); print $i; exit
      }
    }' "$KNOWN_PLUGINS_FILE" 2>/dev/null)"
  [[ -n $vendor ]] || return 1
  printf '%s\n' "$vendor"
  return 0
}

vendor_folder_for_plugin(){
  local f="$1" src dir base
  src="$(wine_source_of "$f" 2>/dev/null || true)"
  [[ -n $src ]] || return 1
  dir="$(dirname "$src")"
  local i
  for ((i = 0; i < 6; i++)); do
    base="$(basename "$dir")"
    case "$base" in
      vst3|vst2|VST3|VST2|clap|CLAP|Contents|"x86_64-win"|"x86-win"|win64|win32|\
      "x86_64-linux"|"aarch64-linux"|"arm64-linux")
        dir="$(dirname "$dir")"
        continue
        ;;
      *.vst3|*.clap|*.lv2)
        dir="$(dirname "$dir")"
        continue
        ;;
      "Common Files"|"common files")
        return 1   # no vendor of its own; it belongs to whoever installed it
        ;;
    esac
    break
  done
  [[ $(basename "$(dirname "$dir")") == "drive_c" ]] && return 1
  printf '%s\n' "$(basename "$dir")"
  return 0
}

plugin_group_rows_build() {
  local f type key grp label sortkey enabled fmt first p
  local -A g_label=() g_formats=() g_first=() g_enabled=() g_any=() g_variants=() g_grp=()
  local -a order=()

  _wine_source_index

  while IFS=$'\t' read -r f type; do
    [[ -n $f ]] || continue
    [[ $type == vst2 && $HIDE_VST2 == true ]] && continue
    if [[ $type == vst2 && $HIDE_32BIT == true ]]; then
      file -b "${f%.hidden}" 2>/dev/null | grep -q '^PE32 executable' && continue
    fi
    key="$(plugin_key "$f")"
    [[ $type == so ]] && key="$(plugin_group_key_for "vst:so:$f" "$f")"
    case "$key" in
      *.vst3/*) key="${key%%.vst3/*}.vst3" ;;
      *.clap/*)  key="${key%%.clap/*}.clap" ;;
    esac
    grp_full="${key%/*}"
    if [[ $key == "$grp_full" ]]; then
      local _owner
      _owner="$(vendor_folder_for_plugin "$f" || true)"
      if [[ -z $_owner ]]; then
        _owner="$(vendor_for_known_plugin "$(basename "$f")" || true)"
      fi
      if [[ -n $_owner ]]; then
        grp_full="$_owner"
      else
        grp_full="${key%.*}"
      fi
    fi
    grp_full="${grp_full#VST2/}"; grp_full="${grp_full#VST3/}"; grp_full="${grp_full#CLAP/}"
    grp="$grp_full"
    if [[ $grp_full != */* && $grp_full != native && ${grp_full,,} != kilohearts ]]; then
      base="${key##*/}"
      if [[ $base =~ ^([A-Za-z]+[[:space:]]+[0-9]+) ]]; then
        grp="$grp_full/${BASH_REMATCH[1]}"
      elif [[ $base =~ ^iZ?([A-Za-z]+)([0-9]+) ]]; then
        grp="$grp_full/${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
      fi
    fi

    if [[ -z ${g_any[$key]:-} ]]; then
      g_any[$key]=1
      order+=("$key")
      g_grp[$key]="$grp"
      g_label[$key]="${key##*/}"
      g_formats[$key]="$type"
      g_first[$key]="vst:$type:$f"
      g_variants[$key]="vst:$type:$f"
      g_enabled[$key]=true
    else
      case ",${g_formats[$key]}," in
        *",$type,"*) ;;
        *) g_formats[$key]="${g_formats[$key]},$type" ;;
      esac
    fi
    if [[ -n ${g_any[$key]:-} && $f != "${g_first[$key]#vst:*:}" ]]; then
      g_variants[$key]="${g_variants[$key]};vst:$type:$f"
    fi
    [[ $f == *.hidden ]] && g_enabled[$key]=false
  done <<< "$(scan_plugins)"

  local entry fmt loc nenabled
  while IFS=$'\t' read -r entry fmt loc nenabled; do
    [[ -n $entry ]] || continue
    label="$(native_plugin_label "$entry")"
    key="native/$label"
    if [[ -z ${g_any[$key]:-} ]]; then
      g_any[$key]=1
      order+=("$key")
      g_grp[$key]="native"
      g_label[$key]="$label"
      g_formats[$key]="$fmt"
      g_first[$key]="native:$entry"
      g_variants[$key]="native:$entry"
      g_enabled[$key]="$nenabled"
    else
      case ",${g_formats[$key]}," in
        *",$fmt,"*) ;;
        *) g_formats[$key]="${g_formats[$key]},$fmt" ;;
      esac
      g_variants[$key]="${g_variants[$key]};native:$entry"
    fi
  done < <(scan_native_plugins)

  local k
  local date
  for k in "${order[@]}"; do
    grp="${g_grp[$k]}"
    first="${g_first[$k]}"
    case "$first" in
      vst:*:*) p="${first#vst:}"; p="${p#*:}" ;;
      native:*) p="${first#native:}" ;;
      *) p="$first" ;;
    esac
    date="$(stat -c '%W %Y' "$p" 2>/dev/null | awk '{print ($1 > 0 ? $1 : $2)}')"
    [[ -n $date ]] || date=0
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "${g_label[$k]}" "$grp" "${g_formats[$k]}" "${g_enabled[$k]}" "${g_first[$k]}" "${g_variants[$k]}" "$k" "$date"
  done
  return 0
}

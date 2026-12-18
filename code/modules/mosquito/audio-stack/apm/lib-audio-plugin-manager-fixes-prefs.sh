#!/usr/bin/env bash
# Sourced by lib-audio-plugin-manager-core.sh — prefs, crash log and per-plugin fixes.

apm_fix_xln_vst3_path(){
  local vendor="$VST_VST3/XLN Audio" p cfg zpfx
  [[ -d $vendor ]] || return 0
  command -v python3 >/dev/null 2>&1 || return 0
  zpfx="Z:$(cd "$vendor" && pwd -P)/"
  zpfx="${zpfx//\//\\}"
  while IFS= read -r p; do
    [[ -n $p ]] || continue
    cfg="$p/drive_c/ProgramData/XLN Audio/XLN Online Installer/App/config.txt"
    [[ -f $cfg ]] || continue
    if python3 - "$cfg" "$zpfx" >/dev/null 2>&1 <<'PY'
import shutil
import sys

cfg, want = sys.argv[1], sys.argv[2]
with open(cfg, encoding="utf-8") as f:
    lines = f.read().splitlines()

line = 'vst3,"%s"' % want
out = [line if l.startswith("vst3,") else l for l in lines]
if out == lines:
    sys.exit(3)

shutil.copy2(cfg, cfg + ".mosquito.bak")
with open(cfg, "w", encoding="utf-8") as f:
    f.write("\n".join(out) + "\n")
PY
    then ok "XLN VST3 path → $zpfx"; fi
  done < <(scan_prefixes | sort -u)
}

APM_CRASH_COUNTS_LOADED=0
declare -A APM_CRASH_COUNTS=()

crash_log_path() {
  printf '%s\n' "$HOME/.local/state/audio-plugin-manager/yabridge.log"
}

crash_watch_counts_json() {
  local log="$1" limit=8388608 size=0
  if [[ ! -f $log ]]; then
    printf '{}\n'
    return 0
  fi
  size="$(stat -c %s -- "$log" 2>/dev/null || echo 0)"
  {
    if (( size > limit )); then
      tail -c "$limit" -- "$log" | tail -n +2
    else
      cat -- "$log"
    fi
  } | LC_ALL=C awk '
    index($0, "The Wine host process has exited unexpectedly") == 0 { next }
    {
      name = "unknown plugin"
      if (match($0, /^([^[:space:]]*[0-9][0-9]:[0-9][0-9]:[0-9][0-9][^[:space:]]*[[:space:]]+)?\[[^]]+\]/)) {
        tag = substr($0, RSTART, RLENGTH)
        sub(/^[^[]*\[/, "", tag)
        sub(/\].*$/, "", tag)
        pos = 0
        for (i = 1; i <= length(tag); i++) {
          if (substr(tag, i, 1) == "-") pos = i
        }
        if (pos > 0) {
          candidate = substr(tag, 1, pos - 1)
          if (candidate != "") name = candidate
        }
      }
      counts[name]++
    }
    END {
      for (n in counts) printf "%d\t%s\n", counts[n], n
    }
  ' | jq -R -s 'split("\n") | map(select(length > 0) | split("\t") | {key: .[1], value: (.[0] | tonumber)}) | from_entries'
}

crash_watch_status_json() {
  local log size=0 crashes='{}' total=0 enabled=false
  log="$(crash_log_path)"
  if [[ ${CRASH_LOG:-on} != off ]]; then
    enabled=true
  fi
  if [[ -f $log ]]; then
    size="$(stat -c %s -- "$log" 2>/dev/null || echo 0)"
    crashes="$(crash_watch_counts_json "$log")"
    total="$(printf '%s\n' "$crashes" | jq '[.[]] | add // 0' 2>/dev/null || echo 0)"
  fi
  jq -nc --argjson enabled "$enabled" --arg log_file "$log" \
    --argjson log_size "$size" --argjson total "$total" --argjson crashes "$crashes" \
    '{enabled:$enabled, log_file:$log_file, log_size:$log_size, total:$total, crashes:$crashes}'
}

crash_watch_load_counts() {
  if [[ ${APM_CRASH_COUNTS_LOADED:-0} == 1 ]]; then
    return 0
  fi
  APM_CRASH_COUNTS_LOADED=1
  APM_CRASH_COUNTS=()
  local k v
  while IFS=$'\t' read -r k v; do
    [[ -n $k ]] || continue
    APM_CRASH_COUNTS["$k"]="$v"
    APM_CRASH_COUNTS["${k,,}"]="$v"
  done < <(crash_watch_counts_json "$(crash_log_path)" | jq -r 'to_entries[] | "\(.key)\t\(.value)"')
}

crash_count_for_name() {
  local name="$1" c=""
  [[ -n $name ]] || { printf '0\n'; return 0; }
  crash_watch_load_counts
  c="${APM_CRASH_COUNTS[$name]:-}"
  [[ -n $c ]] || c="${APM_CRASH_COUNTS[${name,,}]:-}"
  printf '%s\n' "${c:-0}"
}

crash_clear_log() {
  local log
  log="$(crash_log_path)"
  rm -f -- "$log"
  APM_CRASH_COUNTS_LOADED=0
  APM_CRASH_COUNTS=()
  jq -nc --arg log_file "$log" '{cleared:true, log_file:$log_file}'
}

crash_plugin_name_from_value() {
  local base stem
  base="$(basename "$1")"
  stem="$base"
  case "$stem" in
    *.hidden) stem="${stem%.hidden}" ;;
  esac
  case "$stem" in
    *.dll|*.vst3|*.clap|*.so|*.lv2) stem="${stem%.*}" ;;
  esac
  printf '%s\n' "$stem"
}

load_prefs() {
  HIDE_VST2="false"
  HIDE_32BIT="false"
  PLUGIN_SORT_MODE="vendor"   # vendor (default) | name | format | date
  PLUGIN_WIN_HANDLER="hyprland"  # hyprland | classic
  DOWNLOADS_DIR="$HOME/Downloads"   # default plugin installation file directory
  DEFAULT_PREFIX=""
  BACKUP_KEEP=3   # snapshots kept before the oldest is pruned
  BACKUP_COMPRESSION="fastest"   # fastest | smallest
  BACKUP_SCOPE="plugins"   # plugins (filtered) | full (whole prefix)
  BACKUP_BEFORE_INSTALL="yes"   # yes | no — snapshot the prefix before a wine install
  BACKUP_BEFORE_UNINSTALL="no"   # yes | no — snapshot the prefix before a wine uninstall
  CRASH_LOG="on"   # on | off — yabridge debug log for the DAW launchers
  WIZARD_DONE=0   # 1 once the first-launch wizard has run (actions wizard-set-root)
  [[ -f $PREFS_FILE ]] && source "$PREFS_FILE" || true
  [[ ${WIZARD_DONE:-0} == 1 ]] && WIZARD_DONE=1 || WIZARD_DONE=0
  case "${PLUGIN_WIN_HANDLER:-}" in hyprland|classic) ;; *) PLUGIN_WIN_HANDLER="hyprland" ;; esac
  case "${BACKUP_KEEP:-}" in ''|*[!0-9]*) BACKUP_KEEP=3 ;; esac
  (( BACKUP_KEEP >= 1 && BACKUP_KEEP <= 10 )) || BACKUP_KEEP=3
  case "${BACKUP_COMPRESSION:-}" in
    fast|fastest) BACKUP_COMPRESSION="fastest" ;;
    balanced|smallest) BACKUP_COMPRESSION="smallest" ;;
    *) BACKUP_COMPRESSION="fastest" ;;
  esac
  case "${BACKUP_SCOPE:-}" in plugins|full) ;; *) BACKUP_SCOPE="plugins" ;; esac
  case "${BACKUP_BEFORE_INSTALL:-}" in yes|no) ;; *) BACKUP_BEFORE_INSTALL="yes" ;; esac
  case "${BACKUP_BEFORE_UNINSTALL:-}" in yes|no) ;; *) BACKUP_BEFORE_UNINSTALL="no" ;; esac
  case "${CRASH_LOG:-on}" in off) CRASH_LOG="off" ;; *) CRASH_LOG="on" ;; esac
  if [[ -n ${DEFAULT_PREFIX:-} && ! -d ${DEFAULT_PREFIX:-} ]]; then
    DEFAULT_PREFIX=""
    save_prefs
  fi
}

sanitize_path_pref() {
  printf '%s' "$1" | sed -e 's|\x1b\][^\x07]*\x07||g' -e 's|\x1b[^a-zA-Z]*[a-zA-Z]||g' -e 's|\x1b\[[- !"#$%&'"'"'()*+,.0-9:;<=>?]*||g' -e 's|\x1b.||g' -e 's|\x1b||g' | tr -d '\000-\012\014-\037\177'
}

save_prefs() {
  mkdir -p "$(dirname "$PREFS_FILE")"
  DOWNLOADS_DIR="$(sanitize_path_pref "$DOWNLOADS_DIR")"
  DEFAULT_PREFIX="$(sanitize_path_pref "$DEFAULT_PREFIX")"
  cat > "$PREFS_FILE" <<EOF
HIDE_VST2="$HIDE_VST2"
HIDE_32BIT="$HIDE_32BIT"
PLUGIN_SORT_MODE="$PLUGIN_SORT_MODE"
DOWNLOADS_DIR="$DOWNLOADS_DIR"
PLUGIN_WIN_HANDLER="$PLUGIN_WIN_HANDLER"
DEFAULT_PREFIX="$DEFAULT_PREFIX"
BACKUP_KEEP="$BACKUP_KEEP"
BACKUP_COMPRESSION="$BACKUP_COMPRESSION"
BACKUP_SCOPE="$BACKUP_SCOPE"
BACKUP_BEFORE_INSTALL="$BACKUP_BEFORE_INSTALL"
BACKUP_BEFORE_UNINSTALL="$BACKUP_BEFORE_UNINSTALL"
CRASH_LOG="$CRASH_LOG"
WIZARD_DONE="$WIZARD_DONE"
EOF
  write_dir_readme
}

apply_plugin_handler() {
  local lua="$HOME/.config/hypr/hyprland.lua"
  [[ -f $lua ]] || { warn "hyprland.lua not found — plugin-handler rules skipped"; return 0; }
  local _before; _before="$(mktemp)"
  cp -p "$lua" "$_before"
  if ! python3 - "$lua" <<'PYLUA'
import sys
path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    original = f.read()
lines = original.split("\n")
drop = (
    "-- >>> mosquito_plugin_handler",
    "-- <<< mosquito_plugin_handler",
    "-- yabridged wine plugin GUIs",
    "-- their own UIs are interactable",
    "-- Covers yabridge editor toplevels",
    "-- NOTE: the pattern is a Lua string",
    '-- "\\\\.',
    "-- `hyprctl reload` fail parse",
    'o.window({ class = "^(yabridge-',
)
keep = [ln for ln in lines if not ln.strip().startswith(drop)]
data = "\n".join(keep).rstrip("\n") + "\n"
def has_preamble(s):
    return "default.hypr.omarchy" in s or "require(" in s
if not data.strip() or (has_preamble(original) and not has_preamble(data)):
    sys.stderr.write("refusing to write a gutted hyprland.lua\n")
    sys.exit(3)
with open(path, "w", encoding="utf-8") as f:
    f.write(data)
PYLUA
  then
    rm -f "$_before"
    warn "hyprland.lua looks gutted — plugin-handler block left untouched"
    return 0
  fi
  if [[ $PLUGIN_WIN_HANDLER == classic ]]; then
    cat >> "$lua" <<'LUABLOCK'
-- >>> mosquito_plugin_handler
-- yabridged wine plugin GUIs float as classic decorated windows so
-- their own UIs are interactable (Hyprland tiling leaves them inert).
-- Covers yabridge editor toplevels and bare wine .exe windows.
-- NOTE: the pattern is a Lua string, so the regex dot MUST be written
-- "\\." — a bare "\." is an invalid Lua escape sequence and makes
-- `hyprctl reload` fail parse the whole file.
o.window({ class = "^(yabridge-.*|.*\\.exe|wine.*)$" }, { float = true })
-- <<< mosquito_plugin_handler
LUABLOCK
  fi
  if cmp -s "$_before" "$lua"; then
    rm -f "$_before"
    return 0
  fi
  rm -f "$_before"
  hyprctl reload >/dev/null 2>&1 || true
}

set_plugin_handler() {
  case "${1,,}" in
    classic|hyprland) ;;
    *) echo "unknown handler: $1 (use classic|hyprland)" >&2; return 1 ;;
  esac
  PLUGIN_WIN_HANDLER="${1,,}"
  save_prefs
  apply_plugin_handler
  msg "plugin window handler: $PLUGIN_WIN_HANDLER"
}

fixes_state_init() {
  mkdir -p "$(dirname "$FIXES_STATE")" 2>/dev/null || true
  [[ -f $FIXES_STATE ]] || printf '%s\n' '{"applied":{}}' > "$FIXES_STATE"
}

fixes_catalog() {
  cat <<'FIXCAT'
wine_gui_input|Wine plugin GUI input (Hyprland/XWayland)|plugin|Plugin editor windows float, unblurred and receive XWayland input even when the plugin asks not to (fixes inert / non-clickable GUIs such as CrispyTuner in Bitwig or REAPER). Applied per plugin, matched on the window title because these editors usually have an empty class. The rule is written per plugin you tick it on, so it belongs to ANY plugin — CrispyTuner is the case it was found on, not the only one it helps.|Plugin windows||yes|any
wine_tooltip|Ableton/Wine hover tooltips|plugin|Keeps the hover tooltips Wine plugins (e.g. CrispyTuner) create inside Ableton floating, unblurred, animation-free and never focused, so hovering them stops stealing input from the plugin. Applied once, independently of the chosen plugin.|CrispyTuner specific|CrispyTuner|yes|any
msvc_runtime|Install the Microsoft C++ runtime in the DAW prefixes|plugin|Some plugins need a Microsoft DLL that Wine only stubs. smart:gate is the case: its only import that smartEQ4 does not have is MSVCP140_ATOMIC_WAIT.dll, and Wine ships a stub for that name in every runtime, so the plugin fails to map its image and the host reports error 299 (STATUS_PARTIAL_COPY) for both its VST2 and its VST3, which is how a scan crash with a perfectly intact plugin looks. The prefixes are detected rather than assumed: the one Ableton is installed in, and the one the plugins were installed in. Recorded per plugin; the effect is per prefix.|Plugin data||yes|any
cursor_no_warp|Stop the cursor recentering|global|Hyprland 0.56.2 has no per-window warp rule: this is a GLOBAL cursor option (cursor:no_warps + cursor:persistent_warps). Affects the whole desktop, not just Wine — only enable after confirming the recentering is Hyprland focus-warp and not Wine's own pointer handling.|Cursor||no|any
FIXCAT
}

fix_id_valid() { fixes_catalog | cut -d'|' -f1 | grep -qx -- "$1"; }
fix_scope_of() { fixes_catalog | awk -F'|' -v id="$1" '$1==id{print $3}'; }
fix_title_for() { fixes_catalog | awk -F'|' -v id="$1" '$1==id{print $2}'; }
yabridge_check_json() {
  local host64="" host32="" wine32="" wine64="" pkg="" missing=() howto=()
  if command -v yabridgectl >/dev/null 2>&1; then
    host64="$(command -v yabridge-host.exe 2>/dev/null || true)"
    [[ -z $host64 ]] && host64="$(ls /usr/bin/yabridge-host.exe 2>/dev/null || true)"
    [[ -z $host64 ]] && host64="$(ls "$YABRIDGE_DST/yabridge-host.exe" 2>/dev/null || true)"
    local line
    line="$(yabridgectl status 2>/dev/null | grep 'yabridge-host-32.exe:' || true)"
    if [[ -n $line && $line != *"<not found>"* ]]; then
      host32="$(printf '%s' "$line" | sed 's/.*: //' | tr -d "'\" ")"
    fi
  fi
  if command -v yabridge >/dev/null 2>&1; then
    pkg="$(pacman -Q yabridge 2>/dev/null || true)"
  fi

  local rt seen64=" "
  for rt in "$HOME/.local/opt/wine-d2d1-nspa-"*/lib/wine /usr/lib/wine; do
    [[ -d $rt ]] || continue
    if [[ -d $rt/i386-unix ]]; then
      wine32="$rt"
    else
      case "$seen64" in
        *" $rt "*) continue ;;
      esac
      seen64="$seen64$rt "
      wine64="${wine64:+$wine64, }$rt"
    fi
  done

  [[ -n $host64 ]] || missing+=("yabridge-host.exe (64-bit) is not installed")
  if [[ -z $host32 ]]; then
    missing+=("yabridge-host-32.exe is missing: the Arch yabridge package ships only the 64-bit host and there is no lib32-yabridge in the repositories")
  fi
  if [[ -z $wine32 ]]; then
    missing+=("no 32-bit Wine (no i386-unix in any available runtime), so a 32-bit host could not run even if it were installed")
  fi

  if [[ -z $host32 || -z $wine32 ]]; then
    howto+=("32-bit VST support needs both pieces; neither alone is enough")
    howto+=("the host: build yabridge-host-32.exe from a 32-bit mingw toolchain (yabridge's own docs cover this), because no package provides it")
    howto+=("the runtime: a Wine build with 32-bit support -- wine-staging's multilib package, or a custom build such as the d2d1-nspa one here, which is 64-bit only")
  fi

  local missing_json="[]" howto_json="[]"
  ((${#missing[@]})) && missing_json="$(printf '%s\n' "${missing[@]}" | jq -R . | jq -sc .)"
  ((${#howto[@]})) && howto_json="$(printf '%s\n' "${howto[@]}" | jq -R . | jq -sc .)"
  jq -nc --arg pkg "$pkg" --arg host64 "$host64" --arg host32 "$host32" \
    --arg wine32 "$wine32" --arg wine64 "$wine64" \
    --argjson missing "$missing_json" --argjson howto "$howto_json" \
    '{yabridge:$pkg, host64:(if $host64=="" then null else $host64 end),
      host32:(if $host32=="" then null else $host32 end),
      wine32:(if $wine32=="" then null else $wine32 end),
      wine64only:(if $wine64=="" then null else $wine64 end),
      canBridge32:($host32!="" and $wine32!=""), missing:$missing, howto:$howto}'
}

plugin_health_json() {
  local name="$1" base problems=() notes=()
  base="$(basename "$name")"
  local low; low="$(printf '%s' "$base" | tr '[:upper:]' '[:lower:]')"

  local found=0 kind="" stem hit
  stem="$(printf '%s' "$base" | tr -cd '[:alnum:]' | tr '[:upper:]' '[:lower:]')"
  [[ -n $stem ]] || stem="$low"
  for root in "$VST_VST3" "$VST_VST2" "$VST_CLAP"; do
    [[ -d $root ]] || continue
    while IFS= read -r hit; do
      [[ -n $hit ]] || continue
      found=1
      case "$hit" in *.vst3) kind="vst3" ;; *.dll) kind="vst2" ;; *.vst2|*.clap) kind="${hit##*.}" ;; esac
    done < <(find "$root" -maxdepth 2 \( -name '*.vst3' -o -name '*.dll' -o -name '*.vst2' -o -name '*.clap' \) 2>/dev/null |
             awk -v want="$stem" '{ n=$0; gsub(/[^[:alnum:]]/,"",n); n=tolower(n);
                                     if (index(n, want) || index(want, n)) { print; exit } }')
  done
  local shared="$found"

  if (( ! found )); then
    problems+=("no loadable binary in the shared plugin folders (only an uninstaller was installed, or the installer never wrote the VST)")
  fi

  local quar="" qhit qroot
  for qroot in "$(apm_quarantine_root)" "$(apm_legacy_quarantine_root)"; do
    [[ -d $qroot ]] || continue
    [[ -n ${qroot:-} ]] || continue
    while IFS= read -r qhit; do
      [[ -n $qhit ]] || continue
      quar="${quar:+$quar }$(dirname "$qhit")"
    done < <(find "$qroot" -maxdepth 4 \
                  \( -name '*.vst3' -o -name '*.vst2' -o -name '*.vst2.so' -o -name '*.dll' -o -name '*.clap' \) \
                  2>/dev/null |
               awk -v want="$stem" '{ n=$0; gsub(/[^[:alnum:]]/,"",n); n=tolower(n);
                                     if (index(n, want) || index(want, n)) { print; exit } }' |
               sort -u)
  done
  if [[ -n $quar ]] && (( ! found )); then
    problems+=("its binary is NOT lost: it is in the quarantine, moved aside by an uninstall ($quar) -- restore it by copying it back into the shared folder, no installer needed")
  fi

  local stale=0 stale_where=""
  for yb in "$HOME/.vst/yabridge" "$HOME/.vst3/yabridge" "$HOME/.clap/yabridge"; do
    [[ -d $yb ]] || continue
    while IFS= read -r entry; do
      [[ -n $entry ]] || continue
      local base_lc; base_lc="$(printf '%s' "$(basename "$entry")" | tr '[:upper:]' '[:lower:]')"
      case "$base_lc" in
        *"$stem"*) ;;
        *) continue ;;
      esac
      if [[ -L $entry && ! -e $entry ]]; then
        stale=1
        case " $stale_where " in
          *" $(dirname "$entry") "*) ;;
          *) stale_where="${stale_where:+$stale_where }$(dirname "$entry")" ;;
        esac
      fi
    done < <(find "$yb" -maxdepth 2 -mindepth 1 2>/dev/null)
  done
  if (( stale )); then
    problems+=("yabridge still has entries for this plugin but they are dangling symlinks, so the host cannot load it:$stale_where")
  fi

  local want_rt="" active
  want_rt="$(recommended_runtime_for "$base" 2>/dev/null || true)"
  if [[ -z $want_rt && ( $low == *serum* || $low == *xfer* ) ]]; then
    want_rt=ableton
  fi
  active="$(apm_wine_runtime 2>/dev/null || echo system)"
  if [[ -n $want_rt && $active != "$want_rt" ]]; then
    problems+=("needs the '$want_rt' wine runtime (DirectComposition); the active one is '$active'")
  fi
  if [[ $want_rt == ableton && -z "$(apm_nspa_wine)" ]]; then
    problems+=("the '$want_rt' runtime is recommended but not installed on this machine")
  fi

  local host32=no
  if command -v yabridgectl >/dev/null 2>&1; then
    if yabridgectl status 2>/dev/null | grep -q 'yabridge-host-32.exe: .'; then
      local line; line="$(yabridgectl status 2>/dev/null | grep 'yabridge-host-32.exe:' || true)"
      [[ $line == *yabridge-host-32.exe:* && $line != *"<not found>"* ]] && host32=yes
    fi
  fi

  local problem_json="[]" p
  if (( ${#problems[@]} )); then
    problem_json="$(printf '%s\n' "${problems[@]}" | jq -R . | jq -sc .)"
  fi
  jq -nc --arg plugin "$base" --argjson payload "$shared" --arg kind "${kind:-}" \
    --arg activeRuntime "$active" --arg wantRuntime "$want_rt" --arg host32 "$host32" \
    --argjson problems "$problem_json" \
    '{plugin:$plugin, payload:$payload, kind:(if $kind=="" then null else $kind end),
      activeRuntime:$activeRuntime,
      wantRuntime:(if $wantRuntime=="" then null else $wantRuntime end),
      host32:($host32=="yes"), problems:$problems,
      healthy:($problems|length==0)}'
}

fixes_for_installer_json() {
  local file="$1" rec token
  rec="$(known_plugin_record "$file" 2>/dev/null || true)"
  token=""
  [[ -n $rec ]] && token="$(known_plugin_field "$rec" 1)"

  local id title scope desc category plugin rec needs_installed
  while IFS='|' read -r id title scope desc category plugin rec vst; do
    [[ -n $id ]] || continue
    [[ -n $vst ]] || vst=any
    needs_installed=false
    if [[ -z $plugin ]]; then
      [[ -n $token ]] || continue
    elif [[ -n $token ]]; then
      local low; low="$(printf '%s' "$token")"
      case "$plugin" in
        *) [[ "${low// /}" == "${plugin// /}" || "${plugin,,}" == *"${low// /}"* ]] || continue ;;
      esac
    else
      continue
    fi
    [[ $scope == plugin ]] && needs_installed=true
    jq -nc --arg id "$id" --arg title "$title" --arg scope "$scope" --arg desc "$desc" \
      --arg category "$category" --arg plugin "$plugin" --argjson needsInstalled "$needs_installed" \
      --arg vst "$vst" \
      --argjson recommended "$([[ $rec == yes ]] && echo true || echo false)" \
      '{id:$id,title:$title,scope:$scope,description:$desc,category:$category,
        plugin:(if $plugin=="" then null else $plugin end), needsInstalled:$needsInstalled,
        recommended:$recommended, vst:$vst}'
  done < <(fixes_catalog)
}

fixes_list_json() {
  local id title scope desc category plugin rec
  while IFS='|' read -r id title scope desc category plugin rec vst; do
    [[ -n $id ]] || continue
    [[ -n $vst ]] || vst=any
    jq -nc --arg id "$id" --arg title "$title" --arg scope "$scope" --arg desc "$desc" --arg category "$category" --arg plugin "$plugin" --arg vst "$vst" \
      --argjson recommended "$([[ $rec == yes ]] && echo true || echo false)" \
      '{id:$id,title:$title,scope:$scope,description:$desc,category:$category,plugin:$plugin,recommended:$recommended,vst:$vst}'
  done < <(fixes_catalog)
}

fix_applied_plugins() {
  fixes_state_init
  jq -r --arg id "$1" '.applied[$id] // [] | .[]' "$FIXES_STATE" 2>/dev/null
}

fix_is_global_applied() {
  fixes_state_init
  local r
  while IFS= read -r r; do
    [[ $r == __global__ ]] && return 0
  done < <(fix_applied_plugins "$1")
  return 1
}

fixes_applied_plugins() {
  fixes_state_init
  jq -r '.applied // {} | to_entries[] | .value[]' "$FIXES_STATE" 2>/dev/null |
    while IFS= read -r p; do
      [[ -n $p && $p != __global__ ]] || continue
      fix_plugin_canonical "$p"
    done | fix_dedupe_stems | sort -f -u
}

fixes_state_path_of() {
  local p="$1"
  case "$p" in
    vst:*)    p="${p#vst:}"; p="${p#*:}" ;;
    native:*) p="${p#native:}" ;;
    win:*)    p="${p#win:}" ;;
  esac
  printf '%s\n' "$p"
}

fix_plugin_canonical() {
  local p="$1" path stem
  [[ $p == __global__ ]] && { printf '%s\n' "$p"; return 0; }
  case "$p" in
    vst:*)    p="${p#vst:}"; p="${p#*:}" ;;
    native:*) p="${p#native:}" ;;
    win:*)    p="${p#win:}" ;;
  esac
  path="${p%/}"
  stem="${path##*/}"
  stem="${stem%%.*}"
  [[ -n $stem ]] || stem="$p"
  printf '%s\n' "$stem"
}

fix_applied_for_plugin() {
  local id="$1" plugin="$2" want stored
  want="$(fix_plugin_canonical "$plugin")"
  want="${want,,}"
  while IFS= read -r stored; do
    [[ -n $stored ]] || continue
    [[ $stored == __global__ ]] && return 0
    stored="$(fix_plugin_canonical "$stored")"
    [[ "${stored,,}" == "$want" ]] && return 0
  done < <(fix_applied_plugins "$id")
  return 1
}

fix_token_stem() {
  local token="$1" key stem
  [[ -n $token ]] || return 0
  while IFS= read -r key; do
    [[ -n $key ]] || continue
    stem="$(fix_plugin_canonical "$key")"
    if [[ "${stem,,}" == "${token,,}" ]]; then
      printf '%s\n' "$stem"
      return 0
    fi
  done < <(jq -r '(.plugins // {}) | keys[]' "$STATE_FILE" 2>/dev/null)
  printf '%s\n' "$token"
}

fix_dedupe_stems() {
  awk '{ k = tolower($0); if (!(k in seen)) { seen[k] = 1; print } }'
}

fix_set_applied_list() {
  local id="$1"; shift
  local tmp json
  if (($#)); then
    json="$(printf '%s\n' "$@" | fix_dedupe_stems | jq -R . | jq -s 'unique')"
  else
    json='[]'
  fi
  tmp="$(mktemp)"
  jq --arg id "$id" --argjson list "$json" '.applied[$id] = $list' "$FIXES_STATE" > "$tmp" && mv "$tmp" "$FIXES_STATE"
}

fixes_for_plugin_json() {
  local plugin="$1" id title scope desc category pfix rec vst applied
  case "$plugin" in
    *.lv2|*.lv2.disabled) return 0 ;;
  esac
  while IFS='|' read -r id title scope desc category pfix rec vst; do
    [[ -n $id ]] || continue
    [[ -n $vst ]] || vst=any
    applied=false
    fix_applied_for_plugin "$id" "$plugin" && applied=true
    jq -nc --arg id "$id" --arg title "$title" --arg scope "$scope" --arg desc "$desc" --arg category "$category" --arg plugin "$pfix" --arg vst "$vst" --argjson applied "$applied" \
      '{id:$id,title:$title,scope:$scope,description:$desc,category:$category,plugin:$plugin,applied:$applied,vst:$vst}'
  done < <(fixes_catalog)
}

fix_re_escape() {
  python3 - "$1" <<'FIX_ESC_PY'
import re, sys
B = chr(92)
# Chars re.escape() touches that are NOT regex metacharacters.
BARE = set(" .-_/")
name = sys.argv[1]
r = re.escape(name)
out, i = [], 0
while i < len(r):
    c = r[i]
    # re.escape leaves a quote alone (not a metachar) but an unescaped quote
    # ENDS the Lua string, silently truncating the rule.
    if c == chr(34):
        out.append(B + chr(34)); i += 1; continue
    if c != B:
        out.append(c); i += 1; continue
    # re.escape writes a literal backslash as a doubled pair; Lua must yield
    # one, so the source carries two.
    if i + 1 < len(r) and r[i + 1] == B:
        out.append(B + B); i += 2; continue
    if i + 1 >= len(r):
        out.append(B); i += 1; continue
    nxt = r[i + 1]
    if nxt == chr(34):
        out.append(B + chr(34)); i += 2; continue
    if nxt in BARE:
        out.append(nxt); i += 2; continue
    if nxt == "-":
        out.append("-")
    elif nxt == "]":
        out.append("]")
    elif nxt == "^":
        out.append("[a^]")
    else:
        out.append("[" + nxt + "]")
    i += 2; continue
print("".join(out))
FIX_ESC_PY
}

fix_render_rules() {
  local fix="$1"; shift
  local -a plugins=("$@")
  local p esc
  case "$fix" in
    wine_gui_input)
      printf '%s\n' '-- Keeps wine/yabridge plugin editor windows floating + unblurred.'
      printf '%s\n' 'o.window({ class = "^(yabridge-.*|.*\\.exe|wine.*)$" }, { float = true, no_blur = true })'
      for p in "${plugins[@]}"; do
        [[ -n $p ]] || continue
        esc="$(fix_re_escape "$(fix_plugin_canonical "$p")")"
        printf 'o.window({ title = "(?i).*%s.*", xwayland = true }, { float = true, no_blur = true, allows_input = true })\n' "$esc"
      done
      ;;
    wine_tooltip)
      printf '%s\n' '-- Ableton/Wine hover tooltips: float, no blur/animation, never focused.'
      printf '%s\n' 'o.window({ class = "^ableton live 12 suite\\.exe$", title = "^tooltip$" },'
      printf '%s\n' '         { float = true, no_blur = true, no_anim = true, no_focus = true,'
      printf '%s\n' '           suppress_event = "activate activatefocus" })'
      ;;
    cursor_no_warp)
      printf '%s\n' '-- GLOBAL: stop Hyprland warping/recentering the cursor on focus changes.'
      printf '%s\n' 'hl.config({ cursor = { no_warps = true, persistent_warps = true } })'
      ;;
    msvc_runtime)
      ;;
  esac
}

apm_daw_prefixes() {
  local pf
  for pf in "$HOME"/.wine*; do
    local hc="$pf/drive_c/ProgramData/Kilohearts/HeartCore.core_64"
    [[ -f $hc && ! -L $hc ]] || continue
    [[ -d $pf/drive_c/ProgramData/Kilohearts && ! -L $pf/drive_c/ProgramData/Kilohearts ]] || continue
    printf '%s\n' "$pf"; break
  done
  for pf in "$HOME"/.wine*; do
    local iz="$pf/drive_c/Program Files/iZotope"
    [[ -d $iz && ! -L $iz ]] || continue
    compgen -G "$iz/*/Cores" >/dev/null 2>&1 || continue
    printf '%s\n' "$pf"; break
  done
  for pf in "$HOME"/.wine*; do
    [[ -d $pf/drive_c ]] || continue
    compgen -G "$pf/drive_c/ProgramData/Ableton/Live */Program/Ableton Live*.exe" \
      >/dev/null 2>&1 || continue
    printf '%s\n' "$pf"
  done
  return 0
}

apm_daw_prefixes_unique() {
  local pf seen=" "
  while IFS= read -r pf; do
    [[ -n $pf ]] || continue
    [[ $seen == *" $pf "* ]] && continue
    seen="$seen$pf "
    printf '%s\n' "$pf"
  done < <(apm_daw_prefixes)
}

apm_prefix_wine_root() {
  local pf="$1" helper d
  if [[ $pf == "$HOME/.wine-vst" || $pf == "$HOME"/.wine-vst* ]]; then
    helper="$HOME/mosquitomarchy/code/lib/wine-runtime-daw.bash"
    [[ -f $helper ]] || helper="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/lib/wine-runtime-daw.bash"
    if [[ -f $helper ]] && source "$helper" 2>/dev/null; then
      d="$(mosquitomarchy_nspa_wine_dir)"
      [[ -n $d ]] && { printf '%s' "$(dirname "$d")"; return; }
    fi
  fi
  printf '%s' /usr
}

apm_has_real_msvc_atomic_wait() {
  local pf="$1" f="$1/drive_c/windows/system32/msvcp140_atomic_wait.dll" sym
  [[ -f $f && ! -L $f ]] || return 1
  if grep -qa "Wine builtin DLL" "$f"; then
    return 1
  fi
  command -v objdump >/dev/null 2>&1 || return 0
  local exports sym
  exports="$(objdump -p "$f" 2>/dev/null)" || return 1
  for sym in __std_atomic_notify_all_direct __std_atomic_notify_one_direct \
             __std_atomic_wait_direct __std_atomic_wait_get_deadline \
             __std_atomic_wait_get_remaining_timeout; do
    [[ $exports == *"$sym"* ]] || return 1
  done
  return 0
}

apm_plugin_needs_msvc_atomic_wait() {
  [[ -f $1 ]] || return 1
  command -v objdump >/dev/null 2>&1 || return 1
  local imports
  imports="$(objdump -p "$1" 2>/dev/null)" || return 1
  [[ ${imports,,} == *msvcp140_atomic_wait* ]]
}

fix_install_msvc_runtime() {
  local pf root missing=() installed=() seen=" " candidates=()
  command -v winetricks >/dev/null 2>&1 || {
    warn "winetricks is not installed -- the Microsoft C++ runtime cannot be added"
    return 0
  }
  while IFS= read -r pf; do
    [[ -n $pf && -d $pf/drive_c ]] || continue
    [[ $seen == *" $pf "* ]] && continue
    seen="$seen$pf "
    candidates+=("$pf")
  done < <(apm_daw_prefixes_unique; printf '%s\n' "$@")
  for pf in "${candidates[@]}"; do
    apm_has_real_msvc_atomic_wait "$pf" && continue
    missing+=("$pf")
  done
  if ((${#missing[@]} == 0)); then
    ok "the Microsoft C++ runtime is already present in every DAW prefix"
    return 0
  fi
  for pf in "${missing[@]}"; do
    root="$(apm_prefix_wine_root "$pf")"
    if PATH="$root/bin:$PATH" WINEPREFIX="$pf" winetricks -q vcrun2022 >/dev/null 2>&1 \
       && apm_has_real_msvc_atomic_wait "$pf"; then
      installed+=("$pf")
    else
      warn "the Microsoft C++ runtime could not be installed in $pf"
    fi
  done
  ((${#installed[@]})) && ok "Microsoft C++ runtime installed in: ${installed[*]}"
  command -v true >/dev/null 2>&1
  return 0
}

fix_write_block() {
  local fix="$1"; shift
  local -a plugins=("$@")
  [[ $fix == msvc_runtime ]] && return 0
  local lua="$HOME/.config/hypr/hyprland.lua"
  [[ -f $lua ]] || { warn "hyprland.lua not found — fix rules not written"; return 0; }
  local _before; _before="$(mktemp)"
  cp -p "$lua" "$_before"
  if ! FIX_STRIP="$fix" python3 - "$lua" <<'PYLUA'
import os, re, sys
path = sys.argv[1]
fix = os.environ["FIX_STRIP"]
with open(path, encoding="utf-8") as f:
    original = f.read()
# Bounded strip: never cross the next `-- >>> ...` start marker, so a block
# with a missing end marker can't swallow unrelated content.
data = re.sub(
    r"(?ms)^-- >>> mosquito_fix_" + re.escape(fix) + r"\n(?:(?!^-- >>> ).)*?^-- <<< mosquito_fix_" + re.escape(fix) + r"[^\n]*\n?",
    "",
    original,
)
def has_preamble(s):
    return "default.hypr.omarchy" in s or "require(" in s
if not data.strip() or (has_preamble(original) and not has_preamble(data)):
    sys.stderr.write("refusing to write a gutted hyprland.lua\n")
    sys.exit(3)
with open(path, "w", encoding="utf-8") as f:
    f.write(data)
PYLUA
  then
    rm -f "$_before"
    warn "hyprland.lua looks gutted — fix rules left untouched"
    return 0
  fi
  if ((${#plugins[@]})); then
    {
      printf '%s\n' "-- >>> mosquito_fix_${fix}"
      printf '%s\n' "-- mosquito fix: $(fix_title_for "$fix") — applied for: ${plugins[*]}"
      fix_render_rules "$fix" "${plugins[@]}"
      printf '%s\n' "-- <<< mosquito_fix_${fix}"
    } >> "$lua"
    ok "hyprland rule block written: $fix"
  else
    ok "hyprland rule block removed: $fix"
  fi
  if cmp -s "$_before" "$lua"; then
    rm -f "$_before"
    return 0
  fi
  rm -f "$_before"
  if command -v hyprctl >/dev/null 2>&1; then hyprctl reload >/dev/null 2>&1 || true; fi
}

fix_apply() {
  local plugin="$1"; shift
  (($#)) || { echo "no fixes given" >&2; return 2; }
  fixes_state_init
  local fix scope target
  for fix in "$@"; do
    fix_id_valid "$fix" || { echo "unknown fix: $fix" >&2; return 2; }
    scope="$(fix_scope_of "$fix")"
    target="$(fix_plugin_canonical "$plugin")"
    local -a list=()
    if [[ $scope == global ]]; then
      list=("__global__")
    else
      list=("$target")
      local p
      while IFS= read -r p; do
        [[ -n $p ]] || continue
        [[ "${p,,}" == "${target,,}" ]] && continue
        list+=("$p")
      done < <(fix_applied_plugins "$fix")
    fi
    case "$fix" in
      msvc_runtime) fix_install_msvc_runtime ;;
    esac
    fix_set_applied_list "$fix" "${list[@]}"
    local -a plugins=()
    while IFS= read -r p; do [[ -n $p ]] && plugins+=("$p"); done < <(fix_applied_plugins "$fix")
    fix_write_block "$fix" "${plugins[@]}"
    ok "fix applied: $(fix_title_for "$fix")"
  done
}

fix_remove() {
  local plugin="$1"; shift
  (($#)) || { echo "no fixes given" >&2; return 2; }
  fixes_state_init
  local fix target p
  for fix in "$@"; do
    target="$(fix_plugin_canonical "$plugin")"
    local -a list=()
    while IFS= read -r p; do
      [[ -n $p ]] || continue
      [[ $p == __global__ ]] && continue
      [[ "${p,,}" == "${target,,}" ]] && continue
      list+=("$p")
    done < <(fix_applied_plugins "$fix")
    fix_set_applied_list "$fix" "${list[@]}"
    local -a plugins=()
    while IFS= read -r p; do [[ -n $p ]] && plugins+=("$p"); done < <(fix_applied_plugins "$fix")
    fix_write_block "$fix" "${plugins[@]}"
    ok "fix removed: $(fix_title_for "$fix")"
  done
}

known_plugin_fixes() {
  awk -F'|' '!/^#/ && NF>=7 { print $1 "|" $5 }' "$KNOWN_PLUGINS_FILE"
}

known_plugin_recommended_fixes() {
  awk -F'|' '!/^#/ && NF>=7 && $6!="no" && $6!="" { print $1 "|" $6 }' "$KNOWN_PLUGINS_FILE"
}

apply_known_fixes_for() {
  local want="$1" pat ids fix
  [[ -n $want ]] || return 0
  while IFS='|' read -r pat ids; do
    [[ -n $pat && -n $ids ]] || continue
    [[ "${pat,,}" == "${want,,}" ]] || continue
    local rec_ids stem
    rec_ids="$(awk -F'|' -v w="$pat" '$1==w{print $6}' <<<"$(known_plugin_recommended_fixes)")"
    stem="$(fix_token_stem "$pat")"
    for fix in $ids; do
      fix_apply "$stem" "$fix"
      if [[ " $rec_ids " == *" $fix "* ]]; then
        ok "fix applied (recommended): $fix"
      else
        msg "fix applied (not recommended -- applied because it is listed for $pat): $fix"
      fi
    done
  done < <(known_plugin_fixes)
}

propose_fixes_after_install() {
  local plugin="$1" id title scope desc category pfix
  [[ -n $plugin ]] || return 0
  local -a ids=()
  while IFS='|' read -r id title scope desc category pfix; do
    [[ -n $id ]] || continue
    [[ $scope == plugin ]] || continue
    fix_applied_for_plugin "$id" "$plugin" && continue
    ids+=("$id")
  done < <(fixes_catalog)
  if ((${#ids[@]})); then
    ui_confirm "Apply fixes for $(basename "$(fixes_state_path_of "$plugin")") now?" \
      && fix_apply "$plugin" "${ids[@]}" || true
  fi
  return 0
}

FIX_PREF_FILE=""

apm_fix_pref_file() {
  printf '%s\n' "${FIX_PREF_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/audio-plugin-manager/fix-prefs}"
}

apm_fix_pref_get() {
  local v want="${2:-yes}"
  v="$(grep -E "^$1=" "$(apm_fix_pref_file)" 2>/dev/null | tail -1 | cut -d= -f2-)"
  v="${v%\"}"; v="${v#\"}"; v="${v%\'}"; v="${v#\'}"
  [[ -z $v ]] && v="$want"
  case "$v" in no) printf 'no\n' ;; *) printf 'yes\n' ;; esac
}

apm_fix_pref_set() {
  local key="$1" v="${2:-yes}" f tmp
  case "$v" in yes|no) ;; *) return 1 ;; esac
  f="$(apm_fix_pref_file)"
  mkdir -p "$(dirname "$f")" 2>/dev/null || return 1
  tmp="$(mktemp)" || return 1
  if [[ -f $f ]]; then
    grep -vE "^$key=" "$f" > "$tmp" 2>/dev/null || true
  fi
  printf '%s="%s"\n' "$key" "$v" >> "$tmp"
  sort -o "$tmp" "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$f" || return 1
  chmod 0644 "$f" 2>/dev/null || true
  return 0
}

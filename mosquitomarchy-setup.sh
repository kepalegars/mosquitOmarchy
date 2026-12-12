#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/./code/lib/gui-run.bash"  # gui-run: reopen in a terminal when launched from a file manager
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/code/lib/elevate.bash"  # mq_sudo: native pkexec prompt when not root
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/code/lib/keybindings.bash"  # kb_*: SUPER keybindings managed block in bindings.lua
[[ -f "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/code/lib/go-build-env.bash" ]] && source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/code/lib/go-build-env.bash"
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB_ONLY="${MOSQUITOMARCHY_LIB_ONLY:-0}"
YES=0 STATUS_ONLY=0 UPDATE_OK=0 UNINSTALL_DELEGATE=0 PURGE=0
MODE=""          # "" = normal ; backup | list | restore | update-repo
RESTORE_FILE=""
VST_MODE=""      # "" = ask (interactive) ; list | full | none
INCLUDES=()
if (( ! LIB_ONLY )); then
  for a in "$@"; do case "$a" in
    -y|--yes) YES=1 ;;
    --status) STATUS_ONLY=1 ;;
    --update) UPDATE_OK=1 ;;
    --uninstall) UNINSTALL_DELEGATE=1 ;;
    --purge) PURGE=1 ;;
    --include=*) INCLUDES+=("${a#*=}") ;;
    --backup) MODE=backup ;;
    --vst-backup=*)
      VST_MODE="${a#*=}"
      case "$VST_MODE" in
        ask|list|full|none) ;;
        *) echo "--vst-backup expects ask|list|full|none, got '$VST_MODE'" >&2; exit 1 ;;
      esac
      ;;
    --zen=*)
      case "${a#*=}" in
        yes|no) ;;
        *) echo "--zen expects yes|no, got '${a#*=}'" >&2; exit 1 ;;
      esac
      [[ "${a#*=}" == no ]] && export BACKUP_SKIP_ZEN=1
      ;;
    --mixbay=*)
      case "${a#*=}" in
        yes|no) ;;
        *) echo "--mixbay expects yes|no, got '${a#*=}'" >&2; exit 1 ;;
      esac
      [[ "${a#*=}" == no ]] && export BACKUP_SKIP_MIXBAY=1
      ;;
    --list) MODE=list ;;
    --restore) MODE=restore ;;
    --restore=*) MODE=restore; RESTORE_FILE="${a#*=}" ;;
    --update-repo) MODE=update-repo ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) echo "Unknown option: $a (supported: -y --status --update --uninstall --include=<mod> --backup [--vst-backup=ask|list|full|none] [--zen=yes|no] [--mixbay=yes|no] --list --restore[=FILE] --update-repo)" >&2; exit 1 ;;
  esac; done
fi

COMPOSE="$HOME/.config/windows/docker-compose.yml"

G='\033[1;32m'; B='\033[1;34m'; Y='\033[1;33m'; R='\033[1;31m'; D='\033[2m'; N='\033[0m'
msg(){ printf "${B}==>${N} %s\n" "$*"; }
ok(){ printf " ${G}✓${N} %s\n" "$*"; }
warn(){ printf " ${Y}!${N} %s\n" "$*"; }
err(){ printf " ${R}✗${N} %s\n" "$*" >&2; }
info(){ msg "$*"; }
hr(){ printf '%.0s─' {1..72}; echo; }

_MQ_INSTALLED_CACHE=""
_mq_installed(){
  [[ -n $_MQ_INSTALLED_CACHE ]] && return 0
  _MQ_INSTALLED_CACHE="$(pacman -Q 2>/dev/null | awk '{print $1}')" || _MQ_INSTALLED_CACHE=""
}
pkg_has(){
  _mq_installed
  [[ $'
'$_MQ_INSTALLED_CACHE$'
' == *$'\n'"$1"$'\n'* ]]
}

export GUM_CHOOSE_SELECTED_BACKGROUND=""
export GUM_FILTER_SELECTED_BACKGROUND=""

ask(){
  local q="$1" def="${2:-y}" r
  ((YES)) && { ok "(auto) $q -> yes"; return 0; }
  if command -v gum >/dev/null; then
    gum confirm "$q" --default=$([[ $def == y ]] && echo true || echo false) && return 0 || return 1
  fi
  read -rp "$q [$([ $def = y ] && echo Y/n || echo y/N)] " r
  r="${r:-$def}"; [[ $r =~ ^[oOyY] ]]
}

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-custom-scripts"
EXCLUDED_FILE="$STATE_DIR/excluded"

load_excluded(){
  EXCLUDED=()
  [[ -f "$EXCLUDED_FILE" ]] || return 0
  local m
  while IFS= read -r m || [[ -n $m ]]; do
    [[ -z $m ]] && continue
    [[ $m == keys ]] && m=keybindings                # renamed module id (old state files)
    [[ $m == ableton ]] && m=ableton-wires-wl          # renamed module id (old state files)
    [[ $m == davinci ]] && m=davinci-resolve       # renamed module id (old state files)
    [[ $m == achraff ]] && m=achraf67              # renamed module id (old state files)
    EXCLUDED+=("$m")
  done < "$EXCLUDED_FILE"
}

is_excluded(){
  ((${#EXCLUDED[@]})) || return 1
  local m; for m in "${EXCLUDED[@]}"; do [[ $m == "$1" ]] && return 0; done; return 1
}

skip_excluded(){
  is_excluded "$1" || return 1
  local st; st="$(module_state "$1" 2>/dev/null || true)"; st="${st%%:*}"
  if [[ $st == ok || $st == partial ]]; then
    unexclude "$1" 2>/dev/null || true
    return 1
  fi
  return 0
}

apply_includes(){
  local inc m new
  ((${#INCLUDES[@]})) || return 0
  for inc in "${INCLUDES[@]}"; do
    if is_excluded "$inc"; then
      new=()
      for m in "${EXCLUDED[@]}"; do [[ $m == "$inc" ]] || new+=("$m"); done
      EXCLUDED=("${new[@]}")
      ok "Module '$inc' re-offered (--include)."
    fi
  done
}

unexclude(){
  local m new=() rest
  for m in "${EXCLUDED[@]:-}"; do [[ -n $m && $m == "$1" ]] || new+=("$m"); done
  EXCLUDED=("${new[@]}")
  if ((${#EXCLUDED[@]})); then
    printf '%s\n' "${EXCLUDED[@]}" > "$EXCLUDED_FILE"
  else
    rm -f "$EXCLUDED_FILE"
  fi
  ok "Module '$1' re-offered (removed from the excluded state)."
}

record_excluded(){ # $1 = module id: adds it to the excluded state (dedup)
  local m
  if [[ -f "$EXCLUDED_FILE" ]]; then
    while IFS= read -r m || [[ -n $m ]]; do [[ $m == "$1" ]] && return 0; done < "$EXCLUDED_FILE"
  fi
  mkdir -p "$(dirname "$EXCLUDED_FILE")"
  printf '%s\n' "$1" >> "$EXCLUDED_FILE"
}

REPO_DIR="${OMARCHY_SCRIPTS_REPO:-$SCRIPT_DIR}"
REPO_REMOTE="${OMARCHY_SCRIPTS_REMOTE:-origin}"
REPO_BRANCH="master"

REPO_VERSION="$(cat "$SCRIPT_DIR/VERSION" 2>/dev/null || echo 2.0.0)"
declare -A SCRIPT_VERSIONS=()
if [[ -r "$SCRIPT_DIR/VERSIONS" ]]; then
  while IFS='=' read -r _vid _vver || [[ -n $_vid ]]; do
    [[ $_vid =~ ^[A-Za-z0-9._-]+$ && $_vver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
      && SCRIPT_VERSIONS[$_vid]="$_vver"
  done < "$SCRIPT_DIR/VERSIONS"
fi
MV=''
module_version_into(){ MV="${SCRIPT_VERSIONS[$1]:-${SCRIPT_VERSIONS[default]:-$REPO_VERSION}}"; }
module_version(){ module_version_into "$1"; printf '%s\n' "$MV"; }

update_baseline_dir(){ printf '%s/.local/state/mosquitomarchy/update-baseline' "$HOME"; }
update_baseline_file(){
  local id="$1"
  [[ $id =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  printf '%s/%s.txt' "$(update_baseline_dir)" "$id"
}

update_repo_short_head(){ git -C "$REPO_DIR" rev-parse --short HEAD 2>/dev/null || true; }

update_path_is_noise(){
  case "$1" in
    *.backup*|*.bak|*.orig|*~|*.swp|*.swo|*.experimental*|*.log) return 0 ;;
    *) return 1 ;;
  esac
}

update_working_paths(){
  [[ -d "$REPO_DIR/.git" ]] || return 0
  git -C "$REPO_DIR" diff --name-only HEAD 2>/dev/null || true
  git -C "$REPO_DIR" diff --name-only --cached 2>/dev/null || true
  local e p
  while IFS= read -r -d '' e || [[ -n $e ]]; do
    [[ ${e:0:2} == "??" ]] || continue
    p="${e:3}"
    [[ -n $p ]] || continue
    update_path_is_noise "$p" && continue
    printf '%s\n' "$p"
  done < <(git -C "$REPO_DIR" status --porcelain=v1 --untracked-files=all -z 2>/dev/null || true)
}

update_owned_paths_for(){
  local want="$1" p m
  [[ -n $want ]] || return 0
  declare -A seen=()
  while IFS= read -r p || [[ -n $p ]]; do
    [[ -n $p ]] || continue
    m="$(module_of_path "$p")"
    [[ $m == "$want" ]] || continue
    if [[ -z ${seen[$p]:-} ]]; then
      seen[$p]=1
      printf '%s\n' "$p"
    fi
  done < <(update_working_paths)
}

record_update_baseline(){
  local id="$1" dir head tmp p f h
  [[ -n ${id:-} ]] || return 0
  command -v git >/dev/null 2>&1 || return 0
  [[ -d "$REPO_DIR/.git" ]] || return 0
  dir="$(update_baseline_dir)"
  mkdir -p "$dir" 2>/dev/null || return 0
  head="$(git -C "$REPO_DIR" rev-parse HEAD 2>/dev/null || true)"
  tmp="$(mktemp "$dir/.$id.XXXXXX" 2>/dev/null || true)"
  [[ -n $tmp ]] || return 0
  {
    printf 'repo\t%s\n' "$REPO_DIR"
    printf 'commit\t%s\n' "$head"
    while IFS= read -r p || [[ -n $p ]]; do
      [[ -n $p ]] || continue
      f="$REPO_DIR/$p"
      if [[ -f $f ]]; then
        h="$(git -C "$REPO_DIR" hash-object -- "$f" 2>/dev/null || true)"
        [[ -n $h ]] || h="unhashable"
        printf 'file\t%s\t%s\n' "$h" "$p"
      else
        printf 'deleted\t%s\n' "$p"
      fi
    done < <(update_owned_paths_for "$id")
  } >"$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 0; }
  mv -f "$tmp" "$(update_baseline_file "$id")" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  return 0
}

update_baseline_lookup(){
  local id="$1" want="$2" f repo kind a b
  f="$(update_baseline_file "$id" 2>/dev/null || true)"
  [[ -n $f && -f $f ]] || { printf 'absent\n'; return 0; }
  repo="$(awk -F'\t' '$1=="repo"{print $2; exit}' "$f" 2>/dev/null || true)"
  [[ $repo == "$REPO_DIR" ]] || { printf 'absent\n'; return 0; }
  while IFS=$'\t' read -r kind a b || [[ -n $kind ]]; do
    case "$kind" in
      file) [[ $b == "$want" ]] && { printf 'hash:%s\n' "$a"; return 0; } ;;
      deleted) [[ $a == "$want" ]] && { printf 'deleted\n'; return 0; } ;;
    esac
  done <"$f"
  printf 'absent\n'
}

update_baseline_commit(){
  local id="$1" f
  f="$(update_baseline_file "$id" 2>/dev/null || true)"
  [[ -n $f && -f $f ]] || return 0
  awk -F'\t' -v root="$REPO_DIR" '
    $1=="repo"{ok=($2==root)}
    ok && $1=="commit"{print $2; exit}
  ' "$f" 2>/dev/null || true
}

update_baseline_paths(){
  local id="$1" f
  f="$(update_baseline_file "$id" 2>/dev/null || true)"
  [[ -n $f && -f $f ]] || return 0
  awk -F'\t' -v root="$REPO_DIR" '
    $1=="repo"{ok=($2==root); next}
    ok && $1=="file"{print $3}
    ok && $1=="deleted"{print $2}
  ' "$f" 2>/dev/null || true
}

update_pending_paths_for(){
  local id="$1"
  shift
  declare -A seen=()
  local p
  for p in "$@"; do
    if [[ -n $p && -z ${seen[$p]:-} ]] && update_path_is_pending "$id" "$p"; then
      seen[$p]=1
      printf '%s\n' "$p"
    fi
  done
  while IFS= read -r p || [[ -n $p ]]; do
    if [[ -n $p && -z ${seen[$p]:-} ]] && update_path_is_pending "$id" "$p"; then
      seen[$p]=1
      printf '%s\n' "$p"
    fi
  done < <(update_baseline_paths "$id")
  return 0
}

update_path_is_pending(){
  local id="$1" p="$2" f cur recorded
  f="$REPO_DIR/$p"
  recorded="$(update_baseline_lookup "$id" "$p")"
  case "$recorded" in
    absent) return 0 ;;
    deleted) [[ -e $f ]] && return 0 || return 1 ;;
    hash:*)
      [[ -e $f ]] || return 0
      cur="$(git -C "$REPO_DIR" hash-object -- "$f" 2>/dev/null || true)"
      [[ -n $cur && $cur == "${recorded#hash:}" ]] && return 1 || return 0
      ;;
  esac
  return 0
}

update_rename_source(){
  local want="$1" st src dst
  [[ -d "$REPO_DIR/.git" ]] || return 0
  while IFS=$'\t' read -r st src dst || [[ -n $st ]]; do
    if [[ ${st:0:1} == R && -n ${dst:-} && $dst == "$want" ]]; then
      printf '%s\n' "$src"
      return 0
    fi
  done < <(git -C "$REPO_DIR" diff --find-renames --name-status HEAD 2>/dev/null || true)
  return 0
}

update_file_kind(){
  local p="$1" f="$REPO_DIR/$1" base="${1##*/}"
  case "$p" in
    *.sh) printf 'installer/setup script'; return 0 ;;
    *.go) printf 'TUI source'; return 0 ;;
    *.md) printf 'documentation/notes'; return 0 ;;
    *.json|*.jsonc) printf 'config/menu metadata'; return 0 ;;
    *.png|*.jpg|*.jpeg|*.svg|*.ico) printf 'icon/image asset'; return 0 ;;
    *.tsv|*.csv|*.txt) printf 'data catalog'; return 0 ;;
  esac
  if [[ ! -e $f ]]; then printf 'file'; return 0; fi
  if [[ -x $f ]] && [[ $base != *.* ]] \
    && [[ $(git -C "$REPO_DIR" diff --numstat -- "$p" 2>/dev/null | awk '{print $1}') == "-" ]]; then
    printf 'built executable'; return 0
  fi
  if [[ $base != *.* ]]; then printf 'helper script/data file'; else printf 'file'; fi
}

update_path_change_summary(){
  local p="$1" f="$REPO_DIR/$1" st change status rest kind line
  local src dst stats add del cur old
  st="$(git -C "$REPO_DIR" status --porcelain=v1 -- "$p" 2>/dev/null || true)"
  if [[ $st == '??'* ]]; then
    change="?? $p"
  else
    change="$(git -C "$REPO_DIR" diff --find-renames --name-status HEAD -- "$p" 2>/dev/null | head -n 1 || true)"
    [[ -n $change ]] || change="M	$p"
  fi
  status="${change:0:1}"
  rest="${change:1}"
  if [[ $status == "A" || $status == "M" ]]; then
    src="$(update_rename_source "$p")"
    if [[ -n $src ]]; then
      change="R070	$src	$p"
      status="R"
    fi
  fi
  kind="$(update_file_kind "$p")"
  case "$status" in
    '?')
      if stats="$(git -C "$REPO_DIR" diff --no-index --numstat -- /dev/null -- "$f" 2>/dev/null || true)"; then
        add="$(printf '%s' "$stats" | awk '{print $1}')"
        del="$(printf '%s' "$stats" | awk '{print $2}')"
        if [[ $add == "-" ]]; then line="added (untracked $kind)";
        elif [[ $add =~ ^[0-9]+$ && $del =~ ^[0-9]+$ ]]; then line="added (untracked $kind, +$add/-$del lines)";
        else line="added (untracked $kind)"; fi
      else
        line="added (untracked $kind)"
      fi
      ;;

    A) line="added ($kind)" ;;
    D)
      if old="$(git -C "$REPO_DIR" cat-file -s "HEAD:$p" 2>/dev/null || true)"; then
        line="removed ($kind, was $old bytes)"
      else
        line="removed ($kind)"
      fi
      ;;
    R)
      IFS=$'\t' read -r _ src dst <<<"$change"
      stats="$(git -C "$REPO_DIR" diff --numstat -- "$dst" 2>/dev/null | awk '{print $1, $2}')"
      add="${stats%% *}"; del="${stats##* }"
      if [[ -n $add && $add != "-" && ($add != "0" || $del != "0") ]]; then
        line="moved from $src ($kind, edited +$add/-$del lines)"
      else
        line="moved from $src ($kind)"
      fi
      ;;
    M)
      stats="$(git -C "$REPO_DIR" diff --numstat -- "$p" 2>/dev/null | awk '{print $1, $2}')"
      add="${stats%% *}"; del="${stats##* }"
      if [[ $add == "-" ]]; then
        cur="$(stat -c%s "$f" 2>/dev/null || true)"
        old="$(git -C "$REPO_DIR" cat-file -s "HEAD:$p" 2>/dev/null || true)"
        if [[ -n $cur && -n $old ]]; then
          line="rebuilt ($kind, $old → $cur bytes; no text diff available)"
        else
          line="rebuilt ($kind; no text diff available)"
        fi
      elif [[ -n $add ]]; then
        line="edited ($kind, +$add/-$del lines)"
      else
        line="touched ($kind)"
      fi
      ;;
    *) line="changed ($kind)" ;;
  esac
  printf '%s %s — %s\n' "$status" "$p" "$line"
}

update_module_change_details(){
  local id="$1" state="$2" base="$3" applied="$4"
  shift 4
  UPDATE_DETAIL_REASON=""
  UPDATE_DETAIL_BASE="$base"
  UPDATE_DETAIL_APPLIED="$applied"
  UPDATE_DETAIL_FILES=()
  UPDATE_DETAIL_CHANGES=()
  local p line nbehavior=0 ndocs=0 nartifact=0 kind
  for p in "$@"; do
    [[ -n $p ]] || continue
    line="$(update_path_change_summary "$p")"
    UPDATE_DETAIL_FILES+=("$p")
    UPDATE_DETAIL_CHANGES+=("$line")
    kind="$(update_file_kind "$p")"
    case "$kind" in
      documentation/notes*) ndocs=$((ndocs+1)) ;;
      built\ executable*) nartifact=$((nartifact+1)) ;;
      *) nbehavior=$((nbehavior+1)) ;;
    esac
  done
  if ((${#UPDATE_DETAIL_FILES[@]} == 0)); then
    UPDATE_DETAIL_REASON="Installed ($state); no owned file-level changes detected."
    return 0
  fi
  local scope="working-tree changes (repo base ${base:-unknown})"
  [[ -n $applied ]] && scope="changes since applied scripts ${applied:0:7} (repo base ${base:-unknown})"
  if ((nbehavior == 0 && ndocs > 0)); then
    UPDATE_DETAIL_REASON="Installed ($state); docs-only change across ${#UPDATE_DETAIL_FILES[@]} file(s); $scope."
  elif ((nbehavior == 0 && nartifact > 0)); then
    UPDATE_DETAIL_REASON="Installed ($state); only tracked build artifact(s) changed; $scope. Reapply rebuilds/verifies the install."
  else
    UPDATE_DETAIL_REASON="Installed ($state); ${#UPDATE_DETAIL_FILES[@]} owned file(s) changed; $scope. Reapply is idempotent."
  fi
}

repo_update_avail(){ # 0 if a GitHub version is newer than the local one
  command -v git >/dev/null 2>&1 || return 1
  [[ -d "$REPO_DIR/.git" ]] || return 1
  local local_head remote_head
  local_head="$(git -C "$REPO_DIR" rev-parse HEAD 2>/dev/null || true)"
  [[ -n "$local_head" ]] || return 1
  remote_head="$(timeout 15 git -C "$REPO_DIR" ls-remote "$REPO_REMOTE" "refs/heads/$REPO_BRANCH" 2>/dev/null | awk '{print $1}' | head -1)"
  [[ -n "$remote_head" ]] || return 1
  if ! git -C "$REPO_DIR" cat-file -e "${remote_head}^{commit}" 2>/dev/null; then
    timeout 20 git -C "$REPO_DIR" fetch --quiet "$REPO_REMOTE" "$REPO_BRANCH" >/dev/null 2>&1 || true
  fi
  [[ "$remote_head" != "$local_head" ]] \
    && git -C "$REPO_DIR" merge-base --is-ancestor "$local_head" "$remote_head" 2>/dev/null
}

update_repo_ff(){
  local out rc
  out="$(git -C "$REPO_DIR" fetch "$REPO_REMOTE" "$REPO_BRANCH" 2>&1)" \
    rc=$? || rc=$?
  if ((rc == 0)); then
    out="$(git -C "$REPO_DIR" merge --ff-only FETCH_HEAD 2>&1)" \
      rc=$? || rc=$?
  fi
  if ((rc == 0)); then
    ok "Repo updated (git fetch + merge --ff-only)."
    return 0
  fi
  err "Update failed: $out"
  err "Nothing changed — your local checkout is kept as-is."
  return 1
}

check_repo_update(){
  if repo_update_avail; then
    msg "Update zone"
    warn "The GitHub repo has a newer version than the local one ($REPO_DIR)."
    echo "  • Owner mode: updates the repo as fast as possible (recommended)."
    echo "  • Emergency : a user may self-update from GitHub — do it with care."
    echo "  • Recommended: wait for the owner's update instead of pulling yourself."
    if ((YES)); then
      warn "(auto) not updating without confirmation — run ./mosquitomarchy-setup.sh --update-repo to pull."
      return 0
    fi
    if ask "Apply the update now (git pull, then re-run the modules)?" n; then
      if update_repo_ff; then
        ok "Update applied — run ./mosquitomarchy-setup.sh --update to re-apply the modules in their latest form."
      fi
    else
      ok "Kept as-is (check later, or --update-repo)."
    fi
  fi
}

st_reaper(){
  pkg_has reaper || { echo missing; return; }
  [[ -x "$HOME/.local/bin/reaper-launch" ]] && echo ok || echo partial
}
st_audio(){
  local out ok=0 part=0
  out="$(bash "$AUDIO_STACK_DIR/setup-audio-stack.sh" --status 2>/dev/null)" || { echo missing; return; }
  while read -r _name state _rest; do
    [[ $state == ok ]] && ok=$((ok+1))
    [[ $state == partial* ]] && part=$((part+1))
  done <<<"$out"
  if ((ok == 5)); then echo ok
  elif ((ok + part > 0)); then echo partial
  else echo missing; fi
}
st_bitwig(){
  local bw_installed=0
  if flatpak list 2>/dev/null | grep -q com.bitwig.BitwigStudio; then
    bw_installed=1
  elif pkg_has bitwig-studio; then
    bw_installed=1
  fi
  if ((bw_installed)); then echo ok; else echo missing; fi
}
st_windows_vm(){
  [[ -x "$HOME/.local/bin/windows-vm-usb" ]] || { echo missing; return; }
  [[ -x "$HOME/.local/bin/winvm" ]] || { echo partial; return; }
  local debloat_ok=1
  if [[ -f $COMPOSE ]] && ! grep -q ":/oem" "$COMPOSE"; then debloat_ok=0; fi
  ((debloat_ok)) && echo ok || echo partial
}
st_omarchy_vm(){
  [[ -x "$HOME/.local/bin/omarchy-vm" ]] || { echo missing; return; }
  local miss=""
  [[ -x "$HOME/.local/bin/omarchy-vm-tui.sh" ]] || miss="${miss:+$miss, }omarchy-vm-tui.sh"
  [[ -x "$HOME/.local/bin/launch-omarchy-tui.sh" ]] || miss="${miss:+$miss, }launch-omarchy-tui.sh"
  if [[ -f $MENU ]] && ! grep -qF "mosquitOmarchy_OmarchyVm" "$MENU"; then
    miss="${miss:+$miss, }its Omarchy menu row"
  fi
  if [[ -f $HYPRLAND ]] && ! grep -qF "mosquitOmarchy_OmarchyVm" "$HYPRLAND"; then
    miss="${miss:+$miss, }its Hyprland rule"
  fi
  if [[ -f $HYPRLAND ]] && ! grep -qF "omarchy-vm-focus" "$HYPRLAND"; then
    miss="${miss:+$miss, }its SUPER+ALT+V focus binding"
  fi
  [[ -n $miss ]] && { echo "partial:missing ${miss# }"; return; }
  echo ok
}
_wires_root(){ printf '%s\n' "${MOSQUITOMARCHY_WIRES_ROOT:-${XDG_DATA_HOME:-$HOME/.local/share}/mosquitomarchy/runtime/wires/root}"; }
_wires_work(){ printf '%s\n' "$(_wires_root)/Works/${1:-Ableton-WL}"; }

st_ableton_wires_wl(){
  local work pl
  work="$(_wires_work)"; pl="$work/PLUGS.WIRES"
  [[ -f $pl ]] && grep -qx 'ableton-live-12' "$pl" || { echo missing; return; }
  [[ -d "$work/environment/drive_c" && -f "$work/VERSION.WIRES" ]] || { echo partial; return; }
  echo ok
}

st_ableton_wires_x11(){
  local work pl
  work="$(_wires_work Ableton-X11)"; pl="$work/PLUGS.WIRES"
  [[ -f $pl ]] && grep -qx 'ableton-live-12' "$pl" || { echo missing; return; }
  [[ -d "$work/environment/drive_c" && -f "$work/VERSION.WIRES" ]] || { echo partial; return; }
  echo ok
}

st_ableton_native(){
  local p="${XDG_DATA_HOME:-$HOME/.local/share}/ableton-live-12"
  [[ -f "$p/.ableton-live-linux" ]] || { echo missing; return; }
  [[ -f "$p/uninstall.sh" && -d "$p/push3_opt" ]] && echo ok || echo partial
}
st_ableton_move_converter(){
  [[ -x "$HOME/.local/bin/mosquito-move-manager" ]] || { echo missing; return; }
  [[ -x "$HOME/.local/bin/move-bundle-to-midi" ]] || { echo partial; return; }
  [[ -x "$HOME/.local/bin/move-udev-refresh" ]] || { echo partial; return; }
  [[ -x "$HOME/.local/bin/move-manager-webapp" ]] || { echo partial; return; }
  command -v ydotool >/dev/null 2>&1 \
    || { echo "partial:ydotool is missing (rerun setup-ableton-move-manager.sh)"; return; }
  [[ -d "$HOME/.config/omarchy/plugins/mosquito.move-manager" ]] \
    || { echo "partial:missing the mosquito.move-manager overlay (rerun setup-ableton-move-manager.sh)"; return; }
  echo ok
}
st_battery_management(){
  [[ -x "$HOME/.local/bin/power-helper" ]] || { echo missing; return; }
  omarchy plugin list 2>/dev/null | grep -qE '^\s*(mosquito\.battery|mosquito\.power|custom\.power)\s+enabled' \
    && echo ok || echo partial
}
st_omaskpinpass(){
  local plugins
  plugins="$(omarchy plugin list --json 2>/dev/null || echo '[]')"
  [[ -x "$HOME/.local/bin/omaskpass" && -x "$HOME/.local/bin/omapin" ]] || { echo missing; return; }
  [[ -f "$HOME/.config/environment.d/90-ssh-askpass.conf" ]] \
    && grep -qx "SSH_ASKPASS=$HOME/.local/bin/omaskpass" "$HOME/.config/environment.d/90-ssh-askpass.conf" \
    && grep -qx 'SSH_ASKPASS_REQUIRE=prefer' "$HOME/.config/environment.d/90-ssh-askpass.conf" \
    && grep -qF "pinentry-program $HOME/.local/bin/omapin" "${GNUPGHOME:-$HOME/.gnupg}/gpg-agent.conf" \
    && jq -e '.[] | select(.id == "lbssousa.omaskpass" and .enabled == true)' <<<"$plugins" >/dev/null \
    && jq -e '.[] | select(.id == "lbssousa.omapin" and .enabled == true)' <<<"$plugins" >/dev/null \
    && echo ok || echo partial
}
st_omarchy_plugin(){
  local id="$1" plugins
  plugins="$(omarchy plugin list --json 2>/dev/null || echo '[]')"
  if ! jq -e --arg id "$id" '.[] | select(.id == $id)' <<<"$plugins" >/dev/null; then
    echo missing
  elif jq -e --arg id "$id" '.[] | select(.id == $id and .enabled == true)' <<<"$plugins" >/dev/null; then
    echo ok
  else
    echo partial
  fi
}
st_downloads(){
  local state
  state="$(st_omarchy_plugin kirklandgee.downloads)"
  [[ $state == ok ]] || { echo "$state"; return; }
  grep -qF 'o.bind("SUPER + ALT + D", "Downloads"' "$HOME/.config/hypr/bindings.lua" \
    && echo ok || echo partial
}
st_mega_caffeine(){
  [[ -x "$HOME/.local/bin/mega-caffeine" ]] || { echo missing; return; }
  bash -n "$HOME/.local/bin/mega-caffeine" 2>/dev/null || { echo partial; return; }
  grep -qF '"trigger.toggle.mega-caffeine"' "$HOME/.config/omarchy/extensions/omarchy-menu.jsonc" 2>/dev/null \
    || { echo partial; return; }
  local miss=""
  [[ -d "$HOME/.config/omarchy/plugins/mosquito.mega-caffeine" ]] \
    || miss="the bar widget"
  [[ -n $miss ]] && { echo "partial:missing $miss (rerun setup-mega-caffeine.sh)"; return; }
  echo ok
}
st_achraf67(){
  local tdir="$HOME/.config/omarchy/themes/achraf67"
  local legacy="$HOME/.config/omarchy/themes/achraff-67"
  if [[ ! -f "$tdir/colors.toml" && -f "$legacy/colors.toml" ]]; then
    tdir="$legacy"
  fi
  [[ -f "$tdir/colors.toml" ]] && echo ok || echo missing
}
st_reboot_windows(){
  [[ -x "$HOME/.local/bin/reboot-into-windows" ]] || { echo missing; return; }
  grep -qF '"system.reboot-windows"' "$HOME/.config/omarchy/extensions/omarchy-menu.jsonc" 2>/dev/null \
    && echo ok || echo partial
}
st_touchpad(){
  local tp="$HOME/.config/hypr/touchpad.lua"
  [[ -f "$tp" && -f "$HOME/.config/hypr/hyprland.lua" ]] || { echo missing; return; }
  grep -qF -- "mosquitOmarchy_Touchpad" "$tp" \
    && grep -qF -- "hypr.touchpad" "$HOME/.config/hypr/hyprland.lua" \
    || { echo partial; return; }
  if grep -qF -- "hypr-kinetic-scroll" "$tp"; then
    command -v hyprctl >/dev/null 2>&1 \
      && grep -q 'hypr-kinetic-scroll' < <(hyprctl plugin list 2>/dev/null) \
      || { echo partial; return; }
  fi
  echo ok
}
st_mx_master(){
  command -v logid >/dev/null 2>&1 || { echo missing; return; }
  [[ -f /etc/logid.cfg ]] || { echo missing; return; }
  grep -qF -- "mosquitOmarchy-mx-master" /etc/logid.cfg || { echo partial; return; }
  systemctl is-enabled logid >/dev/null 2>&1 || { echo partial; return; }
  echo ok
}
st_keepassxc(){
  [[ -x /usr/bin/keepassxc ]] || { echo missing; return; }
  python3 - <<'PY' || { echo partial; return; }
import configparser, os, sys
c = configparser.ConfigParser(); c.read(os.path.expanduser("~/.config/keepassxc/keepassxc.ini"))
sys.exit(0 if c.getboolean("Browser", "Enabled", fallback=False) else 1)
PY
  [[ -f "$HOME/.config/chromium/NativeMessagingHosts/org.keepassxc.keepassxc_browser.json" \
     || -f "$HOME/.mozilla/native-messaging-hosts/org.keepassxc.keepassxc_browser.json" ]] \
    || { echo partial; return; }
  echo ok
}

st_keybindings(){
  [[ -f "$HOME/.config/hypr/bindings.lua" ]] || { echo missing; return; }
  grep -qE -- "mosquitOmarchy_Keybindings|Omarchy_Custom_Scripts_Keys" "$HOME/.config/hypr/bindings.lua" \
    && echo ok || echo partial
}
st_mosquitomarchy_update(){
  [[ -d "$HOME/.config/omarchy/hooks/post-boot.d" ]] || { echo missing; return; }
  if grep -rlq -e "mosquitomarchy" "$HOME/.config/omarchy/hooks/post-boot.d" 2>/dev/null \
     && [[ -x "$HOME/.config/omarchy/hooks/post-update.d/zzz-mosquitomarchy-plugin-clones" ]]; then
    echo ok
  else
    echo partial
  fi
}
st_superfile(){
  [[ -f "$HOME/.local/share/applications/superfile.desktop" ]] && echo ok || echo missing
}
st_luciole(){
  command -v luciole >/dev/null 2>&1 || { echo missing; return; }
  [[ "$(xdg-mime query default inode/directory 2>/dev/null || true)" == dev.noctalia.luciole.desktop ]] \
    && [[ -x "$HOME/.config/omarchy/hooks/theme-set.d/luciole-module.sh" ]] \
    && echo ok || echo partial
}
st_strata(){
  pacman -Q strata >/dev/null 2>&1 || { echo missing; return; }
  [[ "$(xdg-mime query default inode/directory 2>/dev/null || true)" == *Strata* ]] \
    && echo ok || echo partial
}
st_flea(){
  command -v flea >/dev/null 2>&1 || { echo missing; return; }
  [[ "$(xdg-mime query default inode/directory 2>/dev/null || true)" == *flea* ]] \
    && echo ok || echo partial
}
betterbird_active_profile(){
  [[ -f "$HOME/.thunderbird/profiles.ini" ]] || return 1
  local prof cfg="$HOME/.thunderbird/profiles.ini"
  prof="$(awk -v FS='=' '
    /^\[/ { in_install = ($0 ~ /^\[Install/) }
    in_install && /^Default=/ { print $2; exit }
  ' "$cfg")"
  if [[ -n $prof && -d "$HOME/.thunderbird/$prof" ]]; then printf '%s' "$prof"; return 0; fi
  prof="$(awk -v FS='=' '
    /^\[/ { in_profile = ($0 ~ /^\[Profile/); default_after = 0 }
    in_profile && /^Default=1$/ { default_after = 1 }
    in_profile && default_after && /^Path=/ { print $2; exit }
  ' "$cfg")"
  if [[ -n $prof && -d "$HOME/.thunderbird/$prof" ]]; then printf '%s' "$prof"; return 0; fi
  local newest
  newest="$(cd "$HOME/.thunderbird" 2>/dev/null && ls -td */prefs.js 2>/dev/null | head -1 || true)"
  [[ -n $newest ]] && { printf '%s' "${newest%/prefs.js}"; return 0; }
  return 1
}

zen_active_profile(){
  [[ -f "$HOME/.config/zen/profiles.ini" ]] || return 1
  local prof cfg="$HOME/.config/zen/profiles.ini"
  prof="$(awk -v FS='=' '
    /^\[/ { in_install = ($0 ~ /^\[Install/) }
    in_install && /^Default=/ { print $2; exit }
  ' "$cfg")"
  if [[ -n $prof && -d "$HOME/.config/zen/$prof" ]]; then printf '%s' "$prof"; return 0; fi
  prof="$(awk -v FS='=' '
    /^\[/ { in_profile = ($0 ~ /^\[Profile/); default_after = 0 }
    in_profile && /^Default=1$/ { default_after = 1 }
    in_profile && default_after && /^Path=/ { print $2; exit }
  ' "$cfg")"
  if [[ -n $prof && -d "$HOME/.config/zen/$prof" ]]; then printf '%s' "$prof"; return 0; fi
  local newest p
  newest="$(cd "$HOME/.config/zen" 2>/dev/null && ls -td */*/places.sqlite 2>/dev/null | head -1 || true)"
  [[ -n $newest ]] && { printf '%s' "${newest%/*/places.sqlite}"; return 0; }
  return 1
}

st_zen(){
  pkg_has zen-browser-bin || { echo missing; return; }
  compgen -G "$ZEN_DIR/seed/extensions/*.xpi" >/dev/null 2>&1 || { echo partial; return; }
  [[ -d "$HOME/.config/zen" ]] || { echo partial; return; }
  local prof
  prof="$(zen_active_profile 2>/dev/null || true)"
  [[ -n $prof && -d "$HOME/.config/zen/$prof/extensions" ]] || { echo partial; return; }
  local missing=0 x
  for x in "$ZEN_DIR/seed/extensions"/*.xpi; do
    [[ -f $HOME/.config/zen/$prof/extensions/${x##*/} ]] || missing=1
  done
  ((missing == 0)) && echo ok || echo partial
}
st_jamjamjam_plugin(){
  local plug="$HOME/.config/omarchy/plugins/mosquito.jamjamjam"
  [[ -d "$plug" ]] || plug="$HOME/.config/omarchy/plugins/jamjamjam-plugin"
  [[ -d "$plug" && -f "$plug/manifest.json" ]] || { echo missing; return; }
  compgen -G "$plug/backend/*.py" >/dev/null 2>&1 || { echo partial; return; }
  python3 -c "import numpy" 2>/dev/null || { echo partial; return; }
  if [[ -f "$HOME/.config/omarchy/shell.json" ]] \
     && grep -q '"mosquito.jamjamjam"\|"jamjamjam-plugin"' "$HOME/.config/omarchy/shell.json"; then
    echo ok
  else
    echo partial
  fi
}
st_better_pip(){
  local plug="$HOME/.config/omarchy/plugins/mosquito.better-pip"
  [[ -d "$plug" && -f "$plug/manifest.json" ]] || { echo missing; return; }
  if [[ -f "$HOME/.config/omarchy/shell.json" ]] \
     && grep -q '"mosquito.better-pip"' "$HOME/.config/omarchy/shell.json"; then
    echo ok
  else
    echo partial
  fi
}
st_live_mode(){
  [[ -x "$HOME/.local/bin/live-mode" ]] || { echo missing; return; }
  local miss=""
  [[ -x "$HOME/.local/bin/live-mode-watch" ]] || miss="${miss:+$miss, }live-mode-watch"
  [[ -x "$HOME/.local/bin/live-mode-root" ]] || miss="${miss:+$miss, }live-mode-root"
  [[ -x "$HOME/.local/bin/mosquito-live-mode-tui" ]] || miss="${miss:+$miss, }mosquito-live-mode-tui"
  [[ -f "$HOME/.local/state/mosquitomarchy/live-mode-sudoers" ]] \
    || miss="${miss:+$miss, }the live-mode sudoers grant (rerun: sudo bash code/modules/mosquito/audio-stack/live-mode/setup-live-mode.sh)"
  [[ -d "$HOME/.config/omarchy/plugins/mosquito.livemode" ]] || miss="${miss:+$miss, }the mosquito.livemode plugin"
  [[ -n $miss ]] && { echo "partial:missing ${miss# }"; return; }
  echo ok
}
st_audio_plugin_manager(){
  [[ -x "$BIN_DIR/mosquito-audio-plugin-manager-tui" || -x "$BIN_DIR/mosquito-audio-plugin-manager" ]] \
    || { echo missing; return; }
  [[ -d "$HOME/.config/omarchy/plugins/mosquito.audio-plugin-manager" ]] \
    || { echo "partial:missing the mosquito.audio-plugin-manager overlay (rerun setup-audio-plugin-manager.sh)"; return; }
  echo ok
}
st_levels_guard(){
  bash "$LEVELS_GUARD_DIR/setup-levels-guard.sh" --status 2>/dev/null || echo missing
}
st_mixbay(){
  [[ -x "$BIN_DIR/mosquito-mixbay" && -x "$BIN_DIR/mosquito-mixbay-tui" ]] || { echo missing; return; }
  grep -qF "mosquito-mixbay-tui-setup" "$HOME/.config/hypr/hyprland.lua" 2>/dev/null \
    || { echo "partial:missing hyprland float rule"; return; }
  if jq -e '.devices | to_entries | any(.value.installed == true)' \
       "$HOME/.config/mosquitomixbay/foundation.json" >/dev/null 2>&1; then
    [[ -f "$HOME/.config/wireplumber/wireplumber.conf.d/50-mixbay-interfaces.conf" ]] \
      || { echo "partial:missing the audio foundation files (rerun mixbay-audio-foundation --apply)"; return; }
  fi
  echo ok
}
st_mosquitomarchy(){
  [[ -x "$HOME/.local/bin/mosquitomarchy" ]] || { echo missing; return; }
  [[ -x "$HOME/.local/bin/mosquitomarchy-tui" ]] || { echo missing; return; }
  [[ -x "$HOME/.local/bin/mosquitomarchy-webapp-browser" ]] || { echo partial; return; }
  local miss=0
  grep -qF -e "mosquitomarchy-tui-floating" "$HOME/.config/hypr/hyprland.lua" 2>/dev/null || miss=$((miss+1))
  [[ -x "$HOME/.config/omarchy/hooks/post-boot.d/zzz-mosquitomarchy-update-check" ]] || miss=$((miss+1))
  if ((miss)); then echo partial; else echo ok; fi
}

st_guitarpro(){
  [[ -f "$HOME/.wine-guitarpro8/drive_c/Program Files/Arobas Music/Guitar Pro 8/GuitarPro.exe" ]] \
    || { echo missing; return; }
  [[ -x "$HOME/.local/bin/guitarpro" ]] && echo ok || echo partial
}

st_signal(){
  [[ -x /usr/bin/signal-desktop ]] || { echo missing; return; }
  [[ -f "$HOME/.config/Signal/ephemeral.json" ]] \
    && jq -e '."system-tray-setting" == "MinimizeToAndStartInSystemTray" and (.window.autoHideMenuBar == true)' "$HOME/.config/Signal/ephemeral.json" >/dev/null 2>&1 \
    && grep -q '^Exec=signal-desktop --start-in-tray$' "$HOME/.config/autostart/signal-desktop.desktop" \
    && echo ok || echo partial
}
st_betterbird(){
  [[ -x /usr/bin/betterbird ]] || { echo missing; return; }
  [[ -f "$HOME/.config/autostart/betterbird.desktop" ]] \
    && grep -rqs "mail.startupMinimized" "$HOME/.thunderbird"/*/user.js \
    && echo ok || echo partial
}
st_davinci(){
  [[ -x /opt/resolve/bin/resolve ]] || { echo missing; return; }
  [[ -x "$HOME/.local/bin/davinci-resolve" ]] && echo ok || echo partial
}
st_spektrafilm(){
  local n=0 b app=0
  for b in /usr/OFX/Plugins/spektrafilm*.ofx.bundle; do
    [[ -d $b ]] && n=$((n+1))
  done
  pkg_has spektrafilm-git && app=1
  ((n == 0 && app == 0)) && { echo missing; return; }
  ((n >= 4 && app == 1)) && echo ok || echo partial
}
st_handbrake(){
  pkg_has handbrake || { echo missing; return; }
  [[ -f "$HOME/.config/hypr/hyprland.lua" ]] \
    && grep -qF -- "mosquitOmarchy_Handbrake" "$HOME/.config/hypr/hyprland.lua" \
    && echo ok || echo partial
}
st_whatsapp_native(){
  [[ -e "$HOME/.local/share/whatsapp-web" || -e "$HOME/.local/bin/whatsapp" ]] \
    || { echo missing; return; }
  local a="$HOME/.config/hypr/autostart.lua"
  [[ -x "$HOME/.local/bin/whatsapp" ]] \
    && [[ -f "$HOME/.local/share/whatsapp-web/tray/tray.js" ]] \
    && [[ -f "$HOME/.local/share/whatsapp-web/extension/manifest.json" ]] \
    && [[ -f "$HOME/.local/share/applications/WhatsApp.desktop" ]] \
    && { [[ -f $a ]] && grep -qF -- 'mosquitOmarchy whatsapp autostart' "$a"; } \
    && echo ok || echo partial
}
st_extracto(){
  pkg_has file-roller || { echo missing; return; }
  local h="$HOME/.config/hypr/hyprland.lua"
  local d="$HOME/.local/share/applications/org.gnome.FileRoller.desktop"
  [[ -f $h ]] && grep -qF -- "extracto-setup" "$h" \
    && { [[ -f $d ]] && grep -q '^NoDisplay=true' "$d" && grep -q '^Exec=' "$d"; } && echo ok || echo partial
}
st_douze(){
  [[ -f "$HOME/.local/share/douze/tools/douze.py" ]] || { echo missing; return; }
  python3 -c 'import usb.core' >/dev/null 2>&1 || { echo partial; return; }
  [[ -f /etc/udev/rules.d/70-douze.rules ]] || { echo partial; return; }
  systemctl --user is-enabled --quiet douze 2>/dev/null || { echo partial; return; }
  [[ -d "$HOME/.config/omarchy/plugins/fenrirrhogar.omarchy360" ]] \
    && echo ok || echo partial
}
st_tidal(){ pkg_has tidal-hifi-tidaluna && echo ok || echo missing; }
st_apps(){
  local found=0 f pkg missing=0
  while IFS= read -r f; do
    found=1
    pkg="$(tui_pkg "$f")"
    [[ -n $pkg ]] && { pkg_has "$pkg" || missing=$((missing+1)); }
  done < <(tui_scripts)
  ((found)) || { echo missing; return; }
  ((missing == 0)) && echo ok || echo "partial:$missing"
}

MODULES=(
  "mosquitomarchy:mosquitomarchy-deployer — the manager interface itself (dispatcher + menu entry + float rule + post-boot update hook + mosquitomarchy-update watchdog) — installed automatically by the bootstrap"
  "reaper:REAPER with the native Wayland libSwell — dialogs open on the main window's monitor, no Hyprland window rules and no launcher-time theme/scale sync; LSP plugins are an optional yes/no choice at the end of the install"
  "audio:mosquito audio stack — yabridge/APM, Mixbay, Levels Guard, live mode, PipeWire (folder row installs all five)"
  "audio-plugin-manager:mosquito Audio Plugin Manager (TUI + actions) + shared audio core"
  "bitwig:Bitwig Studio 6.0 Beta 6 from the local .deb, its own module"
  "windows-vm:VM launcher + winvm (RAM/CPU/disk) + OEM debloat (auto-detected)"
  "omarchy-vm:Omarchy in QEMU/KVM from the official ISO — launcher + TUI manager + shared folder + USB/GPU passthrough"
  "ableton-wires-wl:Ableton Live 12 via Wires on the Wayland (WL) runtime, Work Ableton-WL + shared VSTs — any edition"
  "ableton-wires-x11:Ableton Live 12 via Wires on the X11/XWayland runtime, Work Ableton-X11 + shared VSTs — any edition"
  "ableton-native:Native Linux Ableton Live Suite 12.4.7 only (velkajelka/linux-native-ableton) — Push 3 image build + Windows Suite content, installed in ~/.local/share/ableton-live-12"
  "guitarpro:Guitar Pro 8 via wine (dedicated prefix + launcher + menu shortcut)"
  "davinci-resolve:DaVinci Resolve (Studio or free) + AAC fix + FFmpeg encoder. Media Storage helper runs at every Resolve launch (home folders + removable drives); remove it with: rm ~/.local/bin/davinci-resolve-storage. Radeon 780M/Phoenix: press P on this row in Setup to apply the optimized Mesa Rusticl + CPU-scopes profile and the 90 s amdgpu compute watchdog for SpektraFilm (active after a full reboot; never applied automatically by a restore)"
  "spektrafilm:SpektraFilm (film simulation) — installs the OFX plugins from a local zip and the standalone spektrafilm-git AUR app; any OFX version accepted"
  "ableton-move-manager:Move Manager — Ableton Move → Ableton Live → Bitwig (menu: address / Move Manager / convert — native Omarchy prompts, MIDI export)"
  "handbrake:HandBrake (Qt GUI + CLI) + H.264/H.265 encoders + preset sync + Hyprland rules"
  "signal:Signal Desktop — official Electron client + autostart minimized to tray, hide menu bar, menu entry Signal, login autostart"
  "betterbird:Betterbird — Thunderbird fork + system tray (close/minimise to tray), starts in the tray at login, window opens floating"
  "whatsapp-native:WhatsApp Web as a Chromium web app — tray supervisor (login starts hidden in the tray, menu opens directly), silent visuals, close-to-tray, no menu bar, login autostart"
  "tidal:TIDAL Hi-Fi (TidaLuna) — native Tidal client, menu bar hidden and SUPER+SHIFT+M bound to it"
  "apps:Apps, tuis (one folder + setup script per entry in code/modules/TUIs)"
  "remove-ai:remove omarchy's agentic stuff — the Agents bar widget and the AI-diagnosis crash toasts, i.e. exactly what Omarchy ships."
  "battery-management:Battery management — profile-colored battery icon/panel replacing the stock power widget; its status line shows live CPU/GPU temperatures"
  "omaskpinpass:Omarchy SSH askpass + GnuPG pinentry dialogs, built per-user from source (installs Rust/Cargo if missing); sets SSH_ASKPASS_REQUIRE=prefer"
  "downloads:Downloads — themed popup for recent files (SUPER + ALT + D)"
  "taskq:TaskQ — bar-based task list with deadlines"
  "process-killer:Process Killer — inspect and stop running processes"
  "better-pip:Mosquito Better PiP — picture-in-picture windows as plain floating windows (never pinned, stays on its workspace): aspect ratio kept, grabbable border, idle inhibitor while open"
  "reboot-into-windows:Reboot into Windows — System menu entry: finds the UEFI Windows Boot Manager, 15 s yes/no countdown, arms BootNext for the next boot only, then reboots"
  "mega-caffeine:Coffee mode (mega-caffeine) — laptop closed without sleeping, red tint, natural-language durations"
  "achraf67:'Achraf67' visual theme (colors, icons, wallpaper)"
  "touchpad:Touchpad (pointer acceleration, sensitivity + kinetic scrolling — external mouse is not affected)"
  "mx-master:MX Master (any model) — DPI/ratchet scroll via logiops, no SUPER remap (avoids stuck Windows key)"
  "keepassxc:KeePassXC as your password manager + KeePassXC-Browser integration (Firefox/Zen and Chromium). Omarchy's keyring is left INTACT — LibreSecret apps (Chromium Safe Storage, kDrive, …) keep using gnome-keyring, so no 'KeePassXC requests access to Chromium Safe Storage' prompt and apps don't lose their login. Browser link: the native-messaging manifests are installed; finish by ticking the browsers in KeePassXC → Settings → Browser Integration and clicking Connect in the extension. On FIRST KeePassXC launch choose YOUR .kdbx: the install pins it into keepassxc.ini so every launch opens THAT database. Opt into replacing gnome-keyring with 'setup-keepassxc-integration.sh --secret-service'."
  "mosquitomarchy-update:Update watchdog"
  "superfile:SuperFile — terminal file manager (menu entry + keybind + Omarchy theme)"
  "luciole:Luciole — native Wayland file manager (Noctalia); default for folders, Open file location and Open/Save dialogs, SUPER+SHIFT+F, your settings deployed after install, and its palette follows the active Omarchy theme"
  "strata:Strata — GTK4 file manager; becomes the default for folders, Open/Save dialogs, \"Open file location\" and Omarchy's SUPER+SHIFT+F"
  "flea:Flea — fastest GUI file manager; installs flea (Omarchy) or flea-bin (AUR) and makes it the default explorer/chooser"
  "extracto:Simple custom install script for file-roller — restores Nautilus' Extract Here / Create Archive (file-roller + 7zip + unrar, file-roller prompts for the password itself); no desktop entry, no Nautilus script"
  "douze:SSL 12 control + Omarchy360 mixer — douze daemon (USB reverse-engineering, local HTTP API), udev access, user service, PipeWire playback-pair split, no-suspend rule, and the Omarchy360 bar/overlay plugin"
  "zen:Zen Browser config — plugins + settings + chrome theme (deployed into the active profile)"
  "pipewire-settings:PipeWire Settings — sample rate + buffer size panel in the bar, force and persist. Installs no package: it only talks to the PipeWire you already have"
  "jamjamjam-plugin:JamJamJam bar plugin — key/BPM/chord detection, chord progression grid, guitar fretboard scale, MIDI chord mode + synth"
  "live-mode:Live mode — performance session mode (stay-awake + thermal guard + routing tool in scratchpad: live-mode / live-mode-watch / live-mode-root + its row in Setup > mosquito + QML overlay)"
  "levels-guard:Levels Guard — native volume panel clone + media-key guard for the EVO (off unless the user opts in)"
  "mixbay:mosquitomixbay — USB audio bay (EVO 8/4 full control via evo_raw kmod, SSL 12 via douze, Fireface UCX II / UGM192 ALSA level 1, beta interfaces + persistent demo; live mode parks it in the scratchpad)"
)

FIXES=(
  "omarchy-menu:Recover the Omarchy menu when clones leave blank rows / an empty Apps list (remove menu-plugin clones, re-enable omarchy.menu, restart the shell)"
  "hyprland-crash:Recover a Hyprland desktop after a crash (broken/truncated hyprland.lua, fatal Lua escapes, lost keyboard layout, missing Omarchy shell) — self-heals at every boot via a post-boot hook"
  "quickshell-bar:Recover an empty or broken Omarchy bar (Quickshell) — restore shell.json (bar layout + widget settings) from the newest valid backup, dropping widgets this machine does not have, then restart the shell"
  "1px-seam:Hair-thin transparent 1px line between the Omarchy bar and a window in borderless/no-gaps tiling — switch the blur to its legacy path (helps when blur is enabled)"
  "ableton-fullscreen:Ableton Live Full Screen is shifted/broken (content sits off where you click) — launches Live with WINE_WIN32_FULLSCREEN_CLASS=off (documented ableton-linux cure; drag-the-window alternative)"
  "bluetooth:Fix Bluetooth stutter/instability — MX Master freezing every second (BLE params Latency=0 / 6-7 ms + USB autosuspend off) and audio glitches (stop BlueZ AVDTP polling of paired speakers)"
  "hyprland-autofocus:Native Hyprland focus — a window you open (keybind, apps menu, launcher) takes focus and hovering still focuses, but focus changes never warp the pointer to the window centre"
  "chromium-google-api-key:Stop Chromium's permanent 'Google API keys are missing' infobar in the browser and every --app webapp — a dummy key in ~/.config/environment.d (logout/login required; --remove restores)"
  "reaper-cursors:REAPER's context cursors stopped changing when trimming/grabbing clips (glycin-based gdk-pixbuf cannot load .cur files) — install a local gdk-pixbuf 2.42 decoder scoped to reaper-launch; --remove restores"
)

TWEAKS=(
  "tui-theme:Force-adapt the TUIs' theme to the current Omarchy theme (regenerate the palette + rebuild both Go TUIs; the dynamic theme already ships with tui-kit)"
  "terminal-padding:Omarchy pads every terminal by 14px and paints that padding with the theme background (near-black on the dark themes), so the text block reads as a dark slab floating inside a light window with a heavy frame between the two — keep the padding, make it take the terminal's own background"
  "wine-menu:'Uninstall'/'Manual' entries cluttering the launcher: a Windows installer (smartEQ, FabFilter, CrispyTuner, Guitar Pro…) published its Start-Menu shortcuts and Wine turned each one into an app-menu entry — drop the ones belonging to the prefixes mosquitomarchy manages (idempotent; the file associations are kept)"
  "wine-apps:Promote the real apps a Windows/Wine installer publishes into the Omarchy Apps menu: read each Wine .desktop, copy its icon, write a clean entry and move the original to the trash. A path-unit watcher runs only while a Wine process is alive; APM installs are left alone (APM removes its own entries)"
  "wine-bg:Hide the blank 'Setup' window Wine/Inno Setup maps next to the real installer wizard — the APM's helper, installed as a systemd user service so every Wine installer gets it, not only the APM's own. It scans only while an installer runs, and never hides a lone 'Setup' window, an error dialog or an unrelated app"
  "wine-theme:Make every native Windows (Wine/XWayland) window follow the Omarchy theme — dark title bars and controls on a dark theme, light on a light one (per-prefix registry + a theme-watch hook that re-applies on every theme change)"
  "colors-unifier:Make GTK4/GTK3 (and Qt via qgtk3) apps follow the active Omarchy theme with guaranteed-readable text, and offer to refresh Nautilus immediately (hardened fork of Accord; replaces its plugin)"
  "amdgpu-compute-timeout:Give the AMDGPU compute rings a 90 s watchdog instead of 2 s so a heavy Vulkan/OpenCL job on an integrated GPU (SpektraFilm OFX in DaVinci Resolve, Blender, …) stops dying with VK_ERROR_DEVICE_LOST. Adds one marked amdgpu.lockup_timeout=2000,90000,2000,2000 line to Omarchy's Limine config (GFX, Compute, SDMA, Video) and regenerates the boot entry. GPU-WIDE, not per-app: every compute job on this AMD GPU gets the longer watchdog, so a real hang can freeze the desktop or that app for up to 90 s before the queue resets; graphics/DMA/video stay at 2 s. It works around a too-short watchdog, not a real driver/shader hang. FULL REBOOT required (a logout or session restart does not reload amdgpu); --remove also needs a reboot."
  "nautilus-audio:Two right-click tools in Nautilus (Scripts submenu). PACPL (Perl Audio Converter, AUR) converts the selected files to MP3/FLAC/OGG/OPUS/WAV/M4A/AIFF/WV through a small tui-kit picker (mosquitomarchy-audio-convert, themed like the other TUIs) opened in a terminal; tags kept; the overwrite question appears ONLY when an output file already exists. Installed with the common encoders (vorbis-tools, opus-tools, sox, flac, lame, wavpack, ffmpeg) and pacpl's undeclared Perl modules (File::Util, Ogg::Vorbis::Header, String::ShellQuote). makesfz (single bash script, downloaded to ~/.local/bin) generates .sfz sampler instruments from a selection of WAV/FLAC/OGG samples: one .sfz per sample, a single multi-sample map (-s), key ranges, velocity layers by name prefix/suffix or sub-directory, interactive mode in a terminal. The FIRST run compiles pacpl's AUR Perl dependencies, which takes several minutes; the run streams its progress. --remove deletes the two managed Nautilus scripts, makesfz and the converter TUI; pacpl and the encoders stay installed."
)

fix_desc(){ # id -> description (searches both catalogs)
  local f
  for f in "${FIXES[@]:-}" "${TWEAKS[@]:-}"; do
    [[ "${f%%:*}" == "$1" ]] && { printf '%s' "${f#*:}"; return 0; }
  done
  return 1
}

fix_category(){
  case $1 in
    tui-theme)        echo "Appearance" ;;
    terminal-padding) echo "Appearance" ;;
    omarchy-menu)     echo "Omarchy" ;;
    hyprland-crash)   echo "Recovery" ;;
    quickshell-bar)   echo "Recovery" ;;
    ableton-fullscreen) echo "Windows & input" ;;
    wine-menu)          echo "Windows & input" ;;
    wine-apps)          echo "Windows & input" ;;
    wine-bg)            echo "Windows & input" ;;
    wine-theme)         echo "Appearance" ;;
    colors-unifier)     echo "Appearance" ;;
    1px-seam)           echo "Appearance" ;;
    bluetooth)          echo "Hardware" ;;
    amdgpu-compute-timeout) echo "Hardware" ;;
    nautilus-audio)     echo "Files & audio" ;;
    hyprland-autofocus) echo "Windows & input" ;;
    reaper-cursors)     echo "Windows & input" ;;
    chromium-google-api-key) echo "Appearance" ;;
    *)                echo "Other" ;;
  esac
}

run_fix(){ # single fix by id
  local id="$1"
  case $id in
    omarchy-menu) bash "$SCRIPT_DIR/code/modules/Fixes/fix-omarchy-menu.sh" ;;
    hyprland-crash) bash "$SCRIPT_DIR/code/modules/Fixes/fix-hyprland-crash.sh" ;;
    quickshell-bar) bash "$SCRIPT_DIR/code/modules/Fixes/fix-quickshell-bar.sh" ;;
    ableton-fullscreen) bash "$SCRIPT_DIR/code/modules/Fixes/fix-ableton-fullscreen.sh" ;;
    1px-seam) bash "$SCRIPT_DIR/code/modules/Fixes/fix-1px-seam.sh" ;;
    bluetooth) bash "$SCRIPT_DIR/code/modules/Fixes/fix-bluetooth.sh" -y ;;
    hyprland-autofocus) bash "$SCRIPT_DIR/code/modules/Fixes/fix-hyprland-autofocus.sh" ;;
    chromium-google-api-key) bash "$SCRIPT_DIR/code/modules/Fixes/fix-chromium-google-api-key.sh" ;;
    reaper-cursors) bash "$SCRIPT_DIR/code/modules/Fixes/fix-reaper-cursors.sh" -y ;;
    *) err "Unknown fix: $id"; return 1 ;;
  esac
}

run_tweak(){ # single tweak by id
  local id="$1"
  case $id in
    tui-theme) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-tui-theme.sh" ;;
    wine-menu) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-wine-menu.sh" ;;
    wine-apps) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-wine-apps.sh" ;;
    wine-bg) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-wine-bg.sh" ;;
    terminal-padding) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-terminal-padding.sh" ;;
    wine-theme) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-wine-theme.sh" ;;
    colors-unifier) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-colors-unifier.sh" ;;
    amdgpu-compute-timeout) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-amdgpu-compute-timeout.sh" ;;
    nautilus-audio) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-nautilus-audio.sh" ;;
    *) err "Unknown tweak: $id"; return 1 ;;
  esac
}

run_tweak_remove(){ # single tweak removal by id
  local id="$1"
  case $id in
    terminal-padding) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-terminal-padding.sh" --remove ;;
    wine-apps) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-wine-apps.sh" --remove ;;
    wine-bg) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-wine-bg.sh" --remove ;;
    wine-theme) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-wine-theme.sh" --remove ;;
    colors-unifier) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-colors-unifier.sh" --remove ;;
    amdgpu-compute-timeout) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-amdgpu-compute-timeout.sh" --remove ;;
    nautilus-audio) bash "$SCRIPT_DIR/code/modules/Tweaks/tweak-nautilus-audio.sh" --remove ;;
    *) return 1 ;;
  esac
}

fixes_need_sudo(){
  local id
  for id in "${FIXES_SELECTED[@]:-}"; do
    case $id in bluetooth) return 0 ;; esac
  done
  return 1
}

run_fixes(){ # loop over FIXES_SELECTED, log results
  fixes_need_sudo && mq_sudo_prime >/dev/null 2>&1 || true
  local id
  for id in "${FIXES_SELECTED[@]:-}"; do
    hr
    if run_fix "$id"; then RESULTS+=("quick-fix/$id:ok")
    else RESULTS+=("quick-fix/$id:fail"); MODULE_FAILURES=$((MODULE_FAILURES + 1)); fi
  done
  hr
}

run_addons(){
  bash "$SCRIPT_DIR/code/main tui/mosquitomarchy-actions" addons-reinstall || true
}

tweaks_need_sudo(){
  local id
  for id in "${TWEAKS_SELECTED[@]:-}"; do
    case $id in amdgpu-compute-timeout|nautilus-audio) return 0 ;; esac
  done
  return 1
}

run_tweaks(){ # loop over TWEAKS_SELECTED, log results
  tweaks_need_sudo && mq_sudo_prime >/dev/null 2>&1 || true
  local id
  for id in "${TWEAKS_SELECTED[@]:-}"; do
    hr
    if run_tweak "$id"; then RESULTS+=("quick-tweak/$id:ok")
    else RESULTS+=("quick-tweak/$id:fail"); MODULE_FAILURES=$((MODULE_FAILURES + 1)); fi
  done
  hr
}

module_state(){
  local s
  case $1 in
    reaper) st_reaper ;; audio) st_audio ;; audio-plugin-manager) st_audio_plugin_manager ;; bitwig) st_bitwig ;;
    windows-vm) st_windows_vm ;;
    omarchy-vm) st_omarchy_vm ;;
    ableton-wires-wl) st_ableton_wires_wl ;; ableton-wires-x11) st_ableton_wires_x11 ;; ableton-native) st_ableton_native ;; guitarpro) st_guitarpro ;;
    ableton-move-manager) st_ableton_move_converter ;;
    davinci-resolve) st_davinci ;;
    spektrafilm) st_spektrafilm ;;
handbrake) st_handbrake ;;
      signal) st_signal ;;
      betterbird) st_betterbird ;;
      whatsapp-native) st_whatsapp_native ;;
    apps) s="$(st_apps)"; s="${s%%:*}"; echo "$s" ;;
    battery-management|battery) st_battery_management ;;
    omaskpinpass) st_omaskpinpass ;;
    downloads) st_downloads ;;
    taskq) st_omarchy_plugin sendaljpt.taskq ;;
    process-killer) st_omarchy_plugin io.github.beresn.process-killer ;;
    better-pip) st_better_pip ;;
    mega-caffeine) st_mega_caffeine ;;
    touchpad) st_touchpad ;;
    mx-master) st_mx_master ;;
    keybindings) st_keybindings ;;
    keepassxc) st_keepassxc ;; mosquitomarchy-update) st_mosquitomarchy_update ;;
    achraf67) st_achraf67 ;;
    superfile) st_superfile ;;
    luciole) st_luciole ;;
    strata) st_strata ;;
    flea) st_flea ;;
    extracto) st_extracto ;;
    douze) st_douze ;;
    tidal) st_tidal ;;
    zen) st_zen ;;
    jamjamjam-plugin) st_jamjamjam_plugin ;;
    reboot-into-windows) st_reboot_windows ;;
    pipewire-settings) st_pipewire_settings ;;
    live-mode) st_live_mode ;;
    levels-guard) st_levels_guard ;;
    mixbay) st_mixbay ;;
    mosquitomarchy) st_mosquitomarchy ;;
    remove-ai) ai_state_on && echo missing || echo ok ;;
  esac
}

module_of_path(){
  case "$1" in
    code/modules/VMs/windows-vm/*) echo windows-vm ;;
    code/modules/VMs/omarchy-vm/*) echo omarchy-vm ;;
    code/modules/mosquitomarchy\ tui/update/*) echo mosquitomarchy-update ;;
    code/modules/Apps/reaper/*)      echo reaper ;;
    code/modules/Apps/bitwig/*)      echo bitwig ;;
    code/modules/Apps/ableton/wires/*)   echo ableton-wires-wl ;;
    code/modules/Apps/ableton/native/*) echo ableton-native ;;
    code/modules/Apps/guitarpro/*)   echo guitarpro ;;
    code/modules/Apps/davinci/*)     echo davinci-resolve ;;
    code/modules/Apps/spektrafilm/*) echo spektrafilm ;;
    code/modules/Apps/handbrake/*)   echo handbrake ;;
    code/modules/Apps/signal/*)      echo signal ;;
    code/modules/Apps/betterbird/*)  echo betterbird ;;
    code/modules/Apps/whatsapp-native/*) echo whatsapp-native ;;
    code/modules/Apps/extracto/*)    echo extracto ;;
    code/modules/Apps/douze/*)       echo douze ;;
    code/modules/Apps/tidal/*)       echo tidal ;;
    code/modules/Apps/flea/*)        echo flea ;;
    code/modules/Apps/keepassxc/*)   echo keepassxc ;;
    code/modules/Apps/superfile/*)   echo superfile ;;
    code/modules/Apps/luciole/*)     echo luciole ;;
    code/modules/Apps/strata/*)      echo strata ;;
    code/modules/Apps/zen/*)         echo zen ;;
    code/modules/Apps/*|code/modules/TUIs/*) echo apps ;;
    code/modules/Plugins/battery-management/*) echo battery-management ;;
    code/modules/Plugins/omaskpinpass/*)       echo omaskpinpass ;;
    code/modules/Plugins/omarchy-downloads/*)  echo downloads ;;
    code/modules/Plugins/better-pip/*)         echo better-pip ;;
    code/modules/Plugins/reboot-into-windows/*) echo reboot-into-windows ;;
    code/modules/Plugins/touchpad/*)           echo touchpad ;;
    code/modules/Plugins/mx-master/*)          echo mx-master ;;
    code/modules/Themes/*)                     echo achraf67 ;;
    code/modules/Fixes/fix-ableton-fullscreen.sh) echo ableton-fullscreen ;;
    code/modules/Fixes/fix-bluetooth.sh)          echo bluetooth ;;
    code/modules/mosquito/mega-caffeine/*)  echo mega-caffeine ;;
    code/modules/mosquito/move-manager/*)   echo ableton-move-manager ;;
    code/modules/mosquito/jamjamjam/*)      echo jamjamjam-plugin ;;
    code/modules/mosquito/audio-stack/apm/*)          echo audio-plugin-manager ;;
    code/modules/mosquito/audio-stack/mixbay/*)       echo mixbay ;;
    code/modules/mosquito/audio-stack/levels-guard/*) echo levels-guard ;;
    code/modules/mosquito/audio-stack/live-mode/*)    echo live-mode ;;
    code/modules/mosquito/audio-stack/pipewire/*)     echo pipewire-settings ;;
    code/modules/mosquito/audio-stack/*)              echo audio ;;
    code/modules/mosquitomarchy\ tui/*) echo mosquitomarchy ;;
    code/lib/*) echo mosquitomarchy ;;
    bootstrap.sh) echo mosquitomarchy ;;
  esac
}

status_report(){
  hr; msg "mosquitOmarchy module status"
  load_excluded
  apply_includes
  local row state sym color label
  for row in "${MODULES[@]}"; do
    local id="${row%%:*}" label="${row#*:}"
    state="$(module_state "$id")"
    if is_excluded "$id"; then
      printf " ${D}—${N} %-9s %s ${D}(excluded — you uninstalled it; --include to re-offer)${N}\n" "$id" "$label"
      continue
    fi
    case $state in
      ok)      printf " ${G}✓${N} %-9s %s\n" "$id" "$label" ;;
      partial) printf " ${Y}!${N} %-9s %s ${D}(partial — rerun to complete)${N}\n" "$id" "$label" ;;
      missing) printf " ${R}✗${N} %-9s %s\n" "$id" "$label" ;;
      na)      printf " ${D}—${N} %-9s %s ${D}(not applicable here)${N}\n" "$id" "$label" ;;
    esac
  done
  hr
}

BACKUP_DIR="${OMARCHY_BACKUP_DIR:-$SCRIPT_DIR/mosquitomarchy-backups}"
BACKUP_GLOB="$BACKUP_DIR/mosquitomarchy-backup-*.tar.gz*"
BACKUP_DECRYPTED_RE='.*\.tar\.gz(\.gpg)?$'
latest_backup_file(){
  local f
  for f in "$BACKUP_DIR"/mosquitomarchy-backup-*.tar.gz* \
           "$BACKUP_DIR"/omarchy-backup-*.tar.gz*; do
    [[ -f $f ]] && printf '%s\t%s\n' "$(backup_sort_key "$f")" "$f"
  done | sort -r | head -1 | cut -f2-
}

APM_ACTIONS="$HOME/.local/bin/mosquito-audio-plugin-manager-actions"

apm_installed(){
  [[ -x "$APM_ACTIONS" ]] || return 1
  "$APM_ACTIONS" status-json >/dev/null 2>&1
}

apm_plugin_dirs(){
  local p="${APM_WINE_PREFIX:-$HOME/.wine-vst}/drive_c/Program Files"
  printf 'vst\t%s\n'  "$p/Steinberg/VSTPlugins"
  printf 'vst3\t%s\n' "$p/Common Files/VST3"
  printf 'clap\t%s\n' "$p/Common Files/CLAP"
  printf 'vst\t%s\n'  "$HOME/.vst"
  printf 'vst3\t%s\n' "$HOME/.vst3"
  printf 'clap\t%s\n' "$HOME/.clap"
  printf 'lv2\t%s\n'  "$HOME/.lv2"
}

apm_state_file(){
  local c
  for c in "$HOME/.local/bin/audio-plugin-manager-state.json" \
           "$SCRIPT_DIR/code/modules/mosquito/audio-stack/apm/audio-plugin-manager-state.json" \
           "$HOME/mosquitOmarchy/code/modules/mosquito/audio-stack/apm/audio-plugin-manager-state.json"; do
    [[ -f $c ]] && { printf '%s\n' "$c"; return 0; }
  done
  return 1
}

apm_installed_plugin_count(){
  local f
  f="$(apm_state_file)" || { echo 0; return; }
  jq -r '(.plugins // {}) | length' "$f" 2>/dev/null || echo 0
}

VST_SRC_BASE="$HOME"
VST_DIRS=()
VST_FORMATS=()
has_vst_sources=0
mq_vst_init(){
  [[ -n ${_MQ_VST_READY:-} ]] && return 0
  _MQ_VST_READY=1
  VST_SRC_BASE="$HOME"
  VST_DIRS=()
  VST_FORMATS=()
  local fmt d
  while IFS=$'\t' read -r fmt d; do
    [[ -n $d && -d $d ]] || continue
    VST_DIRS+=("$d")
    VST_FORMATS+=("$fmt")
  done < <(apm_plugin_dirs)
  has_vst_sources=$(( ${#VST_DIRS[@]} > 0 && 1 ))
}

XWAYLAND_DIALOG_APPS=()

ensure_dialog_rules(){
  local lib="$SCRIPT_DIR/code/lib/hypr-dialogs.sh" a
  [[ -x $lib || -f $lib ]] || return 0
  for a in "${XWAYLAND_DIALOG_APPS[@]:-}"; do
    [[ -n $a ]] || continue
    bash "$lib" install "$a" >/dev/null 2>&1 || true
  done
}

reaper_portable_root(){
  local d
  for d in "$HOME/REAPER" "$HOME/reaper" "$HOME/.local/share/REAPER"; do
    [[ -x "$d/reaper" ]] && { printf '%s\n' "$d"; return 0; }
  done
  return 1
}


load_catalog(){
  CAT_APP=(); CAT_TUI=(); CAT_WEB=(); CAT_PLUG=()
  local f pkg desc
  while IFS= read -r f; do
    pkg="$(tui_pkg "$f")"; desc="$(tui_desc "$f")"
    [[ -n $pkg ]] && CAT_TUI+=("$pkg|$desc")
  done < <(tui_scripts)
  return 0
}

load_previous_selection(){
  PREV_APP=(); PREV_TUI=(); PREV_WEB=()
  local last; last="$(latest_backup_file)"; [[ -n $last ]] || return 1
  local -a entries lines
  mapfile -t entries < <(tar -tzf "$last" 2>/dev/null | grep -E '(^|/)apps\.selected$' | head -1)
  ((${#entries[@]})) || return 1
  local f="${entries[0]}"
  mapfile -t lines < <(tar -xOzf "$last" "$f" 2>/dev/null | grep -vE '^#|^[[:space:]]*$' || true)
  local l kind rest name
  for l in "${lines[@]:-}"; do
    kind="${l%% *}"; rest="${l#* }"; name="${rest%%|*}"
    case $kind in
      TUI) PREV_TUI+=("$name") ;;
    esac
  done
  [[ ${#PREV_TUI[@]} -gt 0 ]]
}

load_saved_selection(){
  SAVED_SEL=()
  local raw; raw="$(cmd_backup_sel get)"
  [[ -n $raw ]] || return 1
  raw="${raw#*\"sel\"}"
  local k
  while [[ $raw == *\"* ]]; do
    raw="${raw#*\"}"
    k="${raw%%\"*}"
    SAVED_SEL+=("$k")
    raw="${raw#*\"}"
  done
  return 0
}

detect_installed_apps(){
  load_catalog
  INSTALLED_APP=(); INSTALLED_TUI=(); INSTALLED_WEB=()
  local e
  for e in "${CAT_TUI[@]:-}"; do pkg_has "${e%%|*}" && INSTALLED_TUI+=("$e"); done
}

multi_select(){
  local header="$1" prefix="$2"; shift 2
  local -n arr="$1"
  shift
  local -a presel=("$@")
  local -a labels=() pre_labels=() e label name p
  for e in "${arr[@]:-}"; do
    name="${e%%|*}"
    case $prefix in
      App) label="App   $name  —  ${e#*|}" ;;
      Tui) label="Tui   $name  —  ${e#*|}" ;;
      Web) label="Web   $name" ;;
    esac
    label="${label//,/;}"   # commas would break gum's --selected list
    labels+=("$label")
    for p in "${presel[@]:-}"; do
      [[ "$p" == "$name" ]] && pre_labels+=("$label") && break
    done
  done
  SELECTED_PICK=()
  if command -v gum >/dev/null; then
    local -a picks sel=() s
    if ((${#pre_labels[@]})); then
      local IFS=","; s="${pre_labels[*]}"; unset IFS
      sel=(--selected "$s")
    fi
    mapfile -t picks < <(gum choose --no-limit --header "$header" "${sel[@]}" \
      --cursor-prefix "[ ] " --selected-prefix "[x] " --unselected-prefix "[ ] " "${labels[@]}")
    for e in "${picks[@]}"; do
      local pname="${e#*  }"; pname="${pname%%  —*}"
      pname="${pname#"${pname%%[![:space:]]*}"}"   # trims leading spaces (short pattern)
      local cand
      for cand in "${arr[@]:-}"; do [[ "${cand%%|*}" == "$pname" ]] && SELECTED_PICK+=("$cand") && break; done
    done
  else
    echo "$header :"
    local i=1 idx n default_nums=""
    for e in "${labels[@]}"; do
      local nm="${arr[$((i-1))]%%|*}" mark=" "
      for p in "${presel[@]:-}"; do
        [[ "$p" == "$nm" ]] && { mark="x"; default_nums="$default_nums $i"; }
      done
      printf '  %2d) %s  [%s]\n' "$i" "$e" "$mark"; i=$((i+1))
    done
    read -rp "  Numbers to save${default_nums:+ (default: $default_nums, empty entry)} : " n
    [[ -z $n ]] && n="$default_nums"
    for idx in $n; do
      [[ "$idx" =~ ^[0-9]+$ ]] && ((idx >= 1 && idx <= ${#arr[@]})) && SELECTED_PICK+=("${arr[$((idx-1))]}")
    done
  fi
}

backup_apps_selection(){
  if [[ -n ${BACKUP_APPS_SELECTION_FILE:-} && -f $BACKUP_APPS_SELECTION_FILE ]]; then
    local src="$BACKUP_APPS_SELECTION_FILE"
    { echo "# install.list — packages selected in the mosquitOmarchy TUI"
    } > "$1/install.list"
    : > "$1/apps.selected"
    local folder key rest line n=0
    while IFS=$'\t' read -r folder rest; do
      [[ -z $folder || $folder == \#* ]] && continue
      local -a keys=() keep=()
      IFS=$'\t' read -r -a keys <<<"$rest"
      for key in "${keys[@]:-}"; do
        [[ -n $key ]] || continue
        case $key in
          theme:*|stocktheme:*|omarchyplugin:*) continue ;;
        esac
        keep+=("$key")
        [[ $key == TUI\ * ]] && { printf '%s\n' "$key" >> "$1/apps.selected"; n=$((n+1)); }
      done
      ((${#keep[@]})) || continue
      local IFS=$'\t'
      printf '%s\t%s\n' "$folder" "${keep[*]}" >> "$1/install.list"
    done < "$src"
    ok "install.list saved from the TUI selection ($(grep -vcE '^#|^[[:space:]]*$' "$1/install.list" 2>/dev/null || echo 0) folders, $n TUIs)"
    return 0
  fi
  detect_installed_apps
  ((${#INSTALLED_TUI[@]})) || { warn "No TUI installed — nothing to back up."; return 1; }

  local had_prev=0 name
  load_previous_selection && had_prev=1
  local -a pre_tui=()
  if ((had_prev)); then
    for name in "${PREV_TUI[@]:-}"; do pkg_has "$name" && pre_tui+=("$name"); done
  else
    for name in "${INSTALLED_TUI[@]:-}"; do pre_tui+=("${name%%|*}"); done
  fi

  SELECTED_PICK=()
  local sel_file="$1/apps.selected"
  { echo "# apps.selected — TUIs selection saved by mosquitomarchy-setup.sh (backup)"
    echo "# re-installed by the Setup > TUIs tree."
  } > "$sel_file"

  if ((YES)); then
    local e; for e in "${INSTALLED_TUI[@]}"; do SELECTED_PICK+=("$e"); done
  else
    if ask "Save the installed TUIs (${#INSTALLED_TUI[@]})? (multiple choice — $((${#pre_tui[@]})) pre-checked)" y; then
      multi_select "TUIs to save (Tab/x = toggle, Enter = confirm):" Tui INSTALLED_TUI "${pre_tui[@]}"
    fi
  fi
  local n=0
  for e in "${SELECTED_PICK[@]:-}"; do [[ -z $e ]] && continue; echo "TUI ${e%%|*}" >> "$sel_file"; n=$((n+1)); done

  if ((n == 0)); then
    warn "No TUI selected — apps.selected empty."
    rm -f "$sel_file"
  else
    ok "apps.selected ($n TUIs)"
    local -a tkeys=()
    while IFS= read -r line; do
      [[ $line == TUI\ * ]] && tkeys+=("$line")
    done < "$sel_file"
    if ((${#tkeys[@]})); then
      { echo "# install.list — generated by the interactive backup"
        local IFS=$'\t'; printf 'tuis\t%s\n' "${tkeys[*]}"
      } > "$1/install.list"
    fi
  fi
}

ask_passphrase(){
  local prompt="$1" tmp="" used_gum=0
  ASK_PASSPHRASE=""
  [[ -t 0 ]] || return 0
  if [[ -t 1 && -t 2 ]] && command -v gum >/dev/null 2>&1; then
    used_gum=1
    tmp="$(mktemp)"
    if gum input --password --header "$prompt" > "$tmp" 2>/dev/tty; then
      ASK_PASSPHRASE="$(cat "$tmp")"
    fi
    rm -f "$tmp"
  fi
  if [[ $used_gum == 0 || -z $ASK_PASSPHRASE ]]; then
    printf '%s: ' "$prompt"
    IFS= read -rs ASK_PASSPHRASE || ASK_PASSPHRASE=""
    printf '\n'
  fi
  return 0
}

backup_encrypt(){
  local src="$1" pass="${2:-}"
  local confirm
  if (($# < 2)); then
    if [[ -n ${OMARCHY_BACKUP_PASSPHRASE:-} ]]; then
      pass="$OMARCHY_BACKUP_PASSPHRASE"
    else
      ask_passphrase "Encrypt the backup? (AES-256 — contains KeePassXC passwords) — passphrase"
      pass="$ASK_PASSPHRASE"
      [[ -n $pass ]] || { warn "Empty passphrase — backup left UNENCRYPTED ($(basename "$src"))."; return 0; }
      ask_passphrase "Confirm passphrase"
      confirm="$ASK_PASSPHRASE"
      [[ $pass == "$confirm" ]] || { warn "Passphrases don't match — backup left UNENCRYPTED ($(basename "$src"))."; return 0; }
    fi
  fi
  [[ -n $pass ]] || { warn "Backup left UNENCRYPTED ($(basename "$src"))."; return 0; }
  if ! command -v gpg >/dev/null 2>&1; then
    warn "gpg not found — backup left UNENCRYPTED ($(basename "$src"))."
    return 0
  fi
  local plain gpgout
  plain=$(basename "$src")              # omarchy-backup-<ts>.tar.gz
  gpgout="$BACKUP_DIR/${plain}.gpg"
  if printf '%s' "$pass" | gpg --batch --yes --symmetric --cipher-algo AES256 \
      --passphrase-fd 0 -o "$gpgout" "$src" 2>/dev/null; then
    rm -f "$src"
    ok "Encrypted: $(basename "$gpgout") (AES-256)"
    [[ -n ${OMARCHY_BACKUP_PASSPHRASE:-} ]] && msg "  (passphrase from OMARCHY_BACKUP_PASSPHRASE)"
  else
    rm -f "$gpgout"
    warn "Encryption failed — backup left UNENCRYPTED ($(basename "$src"))."
  fi
  unset pass confirm 2>/dev/null || true
}

plugins_tree_file_count(){
  mq_vst_init
  local sub n=0
  for sub in "${VST_DIRS[@]}"; do
    n=$(( n + $(find "$sub" -type f 2>/dev/null | wc -l) ))
  done
  printf '%s' "$n"
}

plugins_tree_bytes_mb(){
  local sub b=0
  for sub in "${VST_DIRS[@]}"; do
    b=$(( b + $(du -sb "$sub" 2>/dev/null | cut -f1) ))
  done
  printf '%s' "$(( b / 1048576 ))"
}

backup_plugins_inventory(){
  mq_vst_init
  local tmp="$1" d fmt i
  : > "$tmp/plugins/manifest.txt"
  for i in "${!VST_DIRS[@]}"; do
    d="${VST_DIRS[$i]}"; fmt="${VST_FORMATS[$i]}"
    find "$d" -type f -printf "%s\t%T@\t$fmt/%P\n" 2>/dev/null >> "$tmp/plugins/manifest.txt" || true
  done
  local total_files total_bytes
  total_files=$(wc -l < "$tmp/plugins/manifest.txt" 2>/dev/null || echo 0)
  total_bytes=$(awk '{s+=$1} END{printf "%.0f", s/1048576}' "$tmp/plugins/manifest.txt" 2>/dev/null || echo 0)
  { echo "# mosquitOmarchy plugin inventory"
    echo "# plugin layout: home"
    echo "# source of truth: audio plugin manager (mosquito-audio-plugin-manager-actions status-json)"
    echo "# plugins in the manager's log: $(apm_installed_plugin_count)"
    echo "# files: $total_files (~${total_bytes} MB)"
    echo "# paths in yabridgectl:"
    [[ -f "$HOME/.config/yabridgectl/config.toml" ]] && cat "$HOME/.config/yabridgectl/config.toml"
  } | cat - "$tmp/plugins/manifest.txt" > "$tmp/plugins/manifest.txt.tmp" 2>/dev/null \
    && mv "$tmp/plugins/manifest.txt.tmp" "$tmp/plugins/manifest.txt" || true
  if apm_installed && "$APM_ACTIONS" page plugins list-plugin-folders 2>/dev/null \
      | jq -r 'select(.kind == "plugin") | [(.vendor // "Other"), (if (.group // "") == "" then "-" else .group end), .display, (.formats // "")] | @tsv' \
      > "$tmp/plugins/installed-list.tsv"; then
    [[ -s "$tmp/plugins/installed-list.tsv" ]] \
      && ok "plugins/installed-list.tsv (APM vendor/name/format list)" \
      || rm -f "$tmp/plugins/installed-list.tsv"
  else
    rm -f "$tmp/plugins/installed-list.tsv"
  fi
  ok "plugins/manifest.txt ($total_files files, ~${total_bytes} MB)"
}

backup_plugins_archive(){
  mq_vst_init
  local tmp="$1" d
  local -a tar_targets=()
  for d in "${VST_DIRS[@]}"; do
    case "$d" in
      "$HOME"/*) tar_targets+=("${d#"$HOME"/}") ;;
      *) warn "plugin folder outside $HOME, not archived: $d" ;;
    esac
  done
  ((${#tar_targets[@]})) || return 0
  local mb; mb="$(plugins_tree_bytes_mb)"
  (( mb > 500 )) && warn "Size: ~${mb} MB — archiving…"
  ( cd "$HOME" && tar czf "$tmp/plugins/plugins.tar.gz" --ignore-failed-read "${tar_targets[@]}" 2>/dev/null )
  if [[ -f "$tmp/plugins/plugins.tar.gz" ]]; then
    ok "plugins/plugins.tar.gz ($(du -h "$tmp/plugins/plugins.tar.gz" | cut -f1)) — plugin folders archived"
  else
    err "Failed to create plugins/plugins.tar.gz (disk space?)"
  fi
}

restore_plugins(){
  local tmp="$1"
  local arc="$tmp/plugins/plugins.tar.gz"
  [[ -f "$arc" ]] || arc="$tmp/plugins/plugins-vst.tar.gz"
  [[ -f "$arc" ]] || return 1

  local layout=""
  if [[ -f "$tmp/plugins/manifest.txt" ]]; then
    layout="$(sed -n 's/^# plugin layout: //p' "$tmp/plugins/manifest.txt" | head -1)"
  fi
  if [[ $layout == home ]]; then
    if ! tar xzf "$arc" -C "$HOME" 2>/dev/null; then
      err "Extraction of the plugin archive failed."
      return 1
    fi
    ok "Plugin folders restored into $HOME (standard plugin paths)."
    if apm_installed; then
      "$APM_ACTIONS" yabridge-ensure >/dev/null 2>&1 || true
    fi
    if command -v yabridgectl >/dev/null; then
      yabridgectl sync >/dev/null 2>&1 && ok "yabridgectl sync done" || warn "yabridgectl sync still to run"
    fi
    return 0
  fi

  local archived_root=""
  if [[ -f "$tmp/plugins/manifest.txt" ]]; then
    archived_root="$(sed -n 's/^# plugin folder at backup time: //p' "$tmp/plugins/manifest.txt" | head -1)"
  fi
  if [[ -z "$archived_root" ]]; then
    archived_root="$(tar tzf "$arc" 2>/dev/null | head -1 | cut -d/ -f1)"
  fi
  local archived_name
  archived_name="$(basename "${archived_root:-$HOME}")"

  local current_root=""

  local deploy_root="${current_root:-$archived_root}"
  [[ -n "$deploy_root" ]] || deploy_root="$HOME"
  local target_dir
  target_dir="$(dirname "$deploy_root")"
  mkdir -p "$target_dir" 2>/dev/null || target_dir="$HOME"
  local scratch; scratch="$(mktemp -d "$target_dir/.mosquitomarchy-restore.XXXXXX")" \
    || scratch="$(mktemp -d)"
  trap "rm -rf '$scratch'" RETURN

  if ! tar xzf "$arc" -C "$scratch" 2>/dev/null; then
    err "Extraction of the plugin archive failed."
    return 1
  fi
  [[ -d "$scratch/$archived_name" ]] || {
    err "The archive does not contain the expected '$archived_name' folder."
    return 1
  }

  if [[ -n "$current_root" && "$current_root" != "$archived_root" ]]; then
    warn "The archive was taken from '$archived_root' but the plugin manager now uses '$current_root'."
    if ask "Deploy the plugins into the manager's current folder ('$current_root')?" y; then
      mkdir -p "$(dirname "$current_root")"
      local cp_err
      cp_err="$(cp -a "$scratch/$archived_name/." "$current_root/" 2>&1)" || true
      if [[ -n $cp_err ]]; then
        if touch "$current_root/.mosquitomarchy-write-test" 2>/dev/null; then
          rm -f "$current_root/.mosquitomarchy-write-test"
          local n_bad
          n_bad="$(printf '%s\n' "$cp_err" | grep -c 'cannot create\|Permission denied' || true)"
          warn "Some files could not be overwritten (usually a read-only file already identical): $(printf '%s\n' "$cp_err" | head -1)"
          ok "Plugin folders deployed to $current_root (renamed from '$archived_name'${n_bad:+, $n_bad file(s) skipped})."
        else
          err "$current_root is not writable — deploy the plugins with: sudo cp -a '$scratch/$archived_name/.' '$current_root/'"
          return 1
        fi
      else
        ok "Plugin folders deployed to $current_root (renamed from '$archived_name')."
      fi
    else
      info "Not deployed."
      info "To place them there yourself, from the extracted backup:"
      info "    tar xzf plugins.tar.gz            # yields '$archived_name/'"
      info "    cp -a '$archived_name/.' '${current_root}/'"
    fi
  else
    local target_parent
    if [[ -n "$current_root" ]]; then
      target_parent="$(dirname "$current_root")"
    else
      target_parent="${archived_root%/*}"
      [[ -n "$target_parent" ]] || target_parent="$HOME"
      warn "The audio plugin manager is not answering — deploying to '$target_parent' (best guess)."
    fi
    mkdir -p "$target_parent/$archived_name"
    local cp_err2
    cp_err2="$(cp -a "$scratch/$archived_name/." "$target_parent/$archived_name/" 2>&1)" || true
    if [[ -n $cp_err2 ]] && ! touch "$target_parent/$archived_name/.mosquitomarchy-write-test" 2>/dev/null; then
      err "$target_parent/$archived_name is not writable — retry with sudo."
      return 1
    fi
    rm -f "$target_parent/$archived_name/.mosquitomarchy-write-test"
    [[ -n $cp_err2 ]] && warn "Some read-only files could not be overwritten: $(printf '%s\n' "$cp_err2" | head -1)"
    ok "Plugin folders restored into $target_parent/$archived_name"
  fi

  if apm_installed; then
    "$APM_ACTIONS" yabridge-ensure >/dev/null 2>&1 || true
  fi
  if command -v yabridgectl >/dev/null; then
    yabridgectl sync >/dev/null 2>&1 && ok "yabridgectl sync done" || warn "yabridgectl sync still to run"
  fi
}

backup_name_slug(){
  local raw="$1" slug
  slug="$(printf '%s' "$raw" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/[^a-z0-9._-]+/-/g; s/-+/-/g; s/^[-.]+//; s/[-.]+$//' \
    | cut -c1-48)"
  printf '%s' "$slug"
}

mosquitomarchy_channel(){
  local b
  b="$(git -C "$REPO_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  case $b in
    ""|HEAD|master|main) printf 'stable' ;;
    *rc*)                printf 'rc' ;;
    *beta*)              printf 'beta' ;;
    *)                   printf '%s' "$(printf '%s' "$b" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9._-]+/-/g; s/-+/-/g; s/^[-.]+//; s/[-.]+$//')" ;;
  esac
}

backup_keybindings_archive(){
  local tmp="$1" mode="${BACKUP_KEYBINDINGS:-custom}"
  [[ $mode == no ]] && { info "Keybindings: not backed up (--keybindings=no)."; return 0; }
  [[ -f $KB_CONF ]] || { warn "Keybindings: no $KB_CONF to back up."; return 0; }
  mkdir -p "$tmp/keybindings"
  case $mode in
    all)
      cp "$KB_CONF" "$tmp/keybindings/all.lua"
      ok "Keybindings: whole bindings.lua archived"
      ;;
    *)
      awk -v b="$KB_BEGIN" -v e="$KB_END" \
          -v lb="$KB_LEGACY_BEGIN" -v le="$KB_LEGACY_END" '
        $0 ~ b || $0 ~ lb { inb=1; print; next }
        $0 ~ e || $0 ~ le { print; inb=0; next }
        inb { print }
      ' "$KB_CONF" > "$tmp/keybindings/custom.lua"
      if [[ -s "$tmp/keybindings/custom.lua" ]]; then
        ok "Keybindings: mosquitOmarchy-managed block archived (custom only)"
      else
        rm -f "$tmp/keybindings/custom.lua"
        rmdir "$tmp/keybindings" 2>/dev/null || true
        warn "Keybindings: no mosquitOmarchy block found — nothing to back up."
      fi
      ;;
  esac
}

backup_themes_archive(){
  local tmp="$1" sel="${BACKUP_APPS_SELECTION_FILE:-}"
  [[ -n $sel && -f $sel ]] || return 0
  local -a names=()
  local folder key rest n
  while IFS=$'\t' read -r folder rest; do
    [[ $folder == themes || $folder == user ]] || continue
    local -a keys=()
    IFS=$'\t' read -r -a keys <<<"$rest"
    for key in "${keys[@]:-}"; do
      case $key in
        theme:*) names+=("${key#theme:}") ;;
        achraf67|achraff-67) names+=("$key") ;;
      esac
    done
  done < "$sel"
  ((${#names[@]})) || return 0
  local -a present=()
  for n in "${names[@]}"; do
    if [[ -d "$HOME/.config/omarchy/themes/$n" ]]; then
      present+=(".config/omarchy/themes/$n")
    elif [[ $n == achraf67 && -d "$HOME/.config/omarchy/themes/achraff-67" ]]; then
      present+=(".config/omarchy/themes/achraff-67")
    fi
  done
  ((${#present[@]})) || { warn "Themes: selected theme folders not found — nothing to archive."; return 0; }
  mkdir -p "$tmp/themes"
  if ( cd "$HOME" && tar czf "$tmp/themes/themes.tar.gz" --ignore-failed-read "${present[@]}" ); then
    printf '%s\n' "${present[@]}" > "$tmp/themes/manifest.txt"
    ok "themes/themes.tar.gz (${#present[@]} theme(s): ${present[*]})"
  else
    warn "Themes: could not create themes.tar.gz"
  fi
}

backup_omarchy_plugins_archive(){
  local tmp="$1" sel="${BACKUP_APPS_SELECTION_FILE:-}"
  [[ -n $sel && -f $sel ]] || return 0
  local folder key rest n
  local -a names=() dirs=()
  while IFS=$'\t' read -r folder rest; do
    [[ $folder == plugins ]] || continue
    local -a keys=()
    IFS=$'\t' read -r -a keys <<<"$rest"
    for key in "${keys[@]:-}"; do
      [[ $key == omarchyplugin:* ]] && names+=("${key#omarchyplugin:}")
    done
  done < "$sel"
  ((${#names[@]})) || return 0
  for n in "${names[@]}"; do
    [[ -d "$HOME/.config/omarchy/plugins/$n" ]] && dirs+=(".config/omarchy/plugins/$n")
  done
  ((${#dirs[@]})) || { warn "Omarchy plugins: selected plugins not found — nothing to archive."; return 0; }
  mkdir -p "$tmp/omarchy-plugins"
  if ( cd "$HOME" && tar czf "$tmp/omarchy-plugins/plugins.tar.gz" --ignore-failed-read "${dirs[@]}" ); then
    printf '%s\n' "${dirs[@]}" > "$tmp/omarchy-plugins/manifest.txt"
    ok "omarchy-plugins/plugins.tar.gz (${#dirs[@]} third-party plugin(s))"
  else
    warn "Omarchy plugins: could not create plugins.tar.gz"
  fi
}

backup_hyprland_archive(){
  local tmp="$1"
  [[ -z ${BACKUP_SKIP_HYPR:-} ]] || { info "Hyprland configs: not backed up (--hyprland=no)."; return 0; }
  [[ -d "$HOME/.config/hypr" ]] || return 0
  mkdir -p "$tmp/hyprland"
  if ( cd "$HOME" && tar czf "$tmp/hyprland/hyprland.tar.gz" --ignore-failed-read \
        --exclude='.config/hypr/bindings.lua' .config/hypr ); then
    ok "hyprland/hyprland.tar.gz (whole ~/.config/hypr, keybindings excluded)"
  else
    warn "Hyprland configs: could not create hyprland.tar.gz"
  fi
}

restore_hyprland(){
  local tmp="$1" mode="$2"
  [[ -f "$tmp/hyprland/hyprland.tar.gz" ]] || return 0
  local -a x=()
  [[ $mode == safe ]] && x+=(--skip-old-files)
  if tar xzf "$tmp/hyprland/hyprland.tar.gz" -C "$HOME" "${x[@]}"; then
    ok "Hyprland configs restored"
    command -v hyprctl >/dev/null 2>&1 && hyprctl reload >/dev/null 2>&1 || true
  else
    warn "Could not restore the Hyprland configs."
  fi
}

restore_keybindings(){
  local tmp="$1" mode="$2" src=""
  [[ $mode == none || -z $mode ]] && { info "Keybindings: skipped (restore option)."; return 0; }
  if [[ $mode == all && -f "$tmp/keybindings/all.lua" ]]; then
    mkdir -p "$(dirname "$KB_CONF")" 2>/dev/null || true
    cp -f "$KB_CONF" "$KB_CONF.mosquitomarchy-restore-backup" 2>/dev/null || true
    cp -f "$tmp/keybindings/all.lua" "$KB_CONF"
    ok "Keybindings restored (all) — previous file kept as $(basename "$KB_CONF").mosquitomarchy-restore-backup"
    kb_reload || true
    return 0
  fi
  if [[ -f "$tmp/keybindings/custom.lua" ]]; then
    src="$tmp/keybindings/custom.lua"
  elif [[ -f "$tmp/keybindings/all.lua" ]]; then
    src="$tmp/keybindings/all.lua"
  else
    warn "Keybindings: archive has no keybindings to restore."
    return 0
  fi
  local live="$KB_CONF"
  KB_CONF="$src"
  kb_load_ours
  KB_CONF="$live"
  kb_write_block
  ok "Keybindings restored (custom only: the mosquitOmarchy block)"
  kb_reload || true
}

do_backup(){
  msg "Backup mosquitOmarchy (dated file in $BACKUP_DIR)"
  mkdir -p "$BACKUP_DIR"
  local ts dest tmp slug
  ts="$(date +%Y%m%d-%H%M%S)"
  slug="$(backup_name_slug "${BACKUP_NAME:-}")"
  local ver channel base
  ver="$(omarchy version 2>/dev/null || printf 'unknown')"
  ver="$(printf '%s' "$ver" | sed -E 's/[^a-zA-Z0-9._-]+/-/g')"
  channel="$(mosquitomarchy_channel)"
  base="mosquitomarchy-backup-$ts-v$ver-$channel"
  if [[ -n $slug ]]; then
    dest="$BACKUP_DIR/$base-$slug.tar.gz"
  else
    dest="$BACKUP_DIR/$base.tar.gz"
  fi
  tmp="$(mktemp -d)"

  local backup_pass="" _conf
  if [[ -n ${OMARCHY_BACKUP_PASSPHRASE:-} ]]; then
    backup_pass="$OMARCHY_BACKUP_PASSPHRASE"
  elif (( ! YES )); then
    if ask "Encrypt the archive (AES-256)? — it contains your KeePassXC passwords" y; then
      ask_passphrase "Backup passphrase"
      backup_pass="$ASK_PASSPHRASE"
      if [[ -z $backup_pass ]]; then
        warn "Empty passphrase — backup cancelled (returning to the menu)."
        rm -rf "$tmp"; return 1
      else
        ask_passphrase "Confirm passphrase"
        _conf="$ASK_PASSPHRASE"
        if [[ $backup_pass != "$_conf" ]]; then
          warn "Passphrases don't match — backup cancelled (returning to the menu)."
          rm -rf "$tmp"; return 1
        fi
      fi
    fi
  fi

  local -a paths=()
  local p
  for p in .config/windows .config/opencode \
           .config/omarchy/menu \
           .config/yabridgectl; do
    [[ -e "$HOME/$p" ]] && paths+=("$p")
  done
  if [[ -z ${BACKUP_SKIP_BAR:-} && -e "$HOME/.config/omarchy/shell.json" ]]; then
    paths+=(".config/omarchy/shell.json")
  fi
  if [[ -z ${BACKUP_SKIP_ZEN:-} ]]; then
    local zen_prof zen_pref
    if zen_prof="$(zen_active_profile 2>/dev/null || true)"; then
      paths+=(".config/zen/profiles.ini")
      [[ -e "$HOME/.config/zen/installs.ini" ]] && paths+=(".config/zen/installs.ini")
      paths+=(".config/zen/$zen_prof/extensions")
      paths+=(".config/zen/$zen_prof/extension-preferences.json")
      paths+=(".config/zen/$zen_prof/extension-settings.json")
      [[ -e "$HOME/.config/zen/$zen_prof/chrome" ]] && paths+=(".config/zen/$zen_prof/chrome")
      for zen_pref in prefs.js user.js containers.json; do
        [[ -e "$HOME/.config/zen/$zen_prof/$zen_pref" ]] && paths+=(".config/zen/$zen_prof/$zen_pref")
      done
    else
      warn "No usable Zen profile (profiles.ini) — browser settings not backed up."
    fi
  else
    info "Zen browser: skipped (--zen=no)."
  fi
  if [[ -z ${BACKUP_SKIP_BETTERBIRD:-} ]] && command -v betterbird >/dev/null 2>&1; then
    local bb_prof
    if bb_prof="$(betterbird_active_profile 2>/dev/null || true)"; then
      paths+=(".thunderbird/profiles.ini")
      [[ -e "$HOME/.thunderbird/installs.ini" ]] && paths+=(".thunderbird/installs.ini")
      [[ -d "$HOME/.thunderbird/$bb_prof/extensions" ]] && paths+=(".thunderbird/$bb_prof/extensions")
      for bb_f in extension-preferences.json addons.json prefs.js user.js; do
        [[ -e "$HOME/.thunderbird/$bb_prof/$bb_f" ]] && paths+=(".thunderbird/$bb_prof/$bb_f")
      done
      ok "Betterbird settings + addons included (profile $bb_prof, no mail stores)"
    else
      warn "Betterbird installed but no usable profile (profiles.ini) — settings not backed up."
    fi
  fi
  local ini rel
  for ini in "$HOME"/.config/REAPER/reaper-vstplugins*.ini; do
    [[ -f $ini ]] && { rel="${ini#"$HOME/"}"; [[ -e "$HOME/$rel" ]] || paths+=("$rel"); }
  done
  if command -v reaper >/dev/null 2>&1 || [[ -d "$HOME/.config/REAPER" ]]; then
    case "${BACKUP_REAPER_MODE:-settings}" in
      none)
        info "REAPER: not backed up (--reaper=none)"
        ;;
      settings)
        for ini in "$HOME"/.config/REAPER/*.ini; do
          [[ -f $ini ]] && { rel="${ini#"$HOME/"}"; [[ -e "$HOME/$rel" ]] || paths+=("$rel"); }
        done
        local rd
        for rd in ColorThemes Cursors KeyMaps LangPack MIDINoteNames MouseMaps \
                  OSC FXChains TrackTemplates ProjectTemplates Effects; do
          [[ -d "$HOME/.config/REAPER/$rd" ]] && paths+=(".config/REAPER/$rd")
        done
        ok "REAPER settings included (preferences, keymaps, themes, FX chains)"
        ;;
      full)
        local -a rdirs=() rr
        for rr in .config/REAPER .local/share/REAPER .reaper; do
          [[ -d "$HOME/$rr" ]] && rdirs+=("$rr")
        done
        if ((${#rdirs[@]})); then
          mkdir -p "$tmp/reaper"
          ( cd "$HOME" && tar czf "$tmp/reaper/reaper.tar.gz" --ignore-failed-read "${rdirs[@]}" )
          ok "REAPER full: every REAPER folder archived (${rdirs[*]})"
        else
          warn "REAPER full: no REAPER folder found — nothing to archive."
        fi
        ;;
    esac
    mkdir -p "$tmp/reaper"
    local lsp_pkg p lsp_all=1
    for lsp_pkg in lsp-plugins lsp-plugins-clap lsp-plugins-vst3 lsp-plugins-vst lsp-plugins-lv2; do
      pacman -Q "$lsp_pkg" >/dev/null 2>&1 || lsp_all=0
    done
    if ((lsp_all)); then
      printf '%s\n' lsp-plugins lsp-plugins-clap lsp-plugins-vst3 lsp-plugins-vst lsp-plugins-lv2 \
        > "$tmp/reaper/lsp-installed"
      ok "REAPER LSP plugins recorded for restore"
    fi
  fi
  if [[ -z ${BACKUP_SKIP_MIXBAY:-} ]]; then
    local mb_conf="${MIXBAY_CONFIG_DIR:-$HOME/.config/mosquitomixbay}"
    local mb_cards="$mb_conf/cards"
    local mb_data="${XDG_DATA_HOME:-$HOME/.local/share}/mosquitomixbay"
    local mb_integ="$mb_data/integrations"
    local -a mb_parts=()
    mkdir -p "$tmp/mixbay"
    if [[ -d $mb_cards ]] && find "$mb_cards" -mindepth 1 -print -quit 2>/dev/null | grep -q .; then
      ( cd "$mb_cards" && tar czf "$tmp/mixbay/cards.tar.gz" --ignore-failed-read . )
      mb_parts+=("profiles")
    fi
    if [[ -d $mb_integ ]] && find "$mb_integ" -mindepth 1 -print -quit 2>/dev/null | grep -q .; then
      ( cd "$mb_integ" && tar czf "$tmp/mixbay/integrations.tar.gz" --ignore-failed-read . )
      mb_parts+=("integrations")
    fi
    if ((${#mb_parts[@]})); then
      ok "MixBay ${mb_parts[*]} included"
    else
      rmdir "$tmp/mixbay" 2>/dev/null || true
      info "MixBay: no profiles or integrations to back up."
    fi
  else
    info "MixBay profiles/integrations: skipped (--mixbay=no)."
  fi
  if pkg_has keepassxc; then
    local kp_db=0 kp_set=0
    if [[ -z ${BACKUP_SKIP_KEEPASS:-} && -f "$HOME/Documents/Passwords.kdbx" ]]; then
      paths+=("Documents/Passwords.kdbx"); kp_db=1
    fi
    if [[ -z ${BACKUP_SKIP_KEEPASS_SETTINGS:-} && -d "$HOME/.config/keepassxc" ]]; then
      paths+=(".config/keepassxc"); kp_set=1
    fi
    if [[ -z ${BACKUP_SKIP_KEEPASS_SETTINGS:-} && -f "$HOME/.config/autostart/org.keepassxc.KeePassXC.desktop" ]]; then
      paths+=(".config/autostart/org.keepassxc.KeePassXC.desktop"); kp_set=1
    fi
    if (( kp_db || kp_set )); then
      ok "keepassxc included (passwords: $([[ $kp_db == 1 ]] && echo yes || echo no), settings: $([[ $kp_set == 1 ]] && echo yes || echo no))"
    elif [[ -z ${BACKUP_SKIP_KEEPASS:-} || -z ${BACKUP_SKIP_KEEPASS_SETTINGS:-} ]]; then
      warn "keepassxc installed but neither the database nor ~/.config/keepassxc was requested/found — nothing to back up."
    fi
  fi
  if ((${#paths[@]})); then
    ( cd "$HOME" && tar czf "$tmp/config-backup.tar.gz" --ignore-failed-read \
        --exclude='.config/hypr/bindings.lua' "${paths[@]}" )
    ok "config-backup.tar.gz (${#paths[@]} items)"
  fi

  pacman -Qqe > "$tmp/pkglist.txt" 2>/dev/null && ok "pkglist.txt ($(wc -l < "$tmp/pkglist.txt") packages)"
  pacman -Qqm > "$tmp/aurlist.txt" 2>/dev/null && ok "aurlist.txt ($(wc -l < "$tmp/aurlist.txt") AUR packages)"

  backup_apps_selection "$tmp"

  backup_themes_archive "$tmp"
  backup_omarchy_plugins_archive "$tmp"
  backup_keybindings_archive "$tmp"
  backup_hyprland_archive "$tmp"

  local mode="${VST_MODE:-ask}"
  local want_plugins=0
  local apm_count; apm_count="$(apm_installed_plugin_count)"

  if [[ $mode == none ]]; then
    info "Plugin folders: skipped (--vst-backup=none)."
  elif ! apm_installed; then
    info "Plugin folders: not offered — the audio plugin manager is not installed."
  elif (( apm_count == 0 )); then
    info "Plugin folders: not offered — the plugin manager's log lists no installed plugin."
  elif [[ $mode == full ]]; then
    want_plugins=1
    ok "Plugin folders: full archive requested (--vst-backup=full)."
  elif [[ $mode == list ]]; then
    ok "Plugin folders: inventory requested (--vst-backup=list)."
    mkdir -p "$tmp/plugins"
    backup_plugins_inventory "$tmp"
  elif (( YES == 1 )); then
    ok "Plugin folders: inventory only (-y is non-interactive)."
    mkdir -p "$tmp/plugins"
    backup_plugins_inventory "$tmp"
  else
    mq_vst_init
    if (( has_vst_sources == 1 )); then
      local _files _bytes
      _files="$(plugins_tree_file_count)"
      _bytes="$(plugins_tree_bytes_mb)"
      if ask "Back up the plugin folders too? ($_files files, ~${_bytes} MB across the standard plugin folders, $apm_count plugin(s) in the manager's log)" n; then
        want_plugins=1
      fi
    else
      warn "Plugin folders: no standard plugin folder holds any files — skipping."
    fi
  fi

  mq_vst_init
  if (( want_plugins == 1 )) && [[ $has_vst_sources == 1 ]]; then
    mkdir -p "$tmp/plugins"
    backup_plugins_inventory "$tmp"
    backup_plugins_archive "$tmp"
  elif (( want_plugins == 1 )); then
    warn "Plugin folders: nothing to archive."
  fi

  cat > "$tmp/RESTORE.md" <<EOF
# mosquitOmarchy restore

Dated backup: $(basename "$dest")
Created on: $(date '+%d/%m/%Y %H:%M:%S')

> This backup store is encrypted (AES-256, gpg --symmetric — see
> mosquitomarchy-backup-...tar.gz.gpg). Restoring asks for the passphrase you
> chose when creating the backup, and decrypts it before applying.

Recommended method:

    cd ~/mosquitOmarchy && ./mosquitomarchy-setup.sh --restore

(chronological choice of the backups; restores the config, and offers to
reinstall the packages and to put back the VST plugins).

## Manual method

If the backup file ends in .tar.gz.gpg, decrypt it first:

    gpg --batch --decrypt -o backup.tar.gz backup.tar.gz.gpg

## 1. Configuration

    tar xzf config-backup.tar.gz -C \$HOME
    systemctl --user daemon-reload

> Includes personal settings, Omarchy bar (\`shell.json\`, when backed up), Hyprland, REAPER,
> yabridgectl (registered VST folders), Zen profile/settings/extensions/Mods,
> and — when selected —
> KeePassXC settings/startup preference + \`Passwords.kdbx\`. Application menus, icons, Omarchy menu
> extensions, module plugin payloads, and launch wrappers are recreated by the
> selected modules and are not part of this configuration archive.

## 2. Official packages

    sudo pacman -S --needed - < pkglist.txt

## 3. AUR packages

    for pkg in \$(cat aurlist.txt); do yay -S "\$pkg"; done

## MixBay profiles (when included)

    mkdir -p ~/.config/mosquitomixbay/cards ~/.local/share/mosquitomixbay/integrations
    tar xzf mixbay/cards.tar.gz -C ~/.config/mosquitomixbay/cards
    tar xzf mixbay/integrations.tar.gz -C ~/.local/share/mosquitomixbay/integrations

> \`./mosquitomarchy-setup.sh --restore\` does this and, when the latest-versions
> option is on, updates the restored cards through MixBay's own CLI.
EOF
  if [[ -f "$tmp/plugins/plugins.tar.gz" || -f "$tmp/plugins/plugins-vst.tar.gz" ]]; then
    cat >> "$tmp/RESTORE.md" <<EOF

## 4. Plugin folders (full archive)

The archive stores each plugin folder relative to your home directory, so
extracting it there puts every plugin back in the standard system location.

    tar xzf plugins/plugins.tar.gz -C "$HOME"
    yabridgectl sync

> Preferred: \`./mosquitomarchy-setup.sh --restore\` does this for you.
>
> The DAW config files (REAPER reaper-vstplugins*.ini) are in
> config-backup.tar.gz. Open the DAW and rerun the plugin scan.

The backup also contains the APM vendor/name/format list. Restore writes it as a
Markdown file in the APM config folder and opens it in Omawrite at the end.
EOF
  elif [[ -f "$tmp/plugins/manifest.txt" ]]; then
    mq_vst_init
    cat >> "$tmp/RESTORE.md" <<EOF

## 4. Plugin folders (inventory only)

The plugin names, vendors and installed formats are in
plugins/installed-list.tsv. Restore writes them as Markdown into the APM config
folder and opens the file in Omawrite at the end. This is an inventory
only: plugin binaries are not in this backup; reinstall them from their sources.
EOF
  else
    echo "" >> "$tmp/RESTORE.md"
    echo "No plugin folder to back up (no audio plugin manager, or its log lists no installed plugin)." >> "$tmp/RESTORE.md"
  fi
  cat >> "$tmp/RESTORE.md" <<'EOF'

## 5. Custom scripts

    cd ~/mosquitOmarchy && ./mosquitomarchy-setup.sh --status

> Re-read the report to see what still needs to be installed manually
> (plugins in the VM, iLok licenses, realtime re-login, DAW scan...).
EOF
  ok "RESTORE.md written"

  ( cd "$tmp" && tar czf "$dest" . )
  rm -rf "$tmp"
  backup_encrypt "$dest" "$backup_pass"
  local final="${dest}.gpg"
  [[ -f $final ]] || final="$dest"
  local sz; sz=$(du -h "$final" | cut -f1)
  msg "Backup finished: $final ($sz)"
  echo "  Dedicated folder: $BACKUP_DIR      (list: ./mosquitomarchy-setup.sh --list)"
}

backup_desc(){
  local name="$1" date enc=""
  if [[ $name == *.tar.gz.gpg ]]; then
    date="${name%.tar.gz.gpg}"; enc=" [encrypted]"
  else
    date="${name%.tar.gz}"
  fi
  date="${date#mosquitomarchy-backup-}"
  date="${date#omarchy-backup-}"
  date="${date:0:4}-${date:4:2}-${date:6:2} ${date:9:2}:${date:11:2}"
  printf '%s%s' "$date" "$enc"
}

backup_sort_key(){
  local n; n="$(basename "$1")"
  n="${n#mosquitomarchy-backup-}"
  n="${n#omarchy-backup-}"
  printf '%s' "${n:0:15}"
}

list_backups(){
  local -a files=()
  mapfile -t files < <(
    for f in "$BACKUP_DIR"/mosquitomarchy-backup-*.tar.gz* \
             "$BACKUP_DIR"/omarchy-backup-*.tar.gz*; do
      [[ -f $f ]] && printf '%s\t%s\n' "$(backup_sort_key "$f")" "$f"
    done | sort -r | cut -f2-
  )
  if ((${#files[@]} == 0)); then
    warn "No backup in $BACKUP_DIR (./mosquitomarchy-setup.sh --backup to create one)."
    return 0
  fi
  msg "Dated backups in $BACKUP_DIR (most recent first):"
  local f name sz
  for f in "${files[@]}"; do
    name="$(basename "$f")"
    sz=$(du -h "$f" | cut -f1)
    printf "  %s  %6s  %s\n" "$(backup_desc "$name")" "$sz" "$name"
  done
  echo ""
  echo "  Restore: ./mosquitomarchy-setup.sh --restore"
}

pick_backup(){
  local -a files=()
  mapfile -t files < <(
    for f in "$BACKUP_DIR"/mosquitomarchy-backup-*.tar.gz* \
             "$BACKUP_DIR"/omarchy-backup-*.tar.gz*; do
      [[ -f $f ]] && printf '%s\t%s\n' "$(backup_sort_key "$f")" "$f"
    done | sort -r | cut -f2-
  )
  ((${#files[@]})) || { err "No backup found in $BACKUP_DIR."; return 1; }
  if command -v gum >/dev/null; then
    local -a display=()
    local name
    for f in "${files[@]}"; do
      name="$(basename "$f")"
      [[ $name == *.gpg ]] && name="$name (encrypted)"
      display+=("$name")
    done
    local choice
    choice="$(gum choose "${display[@]}" --header "Which backup to restore? (chronological, most recent first)" --height 10)"
    [[ -n $choice ]] || return 1
    echo "$BACKUP_DIR/${choice% (encrypted)}"
  else
    echo "Available backups:"
    local i
    for ((i=0; i<${#files[@]}; i++)); do
      f="${files[$i]}"
      printf "  %2d) %s\n" $(( i + 1 )) "$(basename "$f")"
    done
    local n
    read -rp "Backup number [default 1 = the most recent]: " n
    n="${n:-1}"
    echo "${files[$((n - 1))]}"
  fi
}

restore_pacman_databases_ready(){
  command -v pacman >/dev/null 2>&1 || return 0
  local dbpath repo db found=0 missing=0
  dbpath="$(pacman-conf DBPath 2>/dev/null || echo /var/lib/pacman)"
  dbpath="${dbpath%/}"
  local -a repos=()
  if command -v pacman-conf >/dev/null 2>&1; then
    mapfile -t repos < <(pacman-conf --repo-list 2>/dev/null || true)
  fi
  if ((${#repos[@]})); then
    for repo in "${repos[@]}"; do
      [[ -f "$dbpath/sync/$repo.db" ]] || missing=1
    done
    ((missing == 0))
    return
  fi
  for db in "$dbpath"/sync/*.db; do
    [[ -f $db ]] && found=1
  done
  ((found))
}

restore_sync_pacman_databases(){
  restore_pacman_databases_ready && return 0
  command -v pacman >/dev/null 2>&1 || return 0
  msg "Pacman repository databases are missing; syncing them before module installs (no system upgrade)."
  mq_sudo pacman -Sy --noconfirm || return 1
  restore_pacman_databases_ready
}

restore_install_list(){
  local list="$1" mode="$2" line folder k st pkg
  [[ -f $list ]] || return 0
  local -a lines=() arr=() keys=() sel=()
  mapfile -t lines < "$list"
  MODULE_FAILURES=0
  local restore_failed=0
  local pacman_ready=0
  RESULTS=()
  load_excluded
  for line in "${lines[@]}"; do
    [[ -z $line || $line == \#* ]] && continue
    IFS=$'\t' read -r -a arr <<<"$line"
    folder="${arr[0]:-}"
    [[ -n $folder ]] || continue
    keys=("${arr[@]:1}")
    sel=()
    for k in "${keys[@]:-}"; do
      [[ -n $k ]] || continue
      case $k in theme:*|stocktheme:*|omarchyplugin:*) continue ;; esac
      case $k in preinstall:*) sel+=("$k"); continue ;; esac
      if is_excluded "$k"; then
        unexclude "$k"
      fi
      if [[ $mode == safe && $k != keepassxc ]]; then
        case $k in
          TUI\ *)
            pkg="${k#TUI }"; pkg="${pkg%%|*}"
            pkg_has "$pkg" && continue ;;
          *)
            st="$(module_state "$k" 2>/dev/null || true)"; st="${st%%:*}"
            if [[ $st == ok || $st == partial ]]; then continue; fi
            if [[ $folder == tweaks ]] && declare -F tweak_applied >/dev/null && tweak_applied "$k"; then continue; fi
            if [[ $folder == fixes ]] && declare -F fix_applied >/dev/null && fix_applied "$k"; then continue; fi
            ;;
        esac
      fi
      sel+=("$k")
    done
    ((${#sel[@]})) || continue
    if [[ $folder == preinstalls ]]; then
      local -a drop=()
      for k in "${sel[@]}"; do drop+=("${k#preinstall:}"); done
      run_remove_preinstalls "${drop[@]}" || restore_failed=1
      continue
    fi
    if [[ $folder == lame ]]; then
      local -a rest=()
      for k in "${sel[@]}"; do
        if [[ $k == remove-ai ]]; then un_remove_ai || true; else rest+=("$k"); fi
      done
      sel=("${rest[@]}")
      ((${#sel[@]})) || continue
    fi
    if ((pacman_ready == 0)); then
      if restore_sync_pacman_databases; then
        pacman_ready=1
      else
        err "Could not prepare Pacman databases; no backed-up modules were started."
        restore_failed=1
        break
      fi
    fi
    CATEGORY_SELECTED=("${sel[@]}")
    case $folder in
      fixes)  FIXES_SELECTED=("${sel[@]}"); run_fixes || restore_failed=1 ;;
      tweaks) TWEAKS_SELECTED=("${sel[@]}"); run_tweaks || restore_failed=1 ;;
      *)      CATEGORY_SELECTED=("${sel[@]}"); category_run "$folder" || restore_failed=1 ;;
    esac
    ((MODULE_FAILURES == 0)) || restore_failed=1
  done
  return "$restore_failed"
}

restore_install_has(){
  local list="$1" folder="$2" key="$3"
  [[ -f $list ]] && awk -F '\t' -v folder="$folder" -v key="$key" \
    '$1 == folder { for (i = 2; i <= NF; i++) if ($i == key) found = 1 } END { exit !found }' "$list"
}

restore_vst_manifest_rows(){
  local manifest="$1" root="$2" out="$3"
  local size mtime path rel format ext plugin vendor group name lower
  : > "$out"
  while IFS=$'\t' read -r size mtime path || [[ -n $size || -n $mtime || -n $path ]]; do
    [[ $size =~ ^[0-9]+$ && -n $path ]] || continue
    rel="$path"
    [[ $rel == "$root/"* ]] && rel="${rel#"$root/"}"
    rel="${rel%.hidden}"
    case $rel in
      vst/*|VST2/*)  format=VST2; rel="${rel#*/}" ;;
      vst3/*|VST3/*) format=VST3; ext=.vst3; rel="${rel#*/}" ;;
      clap/*|CLAP/*) format=CLAP; ext=.clap; rel="${rel#*/}" ;;
      vst3-native/*) format="VST3 native"; ext=.vst3; rel="${rel#*/}" ;;
      clap-native/*) format="CLAP native"; ext=.clap; rel="${rel#*/}" ;;
      lv2/*)         format=LV2; ext=.lv2; rel="${rel#*/}" ;;
      *) continue ;;
    esac
    if [[ $format == VST2 ]]; then
      [[ $rel == *.dll || $rel == *.so ]] || continue
      lower="${rel##*/}"; lower="${lower,,}"
      case $lower in
        sonible_*.dll|*onnx*.dll|*openxr*.dll|*openal32.dll|*msvcp*.dll|*vcruntime*.dll|\
        *vc_redist*.dll|*api-ms-win-*.dll|*ucrtbase.dll|*crashpad*.dll|*libmmd.dll|\
        *mfc*.dll|*concrt*.dll|*vcomp*.dll|*firewall*.dll) continue ;;
      esac
      plugin="${rel%.dll}"; plugin="${plugin%.so}"
    elif [[ $rel == *"$ext/"* ]]; then
      plugin="${rel%%"$ext/"*}$ext"
      plugin="${plugin%$ext}"
    elif [[ $rel == *"$ext" ]]; then
      plugin="${rel%$ext}"
    else
      continue
    fi
    if [[ $plugin == */* ]]; then
      vendor="${plugin%%/*}"
      rel="${plugin#*/}"
      if [[ $rel == */* ]]; then
        group="${rel%/*}"
        name="${rel##*/}"
      else
        group=""
        name="$rel"
      fi
    else
      vendor=Other group="" name="$plugin"
    fi
    [[ -n $group ]] || group="-"
    [[ -n $name ]] && printf '%s\t%s\t%s\t%s\n' "$vendor" "$group" "$name" "$format" >> "$out"
  done < "$manifest"
}

restore_vst_format_names(){
  local IFS=, format label out=""
  local -a formats=()
  read -r -a formats <<< "$1"
  for format in "${formats[@]}"; do
    case $format in
      vst2) label=VST2 ;;
      vst3) label=VST3 ;;
      clap) label=CLAP ;;
      lv2) label=LV2 ;;
      vst3-native) label="VST3 native" ;;
      clap-native) label="CLAP native" ;;
      "VST3 native") label="VST3 native" ;;
      "CLAP native") label="CLAP native" ;;
      *) label="${format^^}" ;;
    esac
    [[ -n $out ]] && out+=", "
    out+="$label"
  done
  printf '%s' "$out"
}

restore_vst_inventory(){
  local tmp="$1" backup="$2" manifest="$1/plugins/manifest.txt"
  [[ -f $manifest ]] || return 1
  local root archived_root backup_id dest tmpfile rows merged vendor group name formats count=0 n=2
  root="$HOME/.config/audio-plugin-manager"
  mkdir -p "$root" || return 1
  archived_root="$(sed -n 's/^# plugin folder at backup time: //p' "$manifest" | head -1)"
  backup_id="$(basename "$backup")"
  backup_id="${backup_id#mosquitomarchy-backup-}"
  backup_id="${backup_id%.tar.gz.gpg}"
  backup_id="${backup_id%.tar.gz}"
  backup_id="$(printf '%s' "$backup_id" | sed 's/[^[:alnum:]_.-]/-/g' | cut -c1-80)"
  dest="$root/VST list - $backup_id.md"
  while [[ -e $dest ]]; do
    dest="$root/VST list - $backup_id ($n).md"
    n=$((n + 1))
  done
  tmpfile="$(mktemp "$root/.vst-list.XXXXXX")" || return 1
  rows="$tmp/plugins/restore-list.tsv"
  if [[ -s "$tmp/plugins/installed-list.tsv" ]]; then
    cp "$tmp/plugins/installed-list.tsv" "$rows" || { rm -f "$tmpfile"; return 1; }
  else
    restore_vst_manifest_rows "$manifest" "$archived_root" "$rows" || { rm -f "$tmpfile"; return 1; }
  fi
  merged="$rows.merged"
  LC_ALL=C sort -u -t $'\t' -k1,1 -k2,2 -k3,3 -k4,4 "$rows" | awk -F '\t' '
    function emit() { if (name != "") print vendor "\t" group "\t" name "\t" formats }
    {
      if ($1 != vendor || $2 != group || $3 != name) {
        emit(); vendor=$1; group=$2; name=$3; formats=""
      }
      n=split($4, types, ",")
      for (i=1; i<=n; i++) if (types[i] != "" && index("," formats ",", "," types[i] ",") == 0) {
        formats = formats (formats == "" ? "" : ",") types[i]
      }
    }
    END { emit() }
  ' > "$merged"
  {
    printf '# Installed plugins from %s\n\n' "$(basename "$backup")"
    printf -- '- Plugin location: the standard system plugin folders\n'
    if [[ -f "$tmp/plugins/plugins.tar.gz" || -f "$tmp/plugins/plugins-vst.tar.gz" ]]; then
      printf -- '- Plugin files: included in the backup\n\n'
    else
      printf -- '- Inventory only; plugin files are not in this backup\n\n'
    fi
    printf '\n'
    local shown_vendor="" shown_group=""
    while IFS=$'\t' read -r vendor group name formats; do
      [[ -n $name ]] || continue
      [[ $group == - ]] && group=""
      if [[ $vendor != "$shown_vendor" ]]; then
        printf '\n## %s\n' "$vendor"
        shown_vendor="$vendor"
        shown_group=""
      fi
      if [[ -n $group && $group != "$shown_group" ]]; then
        printf '\n### %s\n' "$group"
        shown_group="$group"
      elif [[ -z $group ]]; then
        shown_group=""
      fi
      printf -- '- %s — %s\n' "$name" "$(restore_vst_format_names "$formats")"
      count=$((count + 1))
    done < "$merged"
    ((count)) || printf 'No plugin entries were recorded.\n'
  } > "$tmpfile" || { rm -f "$tmpfile"; return 1; }
  chmod 644 "$tmpfile" && mv -- "$tmpfile" "$dest" || { rm -f "$tmpfile"; return 1; }
  RESTORED_VST_LIST="$dest"
  ok "VST inventory saved: $dest ($count plugins)"
}

restore_mixbay(){
  local tmp="$1" mode="$2" latest="$3"
  local cfg="${MIXBAY_CONFIG_DIR:-$HOME/.config/mosquitomixbay}"
  local data="${XDG_DATA_HOME:-$HOME/.local/share}/mosquitomixbay"
  local -a tx=()
  [[ $mode == safe ]] && tx+=(--skip-old-files)
  local restored=0
  if [[ -f "$tmp/mixbay/cards.tar.gz" ]]; then
    mkdir -p "$cfg/cards"
    if tar xzf "$tmp/mixbay/cards.tar.gz" -C "$cfg/cards" "${tx[@]}"; then restored=1
    else warn "Could not deploy every MixBay profile file."; fi
  fi
  if [[ -f "$tmp/mixbay/integrations.tar.gz" ]]; then
    mkdir -p "$data/integrations"
    if tar xzf "$tmp/mixbay/integrations.tar.gz" -C "$data/integrations" "${tx[@]}"; then restored=1
    else warn "Could not deploy every MixBay integration file."; fi
  fi
  ((restored)) || return 0
  ok "MixBay profiles + integrations restored"
  [[ $latest == yes ]] || { info "MixBay: restored as archived (latest versions off)."; return 0; }

  local actions
  actions="$(command -v mosquito-mixbay-actions 2>/dev/null || true)"
  [[ -n $actions ]] || actions="$BIN_DIR/mosquito-mixbay-actions"
  [[ -x $actions ]] || { warn "MixBay is not installed — profiles restored, but not updated."; return 0; }

  local -a ids=()
  local d id setup
  for d in "$cfg"/cards/*/; do
    [[ -f "$d/upstream/card.json" ]] || continue
    ids+=("$(basename "$d")")
  done
  ((${#ids[@]})) || return 0

  local log="$tmp/mixbay-update.log"
  if "$actions" profiles-import "${ids[@]}" >"$log" 2>&1; then
    ok "MixBay profiles checked against the repo (${#ids[@]} card(s))"
  else
    warn "MixBay profiles could not be updated (offline?); the archived copies are in place."
    return 0
  fi
  for id in "${ids[@]}"; do
    setup="$(jq -r '.spec.setup // ""' "$cfg/cards/$id/upstream/card.json" 2>/dev/null || true)"
    [[ -n $setup && $setup != null ]] || continue
    if "$actions" profiles-integration "$setup" >/dev/null 2>>"$log"; then
      ok "MixBay integration ready: $setup"
    else
      warn "MixBay integration could not be deployed: $setup"
    fi
  done
  return 0
}

restore_backup(){
  local file="$1"
  local RESTORED_VST_LIST=""
  [[ -f $file ]] || { err "Backup file not found: $file"; return 1; }
  msg "Restoring from $(basename "$file")"
  local tmp
  tmp="$(mktemp -d)"

  local arc="$file"
  if [[ $file == *.tar.gz.gpg ]]; then
    if ! command -v gpg >/dev/null 2>&1; then
      err "Encrypted backup needs gpg (pacman -S gnupg) to decrypt."
      rm -rf "$tmp"; return 1
    fi
    local pass=""
    if [[ -n ${OMARCHY_BACKUP_PASSPHRASE:-} ]]; then
      pass="$OMARCHY_BACKUP_PASSPHRASE"
    elif [[ -t 0 ]]; then
      ask_passphrase "Passphrase for $(basename "$file") (the one you chose when creating the backup)"
      pass="$ASK_PASSPHRASE"
      [[ -n $pass ]] || {
        err "Empty passphrase — nothing was restored."
        rm -rf "$tmp"; return 1
      }
    else
      err "Encrypted backup and no OMARCHY_BACKUP_PASSPHRASE set — nothing to restore."
      rm -rf "$tmp"; return 1
    fi
    arc="$tmp/mosquitomarchy-backup-$(date +%Y%m%d-%H%M%S).tar.gz"
    if ! printf '%s' "$pass" | gpg --batch --yes --decrypt --cipher-algo AES256 \
        --passphrase-fd 0 -o "$arc" "$file" 2>/dev/null; then
      err "Decryption failed (wrong passphrase?) — nothing was restored."
      rm -rf "$tmp"; return 1
    fi
    ok "Decrypted backup (AES-256)"
  fi

  tar xzf "$arc" -C "$tmp"
  export MOSQUITOMARCHY_RESTORE=1

  local mode="${RESTORE_MODE:-full}"
  local dep_vst="${RESTORE_DEPLOY_VST:-yes}"
  local dep_reaper="${RESTORE_DEPLOY_REAPER:-yes}"
  local dep_zen="${RESTORE_DEPLOY_ZEN:-yes}"
  local dep_keepass="${RESTORE_DEPLOY_KEEPASS:-yes}"
  local dep_keepass_settings="${RESTORE_DEPLOY_KEEPASS_SETTINGS:-yes}"
  local dep_themes="${RESTORE_DEPLOY_THEMES:-yes}"
  local dep_omarchy_plugins="${RESTORE_DEPLOY_OMARCHY_PLUGINS:-yes}"
  local dep_hyprland="${RESTORE_DEPLOY_HYPRLAND:-yes}"
  local dep_bar="${RESTORE_DEPLOY_BAR:-yes}"
  local dep_keybindings="${RESTORE_KEYBINDINGS:-custom}"
  local dep_mixbay="${RESTORE_DEPLOY_MIXBAY:-yes}"
  local restore_latest="${RESTORE_LATEST:-yes}"
  local restore_failed=0
  local restart_shell_after=0
  local bar_restore_pending=0
  local zen_target_profile=""
  local install_src="$tmp/install.list"
  if [[ -n ${RESTORE_INSTALL_SELECTION:-} && -f ${RESTORE_INSTALL_SELECTION:-} ]]; then
    install_src="$RESTORE_INSTALL_SELECTION"
  fi
  if [[ $mode == safe && $dep_zen == yes ]]; then
    zen_target_profile="$(zen_active_profile 2>/dev/null || true)"
  fi
  local keepass_settings_preexisting=0
  if [[ -d "$HOME/.config/keepassxc" ]] \
     && find "$HOME/.config/keepassxc" -type f -print -quit 2>/dev/null | grep -q .; then
    keepass_settings_preexisting=1
  fi
  local safe=0; [[ $mode == safe ]] && safe=1
  local install_list_selected=0 reaper_install=0
  if [[ -n ${RESTORE_INSTALL_SELECTION:-} && -f ${RESTORE_INSTALL_SELECTION:-} ]] \
     && ! restore_install_has "$install_src" apps reaper; then
    dep_reaper=no
  fi

  if [[ -f "$install_src" ]]; then
    if ((YES == 0)) && ! ask "Install the packages listed in the backup (install.list)?" y; then
      info "Packages: skipped."
    else
      install_list_selected=1
    fi
  fi
  if [[ $dep_reaper != no && -f "$tmp/reaper/reaper.tar.gz" ]] \
     && ! restore_install_has "$install_src" apps reaper; then
    local reaper_state
    reaper_state="$(module_state reaper 2>/dev/null || true)"; reaper_state="${reaper_state%%:*}"
    if ! ((safe)) || [[ $reaper_state != ok && $reaper_state != partial ]]; then
      reaper_install=1
    fi
  fi
  if ((install_list_selected || reaper_install)); then
    msg "Authorizing one sudo session for the restore installs"
    if ! mq_sudo_prime; then
      err "Could not authorize package installation; nothing in the backup has been restored."
      rm -rf "$tmp"
      return 1
    fi
  fi

  if ((install_list_selected)); then
    msg "Installing the packages listed in the backup"
    if ! restore_install_list "$install_src" "$mode"; then
      warn "Some packages from the backup could not be installed."
      restore_failed=1
    fi
  fi

  if [[ -f "$tmp/config-backup.tar.gz" ]]; then
    if ask "Restore the configuration (user settings and Omarchy bar)?" y; then
      local -a tex=()
      ((safe)) && tex+=(--skip-old-files)
      [[ $dep_zen == no ]] && tex+=(--exclude=.config/zen --exclude='.config/zen/*')
      [[ $dep_keepass == no ]] && tex+=(--exclude='Documents/Passwords.kdbx')
      if [[ $dep_keepass_settings == no ]]; then
        tex+=(--exclude=.config/keepassxc --exclude='.config/keepassxc/*' \
              --exclude=.config/autostart/org.keepassxc.KeePassXC.desktop)
      fi
      if [[ $dep_reaper == no || -f "$tmp/reaper/reaper.tar.gz" ]]; then
        tex+=(--exclude=.config/REAPER --exclude='.config/REAPER/*' \
              --exclude=.local/share/REAPER --exclude='.local/share/REAPER/*')
      fi
      if [[ $dep_hyprland == no || -f "$tmp/hyprland/hyprland.tar.gz" ]]; then
        tex+=(--exclude=.config/hypr --exclude='.config/hypr/*')
      fi
      if [[ -d "$tmp/keybindings" ]]; then
        tex+=(--exclude='.config/hypr/bindings.lua')
      fi
      tex+=(--exclude=.config/omarchy/shell.json)
      tar xzf "$tmp/config-backup.tar.gz" -C "$HOME" "${tex[@]}"
      if [[ $dep_bar == yes ]]; then
        bar_restore_pending=1
      else
        info "Omarchy bar: skipped (restore option)."
      fi
      if ((safe && keepass_settings_preexisting == 0)) \
         && [[ $dep_keepass_settings == yes ]] \
         && tar tzf "$tmp/config-backup.tar.gz" \
              | grep -E '(^|/)\.config/keepassxc(/|$)' >/dev/null; then
        tar xzf "$tmp/config-backup.tar.gz" -C "$HOME" .config/keepassxc
      fi
      if [[ $dep_zen == yes ]]; then
        restore_zen_profile "$tmp/config-backup.tar.gz" "$mode" \
          || { warn "The Zen profile was not fully restored."; restore_failed=1; }
      fi
      restart_shell_after=1
      systemctl --user daemon-reload 2>/dev/null || true
      if [[ $dep_keepass == yes && -f "$HOME/Documents/Passwords.kdbx" ]] \
         && command -v keepassxc >/dev/null 2>&1; then
        local keepass_pin="$SCRIPT_DIR/code/modules/Apps/keepassxc/keepassxc-default-database.sh"
        if bash "$keepass_pin" "$HOME/Documents/Passwords.kdbx"; then
          ok "Restored KeePassXC database pinned as the default."
        else
          warn "Could not pin the restored KeePassXC database."
          restore_failed=1
        fi
      fi
      ok "Configuration restored"
    fi
  fi

  if [[ $dep_reaper != no && -f "$tmp/reaper/lsp-installed" ]]; then
    msg "Installing LSP plugins recorded in the backup"
    mapfile -t lsp_restore_pkgs < "$tmp/reaper/lsp-installed"
    if ! mq_sudo pacman -S --needed --noconfirm "${lsp_restore_pkgs[@]}"; then
      warn "Could not restore the LSP plugins from the backup."
      restore_failed=1
    fi
  fi

  if [[ $dep_reaper != no && -f "$tmp/reaper/reaper.tar.gz" ]]; then
    local rstate; rstate="$(module_state reaper 2>/dev/null || true)"; rstate="${rstate%%:*}"
    if ((safe)) && [[ $rstate == ok || $rstate == partial ]]; then
      info "REAPER already installed — safe mode skips the install."
    elif restore_install_has "$install_src" apps reaper; then
      if ((install_list_selected)); then
        info "REAPER install already processed from install.list."
      else
        info "REAPER install skipped with install.list."
      fi
    else
      msg "Installing REAPER (mosquitOmarchy module)"
      run_reaper || {
        warn "REAPER install reported an error — deploying the archived folders anyway."
        restore_failed=1
      }
    fi
    local -a rex=()
    ((safe)) && rex+=(--skip-old-files)
    if tar xzf "$tmp/reaper/reaper.tar.gz" -C "$HOME" "${rex[@]}"; then
      if ((safe)); then
        ok "REAPER folders deployed (safe: existing files kept)"
      else
        ok "REAPER folders deployed"
      fi
    else
      warn "Could not deploy every REAPER folder."
    fi
  fi

  if [[ $dep_themes == no ]]; then
    info "Themes: skipped (restore option)."
  elif [[ -f "$tmp/themes/themes.tar.gz" ]]; then
    local -a thx=()
    ((safe)) && thx+=(--skip-old-files)
    if tar xzf "$tmp/themes/themes.tar.gz" -C "$HOME" "${thx[@]}"; then
      ok "Themes restored"
      restart_shell_after=1
    else
      warn "Could not restore every theme."
    fi
  fi

  restore_keybindings "$tmp" "$dep_keybindings"

  if [[ $dep_vst == no ]]; then
    info "VST plugins: skipped (restore option)."
  elif [[ -f "$tmp/plugins/plugins.tar.gz" || -f "$tmp/plugins/plugins-vst.tar.gz" ]]; then
    restore_plugins "$tmp" || restore_failed=1
    if [[ -f "$tmp/plugins/manifest.txt" ]]; then
      restore_vst_inventory "$tmp" "$file" || restore_failed=1
    else
      warn "VST files were restored, but this older backup has no inventory list."
    fi
  elif [[ -f "$tmp/plugins/manifest.txt" ]]; then
    if restore_vst_inventory "$tmp" "$file"; then
      warn "Inventory only: the backup contains no VST plugin files to install."
    else
      err "Could not restore the VST inventory list."
      restore_failed=1
    fi
  fi

  if [[ $dep_mixbay == no ]]; then
    info "MixBay profiles: skipped (restore option)."
  elif [[ -f "$tmp/mixbay/cards.tar.gz" || -f "$tmp/mixbay/integrations.tar.gz" ]]; then
    restore_mixbay "$tmp" "$mode" "$restore_latest" || restore_failed=1
  fi

  if [[ $dep_omarchy_plugins == no ]]; then
    info "Omarchy plugins: skipped (restore option)."
  elif [[ -f "$tmp/omarchy-plugins/plugins.tar.gz" ]]; then
    local -a opx=()
    ((safe)) && opx+=(--skip-old-files)
    if tar xzf "$tmp/omarchy-plugins/plugins.tar.gz" -C "$HOME" "${opx[@]}"; then
      ok "Third-party Omarchy plugins restored"
      omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
    else
      warn "Could not restore every Omarchy plugin."
    fi
  fi

  if ((bar_restore_pending)); then
    restore_shell_json "$tmp/config-backup.tar.gz" "$mode"
  fi

  if ((YES == 0)) && [[ -f "$tmp/pkglist.txt" ]]; then
    if ask "Reinstall the official packages (pkglist.txt, sudo + network)?" n; then
      mq_sudo pacman -S --needed - < "$tmp/pkglist.txt"
      ok "Official packages reinstalled"
    fi
    if [[ -s "$tmp/aurlist.txt" ]] && ask "Reinstall the AUR packages (aurlist.txt, yay)?" n; then
      local pkg
      while IFS= read -r pkg; do
        [[ -n $pkg ]] && yay -S "$pkg"
      done < "$tmp/aurlist.txt"
      ok "AUR packages reinstalled"
    fi
  fi

  if [[ $dep_hyprland == yes ]]; then
    restore_hyprland "$tmp" "$mode"
  else
    info "Hyprland configs: skipped (restore option)."
  fi
  if command -v keepassxc >/dev/null 2>&1; then
    bash "$SCRIPT_DIR/code/modules/Apps/keepassxc/setup-keepassxc-integration.sh" --window-rule \
      || { warn "Could not reapply the KeePassXC floating-window rule."; restore_failed=1; }
  fi

  if ((restart_shell_after)); then
    if command -v omarchy >/dev/null 2>&1 && omarchy restart shell >/dev/null 2>&1; then
      ok "Omarchy shell restarted after restore."
      local shell_alive=0 i
      for i in {1..15}; do
        if omarchy shell shell ping >/dev/null 2>&1; then shell_alive=1; break; fi
        sleep 1
      done
      if ((shell_alive == 0)); then
        err "The Omarchy shell did not come back after the restore — the desktop has no bar, no tray and no wallpaper."
        warn "  Fix it with: omarchy restart shell   (a plugin in the restored shell.json may be missing)"
        restore_failed=1
      fi
    else
      warn "Could not restart the Omarchy shell after restore; run: omarchy restart shell"
      restore_failed=1
    fi
  fi

  rm -rf "$tmp"
  if [[ -n $RESTORED_VST_LIST ]]; then
    if command -v omawrite >/dev/null 2>&1; then
      nohup omawrite "$RESTORED_VST_LIST" </dev/null >/dev/null 2>&1 &
      ok "Opening the VST inventory in Omawrite."
    else
      warn "VST inventory is saved, but omawrite is not installed: $RESTORED_VST_LIST"
    fi
  fi
  if [[ ( $dep_keepass == yes || $dep_keepass_settings == yes ) \
        && -f "$HOME/Documents/Passwords.kdbx" ]]; then
    if command -v keepassxc >/dev/null 2>&1; then
      if command -v uwsm >/dev/null 2>&1; then
        uwsm app -- keepassxc "$HOME/Documents/Passwords.kdbx" </dev/null >/dev/null 2>&1 &
      else
        setsid --fork keepassxc "$HOME/Documents/Passwords.kdbx" </dev/null >/dev/null 2>&1 &
      fi
      disown 2>/dev/null || true
      ok "Opening the restored KeePassXC database."
    else
      warn "KeePassXC database restored, but KeePassXC is not installed; select the keepassxc module to open it."
      restore_failed=1
    fi
  fi
  if ((restore_failed)); then
    err "Restore completed with errors."
    return 1
  fi
  msg "Restore finished."
  echo "  Rerun ./mosquitomarchy-setup.sh --status to see what remains to install/complete."
}

restore_flow(){
  if [[ -n $RESTORE_FILE ]]; then
    local p="$RESTORE_FILE"
    [[ -f $p ]] || p="$BACKUP_DIR/$RESTORE_FILE"
    restore_backup "$p"
  else
    local picked
    if picked="$(pick_backup)"; then
      restore_backup "$picked"
    fi
  fi
}

BIN_DIR="$HOME/.local/bin"
MOSQUITOMARCHY_APP_DIR="$SCRIPT_DIR/code/main tui"
APPS_DIR="$HOME/.local/share/applications"
MENU_DIR="${MOSQUITOMARCHY_MENU_DIR:-$HOME/.config/omarchy/extensions}"
MENU="$MENU_DIR/omarchy-menu.jsonc"
MENU_MOSQUITO_START="// >>> mosquitOmarchy - mosquitOmarchy setup (managed by mosquitomarchy-setup.sh)"
MENU_MOSQUITO_END="// <<< mosquitOmarchy - mosquitOmarchy setup (managed by mosquitomarchy-setup.sh)"
HYPR_DIR="$HOME/.config/hypr"
HYPRLAND="$HYPR_DIR/hyprland.lua"
BINDINGS="$HYPR_DIR/bindings.lua"
SHELL="$HOME/.config/omarchy/shell.json"
PLUG="$HOME/.config/omarchy/plugins"
SYSU="$HOME/.config/systemd/user"

bin_list(){ grep -l '' "$BIN_DIR"/$1 2>/dev/null | sed "s|$BIN_DIR/||"; }
custom_menu_blocks(){ grep -qF 'mosquitOmarchy' "$MENU" 2>/dev/null; }

remove_menu_blocks(){
  [[ -f $MENU ]] || return 0
  grep -qF 'mosquitOmarchy' "$MENU" || return 0
  local tmp; tmp=$(mktemp)
  awk '
    />>>[[:space:]]*mosquitOmarchy/ {skip=1}
    skip==0 {print}
    /<<<[[:space:]]*mosquitOmarchy/ {skip=0}
  ' "$MENU" > "$tmp"
  sed -i -E '/^[[:space:]]*\/\/[[:space:]]*(>>>|<<<)[[:space:]]*mosquitOmarchy/d' "$tmp"
  sed -i -E ':a;N;$!ba;s/,([[:space:]]*)}/\1}/g' "$tmp"
  mv "$tmp" "$MENU"
  ok "Custom blocks removed from omarchy-menu.jsonc"
}

migrate_legacy_config_markers(){
  local f
  for f in "$HYPR_DIR"/*.lua "$MENU"; do
    [[ -f $f ]] || continue
    grep -qF 'Omarchy_Custom_Scripts' "$f" 2>/dev/null || continue
    sed -i -e 's/Omarchy_Custom_Scripts_Keys/mosquitOmarchy_Keybindings/g' \
           -e 's/Omarchy_Custom_Scripts/mosquitOmarchy/g' "$f" \
      || { warn "Could not rename legacy markers in ${f##*/}"; continue; }
    ok "Legacy Omarchy_Custom_Scripts markers renamed in ${f##*/}"
  done
}

mosquitomarchy_icon(){
  local f
  for f in "$SCRIPT_DIR/code/modules/mosquito/move-manager/move-manager-icon.png" \
           "$SCRIPT_DIR/code/modules/mosquito/audio-stack/apm/audio-plugin-manager-icon.png"; do
    [[ -f $f ]] && { printf '%s' "$f"; return 0; }
  done
  return 1
}

menu_entry_block(){
  local icon_asset="${1:-}"
  cat <<MENU_EOF
$MENU_MOSQUITO_START
  // icon asset: ${icon_asset:-none found in the repo}
  // ─── The mosquito category in the Setup tree (the insect icon, the
  // same one as mosquitomarchy) — every mosquito TUI grouped here.
  //
  // ICONS MUST BE NERD FONT CODEPOINTS, never emoji. Menu.qml renders an icon
  // with \`row.iconFont.length > 0 ? row.iconFont : root.fontFamily\`, and
  // root.fontFamily is the Nerd Font -- so an emoji with no "iconFont" of its
  // own is looked up in a font that has no glyph for it and renders as a blank
  // cell. That is how the jamjamjam row lost its guitar: the icon was the
  // emoji U+1F3B8, which BitstromWera Nerd Font does not contain (verified
  // against its cmap). U+EF4E (fa-guitar) is the one that is really there.
  // An entry using a glyph from Omarchy's own icon font must say so, the way
  // setup.omarchyvm does with "iconFont": "omarchy".
  // ALIASES are matched verbatim (case-insensitive) by the menu search in
  // addition to the label, so every mosquito TUI is reachable by the short
  // acronyms people actually type: "apm"/"mapm", "mm"/"mmm", "lmm", "jjj"…
  // Keep them lowercase; the search lowercases both sides anyway.
  "setup.mosquito": {
    "icon": "\uf07b",
    "label": "mosquito",
    "description": "All the mosquito manager TUIs (setup/plugins/audio/move/live/jam)",
    "aliases": ["mosquito", "mosquitomarchy"]
  },
  "setup.mosquito.manager": {
    "icon": "\uf188",
    "label": "mosquitOmarchy",
    "description": "The main manager: modules, fixes, backups, updates",
    "aliases": ["mosquito", "manager", "setup", "mm", "mmm", "mom"],
    "when": "test -x $BIN_DIR/mosquitomarchy",
    "action": "$BIN_DIR/mosquitomarchy"
  },
  "setup.mosquito.audio-plugins": {
    "icon": "\uf15b",
    "label": "Audio plugin manager",
    "description": "Install/uninstall Windows wine plugins, per-plugin fixes, prefixes",
    "aliases": ["plugins", "vst", "wine", "apm", "mapm"],
    "when": "test -x $BIN_DIR/mosquito-audio-plugin-manager-tui",
    "action": "omarchy-launch-or-focus-tui mosquito-audio-plugin-manager-tui"
  },
  "setup.mosquito.move": {
    "icon": "\uf00a",
    "label": "Move manager",
    "description": "Ableton Move manager — convert, address, routes (wine Ableton)",
    "aliases": ["move", "ableton-move", "ableton", "mm", "mmm", "mam"],
    "when": "test -x $BIN_DIR/mosquito-move-manager-tui",
    "action": "omarchy-launch-or-focus-tui mosquito-move-manager-tui"
  },
  "setup.mosquito.live": {
    "icon": "\ueba6",
    "label": "Live Mode Manager",
    "description": "Performance session mode: stay-awake, thermal guard, routing tool",
    "aliases": ["live", "live-mode", "mlm", "mlmm", "mim"],
    "when": "test -x $BIN_DIR/mosquito-live-mode-tui",
    "action": "omarchy-launch-or-focus-tui mosquito-live-mode-tui"
  },
  "setup.mosquito.mixbay": {
    "icon": "\uf1de",
    "label": "Mixbay",
    "description": "USB audio bay: Audient EVO 8/4 full control, SSL 12 via douze, RME/ESI ALSA level 1, beta interfaces, demo without hardware",
    "aliases": ["mixbay", "mixer", "evo", "bay", "mmb",
      "audient", "audient evo", "audient evo 8", "evo 8", "evo8",
      "audient evo 4", "evo 4", "evo4",
      "ssl", "ssl 12", "ssl12", "douze", "omarchy360",
      "rme", "rme fireface", "fireface", "fireface ucx ii", "ucx ii", "ucx2",
      "esi", "esi ugm192", "ugm192", "beta", "add interface", "reverse engineering"],
    "when": "test -x $BIN_DIR/mosquito-mixbay",
    // Go through mixbay-startup so the first-connection onboarding runs and
    // the window opens/reveals in the scratchpad when that preference is on.
    "action": "mixbay-startup --open"
  },
  "setup.mosquito.jam": {
    "icon": "\uef4e",
    "label": "jamjamjam tui",
    "description": "Guitar-neck TUI: scale display, live chord, tuner",
    "aliases": ["jam", "guitar", "neck", "jjj", "jjm", "mjj"],
    "when": "test -x $BIN_DIR/jamjamjam-tui",
    "action": "omarchy-launch-or-focus-tui jamjamjam-tui"
  },
$MENU_MOSQUITO_END
MENU_EOF
}

ensure_mosquitomarchy_tui(){
  mkdir -p "$BIN_DIR" 2>/dev/null || { warn "Cannot create $BIN_DIR"; return 1; }
  if command -v go >/dev/null 2>&1; then
    local tmp_out
    tmp_out="$(mktemp "$BIN_DIR/.mosquitomarchy-tui.XXXXXX")"
    if (cd "$MOSQUITOMARCHY_APP_DIR/go" && go build -ldflags "-X main.appVersion=$REPO_VERSION" -o "$tmp_out" .); then
      chmod +x "$tmp_out"
      mv -f "$tmp_out" "$BIN_DIR/mosquitomarchy-tui"
      ok "mosquitomarchy-tui built and deployed ($BIN_DIR/mosquitomarchy-tui)"
    else
      rm -f "$tmp_out"
      warn "mosquitomarchy-tui build failed — the menu can't launch until it builds (re-run after fixing the cause)."
    fi
  else
    warn "go not found — mosquitomarchy-tui (Go/Bubble Tea) won't be built. The TUI is the ONLY interface, so the menu can't launch until it is. Install go (e.g. via mise, or sudo pacman -S go) and re-run."
  fi
  ln -sf "$MOSQUITOMARCHY_APP_DIR/mosquitomarchy-actions" "$BIN_DIR/mosquitomarchy-actions"
  if [[ -f $MOSQUITOMARCHY_APP_DIR/mosquitomarchy ]]; then
    cp -f "$MOSQUITOMARCHY_APP_DIR/mosquitomarchy" "$BIN_DIR/mosquitomarchy"
    chmod +x "$BIN_DIR/mosquitomarchy"
    bash -n "$BIN_DIR/mosquitomarchy" || { err "Invalid syntax: mosquitomarchy dispatcher"; return 1; }
  else
    warn "mosquitomarchy dispatcher not found in $MOSQUITOMARCHY_APP_DIR — the menu entry can't launch."
  fi
  if [[ -f $MOSQUITOMARCHY_APP_DIR/mosquitomarchy-agent-crash ]]; then
    chmod +x "$MOSQUITOMARCHY_APP_DIR/mosquitomarchy-agent-crash"
    ln -sf "$MOSQUITOMARCHY_APP_DIR/mosquitomarchy-agent-crash" "$BIN_DIR/mosquitomarchy-agent-crash"
  fi
  local webapp_browser="$SCRIPT_DIR/code/lib/mosquitomarchy-webapp-browser"
  if [[ -f $webapp_browser ]]; then
    chmod +x "$webapp_browser"
    ln -sf "$webapp_browser" "$BIN_DIR/mosquitomarchy-webapp-browser"
  fi
  if [[ -d $MOSQUITOMARCHY_APP_DIR/skills/mosquitomarchy-crash ]]; then
    mkdir -p "$HOME/.agents/skills"
    ln -sfn "$MOSQUITOMARCHY_APP_DIR/skills/mosquitomarchy-crash" "$HOME/.agents/skills/mosquitomarchy-crash"
  fi
}


menu_json_valid(){
  [[ -f $MENU ]] || return 1
  local cleaned rc=0
  if command -v python3 >/dev/null 2>&1; then
    cleaned="$(mktemp)"
    python3 - "$MENU" > "$cleaned" 2>/dev/null <<'PY' || rc=$?
import json, re, sys
t = open(sys.argv[1], encoding="utf-8").read()
t = re.sub(r'^\s*//[^\n]*', '', t, flags=re.M)
t = re.sub(r',(\s*[}\]])', r'\1', t)
json.dump(json.loads(t), sys.stdout)
PY
    ((rc == 0)) && command -v jq >/dev/null 2>&1 \
      && { jq -e . "$cleaned" >/dev/null 2>&1 || rc=$?; }
    rm -f "$cleaned"
  elif command -v jq >/dev/null 2>&1; then
    jq -e . "$MENU" >/dev/null 2>&1 || rc=$?
  fi
  return $rc
}

strip_mosquitomarchy_menu_entry(){
  [[ -f $MENU ]] || return 0
  local tmp; tmp=$(mktemp)
  awk -v s="$MENU_MOSQUITO_START" -v e="$MENU_MOSQUITO_END" '
    $0 == s {inblock=1; next}
    $0 == e {inblock=0; next}
    inblock {next}
    !skip && $0 ~ /^[[:space:]]*"install\.mosquitomarchy"[[:space:]]*:[[:space:]]*\{/ {
      o=gsub(/\{/,"{"); c=gsub(/\}/,"}");
      depth=o-c;
      if (depth<=0) next
      skip=1; next
    }
    skip {
      o=gsub(/\{/,"{"); c=gsub(/\}/,"}");
      depth+=o-c;
      if (depth<=0) skip=0
      next
    }
    {print}
  ' "$MENU" > "$tmp" && mv "$tmp" "$MENU"
}

install_menu_entry(){
  migrate_legacy_config_markers
  mkdir -p "$MENU_DIR" 2>/dev/null || { warn "Menu directory not writable: $MENU_DIR"; return 1; }
  ensure_mosquitomarchy_tui || true
  strip_mosquitomarchy_menu_entry
  local icon_asset block open_line start_line end_line tmp
  icon_asset="$(mosquitomarchy_icon || true)"
  if [[ -n $icon_asset ]]; then
    msg "Menu icons: Nerd Font codepoints (fa-bug for the mosquito launcher). Raster asset referenced in the block: $(basename "$icon_asset")"
  else
    msg "Menu icons: Nerd Font codepoints (fa-bug for the mosquito launcher)."
  fi
  block="$(menu_entry_block "$icon_asset")"

  if [[ ! -f $MENU ]]; then
    printf '{\n%s\n}\n' "$block" > "$MENU"
  elif grep -qF "$MENU_MOSQUITO_START" "$MENU"; then
    start_line=$(grep -nF "$MENU_MOSQUITO_START" "$MENU" | cut -d: -f1 | head -1)
    end_line=$(grep -nF "$MENU_MOSQUITO_END" "$MENU" | cut -d: -f1 | head -1)
    if [[ -z $start_line || -z $end_line || $end_line -le $start_line ]]; then
      warn "Inconsistent mosquitOmarchy markers in $MENU — manual fix needed."
      return 1
    fi
    tmp=$(mktemp)
    head -n $((start_line - 1)) "$MENU" > "$tmp"
    printf '%s\n' "$block" >> "$tmp"
    tail -n +$((end_line + 1)) "$MENU" >> "$tmp"
    mv "$tmp" "$MENU"
  else
    open_line=$(grep -nE '^[[:space:]]*\{[[:space:]]*$' "$MENU" | cut -d: -f1 | head -1 || true)
    if [[ -z $open_line ]]; then
      warn "Could not find the opening brace in $MENU — entry not added."
      return 1
    fi
    tmp=$(mktemp)
    head -n "$open_line" "$MENU" > "$tmp"
    printf '%s\n' "$block" >> "$tmp"
    tail -n +$((open_line + 1)) "$MENU" >> "$tmp"
    mv "$tmp" "$MENU"
  fi

  if menu_json_valid; then
    ok "Omarchy Install menu: mosquitOmarchy entry ensured"
  else
    warn "omarchy-menu.jsonc no longer validates — fix $MENU manually."
  fi
  menu_audit "$MENU"
  return 0
}

menu_audit(){
  local file="$1"
  [[ -f $file ]] || return 0
  command -v python3 >/dev/null 2>&1 || return 0
  local font
  font="$(fc-match -f '%{file}' 'BitstromWera Nerd Font' 2>/dev/null | head -1)"
  python3 - "$file" "$font" <<'PY'
import json, re, sys
path, font = sys.argv[1], (sys.argv[2] if len(sys.argv) > 2 else "")
raw = open(path, encoding="utf-8").read()

# 1) duplicate top-level keys. JSON.parse (what MenuModel.js uses) keeps the
#    LAST one, so a stale entry left outside a managed block silently overrides
#    the one the generator just wrote -- the row the user sees is not the row
#    that was installed.
ids = re.findall(r'^\s*"([^"]+)"\s*:\s*\{\s*$', raw, flags=re.M)
seen, dup = set(), []
for i in ids:
    if i in seen and i not in dup: dup.append(i)
    seen.add(i)
for i in dup:
    print(f"  !! duplicate menu key: {i} — a stale copy outside a managed block wins (last wins).")

# 2) icons that cannot render. Menu.qml uses iconFont when set, else the Nerd
#    Font; an emoji (or a codepoint above U+FFFF written as a 5-digit \u escape)
#    is looked up in a font that has no such glyph and draws a blank cell.
cmap = set()
if font:
    try:
        from fontTools.ttLib import TTFont
        cmap = set(TTFont(font, fontNumber=0).getBestCmap())
    except Exception:
        cmap = set()
stripped = re.sub(r'^\s*//[^\n]*', '', raw, flags=re.M)
stripped = re.sub(r',(\s*[}\]])', r'\1', stripped)
try:
    data = json.loads(stripped)
except Exception:
    sys.exit(0)   # menu_json_valid already reports the syntax failure
for k, v in sorted(data.items()):
    if not isinstance(v, dict): continue
    icon, fnt = v.get("icon", ""), v.get("iconFont", "")
    if not icon or fnt: continue
    if cmap and (len(icon) != 1 or ord(icon[0]) not in cmap):
        where = f"U+{ord(icon[0]):04X}" if len(icon) == 1 else f"{icon!r} ({len(icon)} chars)"
        print(f"  !! invisible icon on {k}: {where} is not in the Nerd Font — use a 4-hex-digit glyph, or set \"iconFont\" for a private-use font.")
PY
}

rm_desktops(){ local d; for d in "$@"; do rm -f "$APPS_DIR/$d"; done
  command -v update-desktop-database >/dev/null && update-desktop-database "$APPS_DIR" 2>/dev/null || true; }

rm_unit(){ local u="$1"; systemctl --user disable --now "$u" 2>/dev/null || true
  rm -f "$SYSU/$u.service" "$SYSU/$u.timer" "$SYSU/$u.path"; }

un_reaper(){
  info "Uninstalling REAPER"
  rm -f "$BIN_DIR/reaper-launch"
  rm_desktops cockos-reaper.desktop reaper.desktop
  [[ -f "$APPS_DIR/cockos-reaper.desktop" ]] || ok "REAPER wrapper + entry removed"
  if pkg_has reaper; then
    mq_sudo pacman -Rns --noconfirm reaper \
      && ok "reaper package removed" \
      || { err "Could not remove the reaper package."; return 1; }
  else
    ok "reaper package already absent"
  fi
}

un_audio(){
  info "Uninstalling the audio stack (yabridge / APM / Mixbay / guard / live mode / PipeWire)"
  bash "$LEVELS_GUARD_DIR/setup-levels-guard.sh" --uninstall || warn "levels-guard uninstall reported a problem"
  bash "$MIXBAY_DIR/setup-mosquitomixbay.sh" --uninstall || warn "mixbay uninstall reported a problem"
  bash "$LIVE_MODE_DIR/setup-live-mode.sh" --uninstall || warn "live-mode uninstall reported a problem"
  bash "$PIPEWIRE_SETTINGS_DIR/setup-pipewire-settings.sh" --remove || warn "pipewire remove reported a problem"
  rm_unit yabridge-autosync
  ok "yabridge autosync removed"

  rm -f "$BIN_DIR/vst-install" "$BIN_DIR/vst-manager" "$BIN_DIR/vst-manager-native" "$BIN_DIR/vst-manager-tui"
  rm -f "$BIN_DIR/mosquito-vst-manager" "$BIN_DIR/mosquito-vst-manager-native" "$BIN_DIR/mosquito-vst-manager-tui"
  rm -f "$BIN_DIR/mosquito-audio-plugin-manager" "$BIN_DIR/mosquito-audio-plugin-manager-tui" \
        "$BIN_DIR/mosquito-audio-plugin-manager-actions" "$BIN_DIR/lib-audio-plugin-manager-core.sh"
  rm_desktops mosquito-audio-plugin-manager.desktop mosquito-vst-manager.desktop \
               vst-manager.desktop vst-install.desktop
  rm -f "$HOME/.local/share/icons/hicolor/256x256/apps/mosquito-audio-plugin-manager.png"
  omarchy plugin disable mosquito.audio-plugin-manager >/dev/null 2>&1 || true
  rm -rf "$HOME/.config/omarchy/plugins/mosquito.audio-plugin-manager"
  if [[ -f "$HYPRLAND" ]] && grep -qF -- 'mosquito-audio-plugin-manager-tui-setup' "$HYPRLAND"; then
    local tmp=$(mktemp)
    awk '
      /-- >>> mosquito-audio-plugin-manager-tui-setup/ {skip=1; next}
      /-- <<< mosquito-audio-plugin-manager-tui-setup/ {skip=0; next}
      !skip {print}
    ' "$HYPRLAND" > "$tmp" && mv "$tmp" "$HYPRLAND"
    hyprctl reload >/dev/null 2>&1 || true
    ok "Audio manager Hyprland float rule removed"
  fi
  ok "Audio Plugin Manager (binaries + menu + icon + Hyprland rule) removed"

  if [[ $((YES||PURGE)) -eq 1 ]] && [[ -f /opt/bitwig-studio/bin/bitwig.jar.stock ]]; then
    mq_sudo cp -f /opt/bitwig-studio/bin/bitwig.jar.stock /opt/bitwig-studio/bin/bitwig.jar 2>/dev/null \
      && ok "bitwig.jar restored (stock)" || warn "bitwig.jar restore not done (sudo required)"
  fi

  local -a purge_dirs=()
  local fmt d
  while IFS=$'\t' read -r fmt d; do
    [[ -n $d ]] && purge_dirs+=("$d")
  done < <(apm_plugin_dirs)
  purge_dirs+=("$HOME/Music/Audio Plugins" "$HOME/VST")

  if (( PURGE )); then
    mq_sudo pacman -Rns --noconfirm bitwig-studio yabridge yabridgectl wine-staging winetricks realtime-privileges lib32-glibc lib32-libxcb 2>/dev/null \
      && ok "audio packages removed" || warn "audio packages not removed (sudo required)"
    for d in "${purge_dirs[@]}"; do
      [[ -e $d || -L $d ]] || continue
      warn "Deleting local plugins (purge): rm -rf $d"
      rm -rf "$d" 2>/dev/null && ok "$d deleted"
    done
    rm -rf "$HOME/.config/audio-plugin-manager" "$HOME/.local/state/audio-plugin-manager" \
      && ok "Audio manager prefs/state removed (purge)"
  else
    warn "Data kept: the plugin folders (${purge_dirs[*]}) and the audio packages. Rerun with --purge to remove everything."
  fi
}

un_windows_vm(){
  info "Uninstalling Windows VM (launcher / winvm / menus)"
  rm -f "$BIN_DIR/windows-vm-usb" "$BIN_DIR/winvm"
  rm_desktops windows-vm.desktop windows-vm-usb.desktop
  ok "launcher + winvm manager removed"
  if (( PURGE )) && [[ -d "$HOME/.config/windows" ]]; then
    rm -rf "$HOME/.config/windows" && ok "VM config (~/.config/windows) deleted"
  fi
}


un_omarchy_vm(){
  info "Uninstalling Omarchy VM (helpers / menu / keybinding / window rule)"
  if (( PURGE )); then
    bash "$OMARCHY_VM_DIR/setup-omarchy-vm.sh" --remove --purge \
      || { warn "setup-omarchy-vm.sh --remove reported a problem"; return 1; }
  else
    bash "$OMARCHY_VM_DIR/setup-omarchy-vm.sh" --remove \
      || { warn "setup-omarchy-vm.sh --remove reported a problem"; return 1; }
  fi
  ok "Omarchy VM helpers + menu + keybinding removed"
}

un_ableton_wires_wl(){
  info "Uninstalling Ableton Live 12 (Wires)"
  bash "$ABLETON_WIRES_WL_DIR/setup-ableton-wires.sh" --variant wl --uninstall $([[ $PURGE == 1 ]] && echo --purge)
  return $?
}

un_ableton_wires_x11(){
  info "Uninstalling Ableton Live 12 (Wires X11)"
  bash "$ABLETON_WIRES_X11_DIR/setup-ableton-wires.sh" --variant x11 --uninstall $([[ $PURGE == 1 ]] && echo --purge)
  return $?
}

un_ableton_native(){
  local p="${XDG_DATA_HOME:-$HOME/.local/share}/ableton-live-12"
  [[ -f "$p/uninstall.sh" ]] || { warn "Native Ableton uninstaller not found in $p — nothing removed."; return 0; }
  info "Uninstalling Ableton Live Suite 12.4.7 (Native)"
  local -a args=()
  (( PURGE )) && args+=(--purge)
  bash "$p/uninstall.sh" "${args[@]}" || { err "Native Ableton uninstaller reported a problem."; return 1; }
  ok "Native Ableton removed (its own uninstaller; Push 3 archives are kept)"
}

un_ableton_move_converter(){
  info "Uninstalling ableton-move-manager module"
  bash "$MOVE_CONVERTER_DIR/setup-ableton-move-manager.sh" --uninstall || true
  rm -f "$BIN_DIR"/{mosquito-move-manager,move-bundle-to-midi,move-udev-refresh,move-manager-webapp}
  rm -f "$BIN_DIR"/{mosquito-move-manager-tui,mosquito-move-manager-actions,lib-move-manager-core.sh}
  rm -f "$BIN_DIR/ableton-move-converter"  # stale pre-rename binary, if still present
  rm -f "$HOME/.local/share/icons/hicolor/256x256/apps/ableton-move-manager.png"
  rm -f "$HOME/.local/share/applications/move-session.desktop"
  ok "menu entry + binaries + webapp icon removed (mosquito-move-manager[-tui/-actions], move-bundle-to-midi, move-udev-refresh, move-manager-webapp)"
  if (( PURGE )); then
    rm -rf "$HOME/.config/move-session" "$HOME/.local/state/move-session"
    ok "move-session prefs + state removed (purge)"
  else
    warn "Data kept: ~/.config/move-session (prefs) and ~/.local/state/move-session (log/state). --purge to remove."
  fi
}

ai_state_on(){
  [[ -f "$HOME/.local/state/mosquitomarchy/remove-all-ai" ]]
}

AI_MENU_START="// >>> mosquitOmarchy remove-ai: hide Omarchy agent menu rows"
AI_MENU_END="// <<< mosquitOmarchy remove-ai: hide Omarchy agent menu rows"

hide_agents_menu(){
  [[ -f $MENU ]] || return 0
  local def="${OMARCHY_PATH:-/usr/share/omarchy}/default/omarchy/omarchy-menu.jsonc"
  local keys=("setup.default.agent") k
  if [[ -f $def ]]; then
    while IFS= read -r k; do [[ -n $k ]] && keys+=("$k"); done < <(grep -oE '"setup\.default\.agent\.[^"]+"' "$def" 2>/dev/null | tr -d '"' | sort -u)
  fi
  local tmp stripped; tmp=$(mktemp); stripped=$(mktemp)
  awk -v s="$AI_MENU_START" -v e="$AI_MENU_END" '$0==s{inb=1;next} $0==e{inb=0;next} !inb{print}' "$MENU" > "$stripped"
  {
    printf '%s\n' "$AI_MENU_START"
    for k in "${keys[@]}"; do
      printf '  "%s": {"when": "false"},\n' "$k"
    done
    printf '%s\n' "$AI_MENU_END"
  } > "$tmp.block"
  if ! python3 - "$stripped" "$tmp.block" "$tmp" <<'PYEOF'; then
import sys
src, block, out = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(src, encoding="utf-8").read().split("\n")
close = next((i for i in range(len(lines) - 1, -1, -1) if lines[i].strip() == "}"), None)
if close is None:
    sys.exit(1)
prev = close - 1
while prev >= 0 and (not lines[prev].strip() or lines[prev].strip().startswith("//")):
    prev -= 1
# Only a bare entry close gets a comma: never touch comments or braces.
if prev >= 0 and lines[prev].rstrip().endswith("}") and not lines[prev].rstrip().endswith("},"):
    lines[prev] = lines[prev].rstrip() + ","
block_lines = open(block, encoding="utf-8").read().split("\n")
while block_lines and not block_lines[-1].strip():
    block_lines.pop()
lines[close:close] = block_lines
open(out, "w").write("\n".join(lines))
PYEOF
    rm -f "$tmp" "$tmp.block" "$stripped"
    warn "Could not place the agent-hiding block in $MENU — left unchanged."
    return 1
  fi
  rm -f "$tmp.block" "$stripped"
  mv "$tmp" "$MENU"
  menu_json_valid || warn "Agent rows written but $MENU no longer validates — check it by hand."
  omarchy menu refresh >/dev/null 2>&1 || true
  ok "Omarchy menu: Agents category hidden (${#keys[@]} rows)"
}

unhide_agents_menu(){
  [[ -f $MENU ]] || return 0
  grep -qF "$AI_MENU_START" "$MENU" || return 0
  local tmp; tmp=$(mktemp)
  awk -v s="$AI_MENU_START" -v e="$AI_MENU_END" '$0==s{inb=1;next} $0==e{inb=0;next} !inb{print}' "$MENU" > "$tmp"
  mv "$tmp" "$MENU"
  menu_json_valid || warn "$MENU no longer validates after unhiding — check it by hand."
  omarchy menu refresh >/dev/null 2>&1 || true
  ok "Omarchy menu: Agents category back"
}

un_remove_ai() {
  info "Removing the agentic surface Omarchy ships (reversible from Setup)"
  omarchy plugin disable omarchy.agents >/dev/null 2>&1 || true
  ok "omarchy.agents plugin disabled in the Omarchy menu/bar"
  hide_agents_menu
  python3 - "$HOME/.config/omarchy/shell.json" <<'AGENTLAYOUT_PY'
import json, os, sys
p = sys.argv[1]
try:
    d = json.load(open(p))
except (OSError, ValueError):
    raise SystemExit(0)
layout = d.get("bar", {}).get("layout", {})
for k, v in layout.items():
    if isinstance(v, list):
        layout[k] = [i for i in v if i.get("id") != "omarchy.agents"]
json.dump(d, open(p, "w"), indent=2)
open(p, "a").write("\n")
AGENTLAYOUT_PY
  if "$SCRIPT_DIR/code/main tui/mosquitomarchy-actions" crash-notify off >/dev/null; then
    ok "AI-diagnosis crash toasts: OFF (all mosquitomarchy tools)"
  else
    warn "Could not turn the AI-diagnosis crash toasts off -- run: mosquitomarchy-actions crash-notify off"
  fi
  mkdir -p "$HOME/.local/state/mosquitomarchy"
  printf '1\n' > "$HOME/.local/state/mosquitomarchy/remove-all-ai"
  ok "Agentic surface removed: agents widget hidden, AI-diagnosis toasts gone"
  msg "Reloading the shell so the bar and menu update…"
  omarchy restart shell >/dev/null 2>&1 || true
}

run_restore_ai() {
  info "Re-enabling the agentic surface Omarchy ships"
  rm -f "$HOME/.local/state/mosquitomarchy/remove-all-ai"
  if "$SCRIPT_DIR/code/main tui/mosquitomarchy-actions" crash-notify on; then
    ok "Crash notifications with AI diagnosis: RE-ENABLED"
  else
    warn "Could not re-enable the AI-diagnosis crash toasts"
  fi
  if omarchy plugin enable omarchy.agents >/dev/null 2>&1; then
    ok "Agents plugin re-enabled in the Omarchy menu/bar"
  else
    warn "Could not enable omarchy.agents - run: omarchy plugin enable omarchy.agents"
  fi
  python3 - "$HOME/.config/omarchy/shell.json" <<'AGENTLAYOUT_PY'
import json, os, sys
p = sys.argv[1]
try:
    d = json.load(open(p))
except (OSError, ValueError):
    raise SystemExit(0)
layout = d.get("bar", {}).get("layout", {})
if not any(
    isinstance(v, list) and any(i.get("id") == "omarchy.agents" for i in v)
    for v in layout.values()
):
    layout.setdefault("center", []).append({"id": "omarchy.agents"})
    json.dump(d, open(p, "w"), indent=2)
    open(p, "a").write("\n")
AGENTLAYOUT_PY
  unhide_agents_menu
  ok "Agentic surface back: agents widget in the bar, AI-diagnosis toasts on"
  msg "Reloading the shell so the bar and menu update…"
  omarchy restart shell >/dev/null 2>&1 || true
}

un_guitarpro(){
  info "Uninstalling Guitar Pro 8 (wine)"
  rm -f "$BIN_DIR/guitarpro"
  rm_desktops guitarpro.desktop
  ok "launcher + menu shortcut removed"
  if (( PURGE )) && [[ -d "$HOME/.wine-guitarpro8" ]]; then
    rm -rf "$HOME/.wine-guitarpro8" && ok "wine prefix ~/.wine-guitarpro8 deleted (purge)"
  else
    [[ -d "$HOME/.wine-guitarpro8" ]] && warn "wine prefix ~/.wine-guitarpro8 kept (--purge to delete it)."
  fi
}

un_signal(){
  info "Uninstalling Signal Desktop"
  mq_sudo pacman -R --noconfirm signal-desktop || true
  rm -f "$HOME/.config/Signal/config.json"
  rm -f "$HOME/.config/autostart/signal-desktop.desktop"
  rmdir "$HOME/.config/Signal" 2>/dev/null || true
  rm_desktops signal-desktop.desktop
  ok "Signal Desktop uninstalled"
}

un_betterbird(){
  info "Uninstalling Betterbird"
  [[ -f "$BETTERBIRD_DIR/setup-betterbird.sh" ]] \
    && bash "$BETTERBIRD_DIR/setup-betterbird.sh" uninstall || true
  mq_sudo pacman -R --noconfirm betterbird-fr-bin || true
  rm_desktops eu.betterbird.Betterbird.desktop
  ok "Betterbird uninstalled (profiles and mail kept)"
}

un_davinci(){
  if [[ -x /opt/resolve/bin/resolve || -x "$BIN_DIR/davinci-resolve" ]]; then
    info "Uninstalling DaVinci Resolve"
    if command -v sudo >/dev/null && [[ -d /opt/resolve ]] \
       && [[ $EUID -eq 0 || -n ${SUDO_USER:-} || $(mq_sudo -v 2>/dev/null; echo $?) -eq 0 ]]; then
      bash "$SCRIPT_DIR/code/modules/Apps/davinci/uninstall-davinci.sh" -y || warn "uninstall-davinci.sh ran into problems"
    else
      bash "$SCRIPT_DIR/code/modules/Apps/davinci/uninstall-davinci.sh" -y || true
      warn "System part (/opt/resolve) not removed: run  sudo bash \"$SCRIPT_DIR/code/modules/Apps/davinci/uninstall-davinci.sh\""
    fi
  else
    ok "DaVinci Resolve not installed — nothing to do"
  fi
}

un_spektrafilm(){
  info "Uninstalling the SpektraFilm OFX"
  bash "$SPEKTRAFILM_DIR/setup-spektrafilm.sh" --remove -y || warn "setup-spektrafilm.sh --remove ran into problems"
}

un_handbrake(){
  info "Uninstalling HandBrake (module handbrake)"
  if [[ -f "$HYPRLAND" ]] && grep -qF -- 'mosquitOmarchy_Handbrake' "$HYPRLAND"; then
    local tmp=$(mktemp)
    awk '
      /-- >>> mosquitOmarchy_Handbrake/ {skip=1; next}
      /-- <<< mosquitOmarchy_Handbrake/ {skip=0; next}
      !skip {print}
    ' "$HYPRLAND" > "$tmp" && mv "$tmp" "$HYPRLAND"
    ok "HandBrake block removed from hyprland.lua"
  else
    ok "No HandBrake block in hyprland.lua"
  fi
  [[ -f "$HYPRLAND" ]] && hyprctl reload >/dev/null 2>&1 || true
  if [[ -f "$HOME/.config/ghb/presets.json" ]] && command -v python3 >/dev/null 2>&1; then
    python3 - "$HOME/.config/ghb/presets.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p, encoding="utf-8"))
d = [r for r in d if r.get("PresetName") != "Omarchy"]
open(p, "w", encoding="utf-8").write(json.dumps(d, indent=2))
PY
    ok "Omarchy preset category removed (user presets kept)"
  fi
  if (( PURGE )); then
    mq_sudo pacman -Rns --noconfirm handbrake handbrake-cli 2>/dev/null \
      && ok "handbrake/handbrake-cli packages removed" \
      || warn "packages not removed (sudo required or already absent)"
  else
    warn "handbrake packages kept (--purge to remove them)."
  fi
}

un_whatsapp_native(){
  info "Uninstalling the WhatsApp desktop client (module whatsapp-native)"
  bash "$WHATSAPP_NATIVE_DIR/setup-whatsapp-native.sh" --remove
}

un_douze(){
  info "Uninstalling douze / Omarchy360"
  if [[ -f "$DOUZE_DIR/setup-douze.sh" ]]; then
    bash "$DOUZE_DIR/setup-douze.sh" $([[ $PURGE == 1 ]] && echo --purge || echo --remove)
  else
    warn "setup-douze.sh not found — removing the service and udev rule directly."
    systemctl --user disable --now douze 2>/dev/null || true
    rm -f "$HOME/.config/systemd/user/douze.service" "$HOME/.config/systemd/user/douze.service.d/omarchy360.conf"
    mq_sudo rm -f /etc/udev/rules.d/70-douze.rules 2>/dev/null || true
  fi
}
un_extracto(){
  info "Uninstalling extracto (module extracto)"
  if [[ -f "$EXTRACTO_DIR/setup-extracto.sh" ]]; then
    bash "$EXTRACTO_DIR/setup-extracto.sh" --remove
  else
    [[ -f "$HYPRLAND" ]] && sed -i "\|extracto-setup >>>|,/extracto-setup <<<|d" "$HYPRLAND" 2>/dev/null && ok "Hyprland block removed" || true
    rm -f "$HOME/.local/share/nautilus/scripts/Extract with password" "$HOME/.local/share/nautilus/scripts/Extract-with-password" && ok "legacy Nautilus script removed" || true
    rm -f "$HOME/.local/share/applications/org.gnome.FileRoller.desktop" && ok "file-roller entry un-hidden" || true
  fi
  [[ -f "$HYPRLAND" ]] && hyprctl reload >/dev/null 2>&1 || true
  command -v xdg-mime >/dev/null 2>&1 && {
    for t in application/zip application/x-7z-compressed application/x-iso9660-image; do
      xdg-mime default org.gnome.Nautilus.desktop "$t" 2>/dev/null || true
    done
    ok "archive defaults handed back to Nautilus"
  }
  if (( PURGE )); then
    mq_sudo pacman -Rns --noconfirm file-roller unrar 2>/dev/null \
      && ok "file-roller/unrar packages removed (7zip kept: other tools use it)" \
      || warn "packages not removed (sudo required or already absent)"
  else
    warn "file-roller/7zip/unrar kept (--purge to remove file-roller)."
  fi
}

un_apps(){
  local f
  while IFS= read -r f; do
    bash "$f" --uninstall || warn "$(basename "$f"): removal reported a problem"
  done < <(tui_scripts)
}

un_battery_management(){
  info "Uninstalling battery-management (power-helper / mosquito.battery)"
  local module_failed=0

  if [[ -f "$BATTERY_DIR/setup-battery-management.sh" ]]; then
    bash "$BATTERY_DIR/setup-battery-management.sh" --remove \
      || { warn "setup-battery-management.sh --remove reported a problem"; module_failed=1; }
  else
    warn "setup-battery-management.sh not found — sudoers/legacy udev not cleaned by it."
  fi

  rm -f "$BIN_DIR/power-helper" "$BIN_DIR/battery-status" "$BIN_DIR/battery-temps"
  ok "Power helper and battery telemetry removed"

  omarchy plugin disable mosquito.battery 2>/dev/null || true
  omarchy plugin disable mosquito.power 2>/dev/null || true
  omarchy plugin disable custom.power 2>/dev/null || true
  omarchy plugin disable "$USER.power" 2>/dev/null || true
  rm -rf "$PLUG/mosquito.battery" "$PLUG/$USER.battery" "$PLUG/mosquito.power" "$PLUG/custom.power" "$PLUG/$USER.power"
  ok "battery plugins + legacy power clone removed"

  clean_plugins

  if (( YES || PURGE )); then
    if [[ $EUID -eq 0 ]]; then
      rm -f /etc/udev/rules.d/99-lenovo-charge-threshold.rules /usr/local/bin/power-helper \
            /etc/sudoers.d/battery-management
      udevadm control --reload 2>/dev/null || true
      ok "sudoers + legacy udev rule + /usr/local/bin helper removed"
    elif mq_sudo rm -f /etc/udev/rules.d/99-lenovo-charge-threshold.rules /usr/local/bin/power-helper \
                  /etc/sudoers.d/battery-management; then
      mq_sudo udevadm control --reload 2>/dev/null || true
      ok "sudoers + legacy udev rule + /usr/local/bin helper removed"
    else
      warn "System part (sudoers/udev) not removed — the password prompt was declined or failed."
    fi
  fi
  return "$module_failed"
}

un_omaskpinpass(){
  local conf="${GNUPGHOME:-$HOME/.gnupg}/gpg-agent.conf"
  omarchy plugin disable lbssousa.omaskpass 2>/dev/null || true
  omarchy plugin disable lbssousa.omapin 2>/dev/null || true
  omarchy plugin remove lbssousa.omaskpass --yes 2>/dev/null || true
  omarchy plugin remove lbssousa.omapin --yes 2>/dev/null || true
  rm -f "$HOME/.local/bin/omaskpass" "$HOME/.local/bin/omapin" \
        "$HOME/.config/environment.d/90-ssh-askpass.conf"
  if [[ -f $conf ]]; then
    local tmp; tmp=$(mktemp)
    awk '/^# >>> mosquitOmarchy omaskpinpass >>>$/ {skip=1; next} /^# <<< mosquitOmarchy omaskpinpass <<<$/{skip=0; next} !skip' "$conf" > "$tmp"
    cat "$tmp" > "$conf"; rm -f "$tmp"
    gpgconf --reload gpg-agent 2>/dev/null || true
  fi
  ok "omaskpass + omapin plugins, binaries and managed per-user config removed"
}

un_downloads(){ bash "$SCRIPTS/Plugins/omarchy-downloads/setup-omarchy-downloads.sh" --remove; }
un_taskq(){ omarchy plugin disable sendaljpt.taskq 2>/dev/null || true; omarchy plugin remove sendaljpt.taskq --yes 2>/dev/null || true; }
un_process_killer(){ omarchy plugin disable io.github.beresn.process-killer 2>/dev/null || true; omarchy plugin remove io.github.beresn.process-killer --yes 2>/dev/null || true; }

un_mega_caffeine(){
  info "Uninstalling mega-caffeine (coffee mode)"
  if [[ -f "$MEGA_CAFFEINE_DIR/setup-mega-caffeine.sh" ]]; then
    bash "$MEGA_CAFFEINE_DIR/setup-mega-caffeine.sh" --remove || true
  else
    warn "setup-mega-caffeine.sh not found — menu entry not cleaned by it."
  fi
  rm -f "$BIN_DIR/mega-caffeine"
  rm -rf "$HOME/.local/state/caffeine"
  ok "mega-caffeine binary + state + menu entry removed"
}

un_touchpad(){
  info "Uninstalling touchpad config (per-device)"
  [[ -f "$HYPR_DIR/touchpad.lua" ]] && { rm -f "$HYPR_DIR/touchpad.lua"; ok "touchpad.lua deleted"; } \
                                   || ok "touchpad.lua already absent."
  if [[ -f "$HYPRLAND" ]] && grep -qF -- 'mosquitOmarchy_Touchpad' "$HYPRLAND"; then
    local start_line end_line tmp
    start_line=$(grep -nF -- '-- >>> mosquitOmarchy_Touchpad' "$HYPRLAND" | cut -d: -f1 | head -1)
    end_line=$(grep -nF -- '-- <<< mosquitOmarchy_Touchpad' "$HYPRLAND" | cut -d: -f1 | head -1)
    if [[ -n $start_line && -n $end_line && $end_line -gt $start_line ]]; then
      tmp=$(mktemp)
      head -n $((start_line - 1)) "$HYPRLAND" > "$tmp"
      tail -n +$((end_line + 1)) "$HYPRLAND" >> "$tmp"
      mv "$tmp" "$HYPRLAND"
      ok "hypr.touchpad require block removed from hyprland.lua (check: hyprctl reload)"
    else
      warn "Inconsistent markers in $HYPRLAND, manual cleanup needed."
    fi
  else
    ok "No touchpad block in hyprland.lua."
  fi
  [[ -f "$HYPRLAND" ]] && hyprctl reload >/dev/null 2>&1 || true
}
un_reboot_windows(){
  info "Uninstalling Reboot into Windows"
  if [[ -f "$REBOOT_WINDOWS_DIR/setup-reboot-into-windows.sh" ]]; then
    bash "$REBOOT_WINDOWS_DIR/setup-reboot-into-windows.sh" --remove \
      || warn "setup-reboot-into-windows.sh --remove reported a problem"
  else
    warn "setup-reboot-into-windows.sh not found — cleaning up directly."
    rm -f "$HOME/.local/bin/reboot-into-windows"
  fi
}
un_better_pip(){
  info "Uninstalling Better PiP (mosquito.better-pip)"
  if [[ -f "$BETTER_PIP_DIR/setup-better-pip.sh" ]]; then
    bash "$BETTER_PIP_DIR/setup-better-pip.sh" --remove \
      || warn "setup-better-pip.sh --remove reported a problem"
  else
    warn "setup-better-pip.sh not found — cleaning up directly."
    rm -rf "$HOME/.config/omarchy/plugins/mosquito.better-pip"
    omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
  fi
}
un_superfile(){
  info "Uninstalling SuperFile default-file-manager wiring"
  if [[ -f "$SUPERFILE_DIR/setup-superfile.sh" ]]; then
    bash "$SUPERFILE_DIR/setup-superfile.sh" --remove
  else
    warn "$SUPERFILE_DIR/setup-superfile.sh not found — nothing to revert."
  fi
}
un_luciole(){
  info "Uninstalling Luciole (defaults + theme hook + package; settings kept)"
  if [[ -f "$LUCIOLE_DIR/setup-luciole.sh" ]]; then
    bash "$LUCIOLE_DIR/setup-luciole.sh" --uninstall \
      || { warn "setup-luciole.sh --uninstall reported a problem"; return 1; }
  else
    warn "$LUCIOLE_DIR/setup-luciole.sh not found — nothing to revert."
  fi
}
un_strata(){
  info "Uninstalling Strata (integrations + per-user binary)"
  if [[ -f "$STRATA_DIR/setup-strata.sh" ]]; then
    bash "$STRATA_DIR/setup-strata.sh" --uninstall \
      || warn "setup-strata.sh --uninstall reported a problem"
  else
    warn "$STRATA_DIR/setup-strata.sh not found — nothing to remove."
  fi
}
un_flea(){
  info "Uninstalling Flea (defaults + package)"
  if [[ -f "$FLEA_DIR/setup-flea.sh" ]]; then
    bash "$FLEA_DIR/setup-flea.sh" --uninstall || warn "setup-flea.sh --uninstall reported a problem"
  else
    warn "$FLEA_DIR/setup-flea.sh not found — nothing to remove."
  fi
}
un_zen(){
  info "Uninstalling Zen (module files + browser package; profile data kept)"
  if [[ -f "$ZEN_DIR/setup-zen.sh" ]]; then
    bash "$ZEN_DIR/setup-zen.sh" --remove ${YES:+-y} \
      || { warn "setup-zen.sh --remove reported a problem"; return 1; }
  else
    warn "$ZEN_DIR/setup-zen.sh not found — nothing to revert."
  fi
  if pkg_has zen-browser-bin; then
    mq_sudo pacman -Rns --noconfirm zen-browser-bin \
      && ok "zen-browser-bin removed (profile data kept)" \
      || { err "Could not remove the zen-browser-bin package."; return 1; }
  else
    ok "zen-browser-bin package already absent"
  fi
}
un_jamjamjam_plugin(){
  info "Uninstalling the JamJamJam plugin (mosquito.jamjamjam)"
  if [[ -f "$JAMJAMJAM_PLUGIN_DIR/setup-jamjamjam-plugin.sh" ]]; then
    bash "$JAMJAMJAM_PLUGIN_DIR/setup-jamjamjam-plugin.sh" --remove \
      || warn "setup-jamjamjam-plugin.sh --remove reported a problem"
  else
    warn "setup-jamjamjam-plugin.sh not found — cleaning up directly."
    rm -rf "$HOME/.config/omarchy/plugins/mosquito.jamjamjam" "$HOME/.config/omarchy/plugins/jamjamjam-plugin"
  fi
  if (( PURGE )); then
    rm -rf "$HOME/.local/share/mosquito.jamjamjam" "$HOME/.local/share/jamjamjam-plugin"
    ok "JamJamJam plugin + data dir removed."
  else
    rm -rf "$HOME/.local/state/mosquito.jamjamjam" "$HOME/.local/state/jamjamjam-plugin" 2>/dev/null || true
    warn "Data kept: ~/.local/share/mosquito.jamjamjam. --purge to remove."
  fi
}
un_levels_guard(){
  info "Uninstalling Levels Guard"
  bash "$LEVELS_GUARD_DIR/setup-levels-guard.sh" --uninstall \
    || warn "setup-levels-guard.sh --uninstall reported a problem"
}
un_live_mode(){
  info "Uninstalling the live mode (live-mode)"
  if [[ -f "$LIVE_MODE_DIR/setup-live-mode.sh" ]]; then
    bash "$LIVE_MODE_DIR/setup-live-mode.sh" --uninstall \
      || warn "setup-live-mode.sh --uninstall reported a problem"
  else
    warn "setup-live-mode.sh not found — cleaning up directly."
    rm -f "$BIN_DIR/live-mode" "$BIN_DIR/live-mode-watch" "$BIN_DIR/live-mode-root" "$BIN_DIR/mosquito-live-mode-tui"
  fi
}
un_mixbay(){
  info "Uninstalling mosquitomixbay (USB audio bay)"
  if [[ -f "$MIXBAY_DIR/setup-mosquitomixbay.sh" ]]; then
    bash "$MIXBAY_DIR/setup-mosquitomixbay.sh" --uninstall \
      || warn "setup-mosquitomixbay.sh --uninstall reported a problem"
  else
    warn "setup-mosquitomixbay.sh not found — cleaning up directly."
    rm -f "$BIN_DIR/mosquito-mixbay" "$BIN_DIR/mosquito-mixbay-actions" "$BIN_DIR/mosquito-mixbay-tui"
  fi
}
un_mx_master(){
  info "Uninstalling MX Master logiops settings (DPI/scroll, no Super remap)"
  if command -v logid >/dev/null 2>&1 && systemctl is-enabled logid >/dev/null 2>&1; then
    mq_sudo systemctl disable --now logid >/dev/null 2>&1 && ok "logid.service disabled+stopped" \
      || warn "logid.service not running/enabled."
  else
    ok "logid.service already absent."
  fi
  if [[ -f /etc/logid.cfg.bak ]]; then
    if mq_sudo mv /etc/logid.cfg.bak /etc/logid.cfg; then ok "/etc/logid.cfg restored from backup"; fi
  elif [[ -f /etc/logid.cfg ]]; then
    if mq_sudo rm -f /etc/logid.cfg; then ok "/etc/logid.cfg removed"; fi
  else
    ok "/etc/logid.cfg already absent."
  fi
}

un_keepassxc(){
  info "Uninstalling KeePassXC (database and settings kept)"
  bash "$SCRIPTS/Apps/keepassxc/setup-keepassxc-integration.sh" --remove \
    || { warn "setup-keepassxc-integration.sh --remove reported a problem"; return 1; }
  rm -f "$HOME/.config/autostart/org.keepassxc.KeePassXC.desktop"
  if pkg_has keepassxc; then
    mq_sudo pacman -Rns --noconfirm keepassxc \
      && ok "keepassxc package removed (database and settings kept)" \
      || { err "Could not remove the keepassxc package."; return 1; }
  else
    ok "keepassxc package already absent"
  fi
}

un_keybindings(){
  info "Uninstalling the SUPER keybindings (mosquitOmarchy block)"
  if [[ -f "$BINDINGS" ]] && grep -qE -- 'mosquitOmarchy_Keybindings|Omarchy_Custom_Scripts_Keys' "$BINDINGS"; then
    local tmp=$(mktemp)
    awk '
      /-- >>> mosquitOmarchy_Keybindings/ || /-- >>> Omarchy_Custom_Scripts_Keys/ {skip=1; next}
      /-- <<< mosquitOmarchy_Keybindings/ || /-- <<< Omarchy_Custom_Scripts_Keys/ {skip=0; next}
      !skip {print}
    ' "$BINDINGS" > "$tmp" && mv "$tmp" "$BINDINGS"
    ok "Keybindings block removed from bindings.lua (Omarchy defaults back)"
  else
    ok "No mosquitOmarchy keybindings block in bindings.lua"
  fi
  [[ -f "$BINDINGS" ]] && hyprctl reload >/dev/null 2>&1 || true
}

un_mosquitomarchy_update(){
  info "Uninstalling the update watchdog (post-boot + post-update hooks)"
  local hookd="$HOME/.config/omarchy/hooks/post-boot.d" removed=0 h
  for h in "$hookd"/*; do
    [[ -f $h ]] || continue
    if rg -q -e 'mosquitomarchy' "$h" 2>/dev/null; then
      rm -f "$h" && { ok "Hook removed: $(basename "$h")"; removed=1; }
    fi
  done
  local clone_hook="$HOME/.config/omarchy/hooks/post-update.d/zzz-mosquitomarchy-plugin-clones"
  if [[ -f $clone_hook ]]; then
    rm -f "$clone_hook" && { ok "Hook removed: $(basename "$clone_hook")"; removed=1; }
  fi
  ((removed)) || warn "No mosquitomarchy hook found."
  rm -rf "$HOME/.local/state/omarchy-update-check" 2>/dev/null || true
  rm -f "$HOME/.local/state/mosquitomarchy/plugin-clones.log" 2>/dev/null || true
}

un_achraf67(){
  info "Uninstalling the Achraf67 theme"
  drop_locktitle   # leftovers of the old lock/theme sync (if present)
  omarchy plugin disable custom.lock 2>/dev/null || true
  omarchy plugin disable "$USER.lock" 2>/dev/null || true
  rm -rf "$PLUG/custom.lock" "$PLUG/$USER.lock"
  omarchy theme set "Default" >/dev/null 2>&1 || true
  omarchy-theme-remove achraf67 >/dev/null 2>&1 || true
  omarchy-theme-remove achraff-67 >/dev/null 2>&1 || true
  rm -rf "$HOME/.config/omarchy/themes/achraf67" "$HOME/.config/omarchy/themes/achraff-67"
  ok "theme restored (default theme)"
}

drop_locktitle(){
  systemctl --user disable --now omarchy-lock-title 2>/dev/null || true
  rm -f "$HOME/.config/systemd/user/omarchy-lock-title.service"
  rm -rf "$HOME/.config/omarchy/lock-title"
  rm -f "$HOME/.config/omarchy/lock-title-daemon.sh" "$HOME/.config/omarchy/lock-title.sh"
  systemctl --user daemon-reload 2>/dev/null || true
}

restore_shell_json(){
  local arc="$1" mode="${2:-full}" tmp="" src=""
  [[ -f $arc ]] || return 0
  tmp="$(mktemp -d)"
  local member
  member="$(tar tzf "$arc" 2>/dev/null | grep -E '(^|/)(\./)?\.config/omarchy/shell\.json$' | head -1 || true)"
  if [[ -z $member ]]; then
    rm -rf "$tmp"
    return 0
  fi
  if ! tar xzf "$arc" -C "$tmp" "$member" 2>/dev/null \
     || [[ ! -f "$tmp/.config/omarchy/shell.json" ]]; then
    rm -rf "$tmp"
    return 0
  fi
  src="$tmp/.config/omarchy/shell.json"
  local known
  known="$(shell_json_known_plugins)"
  if [[ -n $known ]] && command -v jq >/dev/null 2>&1; then
    if jq --argjson known "$known" '
        def knownid: . as $x | ($known | index($x)) != null;
        def known: (.id // "") | knownid;
        .plugins = ((.plugins // []) | map(select(known)))
        | .bar = ((.bar // {}) | .layout = ((.layout // {}) | with_entries(
            .value = ((.value // []) | map(select(known))))))
        | (if (.bar.id // "") != "" and ((.bar.id) as $id | ($known | index($id)) == null)
             then .bar |= del(.id) else . end)
        | .disabledPlugins = ((.disabledPlugins // []) | map(select(knownid)))
        | .cloneSourceRestores = ((.cloneSourceRestores // []) | map(select(knownid)))
      ' "$src" > "$tmp/shell.json" 2>/dev/null; then
      src="$tmp/shell.json"
    else
      warn "shell.json could not be pruned — restoring it as it was."
    fi
  fi
  mkdir -p "$(dirname "$SHELL")"
  if [[ $mode == safe && -f $SHELL ]] && command -v jq >/dev/null 2>&1; then
    if jq --slurpfile src "$src" '
        .bar = ($src[0].bar // .bar)
        | .plugins = ($src[0].plugins // .plugins)
        | .disabledPlugins = ($src[0].disabledPlugins // .disabledPlugins)
        | .cloneSourceRestores = ($src[0].cloneSourceRestores // .cloneSourceRestores)
      ' "$SHELL" > "$tmp/merged.json" 2>/dev/null; then
      src="$tmp/merged.json"
    else
      warn "Could not merge shell.json into the current bar — keeping the current one."
      rm -rf "$tmp"
      return 0
    fi
  fi
  if cp -f "$src" "$SHELL"; then
    ok "shell.json restored (plugins this machine does not have were dropped)."
  else
    warn "Could not restore shell.json."
  fi
  rm -rf "$tmp"
}

shell_json_known_plugins(){
  local -a ids=()
  local f id
  while IFS= read -r f; do
    [[ -f $f ]] || continue
    id="$(jq -r '.id // empty' "$f" 2>/dev/null)"
    [[ -n $id ]] && ids+=("$id")
  done < <(find /usr/share/omarchy/shell/plugins -maxdepth 3 \
             \( -name 'manifest.json' -o -name '*.manifest.json' \) -type f 2>/dev/null)
  while IFS= read -r f; do
    [[ -f $f ]] || continue
    id="$(jq -r '.id // empty' "$f" 2>/dev/null)"
    [[ -n $id ]] && ids+=("$id")
  done < <(find "$HOME/.config/omarchy/plugins" -maxdepth 2 -name 'manifest.json' -type f 2>/dev/null)
  ((${#ids[@]})) || return 0
  printf '%s\n' "${ids[@]}" | jq -R . | jq -s 'unique' 2>/dev/null
}

restore_zen_profile(){
  local arc="$1" mode="${2:-full}" src_name="" tmp="" target
  [[ -f $arc ]] || return 0
  src_name="$(tar tzf "$arc" \
    | awk -F/ '$1 == ".config" && $2 == "zen" && NF >= 4 && !found { print $3; found=1 }')"
  [[ -n $src_name ]] || return 0
  tmp="$(mktemp -d)"
  if ! tar xzf "$arc" -C "$tmp" ".config/zen/$src_name" 2>/dev/null \
     || [[ ! -d "$tmp/.config/zen/$src_name" ]]; then
    rm -rf "$tmp"
    return 0
  fi
  target="$(zen_active_profile 2>/dev/null || true)"
  [[ -n $target ]] || target="$src_name"
  mkdir -p "$HOME/.config/zen/$target"
  local copied=1
  if [[ $mode == safe ]]; then
    cp -an "$tmp/.config/zen/$src_name/." "$HOME/.config/zen/$target/" 2>/dev/null || copied=0
  else
    cp -a "$tmp/.config/zen/$src_name/." "$HOME/.config/zen/$target/" 2>/dev/null || copied=0
  fi
  rm -rf "$tmp"
  if ((copied)); then
    ok "Zen profile content (extensions, Mods, settings) restored into '$target'."
  else
    warn "Could not restore the Zen profile into '$target'."
    return 1
  fi
  return 0
}

clean_plugins(){
  [[ -f $SHELL ]] || return 0
  command -v jq >/dev/null 2>&1 || { warn "jq missing — Omarchy plugin state not normalized"; return 0; }
  if jq '
    ( .. | objects | select(has("moduleList")) )
      |= ( .moduleList = ((.moduleList // []) | map(select(.id != "mosquito.battery" and .id != "mosquito.power" and .id != "custom.power" and .id != "'"$USER"'.battery" and .id != "'"$USER"'.power"))) )
    | .plugins = ((.plugins // []) | map(select(
        (if type == "object" then (.id // "") else (. | tostring) end)
        | test("^(custom|mosquito|'$USER')\\.(power|battery|lock)$") | not)))
    | .disabledPlugins = ((.disabledPlugins // []) | map(select(
        (if type == "object" then (.id // "") else (. | tostring) end)
        | test("^(custom|mosquito|'$USER')\\.(power|battery|lock)$") | not)))
  ' "$SHELL" > "$SHELL.tmp" 2>/dev/null; then
    mv "$SHELL.tmp" "$SHELL"
  else
    rm -f "$SHELL.tmp"
    warn "jq normalization skipped (shell.json unexpected shape) — left unchanged."
  fi

  command -v omarchy >/dev/null 2>&1 && {
    omarchy plugin enable omarchy.lock >/dev/null 2>&1 || true
    omarchy plugin enable omarchy.battery >/dev/null 2>&1 || true
    omarchy plugin enable omarchy.power >/dev/null 2>&1 || true
  }
  ok "Omarchy plugin state (power/battery/lock) restored to stock"
}

un_shared_menu(){
  return 0
}

uninstall_module(){
  local id="$1"
  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    sudo -n -v >/dev/null 2>&1 || true
  fi
  local pre; pre="$(module_state "$id" 2>/dev/null || true)"; pre="${pre%%:*}"
  case $id in
    reaper) un_reaper ;;
    audio) un_audio ;;
    bitwig) un_bitwig ;;
    windows-vm) un_windows_vm ;;
    omarchy-vm) un_omarchy_vm ;;
    ableton-wires-wl) un_ableton_wires_wl ;;
    ableton-wires-x11) un_ableton_wires_x11 ;;
    ableton-native) un_ableton_native ;;
    guitarpro) un_guitarpro ;;
    davinci-resolve) un_davinci ;;
    spektrafilm) un_spektrafilm ;;
    ableton-move-manager) un_ableton_move_converter ;;
handbrake) un_handbrake ;;
      signal) un_signal ;;
      betterbird) un_betterbird ;;
      whatsapp-native) un_whatsapp_native ;;
    extracto) un_extracto ;;
    douze) un_douze ;;
    tidal) un_tidal ;;
    apps) un_apps ;;
    remove-ai) un_remove_ai ;;
    battery-management|battery) un_battery_management ;;
    omaskpinpass) un_omaskpinpass ;;
    downloads) un_downloads ;;
    taskq) un_taskq ;;
    process-killer) un_process_killer ;;
    mega-caffeine) un_mega_caffeine ;;
    better-pip) un_better_pip ;;
    reboot-into-windows) un_reboot_windows ;;
    achraf67) un_achraf67 ;;
    touchpad) un_touchpad ;;
    mx-master) un_mx_master ;;
    keepassxc) un_keepassxc ;;
    keybindings) un_keybindings ;;
    mosquitomarchy-update) un_mosquitomarchy_update ;;
    superfile) un_superfile ;;
    luciole) un_luciole ;;
    strata) un_strata ;;
    flea) un_flea ;;
    zen) un_zen ;;
    jamjamjam-plugin) un_jamjamjam_plugin ;;
    pipewire-settings) un_pipewire_settings ;;
    live-mode) un_live_mode ;;
    levels-guard) un_levels_guard ;;
    mixbay) un_mixbay ;;
    mosquitomarchy) un_mosquitomarchy ;;
    *) err "Unknown module: $id"; return 1 ;;
  esac
  if [[ -f "$SCRIPT_DIR/code/lib/hypr-tui.sh" ]]; then
    bash "$SCRIPT_DIR/code/lib/hypr-tui.sh" verify || warn "Hyprland config needs attention after uninstalling $id"
  fi
  if [[ $pre == ok || $pre == partial ]]; then
    record_excluded "$id"
  fi
  rm -f "$(update_baseline_file "$id" 2>/dev/null || true)" 2>/dev/null || true
  hr
}

uninstall_chooser(){
  info "Selection of the modules to uninstall (Tab/x = check, Enter = validate)"
  local -a selected=()
  if command -v gum >/dev/null; then
    local line
    while IFS= read -r line; do
      [[ -z $line ]] && continue
      selected+=("${line%%:*}")
    done < <(gum choose --no-limit --header "Modules to UNINSTALL (Tab/x = check, Enter = confirm):" "${MODULES[@]}" | cut -d: -f1)
  else
    echo "Available modules:"
    local i=1
    for row in "${MODULES[@]}"; do printf "  %d) %s\n" "$i" "${row#*:}"; i=$((i+1)); done
    echo "  a) Uninstall EVERYTHING"
    echo "  q) Quit"
    read -rp "Numbers to uninstall (e.g.: 1 3 6) : " nums
    if [[ $nums == a ]]; then { for row in "${MODULES[@]}"; do selected+=("${row%%:*}"); done; }
    elif [[ $nums != q ]]; then
      local n
      for n in $nums; do
        row="${MODULES[$((n-1))]:-}"; [[ -n $row ]] && selected+=("${row%%:*}")
      done
    fi
  fi
  [[ ${#selected[@]} == 0 ]] && { warn "Nothing selected."; return 1; }
  echo "Uninstalling: ${selected[*]}"
  read -rp "Confirm? [y/N] " r
  [[ ${r:-n} =~ ^[oOyY] ]] || { warn "Cancelled."; return 1; }
  local id
  for id in "${selected[@]}"; do uninstall_module "$id"; done
  un_shared_menu
}

uninstall_all(){
  info "Uninstalling ALL modules"
  if (( ! PURGE )); then warn "Data (VST/VM/prefixes) kept. Add --purge to delete everything."; fi
  local row
  for row in "${MODULES[@]}"; do uninstall_module "${row%%:*}"; done
  un_shared_menu
}

RESULTS=()
MODULE_FAILURES=0
run_module(){
  local id="$1"; shift
  msg "Module '$id' — running"
  if "$@"; then
    RESULTS+=("$id:ok"); ok "Module $id: completed without error"
    record_update_baseline "$id"
  else
    RESULTS+=("$id:fail")
    MODULE_FAILURES=$((MODULE_FAILURES + 1))
    err "Module $id: ERROR (see messages above)"
  fi
  hr
}

SCRIPTS="$SCRIPT_DIR/code/modules"
APPS_DIR="$SCRIPTS/Apps"
TUIS_DIR="$SCRIPTS/TUIs"
AUDIO_STACK_DIR="$SCRIPTS/mosquito/audio-stack"
AUDIO_PLUGIN_MANAGER_DIR="$AUDIO_STACK_DIR/apm"
BITWIG_DIR="$APPS_DIR/bitwig"
REAPER_DIR="$APPS_DIR/reaper"
VM_DIR="$SCRIPTS/VMs/windows-vm"
MIXBAY_DIR="$AUDIO_STACK_DIR/mixbay"
OMARCHY_VM_DIR="$SCRIPTS/VMs/omarchy-vm"
ABLETON_WIRES_WL_DIR="$APPS_DIR/ableton/wires"
ABLETON_WIRES_X11_DIR="$APPS_DIR/ableton/wires"
ABLETON_NATIVE_DIR="$APPS_DIR/ableton/native"
GUITARPRO_DIR="$APPS_DIR/guitarpro"
DAVINCI_DIR="$APPS_DIR/davinci"
SPEKTRAFILM_DIR="$APPS_DIR/spektrafilm"
HANDBRAKE_DIR="$APPS_DIR/handbrake"
SIGNAL_DIR="$APPS_DIR/signal"
BETTERBIRD_DIR="$APPS_DIR/betterbird"
WHATSAPP_NATIVE_DIR="$APPS_DIR/whatsapp-native"
EXTRACTO_DIR="$APPS_DIR/extracto"
DOUZE_DIR="$APPS_DIR/douze"
TIDAL_DIR="$APPS_DIR/tidal"
MOVE_CONVERTER_DIR="$SCRIPTS/mosquito/move-manager"
BATTERY_DIR="$SCRIPTS/Plugins/battery-management"
BETTER_PIP_DIR="$SCRIPTS/Plugins/better-pip"
REBOOT_WINDOWS_DIR="$SCRIPTS/Plugins/reboot-into-windows"
MEGA_CAFFEINE_DIR="$SCRIPTS/mosquito/mega-caffeine"
TOUCHPAD_DIR="$SCRIPTS/Plugins/touchpad"
MXMASTER_DIR="$SCRIPTS/Plugins/mx-master"
SUPERFILE_DIR="$SCRIPTS/Apps/superfile"
LUCIOLE_DIR="$SCRIPTS/Apps/luciole"
STRATA_DIR="$SCRIPTS/Apps/strata"
FLEA_DIR="$SCRIPTS/Apps/flea"
THEME_DIR="$SCRIPTS/Themes"
THEME_USER_DIR="$HOME/.config/omarchy/themes"
THEME_STOCK_DIR="/usr/share/omarchy/themes"
ZEN_DIR="$SCRIPTS/Apps/zen"
JAMJAMJAM_PLUGIN_DIR="$SCRIPTS/mosquito/jamjamjam"
PIPEWIRE_SETTINGS_DIR="$AUDIO_STACK_DIR/pipewire"
LIVE_MODE_DIR="$AUDIO_STACK_DIR/live-mode"
LEVELS_GUARD_DIR="$AUDIO_STACK_DIR/levels-guard"
AUDIO_STACK_CHILDREN=(audio-plugin-manager mixbay levels-guard live-mode pipewire-settings)

tui_scripts(){
  find "$TUIS_DIR" -maxdepth 1 -type f -name 'setup-*.sh' ! -name 'setup-*-menu.sh' 2>/dev/null | sort
}
tui_header(){ sed -n "s/^# $1: //p" "$2" 2>/dev/null | head -n1; }
tui_pkg(){ tui_header pkg "$1"; }
tui_desc(){ tui_header desc "$1"; }
tui_script_for_pkg(){
  local p="$1" f
  while IFS= read -r f; do
    [[ "$(tui_pkg "$f")" == "$p" ]] && { printf '%s\n' "$f"; return 0; }
  done < <(tui_scripts)
  return 1
}

REQUIRED_LIBS=(gstreamer gst-plugins-base gst-plugins-good)

run_required_libs(){
  msg "Required system libraries (gstreamer + base/good plugins)"
  local missing=() p
  for p in "${REQUIRED_LIBS[@]}"; do
    pkg_has "$p" || missing+=("$p")
  done
  if ((${#missing[@]})); then
    mq_sudo -v || { err "Password required to install: ${missing[*]}"; return 1; }
    mq_sudo pacman -S --needed --noconfirm "${missing[@]}" || {
      err "Installation failed: ${missing[*]}"; return 1; }
    ok "Installed: ${missing[*]}"
  else
    ok "Already present: ${REQUIRED_LIBS[*]}"
  fi
}

run_reaper(){ bash "$REAPER_DIR/setup-reaper.sh"; }

run_audio(){
  bash "$AUDIO_STACK_DIR/setup-audio-stack.sh" $([[ $YES == 1 ]] && echo -y)
}
run_bitwig(){
  if ! compgen -G "$BITWIG_DIR"/bitwig*.deb >/dev/null 2>&1; then
    err "No Bitwig .deb in code/modules/Apps/bitwig/ — this module needs the installer"
    err "supplied by hand. Drop bitwig-studio-*.deb there, then re-run."
    return 1
  fi
  ok "(bitwig) launching setup-bitwig.sh (Bitwig 6.0 Beta 6)"
  bash "$BITWIG_DIR/setup-bitwig.sh" $([[ $YES == 1 ]] && echo -y)
}

un_bitwig(){
  local bw_script="$BITWIG_DIR/setup-bitwig.sh"
  [[ -f $bw_script ]] || { err "bitwig module: $bw_script not found."; return 1; }

  local present=0
  pkg_has bitwig-studio && present=1
  flatpak list 2>/dev/null | grep -q com.bitwig.BitwigStudio && present=1
  [[ -d /opt/bitwig-studio ]] && present=1
  if ((!present)); then
    ok "Bitwig is not installed — nothing to remove."
    return 0
  fi

  info "Uninstalling Bitwig Studio"
  pkg_has bitwig-studio && mq_sudo pacman -R --noconfirm bitwig-studio || true
  mq_sudo dpkg -r bitwig-studio 2>/dev/null || true
  flatpak list 2>/dev/null | grep -q com.bitwig.BitwigStudio \
    && flatpak uninstall --user --assumeyes com.bitwig.BitwigStudio 2>/dev/null || true

  local pat f
  while IFS= read -r pat; do
    pat="${pat# }"; pat="${pat% }"
    [[ -n $pat && $pat != ORPHAN_FILES=\( && $pat != \) ]] || continue
    for f in $pat; do
      [[ -e $f ]] || continue
      mq_sudo rm -rf "$f" 2>/dev/null || warn "Could not remove $f"
    done
  done < <(sed -n '/^ORPHAN_FILES=(/,/^)/p' "$bw_script" | tr -d '"')
  ok "Bitwig removed (package + /opt/bitwig-studio + desktop entries)."
}

run_windows_vm(){ bash "$VM_DIR/setup-windows-vm.sh" $([[ $YES == 1 ]] && echo -y); }
run_omarchy_vm(){
  bash "$OMARCHY_VM_DIR/setup-omarchy-vm.sh" --setup-only $([[ $YES == 1 ]] && echo -y)
}

run_ableton_wires_wl(){
  bash "$ABLETON_WIRES_WL_DIR/setup-ableton-wires.sh" --variant wl $([[ $YES == 1 ]] && echo -y) \
    $([[ ${MOSQUITOMARCHY_UPDATE:-0} == 1 || ${MOSQUITOMARCHY_UPDATE_FLOW:-0} == 1 ]] && echo --update)
}

run_ableton_wires_x11(){
  bash "$ABLETON_WIRES_X11_DIR/setup-ableton-wires.sh" --variant x11 $([[ $YES == 1 ]] && echo -y) \
    $([[ ${MOSQUITOMARCHY_UPDATE:-0} == 1 || ${MOSQUITOMARCHY_UPDATE_FLOW:-0} == 1 ]] && echo --update)
}

run_wires_runtime_update(){
  bash "$ABLETON_WIRES_WL_DIR/setup-ableton-wires.sh" -y --update --runtime-only
}

run_ableton_native(){
  bash "$ABLETON_NATIVE_DIR/setup-ableton-native.sh" $([[ $YES == 1 ]] && echo -y)
}

run_guitarpro(){
  bash "$GUITARPRO_DIR/setup-guitarpro.sh" $([[ $YES == 1 ]] && echo -y)
}

run_davinci(){
  if [[ "${MOSQUITOMARCHY_UPDATE:-0}" == 1 ]]; then
    bash "$DAVINCI_DIR/setup-davinci.sh" -y
  else
    bash "$DAVINCI_DIR/setup-davinci.sh" $([[ $YES == 1 ]] && echo -y)
  fi
  local helper="$HOME/.local/bin/davinci-resolve-storage"
  if [[ -x /opt/resolve/bin/resolve && -x "$helper" ]]; then
    "$helper" ensure --quiet || true
  fi
}

run_spektrafilm(){
  local f found=0
  for f in "$SPEKTRAFILM_DIR"/*.zip; do
    [[ -f $f ]] || continue
    [[ ${f,,} == *spektrafilm* ]] || continue
    found=1; break
  done
  if ((!found)); then
    err "No SpektraFilm zip in code/modules/Apps/spektrafilm/ — this module needs the"
    err "official spektrafilm-OFX-linux.zip (or any version with 'spektrafilm' in its name)."
    return 1
  fi
  bash "$SPEKTRAFILM_DIR/setup-spektrafilm.sh" $([[ $YES == 1 ]] && echo -y)
}

run_ableton_move_converter(){
  bash "$MOVE_CONVERTER_DIR/setup-ableton-move-manager.sh" $([[ $YES == 1 ]] && echo -y)
}

run_handbrake(){
  bash "$HANDBRAKE_DIR/setup-handbrake.sh" $([[ $YES == 1 ]] && echo -y)
}

run_signal(){
  bash "$SIGNAL_DIR/setup-signal.sh" $([[ $YES == 1 ]] && echo -y)
}

run_betterbird(){
  bash "$BETTERBIRD_DIR/setup-betterbird.sh" $([[ $YES == 1 ]] && echo -y)
}

run_whatsapp_native(){
  bash "$WHATSAPP_NATIVE_DIR/setup-whatsapp-native.sh" $([[ $YES == 1 ]] && echo -y)
}

run_douze(){
  local -a args=()
  if [[ ${MOSQUITOMARCHY_UPDATE_FLOW:-0} == 1 ]]; then
    args+=(--update)
  else
    [[ $YES == 1 ]] && args+=(-y)
  fi
  bash "$DOUZE_DIR/setup-douze.sh" "${args[@]}"
}

run_tidal(){
  bash "$TIDAL_DIR/setup-tidal.sh" --install
}
un_tidal(){
  bash "$TIDAL_DIR/setup-tidal.sh" --uninstall || true
}

run_extracto(){
  [[ -f "$EXTRACTO_DIR/setup-extracto.sh" ]] \
    && bash "$EXTRACTO_DIR/setup-extracto.sh" $([[ $YES == 1 ]] && echo -y) \
    || { warn "$EXTRACTO_DIR/setup-extracto.sh not found"; return 1; }
}

run_apps(){
  local f pkg missing=()
  while IFS= read -r f; do
    pkg="$(tui_pkg "$f")"
    [[ -n $pkg ]] || continue
    pkg_has "$pkg" || missing+=("$pkg")
  done < <(tui_scripts)
  local p
  for p in "${missing[@]:-}"; do
    [[ -n $p ]] || continue
    bash "$(tui_script_for_pkg "$p")" -y || return 1
  done
}

PROTECT_OMARCHY_PKGS=(omacut omacalc omawrite)   # Omarchy core utilities, never removed

stock_preinstalls(){
  printf '%s\n' aether cliamp fantasi flowtunes libreoffice-fresh pinta \
                  obsidian omacut monologue omacalc omawrite hype signed
}

stock_preinstall_launchers(){
  local root="${OMARCHY_PATH:-/usr/share/omarchy}" dir region="" region_file
  region_file="${OMARCHY_REGION_FILE:-/etc/omarchy/region}"
  [[ -f $region_file ]] && region="$(<"$region_file")"
  dir="$root/default/regions/${region:-global}/applications"
  [[ -f $dir ]] || dir="$root/default/regions/global/applications"
  [[ -f $dir ]] || return 0
  awk -v apps="$root/applications" '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    {
      name = $0
      sub(/^[[:space:]]+/, "", name)
      sub(/[[:space:]]+$/, "", name)
      exec = ""
      file = apps "/" name ".desktop"
      while ((getline line < file) > 0)
        if (line ~ /^Exec=/) { exec = substr(line, 6); break }
      close(file)
      if (exec ~ /^omarchy-(launch-webapp|webapp-handler|launch-tui|launch-terminal-herdr|games-vibes-launch)/)
        print name
    }' "$dir"
}

stock_preinstall_entries(){
  stock_preinstalls
  local name
  while IFS= read -r name; do
    [[ -n $name ]] && printf 'desktop:%s\n' "$name"
  done < <(stock_preinstall_launchers)
}

preinstall_present(){
  case "$1" in
    desktop:*)
      local file="${XDG_DATA_HOME:-$HOME/.local/share}/applications/${1#desktop:}.desktop" line
      [[ -f $file ]] || return 1
      while IFS= read -r line; do
        case $line in
          Exec=omarchy-launch-webapp*|Exec=omarchy-webapp-handler*|Exec=omarchy-launch-tui*|Exec=omarchy-launch-terminal-herdr*|Exec=omarchy-games-vibes-launch*) return 0 ;;
          Exec=*) return 1 ;;
        esac
      done <"$file"
      return 1 ;;
    *) pkg_has "$1" ;;
  esac
}

preinstall_label(){
  case "$1" in
    desktop:*)         printf '%s' "${1#desktop:}" ;;
    aether)            printf 'Aether' ;;
    cliamp)            printf 'Cliamp' ;;
    fantasi)           printf 'Fantasi' ;;
    flowtunes)         printf 'Flowtunes' ;;
    libreoffice-fresh) printf 'LibreOffice' ;;
    pinta)             printf 'Pinta' ;;
    obsidian)          printf 'Obsidian' ;;
    omacut)            printf 'omarchy-cut' ;;
    monologue)         printf 'Monologue' ;;
    omacalc)           printf 'omarchy-calc' ;;
    omawrite)          printf 'omarchy-write' ;;
    hype)              printf 'Hype' ;;
    signed)            printf 'Signed' ;;
    *)                 printf '%s' "$1" ;;
  esac
}

preinstall_protected(){
  local -a keep=() f
  local name
  while IFS= read -r f; do
    name="$(tui_pkg "$f")"
    [[ -n $name ]] && keep+=("$name")
  done < <(tui_scripts)
  keep+=("${PROTECT_OMARCHY_PKGS[@]}")
  local p q
  for p in "$@"; do
    for q in "${keep[@]:-}"; do [[ $q == "$p" ]] && { printf '%s\n' "$p"; return 0; }; done
  done
  return 1
}

preinstall_removable(){
  preinstall_present "$1" || return 1
  preinstall_protected "$1" >/dev/null 2>&1 && return 1
  return 0
}

preinstalls_removable(){
  local -a all=()
  local p
  while IFS= read -r p; do
    [[ -n $p ]] && all+=("$p")
  done < <(stock_preinstall_entries)
  for p in "${all[@]:-}"; do
    [[ -n $p ]] || continue
    preinstall_removable "$p" && return 0
  done
  return 1
}

run_remove_preinstalls(){
  local -a packages=() launchers=() keep_note=() drop=() p
  local -A asked=() stock=()
  local q
  while IFS= read -r q; do
    [[ -n $q ]] && stock["$q"]=1
  done < <(stock_preinstall_entries)
  if (($#)); then
    for p in "$@"; do asked["$p"]=1; done
  fi
  while read -r p; do
    [[ -n $p ]] || continue
    [[ -n ${stock["$p"]:-} ]] || { warn "not a stock preinstall, ignored: $p"; continue; }
    if preinstall_protected "$p" >/dev/null 2>&1; then
      keep_note+=("$p"); continue
    fi
    if (($#)) && [[ -z ${asked["$p"]:-} ]]; then continue; fi
    preinstall_present "$p" || continue
    drop+=("$p")
    case $p in
      desktop:*) launchers+=("${p#desktop:}") ;;
      *)         packages+=("$p") ;;
    esac
  done < <(stock_preinstall_entries)
  if ((${#drop[@]} == 0)); then
    warn "No stock preinstall to remove (or all protected: ${keep_note[*]:-none})."
    return 0
  fi

  msg "Removing Omarchy preinstalls (stock): ${drop[*]}"
  ((${#keep_note[@]})) && msg "  Kept (your own apps): ${keep_note[*]}"
  local failed=0 name
  if ((${#packages[@]})); then
    mq_sudo pacman -Rns --noconfirm "${packages[@]}" || failed=1
  fi
  if ((${#launchers[@]})); then
    local app_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
    for name in "${launchers[@]}"; do
      rm -f "$app_dir/$name.desktop" || failed=1
    done
    command -v update-desktop-database >/dev/null 2>&1 \
      && update-desktop-database "$app_dir" >/dev/null 2>&1 || true
  fi
  if ((failed)); then
    err "Failed to remove some preinstalls."
    return 1
  fi
  ok "Preinstalls removed: ${drop[*]}"
}

install_preinstalls(){
  local -a packages=() launchers=() p
  local -A stock=() asked=()
  local q
  (($#)) || { warn "install_preinstalls needs the entries to install."; return 1; }
  while IFS= read -r q; do [[ -n $q ]] && stock["$q"]=1; done < <(stock_preinstall_entries)
  for p in "$@"; do asked["$p"]=1; done
  while read -r p; do
    [[ -n $p && -n ${asked["$p"]:-} ]] || continue
    [[ -n ${stock["$p"]:-} ]] || { warn "not a stock preinstall, ignored: $p"; continue; }
    preinstall_present "$p" && continue
    case $p in
      desktop:*) launchers+=("${p#desktop:}") ;;
      *)         packages+=("$p") ;;
    esac
  done < <(stock_preinstall_entries)
  if ((${#packages[@]} == 0 && ${#launchers[@]} == 0)); then
    warn "Nothing to install: those stock preinstalls are already present."
    return 0
  fi
  local failed=0 name
  if ((${#packages[@]})); then
    msg "Installing Omarchy preinstalls (stock): ${packages[*]}"
    mq_sudo pacman -S --needed --noconfirm "${packages[@]}" || failed=1
  fi
  if ((${#launchers[@]})); then
    local root="${OMARCHY_PATH:-/usr/share/omarchy}" src
    local app_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
    mkdir -p "$app_dir"
    for name in "${launchers[@]}"; do
      src="$root/applications/$name.desktop"
      if [[ -f $src ]]; then cp -f "$src" "$app_dir/$name.desktop" || failed=1
      else warn "launcher not in this Omarchy install: $name"; failed=1; fi
    done
    command -v update-desktop-database >/dev/null 2>&1 \
      && update-desktop-database "$app_dir" >/dev/null 2>&1 || true
  fi
  ((failed)) && { err "Failed to install some preinstalls."; return 1; }
  ok "Preinstalls installed: ${packages[*]:-}${packages[*]:+ }${launchers[*]:-}"
}

run_battery_management(){ bash "$BATTERY_DIR/setup-battery-management.sh"; }
run_omaskpinpass(){ bash "$SCRIPTS/Plugins/omaskpinpass/setup-omaskpinpass.sh"; }
ensure_shell_plugin(){
  local id="$1" url="$2"
  if omarchy plugin list --json 2>/dev/null | jq -e --arg id "$id" '.[] | select(.id == $id)' >/dev/null; then
    omarchy plugin enable "$id" >/dev/null
  else
    omarchy plugin add "$url" --enable --yes
  fi
}
run_downloads(){ bash "$SCRIPTS/Plugins/omarchy-downloads/setup-omarchy-downloads.sh"; }
run_taskq(){ ensure_shell_plugin sendaljpt.taskq https://github.com/sendaljpt/taskq.git; }
run_process_killer(){ ensure_shell_plugin io.github.beresn.process-killer https://github.com/BeresN/omarchy-process-killer.git; }
run_better_pip(){ bash "$BETTER_PIP_DIR/setup-better-pip.sh"; }
run_reboot_windows(){ bash "$REBOOT_WINDOWS_DIR/setup-reboot-into-windows.sh"; }
run_mega_caffeine(){ bash "$MEGA_CAFFEINE_DIR/setup-mega-caffeine.sh"; }
run_achraf67(){ bash "$THEME_DIR/create-theme.sh" --apply "$THEME_DIR/Wallpapers/achraf67.png"; }
run_touchpad(){ bash "$TOUCHPAD_DIR/touchpad.sh" $([[ $YES == 1 ]] && echo -y); }
run_superfile(){ bash "$SUPERFILE_DIR/setup-superfile.sh" $([[ $YES == 1 ]] && echo -y); }
run_luciole(){ bash "$LUCIOLE_DIR/setup-luciole.sh" $([[ $YES == 1 ]] && echo -y); }
run_strata(){ bash "$STRATA_DIR/setup-strata.sh" $([[ $YES == 1 ]] && echo -y); }
run_flea(){ bash "$FLEA_DIR/setup-flea.sh" $([[ $YES == 1 ]] && echo -y); }
run_zen(){ bash "$ZEN_DIR/setup-zen.sh" $([[ $YES == 1 ]] && echo -y); }
run_mx_master(){ bash "$MXMASTER_DIR/mx-master.sh" $([[ $YES == 1 ]] && echo -y); }
run_keepassxc(){
  bash "$SCRIPTS/Apps/keepassxc/setup-keepassxc-integration.sh" $([[ $YES == 1 ]] && echo -y)
}

run_keybindings(){
  local changed=0
  kb_load_ours
  if [[ -n ${KB_OURS["SUPER + SHIFT + E"]+x} ]]; then
    kb_remove "SUPER + SHIFT + E"
    changed=1
  fi
  kb_ensure "SUPER + ALT + M" "mosquitOmarchy" "$HOME/.local/bin/mosquitomarchy" cmd
  if (( KB_CHANGED )); then changed=1; fi
  if (( changed )); then
    kb_reload || true
  fi
  ok "Keybindings module ready — manage bindings from the TUI's Keybindings screen."
}
run_mosquitomarchy_update(){
  bash "$SCRIPTS/mosquitomarchy tui/update/setup-mosquitomarchy-update.sh" $([[ $YES == 1 ]] && echo -y)
}
st_pipewire_settings(){
  local plug="$HOME/.config/omarchy/plugins/mosquito.pipewire"
  [[ -x "$BIN_DIR/mosquitomarchy-pipewire-settings" ]] || { echo missing; return; }
  if [[ -d "$plug" && -f "$plug/manifest.json" ]] \
     && [[ -f "$HOME/.config/omarchy/shell.json" ]] \
     && grep -q '"mosquito.pipewire"' "$HOME/.config/omarchy/shell.json"; then
    echo ok
  else
    echo partial
  fi
}
run_pipewire_settings(){
  if [[ -f "$PIPEWIRE_SETTINGS_DIR/setup-pipewire-settings.sh" ]]; then
    bash "$PIPEWIRE_SETTINGS_DIR/setup-pipewire-settings.sh" -y
  else
    err "setup-pipewire-settings.sh not found in $PIPEWIRE_SETTINGS_DIR"
    return 1
  fi
}
un_pipewire_settings(){
  info "Uninstalling the PipeWire Settings plugin"
  if [[ -f "$PIPEWIRE_SETTINGS_DIR/setup-pipewire-settings.sh" ]]; then
    bash "$PIPEWIRE_SETTINGS_DIR/setup-pipewire-settings.sh" --remove \
      || warn "setup-pipewire-settings.sh --remove reported a problem"
  else
    warn "setup-pipewire-settings.sh not found — cleaning up directly."
    rm -rf "$HOME/.config/omarchy/plugins/mosquito.pipewire"
    rm -f "$BIN_DIR/mosquitomarchy-pipewire-settings"
  fi
}

run_jamjamjam_plugin(){
  bash "$JAMJAMJAM_PLUGIN_DIR/setup-jamjamjam-plugin.sh"
}

run_levels_guard(){
  bash "$LEVELS_GUARD_DIR/setup-levels-guard.sh" $([[ $YES == 1 ]] && echo -y)
}

run_live_mode(){
  bash "$LIVE_MODE_DIR/setup-live-mode.sh" $([[ $YES == 1 ]] && echo -y)
}

run_mixbay(){
  bash "$MIXBAY_DIR/setup-mosquitomixbay.sh" $([[ $YES == 1 ]] && echo -y)
}

run_mosquitomarchy(){
  bash "$SCRIPT_DIR/code/main tui/install-tui.sh" -y
  bash "$SCRIPT_DIR/code/main tui/mosquitomarchy-actions" add-shortcut
}

un_mosquitomarchy(){
  bash "$SCRIPT_DIR/code/main tui/install-tui.sh" --remove
  un_mosquitomarchy_update
}

final_report(){
  [[ -n ${MOSQUITOMARCHY_TUI:-} ]] && return 0
  hr; msg "FINAL REPORT"
  local r fails=0 total=0
  for r in "${RESULTS[@]:-}"; do
    [[ -z $r ]] && continue
    total=$((total+1))
    if [[ $r == *:ok ]]; then printf " ${G}✓${N} %s\n" "${r%:ok}"
    else printf " ${R}✗${N} %s\n" "${r%:fail}"; fails=$((fails+1)); fi
  done
  ((total == 0)) && warn "No module selected — nothing was executed."
  hr
  if ((fails == 0)); then
    ok "Everything ran fine."
  else
    err "$fails module(s) failed — rerun ./mosquitomarchy-setup.sh to resume where it gets stuck."
  fi
  echo ""
  msg "Left to do by hand (depending on the installed modules):"
  echo " • The Windows VM itself: omarchy-windows-vm install (long download)."
  echo " • The Omarchy VM itself: install Omarchy from the ISO, then mark the install done (omarchy-vm-tui)."
  echo " • iLok-type plugin licenses: separate Wine (Linux) / VM activation."
  echo " • Rerun './code/modules/mosquito/audio-stack/apm/setup-yabridge.sh --tweaks' after each new VST plugin."
  echo " • Re-login required if the realtime group was just joined."
  echo " • Ableton Linux: first setup in Live — Settings > Audio > Device PipeASIO."
  echo " • Bitwig 6.0 Beta 6: license via the app at first launch."
  echo " • DaVinci Resolve: Studio activation at first launch (file/dongle);"
  echo "     free version → H.264/H.265/AAC are not native: transcode to DNxHR/PCM."
  hr
}

exec_modules(){
  migrate_legacy_config_markers
  mq_sudo_prime >/dev/null 2>&1 || true
  local id
  for id in "${SELECTED[@]:-}"; do
    case $id in
      reaper)  run_module reaper run_reaper ;;
      audio)   run_module audio run_audio ;;
      audio-plugin-manager) run_module audio-plugin-manager bash "$AUDIO_PLUGIN_MANAGER_DIR/setup-audio-plugin-manager.sh" $([[ $YES == 1 ]] && echo -y) ;;
      bitwig)  run_module bitwig run_bitwig ;;
      windows-vm) run_module windows-vm run_windows_vm ;;
      omarchy-vm) run_module omarchy-vm run_omarchy_vm ;;
      ableton-wires-wl) run_module ableton-wires-wl run_ableton_wires_wl ;;
      ableton-wires-x11) run_module ableton-wires-x11 run_ableton_wires_x11 ;;
      wires-runtime) run_module wires-runtime run_wires_runtime_update ;;
      ableton-native) run_module ableton-native run_ableton_native ;;
      guitarpro) run_module guitarpro run_guitarpro ;;
      davinci-resolve) run_module davinci-resolve run_davinci ;;
      spektrafilm) run_module spektrafilm run_spektrafilm ;;
      ableton-move-manager) run_module ableton-move-manager run_ableton_move_converter ;;
      handbrake) run_module handbrake run_handbrake ;;
      signal) run_module signal run_signal ;;
      betterbird) run_module betterbird run_betterbird ;;
      whatsapp-native) run_module whatsapp-native run_whatsapp_native ;;
      extracto) run_module extracto run_extracto ;;
      douze) run_module douze run_douze ;;
      tidal) run_module tidal run_tidal ;;
      apps) run_module apps run_apps ;;
      remove-ai) run_module remove-ai run_restore_ai ;;
      battery-management|battery) run_module battery-management run_battery_management ;;
      omaskpinpass) run_module omaskpinpass run_omaskpinpass ;;
      downloads) run_module downloads run_downloads ;;
      taskq) run_module taskq run_taskq ;;
      process-killer) run_module process-killer run_process_killer ;;
      better-pip) run_module better-pip run_better_pip ;;
      reboot-into-windows) run_module reboot-into-windows run_reboot_windows ;;
      mega-caffeine) run_module mega-caffeine run_mega_caffeine ;;
      achraf67) run_module achraf67 run_achraf67 ;;
      touchpad) run_module touchpad run_touchpad ;;
      mx-master) run_module mx-master run_mx_master ;;
      keepassxc) run_module keepassxc run_keepassxc ;;
      keybindings) run_module keybindings run_keybindings ;;
      mosquitomarchy-update) run_module mosquitomarchy-update run_mosquitomarchy_update ;;
      superfile) run_module superfile run_superfile ;;
      luciole) run_module luciole run_luciole ;;
      strata) run_module strata run_strata ;;
      flea) run_module flea run_flea ;;
      zen) run_module zen run_zen ;;
      jamjamjam-plugin) run_module jamjamjam-plugin run_jamjamjam_plugin ;;
      pipewire-settings) run_module pipewire-settings run_pipewire_settings ;;
      live-mode) run_module live-mode run_live_mode ;;
      levels-guard) run_module levels-guard run_levels_guard ;;
      mixbay) run_module mixbay run_mixbay ;;
      mosquitomarchy) run_module mosquitomarchy run_mosquitomarchy ;;
      pocket)
        warn "Module '$id' was removed from mosquitOmarchy — skipped."
        ;;
      *)
        MODULE_FAILURES=$((MODULE_FAILURES + 1))
        err "Unknown module: $id — nothing was installed."
        ;;
    esac
  done
  if [[ ${MOSQUITOMARCHY_UPDATE_FLOW:-0} == 1 || ${MOSQUITOMARCHY_UPDATE:-0} == 1 ]]; then
    run_addons --reinstall
  fi
}


CATEGORIES=(
  "apps|Apps|reaper bitwig ableton-native ableton-wires-wl ableton-wires-x11 guitarpro davinci-resolve spektrafilm extracto douze tidal handbrake signal betterbird whatsapp-native superfile luciole strata flea zen keepassxc"
  "tuis|TUIs|"
  "plugins|Plugins|battery-management omaskpinpass downloads taskq process-killer better-pip reboot-into-windows touchpad mx-master"
  "fixes|Fixes|"
  "tweaks|Tweaks|"
  "mosquito|mosquito|"
  "lame|lame language models (ai..)|remove-ai"
  "themes|Themes|achraf67"
  "vms|VMs|windows-vm omarchy-vm"
)

launcher_multiselect(){
  local header="$1" preselect="${2:-}"; shift 2
  local -a labels=("$@")
  if [[ -z ${LAUNCHER_NUMERIC:-} ]] && command -v gum >/dev/null 2>&1; then
    local -a sel=()
    [[ -n $preselect ]] && sel=(--selected "$preselect")
    gum choose --no-limit --header "$header" "${sel[@]}" \
      --cursor-prefix "[ ] " --selected-prefix "[x] " --unselected-prefix "[ ] " "${labels[@]}"
  else
    echo >&2
    echo "$header" >&2
    local i=1 l
    for l in "${labels[@]}"; do printf '  %2d) [ ] %s\n' "$i" "$l" >&2; i=$((i+1)); done
    local n n2
    read -rp "Numbers to select (space-separated, empty = none): " n >&2 || n=""
    for n2 in $n; do
      [[ "$n2" =~ ^[0-9]+$ ]] && ((n2 >= 1 && n2 <= ${#labels[@]})) && printf '%s\n' "${labels[$((n2-1))]}"
    done
  fi
}

git_checkout_behind(){
  local dir="$1"
  [[ -d "$dir/.git" ]] || return 1
  command -v git >/dev/null 2>&1 || return 1
  timeout 10 git -C "$dir" fetch --quiet origin 2>/dev/null || return 1
  local head up
  head="$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)"
  up="$(git -C "$dir" rev-parse '@{u}' 2>/dev/null || true)"
  [[ -n $head && -n $up && $head != "$up" ]]
}

launcher_update(){
  hr; msg "Update — what this does"
  echo "  1. Checks GitHub for a newer version of the scripts (owner mode: update"
  echo "     as fast as possible; any user may self-update in an emergency)."
  echo "  2. Detects which INSTALLED modules actually changed, then lets you"
  echo "     multi-select the ones to re-apply (idempotent)."
  echo "  3. Installs nothing new and never wipes your local files."
  local old_head="" new_head=""
  [[ -d "$REPO_DIR/.git" ]] && old_head="$(git -C "$REPO_DIR" rev-parse HEAD 2>/dev/null || true)"
  check_repo_update
  [[ -d "$REPO_DIR/.git" ]] && new_head="$(git -C "$REPO_DIR" rev-parse HEAD 2>/dev/null || true)"

  local -a changed=()
  if [[ -n $old_head && -n $new_head && $old_head != "$new_head" ]]; then
    mapfile -t changed < <(git -C "$REPO_DIR" diff --name-only "$old_head" "$new_head" 2>/dev/null)
  fi
  mapfile -t -O "${#changed[@]}" changed < <(
    git -C "$REPO_DIR" diff --name-only HEAD 2>/dev/null
    git -C "$REPO_DIR" diff --name-only --cached 2>/dev/null
  )

  load_excluded; apply_includes
  local -A cand=()
  local row id state p m
  for row in "${MODULES[@]}"; do
    id="${row%%:*}"
    is_excluded "$id" && continue
    state="$(module_state "$id")"
    [[ $state == ok || $state == partial ]] || continue
    for p in "${changed[@]:-}"; do
      [[ -z $p ]] && continue
      m="$(module_of_path "$p")"
      [[ $m == "$id" ]] && { cand[$id]=1; break; }
    done
  done

  local -a ids=()
  for row in "${MODULES[@]}"; do
    id="${row%%:*}"; [[ -n ${cand[$id]:-} ]] && ids+=("$id")
  done

  local douze_state; douze_state="$(module_state douze 2>/dev/null || true)"
  if [[ $douze_state == ok || $douze_state == partial ]] \
     && [[ ${ids[*]:-} != *"douze"* ]]; then
    if git_checkout_behind "$HOME/.local/share/douze" \
       || git_checkout_behind "$HOME/.config/omarchy/plugins/fenrirrhogar.omarchy360"; then
      ids+=("douze")
    fi
  fi

  if ((${#ids[@]} == 0)); then
    ok "Everything is up to date — no applicable update for the installed modules."
    return 0
  fi
  hr; msg "Applicable updates — installed modules whose scripts changed: ${ids[*]}"
  SELECTED=()
  local -a picked=() pp
  mapfile -t picked < <(launcher_multiselect "Updates to apply (Tab/x = toggle, Enter = apply):" "*" "${ids[@]}")
  for pp in "${picked[@]}"; do [[ -n $pp ]] && SELECTED+=("$pp"); done
  ((${#SELECTED[@]})) || { ok "Nothing selected — no update applied."; return 0; }
  hr; ok "Applying ${#SELECTED[@]} update(s)…"
  local MOSQUITOMARCHY_UPDATE_FLOW=1
  exec_modules
  final_report
}


category_items(){ # catid -> echo the space-separated module ids of that category
  local c f
  for c in "${CATEGORIES[@]}"; do
    [[ "${c%%|*}" == "$1" ]] || continue
    f="${c#*|}"; printf '%s' "${f#*|}"
    return 0
  done
}

module_category(){ # module id -> category id
  case "$1" in
    achraf67) echo user; return 0 ;;
    ableton-move-manager|audio|audio-plugin-manager|levels-guard|jamjamjam-plugin|mega-caffeine|live-mode|mixbay|pipewire-settings) echo mosquito; return 0 ;;
    mosquitomarchy|mosquitomarchy-update) echo mosquito; return 0 ;;
    apps) echo apps; return 0 ;;
  esac
  local c
  for c in "${CATEGORIES[@]}"; do
    [[ "${c%%|*}" == fixes || "${c%%|*}" == tweaks || "${c%%|*}" == menu ]] && continue
    case " $(category_items "${c%%|*}") " in
      *" $1 "*) printf '%s' "${c%%|*}"; return 0 ;;
    esac
  done
}

module_desc_into(){
  local row
  if [[ "$1" == remove-ai ]]; then
    if [[ ${TREE_MODE:-setup} == uninstall ]]; then MODULE_DESC="remove omarchy's agentic stuff (agents, AI-diag toasts; Setup restores)"; else MODULE_DESC="bring back omarchy's agentic stuff (re-enable the Agents plugin, the AI-diagnosis toasts)"; fi
    return 0
  fi
  MODULE_DESC=""
  for row in "${MODULES[@]}"; do
    [[ "${row%%:*}" == "$1" ]] && { MODULE_DESC="${row#*:}"; return 0; }
  done
  case $1 in
    audio-plugin-manager) MODULE_DESC="mosquito Audio Plugin Manager (TUI + actions) + shared audio core" ;;
    theme)                MODULE_DESC="Create an Omarchy theme from an image in theme/Wallpapers/" ;;
  esac
  return 0
}

module_desc(){ # module / pseudo id -> short description
  local row
  if [[ "$1" == remove-ai ]]; then
    if [[ ${TREE_MODE:-setup} == uninstall ]]; then printf "remove omarchy's agentic stuff (agents, AI-diag toasts; Setup restores)"; else printf "bring back omarchy's agentic stuff (re-enable the Agents plugin, the AI-diagnosis toasts)"; fi
    return 0
  fi
  for row in "${MODULES[@]}"; do
    [[ "${row%%:*}" == "$1" ]] && { printf '%s' "${row#*:}"; return 0; }
  done
  case $1 in
    audio-plugin-manager) printf '%s' "mosquito Audio Plugin Manager (TUI + actions) + shared audio core" ;;
    theme)                printf '%s' "Create an Omarchy theme from an image in theme/Wallpapers/" ;;
  esac
}

split_name_desc(){
  local fallback="$1" text="$2" head
  if [[ $text == *" — "* ]]; then
    head="${text%% — *}"
    CAND_NAME="$head"
    CAND_DESC="${text#* — }"
  else
    CAND_NAME="$text"
    CAND_DESC=""
  fi
  [[ -n $CAND_NAME ]] || CAND_NAME="$fallback"
  if [[ $CAND_DESC == "$CAND_NAME"* && ${#CAND_NAME} -lt ${#CAND_DESC} ]]; then
    CAND_DESC="${CAND_DESC:${#CAND_NAME}}"
    CAND_DESC="${CAND_DESC# — }"
  fi
}

category_candidates(){ # catid -> CAND_KEYS (to run) + CAND_LABELS (to display)
  CAND_KEYS=(); CAND_LABELS=()
  local cat="$1" id items e name line kind
  case $cat in
    tuis)
      local f pkg desc
      while IFS= read -r f; do
        pkg="$(tui_pkg "$f")"; [[ -n $pkg ]] || continue
        desc="$(tui_desc "$f")"
        split_name_desc "$pkg" "${desc:-$pkg}"
        CAND_KEYS+=("TUI $pkg")
        if [[ -n $CAND_DESC ]]; then CAND_LABELS+=("$CAND_NAME  —  $CAND_DESC"); else CAND_LABELS+=("$CAND_NAME"); fi
      done < <(tui_scripts)
      ;;
    mosquito)
      CAND_KEYS+=("ableton-move-manager")
      CAND_LABELS+=("mosquito-move-manager  —  $(module_desc ableton-move-manager)")
      CAND_KEYS+=("audio-plugin-manager")
      CAND_LABELS+=("mosquito-audio-plugin-manager  —  $(module_desc audio-plugin-manager)")
      CAND_KEYS+=("levels-guard")
      CAND_LABELS+=("mosquito-levels-guard  —  $(module_desc levels-guard)")
      CAND_KEYS+=("jamjamjam-plugin")
      CAND_LABELS+=("mosquito-jamjamjam  —  $(module_desc jamjamjam-plugin)")
      CAND_KEYS+=("pipewire-settings")
      CAND_LABELS+=("mosquito-pipewire  —  $(module_desc pipewire-settings)")
      CAND_KEYS+=("mega-caffeine")
      CAND_LABELS+=("mosquito-mega-caffeine  —  $(module_desc mega-caffeine)")
      CAND_KEYS+=("live-mode")
      CAND_LABELS+=("mosquito-live-mode  —  $(module_desc live-mode)")
      CAND_KEYS+=("mixbay")
      CAND_LABELS+=("mosquito-mixbay  —  $(module_desc mixbay)")
      CAND_KEYS+=("mosquitomarchy")
      CAND_LABELS+=("mosquitomarchy  —  $(module_desc mosquitomarchy)")
      ;;
    *)
      items="$(category_items "$cat")"
      for id in $items; do
        CAND_KEYS+=("$id")
        if [[ $id == remove-ai ]]; then
          CAND_LABELS+=("$id  —  bring back omarchy's agentic stuff (re-enables omarchy.agents and the AI-diag toasts)")
        else
          module_desc_into "$id"
          CAND_LABELS+=("$id  —  $MODULE_DESC")
        fi
      done
      ;;
  esac
}

category_run(){ # catid -> run only the CATEGORY_SELECTED items
  local cat="$1" k
  case $cat in
    defaults)
      local rc=0 n src dest
      for k in "${CATEGORY_SELECTED[@]:-}"; do
        n="${k#stocktheme:}"
        src="$THEME_STOCK_DIR/$n"
        dest="$THEME_USER_DIR/$n"
        if [[ ! -d $src ]]; then
          err "Stock theme '$n' not found in $THEME_STOCK_DIR"; rc=1; continue
        fi
        if [[ -e $dest || -L $dest ]]; then
          ok "Stock theme '$n' already present."
          continue
        fi
        if cp -r "$src" "$dest"; then ok "Stock theme '$n' restored."; else
          MODULE_FAILURES=$((MODULE_FAILURES + 1)); err "Could not restore stock theme '$n'."; rc=1
        fi
      done
      ((rc == 0)) || MODULE_FAILURES=$((MODULE_FAILURES + 1))
      ;;
    tuis)
      local script rc=0
      for k in "${CATEGORY_SELECTED[@]:-}"; do
        [[ $k == TUI\ * ]] || continue
        local pkg="${k#TUI }"; pkg="${pkg%%|*}"
        script="$(tui_script_for_pkg "$pkg")"
        [[ -n $script ]] || { err "No setup script for $pkg."; rc=1; continue; }
        bash "$script" -y || rc=1
      done
      ((rc == 0)) || MODULE_FAILURES=$((MODULE_FAILURES + 1))
      ;;
    mosquito)
      load_excluded
      apply_includes
      RESULTS=()
      SELECTED=()
      local skipped=0
      for k in "${CATEGORY_SELECTED[@]}"; do
        case $k in
          audio)
            run_module audio bash "$AUDIO_STACK_DIR/setup-audio-stack.sh" $([[ $YES == 1 ]] && echo -y) ;;
          audio-plugin-manager)
            run_module audio-plugin-manager bash "$AUDIO_PLUGIN_MANAGER_DIR/setup-audio-plugin-manager.sh" $([[ $YES == 1 ]] && echo -y) ;;
          levels-guard)
            run_module levels-guard bash "$LEVELS_GUARD_DIR/setup-levels-guard.sh" $([[ $YES == 1 ]] && echo -y) ;;
          *)
            if skip_excluded "$k"; then
              warn "Module '$k' was uninstalled by you — skipped (re-offer with --include=$k)."
              skipped=$((skipped + 1))
            else
              SELECTED+=("$k")
            fi
            ;;
        esac
      done
      if ((${#CATEGORY_SELECTED[@]})) && ((${#SELECTED[@]} == 0)) && ((skipped > 0)); then
        MODULE_FAILURES=$((MODULE_FAILURES + 1))
        err "Nothing installed for '$cat': every selected item was uninstalled by you (re-offer with --include=<module>)."
      fi
      ((${#SELECTED[@]})) && exec_modules
      final_report
      ;;
    *)
      load_excluded
      apply_includes
      RESULTS=()
      SELECTED=()
      skipped=0
      for k in "${CATEGORY_SELECTED[@]}"; do
        if [[ $k == TUI\ * ]]; then
          local tpkg="${k#TUI }"; tpkg="${tpkg%%|*}"
          local tscript; tscript="$(tui_script_for_pkg "$tpkg")"
          if [[ -n $tscript ]] && bash "$tscript" -y; then
            ok "TUI '$tpkg' installed."
          else
            MODULE_FAILURES=$((MODULE_FAILURES + 1))
            err "TUI '$tpkg' install failed."
          fi
          continue
        fi
        if skip_excluded "$k"; then
          warn "Module '$k' was uninstalled by you — skipped (re-offer with --include=$k)."
          skipped=$((skipped + 1))
          continue
        fi
        SELECTED+=("$k")
      done
      if ((${#CATEGORY_SELECTED[@]})) && ((${#SELECTED[@]} == 0)) && ((skipped > 0)); then
        MODULE_FAILURES=$((MODULE_FAILURES + 1))
        err "Nothing installed for '$cat': every selected item was uninstalled by you (re-offer with --include=<module>)."
      fi
      ((${#SELECTED[@]})) && exec_modules
      final_report
      ;;
  esac
}

main(){
  migrate_legacy_config_markers
  if [[ -z $MODE && $STATUS_ONLY == 0 && $UNINSTALL_DELEGATE == 0 && $YES == 0 ]]; then
    if [[ ! -t 0 || ! -t 1 ]]; then
      err "Not attached to a terminal — the interactive TUI needs one."
      err "For the unattended path use:  $0 -y"
      exit 1
    fi
    TUI="$BIN_DIR/mosquitomarchy-tui"
    if [[ ! -x $TUI ]]; then
      msg "First run here — building the mosquitOmarchy TUI from the sources in this repo."
      ensure_mosquitomarchy_tui || true
    fi
    if [[ ! -x $TUI ]]; then
      err "The mosquitOmarchy TUI could not be built, and it is the only interface."
      err "It needs the Go toolchain:  sudo pacman -S go   (or: mise use go@latest)"
      err "Then re-run, or build it on its own with:"
      err "  $MOSQUITOMARCHY_APP_DIR/install-tui.sh -y"
      exit 1
    fi
    exec "$TUI"
  fi
  case $MODE in
    backup) do_backup; exit $? ;;
    list)   list_backups; exit 0 ;;
    restore) restore_flow; exit $? ;;
    update-repo)
      if [[ -d "$REPO_DIR/.git" ]] && command -v git >/dev/null 2>&1; then
        update_repo_ff && run_addons --reinstall
      else
        err "No git repo at $REPO_DIR (or git missing) — nothing to update."
        exit 1
      fi
      exit $? ;;
  esac

  msg "mosquitomarchy-setup — Personal scripts for configuring Omarchy (Arch/Hyprland) oriented toward audio production (REAPER, Bitwig, Windows VST, local AI). All scripts are idempotent: safe to re-run on an already-configured machine."
  status_report

  if ((STATUS_ONLY)); then exit 0; fi

  check_repo_update

  if ((UNINSTALL_DELEGATE)); then
    hr; msg "Per-module uninstall"
    if ((YES)); then
      uninstall_all
      exit 0
    fi
    uninstall_chooser || true
    exit 0
  fi

  ((YES)) && install_menu_entry

  ((${SKIP_LIBS:-0})) || run_required_libs

  if ((${#FIXES[@]})); then
    ok "(auto) all quick fixes"
    FIXES_SELECTED=()
    local fx
    for fx in "${FIXES[@]}"; do FIXES_SELECTED+=("${fx%%:*}"); done
    run_fixes || true
    echo ""
  fi

  if existing_config; then
    ok "(auto) backup of the existing config"
    do_backup
  else
    ok "Fresh installation — nothing to back up."
  fi
  echo ""

  if preinstalls_removable; then
    warn "(auto) Omarchy preinstalls NOT removed (safe behavior) — use the TUI's Uninstall screen."
  fi

  SELECTED=()
  load_excluded
  apply_includes
  local row id state
  for row in "${MODULES[@]}"; do
    id="${row%%:*}"; state="$(module_state "$id")"
    [[ $state == na ]] && continue
    if is_excluded "$id"; then
      local ast; ast="$(module_state "$id" 2>/dev/null || true)"; ast="${ast%%:*}"
      if [[ $ast != ok && $ast != partial ]]; then
        warn "(auto) module '$id' excluded (you uninstalled it) — skipped."
      fi
      continue
    fi
    if [[ $state == ok ]]; then
      ((UPDATE_OK)) && SELECTED+=("$id")
      continue
    fi
    SELECTED+=("$id")
  done
  if ((${#SELECTED[@]})); then ok "(auto) modules: ${SELECTED[*]}"
  else warn "Nothing selected — everything is up to date."; fi
  ((${#SELECTED[@]})) || { warn "Nothing selected."; exit 0; }
  echo ""

  ((UPDATE_OK)) && export MOSQUITOMARCHY_UPDATE=1
  exec_modules


  ensure_dialog_rules
  final_report
  status_report || true
  return 0
}

if (( ! LIB_ONLY )) ; then
  main "$@" || exit $?
fi

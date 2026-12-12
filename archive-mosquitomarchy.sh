#!/usr/bin/env bash
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/code/lib/gui-run.bash"  # gui-run: reopen in a terminal when launched from a file manager — the prompt needs one
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$SCRIPT_DIR"
PROJECT_NAME="mosquitomarchy"
OUT_DIR="${OMARCHY_ARCHIVE_OUT:-$HOME}"
KEY_DIR="${MIXBAY_KEY_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mosquitomixbay/keys}"
KDRIVE_KEY_DIR="${MOSQUITOMIXBAY_KDRIVE_DIR:-$HOME/kDrive/mosquitomixbay/keys}"
ARCHIVE_EXTRA=""

G='\033[1;32m'; B='\033[1;34m'; Y='\033[1;33m'; R='\033[1;31m'; N='\033[0m'
msg(){ printf "${B}==>${N} %s\n" "$*"; }
ok(){ printf " ${G}✓${N} %s\n" "$*"; }
warn(){ printf " ${Y}!${N} %s\n" "$*"; }
err(){ printf " ${R}✗${N} %s\n" "$*" >&2; }
hr(){ printf '%.0s─' {1..72}; echo; }

LIST_ONLY=0 YES=0
LOGS=""
ARCHIVE_INSTALLERS=""
ARCHIVE_BACKUPS=""
ARCHIVE_INTEGRATIONS=""
ARCHIVE_TYPE=""
for a in "$@"; do case "$a" in
  -y|--yes) YES=1 ;;                # -y takes the defaults (source type)
  --list|--dry-run) LIST_ONLY=1 ;;
  --out=*) OUT_DIR="${a#*=}" ;;
  --type=*) ARCHIVE_TYPE="${a#*=}" ;;
  --logs) LOGS=1 ;;
  --no-logs) LOGS=0 ;;
  --installers) ARCHIVE_INSTALLERS=1 ;;
  --no-installers) ARCHIVE_INSTALLERS=0 ;;
  --backups) ARCHIVE_BACKUPS=1 ;;
  --no-backups) ARCHIVE_BACKUPS=0 ;;
  --integrations) ARCHIVE_INTEGRATIONS=1 ;;
  --no-integrations) ARCHIVE_INTEGRATIONS=0 ;;
  -h|--help) sed -n '2,78p' "$0"; exit 0 ;;
  *) err "Unknown option: $a (supported: -y --list --out=DIR --type=TYPE --logs --no-logs --installers --no-installers --backups --no-backups --integrations --no-integrations)"; exit 1 ;;
esac; done
case "$ARCHIVE_TYPE" in
  ""|complete|source) ;;
  *) err "Unknown archive type: $ARCHIVE_TYPE (supported: complete, source)"; exit 1 ;;
esac

human(){ numfmt --to=iec --suffix=B "${1:-0}" 2>/dev/null || printf '%sB' "${1:-0}"; }

file_bytes(){
  (( $# )) || { echo 0; return; }
  printf '%s\0' "$@" | xargs -0 -r stat -c%s -- | awk '{s+=$1} END {print s+0}'
}

space_available(){
  local target="$OUT_DIR"
  while [[ ! -d $target && $target != / ]]; do target="$(dirname "$target")"; done
  df -Pk -- "$target" | awk 'NR==2 {print $4 * 1024}'
}

progress_stream(){
  python3 -c '
import sys
total = int(sys.argv[1])
done = 0
tty = sys.stderr.isatty()
width = 32
def draw(pct):
    filled = width * pct // 100
    sys.stderr.write("\rArchive: [%s%s] %3d%%" % ("#" * filled, "-" * (width - filled), pct))
    sys.stderr.flush()
try:
    while True:
        chunk = sys.stdin.buffer.read(1024 * 1024)
        if not chunk:
            break
        sys.stdout.buffer.write(chunk)
        done += len(chunk)
        if tty:
            draw(min(99, done * 100 // max(total, 1)))
    sys.stdout.buffer.flush()
except BrokenPipeError:
    sys.exit(1)
if tty:
    draw(100)
    sys.stderr.write("\n")
' "$1"
}

FORBIDDEN_PATTERNS=(
  '*/PATCH/*'
  '*/PATCH'
  '*/.local/*'
  '*/.local'
  '*Passwords.kdbx'
  '*/pkglist.txt'
  '*/aurlist.txt'
  '*/apps.selected'
  '*.tar.gz'
  '*.tar.gz.gpg'
)

collect_tracked(){
  git -C "$ROOT" ls-files -z \
     | grep -zvE '(^|/)PATCH(/|$)|(^|/)\.local(/|$)|(^|/)(Passwords\.kdbx|pkglist\.txt|aurlist\.txt|apps\.selected)$|\.tar\.gz(\.gpg)?$|\.log$'
}
collect(){
  collect_tracked
}

collect_complete(){
  local exclude='(^|/)\.git(/|$)|(^|/)PATCH(/|$)|(^|/)\.local(/|$)|(^|/)\.archive-keys(/|$)|(^|/)(Passwords\.kdbx|pkglist\.txt|aurlist\.txt|apps\.selected)$|\.tar\.gz(\.gpg)?$'
  (( ${LOGS:-0} )) || exclude+='|\.log$'
  (( ${ARCHIVE_INSTALLERS:-0} )) || exclude+='|^code/modules/Apps/.*\.(run|zip|deb|exe|msi|pkg|dmg|iso|AppImage|appimage|tar|tar\.gz|tgz|tar\.xz|tar\.zst|tar\.bz2|gz|xz|bz2|zst|7z|rar|sha256|sha512|md5|auz)$'
  (( ${ARCHIVE_INSTALLERS:-0} )) || exclude+='|^code/modules/Apps/ableton/(wires/wires|wires/wires-x11|native/linux-native-ableton)/.*'
  (( ${ARCHIVE_BACKUPS:-0} )) || exclude+='|(^|/)backups/|\.bak($|\.)|\.backup($|\.)'
  (( ${ARCHIVE_INTEGRATIONS:-0} )) || exclude+='|(^|/)mixbay/integrations/'
  {
    git -C "$ROOT" ls-files -z
    git -C "$ROOT" ls-files --others -z
  } | grep -zvE "$exclude"
}

installer_files(){
  local f
  for f in "$ROOT"/code/modules/Apps/ableton/*.{run,zip} \
           "$ROOT"/code/modules/Apps/ableton/*/*.{run,zip} \
           "$ROOT"/code/modules/Apps/ableton/*/*/*.{run,zip,tar.zst,sha256} \
           "$ROOT"/code/modules/Apps/*/*/*.{run,zip,deb,exe,iso,dmg,AppImage,tar.zst,tar.gz,7z,rar} \
           "$ROOT"/code/modules/Apps/bitwig/*.deb \
           "$ROOT"/code/modules/Apps/davinci/*.zip \
           "$ROOT"/code/modules/Apps/spektrafilm/*.zip \
           "$ROOT"/code/modules/Apps/guitarpro/*.exe; do
    [[ -f $f ]] && printf '%s\0' "${f#"$ROOT"/}"
  done
}

installer_names(){
  local f first=1 prev_davinci=0
  (( $# )) || { printf 'none found'; return; }
  for f in "$@"; do
    if [[ $f == code/modules/Apps/davinci/ffmpeg_encoder_plugin* && $prev_davinci == 1 ]]; then
      printf ' + %s' "${f##*/}"
      prev_davinci=0
      continue
    fi
    (( first )) || printf ', '
    printf '%s' "${f##*/}"
    first=0
    [[ $f == code/modules/Apps/davinci/DaVinci_Resolve* ]] && prev_davinci=1 || prev_davinci=0
  done
}

has_patch(){
  local d
  for d in "$ROOT"/code/modules/*/*/PATCH "$ROOT"/code/modules/PATCH; do
    [[ -d $d ]] && return 0
  done
  return 1
}

has_passwords(){
  local f
  for f in "$ROOT"/Passwords.kdbx "$ROOT"/Documents/Passwords.kdbx; do
    [[ -f $f ]] && return 0
  done
  return 1
}

safety_exclusions(){
  local out=".local"
  has_patch && out+=", PATCH"
  has_passwords && out+=", passwords"
  out+=", generated lists and nested archives"
  printf '%s' "$out"
}

type_menu(){
  while true; do
    printf '\n'
    msg "Archive type (current: ${ARCHIVE_TYPE:-source})"
    printf '\n'
    printf '  complete:\n'
    printf '    • tracked, untracked and ignored files (except sensitive state)\n'
    printf '    • after Start, choose whether installers, logs, local backups and\n'
    printf '      downloaded profile integrations are included\n'
    printf '    • excludes %s\n' "$(safety_exclusions)"
    printf '\n'
    printf '  source:\n'
    printf '    • the tracked code only\n'
    printf '    • no logs, no install files, no backups\n'
    printf '\n'
    printf '    1) complete\n'
    printf '    2) source\n'
    printf '    3) back\n'
    local c
    read -rp "  Choice [1/2/3] " c || c=3
    case "${c:-3}" in
      1) ARCHIVE_TYPE=complete; return 0 ;;
      2) ARCHIVE_TYPE=source; return 0 ;;
      3) return 0 ;;
      *) warn "Choose 1, 2 or 3." ;;
    esac
  done
}

main_menu(){
  ARCHIVE_TYPE="${ARCHIVE_TYPE:-source}"
  while true; do
    hr
    msg "mosquitOmarchy archive (type: $ARCHIVE_TYPE, out: $OUT_DIR)"
    printf '  1) set archive destination folder\n'
    printf '  2) choose archive type\n'
    printf '  3) start archiving\n'
    printf '  4) quit\n'
    local c
    read -rp "  Choice [1/2/3/4] " c || c=4
    case "${c:-3}" in
      1) output_folder_menu ;;
      2) type_menu ;;
      3) return 0 ;;
      4) ok "Nothing written."; exit 0 ;;
      *) warn "Choose 1, 2, 3 or 4." ;;
    esac
  done
}

output_folder_menu(){
  local dest
  printf '\nCurrent archive folder: %s\n' "$OUT_DIR"
  read -r -p 'Enter a folder path (Enter keeps the current folder): ' dest || return 0
  [[ -n $dest ]] || return 0
  case "$dest" in
    '~') dest="$HOME" ;;
    '~/'*) dest="$HOME/${dest#\~/}" ;;
  esac
  [[ $dest == /* ]] || dest="$ROOT/$dest"
  [[ -e $dest ]] || { err "Path does not exist: $dest"; return 0; }
  [[ -d $dest ]] || { err "Not a folder: $dest"; return 0; }
  OUT_DIR="${dest%/}"
  [[ -n $OUT_DIR ]] || OUT_DIR=/
  ok "Archive folder set to: $OUT_DIR"
}

ask_installers(){
  [[ ${ARCHIVE_TYPE:-source} == complete ]] || return 0
  local -a files=()
  mapfile -d '' -t files < <(installer_files)
  if (( ${#files[@]} == 0 )); then
    ARCHIVE_INSTALLERS=0
    msg 'No Ableton, Bitwig, DaVinci or Guitar Pro installer files found.'
    return 0
  fi
  local names answer
  names="$(installer_names "${files[@]}")"
  if [[ -n $ARCHIVE_INSTALLERS ]]; then
    (( ARCHIVE_INSTALLERS )) && ok "Installers included."
    return 0
  fi
  if (( YES )) || [[ ! -t 0 ]]; then
    ARCHIVE_INSTALLERS=0
    return 0
  fi
  printf '\nInstaller files: %s\n' "$names"
  read -r -p 'Include these files in the archive? [y/N] ' answer || answer=n
  case "${answer:-n}" in
    [yY]) ARCHIVE_INSTALLERS=1; ok "Installers included." ;;
    *)    ARCHIVE_INSTALLERS=0 ;;
  esac
}

ask_logs(){
  [[ $ARCHIVE_TYPE == complete ]] || return 0
  [[ -n $LOGS ]] && return 0
  if (( YES )) || [[ ! -t 0 ]]; then
    LOGS=0
    (( YES )) && ok "(auto) logs excluded"
    return 0
  fi
  local r
  read -rp "  Include the log files? [y/n] " r
  case "${r:-n}" in
    [yY]) LOGS=1 ;;
    *)    LOGS=0 ;;
  esac
}

ask_backups(){
  [[ $ARCHIVE_TYPE == complete ]] || return 0
  [[ -n $ARCHIVE_BACKUPS ]] && return 0
  if (( YES )) || [[ ! -t 0 ]]; then
    ARCHIVE_BACKUPS=0
    (( YES )) && ok "(auto) backups excluded"
    return 0
  fi
  printf '\n'
  local r
  read -rp "  Include the local backup files? [y/n] " r
  case "${r:-n}" in
    [yY]) ARCHIVE_BACKUPS=1 ;;
    *)    ARCHIVE_BACKUPS=0 ;;
  esac
}

ask_integrations(){
  [[ $ARCHIVE_TYPE == complete ]] || return 0
  [[ -n $ARCHIVE_INTEGRATIONS ]] && return 0
  local -a dirs=()
  mapfile -d '' -t dirs < <(integration_files)
  if (( ${#dirs[@]} == 0 )); then
    ARCHIVE_INTEGRATIONS=0
    return 0
  fi
  if (( YES )) || [[ ! -t 0 ]]; then
    ARCHIVE_INTEGRATIONS=0
    (( YES )) && ok "(auto) profile integrations excluded"
    return 0
  fi
  printf '\nDownloaded profile integrations\n'
  local r
  read -rp "  Include these profile files? [y/n] " r
  case "${r:-n}" in
    [yY]) ARCHIVE_INTEGRATIONS=1 ;;
    *)    ARCHIVE_INTEGRATIONS=0 ;;
  esac
}

integration_files(){
  local d
  for d in "$ROOT"/code/modules/mosquito/audio-stack/mixbay/integrations/*/; do
    [[ -d $d ]] && printf '%s\0' "${d#"$ROOT"/}"
  done
}

# Mixbay signing key: machine-local, so it never lives in the repo. The complete
# archive stages it under .archive-keys/ (stripped by tar's transform) and the
# kDrive copy is a second, off-machine backup.
signing_keys(){
  local f
  for f in "$KEY_DIR"/*.key; do
    [[ -f $f ]] && printf '%s\0' "$f"
  done
}

stage_signing_keys(){
  local -a keys=()
  mapfile -d '' -t keys < <(signing_keys)
  (( ${#keys[@]} )) || return 1
  rm -rf -- "$ARCHIVE_EXTRA"
  mkdir -p "$ARCHIVE_EXTRA/.config/mosquitomixbay/keys"
  local k
  for k in "${keys[@]}"; do
    cp -p -- "$k" "$ARCHIVE_EXTRA/.config/mosquitomixbay/keys/" || return 1
  done
  local f
  for f in "$ARCHIVE_EXTRA/.config/mosquitomixbay/keys/"*.key; do
    [[ -f $f ]] && printf '%s\0' "${f#"$ROOT"/}"
  done
}

copy_signing_keys_to_kdrive(){
  local -a keys=()
  mapfile -d '' -t keys < <(signing_keys)
  (( ${#keys[@]} )) || { warn "No Mixbay signing key found in $KEY_DIR."; return 0; }
  mkdir -p "$KDRIVE_KEY_DIR"
  local k
  for k in "${keys[@]}"; do
    if cp -p -- "$k" "$KDRIVE_KEY_DIR/"; then
      chmod 600 -- "$KDRIVE_KEY_DIR/${k##*/}" 2>/dev/null || true
    else
      warn "Could not copy $k to $KDRIVE_KEY_DIR"
    fi
  done
  ok "signing key copied to $KDRIVE_KEY_DIR"
}

preflight(){
  cd "$ROOT" || { err "Not a directory: $ROOT"; exit 1; }
  git rev-parse --git-dir >/dev/null 2>&1 \
    || { err "Not a git checkout: $ROOT — the source type is built from the tracked files."; exit 1; }
}

do_list(){
  preflight
  local type="${ARCHIVE_TYPE:-source}"
  if [[ $type == complete ]]; then
    mapfile -d '' -t FILES < <(collect_complete)
    local code
    code="$(file_bytes "${FILES[@]}")"
    msg "Complete archive contents ( $PROJECT_NAME/ )"
    printf '  %s files from the working tree\n' "${#FILES[@]}"
    printf '  total                : ~%s\n' "$(human "$code")"
    printf '  free at destination : %s\n' "$(human "$(space_available)")"
    if (( LOGS )); then printf '  logs                 : included\n'; else printf '  logs                 : excluded (default)\n'; fi
    if (( ${ARCHIVE_BACKUPS:-0} )); then printf '  local backups        : included\n'; else printf '  local backups        : excluded (default)\n'; fi
    if (( ${ARCHIVE_INTEGRATIONS:-0} )); then printf '  profile integrations : included\n'; else printf '  profile integrations : excluded (default)\n'; fi
    if compgen -G "$KEY_DIR/*.key" >/dev/null; then
      printf '  signing key          : included (%s)\n' "$KEY_DIR"
    else
      printf '  signing key          : not found (%s)\n' "$KEY_DIR"
    fi
    local -a installers=()
    mapfile -d '' -t installers < <(installer_files)
    if (( ARCHIVE_INSTALLERS )); then
      printf '  app installers       : included\n'
      if (( ${#installers[@]} )); then
        printf '    %s\n' "$(installer_names "${installers[@]}")"
      fi
    else
      printf '  app installers       : excluded\n'
    fi
    if (( LIST_ONLY )); then return 0; fi
    hr
    return 0
  fi
  mapfile -d '' -t TRACKED < <(collect)
  local code
  msg "Source archive contents ( $PROJECT_NAME/ )"
  printf '  %s tracked files from the repo\n' "${#TRACKED[@]}"
  code="$(file_bytes "${TRACKED[@]}")"
  printf '  code only          : ~%s\n' "$(human "$code")"
  printf '  free at destination : %s\n' "$(human "$(space_available)")"
  if (( LIST_ONLY )); then return 0; fi
  hr
}

verify_archive(){
  local archive="$1" allow_logs="$2" listing="$3" f bad="" pat
  local -a forbidden=("${FORBIDDEN_PATTERNS[@]}")
  (( allow_logs )) || forbidden+=( '*.log' )
  (( ${ARCHIVE_BACKUPS:-0} )) || forbidden+=( '*/backups/*' '*/backups' '*.bak' '*.bak.*' '*.backup' '*.backup.*' )
  (( ${ARCHIVE_INSTALLERS:-0} )) || forbidden+=( '*/code/modules/Apps/ableton/wires/wires/*' '*/code/modules/Apps/ableton/wires/wires-x11/*' '*/code/modules/Apps/ableton/native/linux-native-ableton/*' '*/code/modules/Apps/ableton/*.run' '*/code/modules/Apps/ableton/*.zip' )
  (( ${ARCHIVE_INTEGRATIONS:-0} )) || forbidden+=( '*/mixbay/integrations/*' '*/mixbay/integrations' )
  tar tzf "$archive" > "$listing" 2>/dev/null \
    || { err "Archive verification failed (truncated or corrupt)."; return 1; }
  while IFS= read -r f; do
    [[ -z $f ]] && continue
    for pat in "${forbidden[@]}"; do
      if [[ $f == $pat ]]; then bad+="$f"$'\n'; break; fi
    done
  done < "$listing"
  if [[ -n $bad ]]; then
    err "Forbidden content found in the archive:"
    printf '     %s' "$bad" >&2
    return 1
  fi
}

check_space(){
  local input_bytes="$1" available required
  mkdir -p "$OUT_DIR"
  available="$(space_available)"
  required=$((input_bytes + 128 * 1024 * 1024))
  printf '  Input size          : ~%s\n' "$(human "$input_bytes")"
  printf '  Free at destination : %s\n' "$(human "$available")"
  (( available >= required )) || {
    err "Not enough space; need at least $(human "$required") including a 128 MB safety margin."
    return 1
  }
}

create_archive(){
  local tmp="$1" input_bytes="$2" listing="$3" out="$4"; shift 4
  local -a tf=(--transform="s|^\.archive-keys/||" --transform="s|^|${PROJECT_NAME}/|") compressor=(gzip -c)
  command -v python3 >/dev/null 2>&1 || { err "python3 is required for the progress bar."; return 1; }
  if command -v pigz >/dev/null 2>&1; then
    compressor=(pigz -c)
    msg "  Compression: pigz (parallel)"
  else
    msg "  Compression: gzip"
  fi
  trap 'rm -f -- "$tmp" "$listing"; [[ -n ${ARCHIVE_EXTRA:-} ]] && rm -rf -- "$ARCHIVE_EXTRA"' EXIT
  hr; msg "Creating archive..."
  if ! (cd "$ROOT" && tar -c "${tf[@]}" -- "$@") \
      | progress_stream "$input_bytes" \
      | "${compressor[@]}" > "$tmp"; then
    err "Archive creation failed; the incomplete file was discarded."
    return 1
  fi
  msg "Verifying archive contents and compression..."
  verify_archive "$tmp" "${LOGS:-0}" "$listing" || return 1
  local bytes entries
  bytes="$(stat -c%s "$tmp")"
  entries="$(wc -l < "$listing")"
  mv -- "$tmp" "$out"
  rm -f -- "$listing"
  if [[ -n ${ARCHIVE_EXTRA:-} ]]; then
    rm -rf -- "$ARCHIVE_EXTRA"
    ARCHIVE_EXTRA=""
  fi
  trap - EXIT
  ok "verified archive: $out ($(human "$bytes"), $entries entries)"
  hr
}

archive_path(){
  local type="$1" logs="$2" stamp suffix=""
  stamp="$(date +%Y-%m-%d-%H%M%S-%N)"
  (( logs )) && suffix="+logs"
  (( ${ARCHIVE_BACKUPS:-0} )) && suffix+="+backups"
  (( ${ARCHIVE_INTEGRATIONS:-0} )) && suffix+="+profiles"
  printf '%s/mosquitomarchy-%s-%s%s.tar.gz' "$OUT_DIR" "$type" "$stamp" "$suffix"
}

build(){
  preflight
  local type="${ARCHIVE_TYPE:-source}"
  [[ $type == complete ]] && { build_complete; return; }
  mapfile -d '' -t TRACKED < <(collect)
  msg "source archive of ' $PROJECT_NAME '"
  msg "  Source : $ROOT @ $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo '?')"
  if [[ -n "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ]]; then
    warn "Working tree has uncommitted changes — the archive uses files on disk, not the commit."
  fi
  printf '  Content: %s tracked source files\n' "${#TRACKED[@]}"
  local excluded="machine state, logs, backups and non-tracked files"
  has_passwords && excluded="machine state, logs, backups, passwords and non-tracked files"
  msg "  Excluded: $excluded"
  local input_bytes out tmp listing
  input_bytes="$(file_bytes "${TRACKED[@]}")"
  check_space "$input_bytes" || exit 1
  out="$(archive_path source 0)"
  tmp="$out.tmp.$$"; listing="$tmp.list"
  create_archive "$tmp" "$input_bytes" "$listing" "$out" "${TRACKED[@]}"
}

build_complete(){
  preflight
  ask_installers
  ask_logs
  ask_backups
  ask_integrations
  mapfile -d '' -t FILES < <(collect_complete)
  # Staged inside the repo only while tar runs; the global lets create_archive
  # remove it even if the build fails halfway.
  ARCHIVE_EXTRA="$ROOT/.archive-keys"
  local -a key_files=()
  mapfile -d '' -t key_files < <(stage_signing_keys || true)
  FILES+=("${key_files[@]}")
  (( ${#FILES[@]} )) || { err "Nothing to archive."; exit 1; }
  msg "complete archive of ' $PROJECT_NAME '"
  msg "  Source : $ROOT @ $(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo '?') plus working-tree files"
  if (( LOGS )); then msg "  Logs   : included (as requested)"; else msg "  Logs   : excluded"; fi
  if (( ${ARCHIVE_BACKUPS:-0} )); then msg "  Backups: included (as requested)"; else msg "  Backups: excluded"; fi
  if (( ${ARCHIVE_INTEGRATIONS:-0} )); then msg "  Profiles: integrations included (as requested)"; else msg "  Profiles: integrations excluded"; fi
  if (( ${#key_files[@]} )); then msg "  Key    : Mixbay signing key included"; else warn "  Key    : no Mixbay signing key found in $KEY_DIR"; fi
  printf '  Content: %s files, ~%s uncompressed\n' "${#FILES[@]}" "$(human "$(file_bytes "${FILES[@]}")")"
  msg "  Safety exclusions: $(safety_exclusions)"
  local input_bytes out tmp listing
  input_bytes="$(file_bytes "${FILES[@]}")"
  check_space "$input_bytes" || exit 1
  out="$(archive_path complete "$LOGS")"
  tmp="$out.tmp.$$"; listing="$tmp.list"
  create_archive "$tmp" "$input_bytes" "$listing" "$out" "${FILES[@]}"
  copy_signing_keys_to_kdrive
}

do_list
if (( LIST_ONLY )); then exit 0; fi
if [[ -z $ARCHIVE_TYPE ]] && (( ! YES )) && [[ -t 0 ]]; then
  main_menu
fi
ARCHIVE_TYPE="${ARCHIVE_TYPE:-source}"
build
if [[ -t 0 && -t 1 ]]; then
  hr
  read -rp "Done — press Enter to quit. " _ || true
fi

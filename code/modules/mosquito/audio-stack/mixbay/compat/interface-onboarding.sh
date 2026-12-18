#!/usr/bin/env bash
set -euo pipefail

_repo_root(){
  local self dir actions root
  self="$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]}")"
  dir="$(cd "$(dirname "$self")" && pwd)"
  if [[ -f $dir/setup-mosquitomixbay.sh ]]; then printf '%s\n' "$dir"; return 0; fi
  if [[ -f $dir/../setup-mosquitomixbay.sh ]]; then (cd "$dir/.." && pwd); return 0; fi
  actions="$(command -v mosquitomarchy-actions 2>/dev/null || true)"
  [[ -n $actions ]] || actions="$HOME/.local/bin/mosquitomarchy-actions"
  if [[ -e $actions ]]; then
    root="$(cd "$(dirname "$(readlink -f "$actions")")/../.." 2>/dev/null && pwd || true)"
    if [[ -n $root && -f $root/code/modules/mosquito/audio-stack/mixbay/setup-mosquitomixbay.sh ]]; then
      printf '%s\n' "$root/code/modules/mosquito/audio-stack/mixbay"; return 0
    fi
  fi
  return 1
}
ROOT_DIR="${MOSQUITOMIXBAY_ROOT:-}"
[[ -n $ROOT_DIR && -d $ROOT_DIR ]] || ROOT_DIR="$(_repo_root || true)"
MIXBAY_CONF="${MIXBAY_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mosquitomixbay}"
STATE="$MIXBAY_CONF/onboarding.json"

_lm_guard="${LIVE_MODE_GUARD_LIB:-$HOME/.local/lib/mosquitomarchy/live-mode-guard.bash}"
[[ -r $_lm_guard ]] || { [[ -n $ROOT_DIR ]] && _lm_guard="$ROOT_DIR/../live-mode/live-mode-guard.bash"; }
[[ -r $_lm_guard ]] && source "$_lm_guard"
if ! declare -F lm_guard_check >/dev/null 2>&1; then
  lm_guard_check() { return 0; }
fi

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
ok()   { printf ' \033[1;32m✓\033[0m %s\n' "$*"; }
warn() { printf ' \033[1;33m!\033[0m %s\n' "$*" >&2; }

usage() {
  sed -n '2,28p' "$0"
}

usb_present() { # device id -> 0 when its USB vendor/product is plugged
  local dev="$1" vid pid f p
  case $dev in
    move)
      grep -qi 'ableton move' /proc/asound/cards 2>/dev/null && return 0
      return 1 ;;
    evo8) vid=2708; pid=0007 ;;
    evo4) vid=2708; pid=0006 ;;
    fireface-ucx2) vid=2a39; pid="3fd9|3f82" ;;
    *) return 1 ;;
  esac
  for f in /sys/bus/usb/devices/*/idVendor; do
    [[ -r $f ]] || continue
    [[ "$(cat "$f" 2>/dev/null)" == "$vid" ]] || continue
    p="$(cat "${f%idVendor}idProduct" 2>/dev/null || true)"
    [[ $p =~ ^($pid)$ ]] && return 0
  done
  return 1
}

accepted() {
  [[ -f $STATE ]] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  jq -e --arg dev "$1" '.[$dev].accepted == true' "$STATE" >/dev/null 2>&1
}

needs_for() { # device id -> newline-separated missing pieces (empty = none)
  local dev="$1"
  case $dev in
    evo8|evo4)
      [[ -e "/dev/$dev" ]] || printf '%s\n' "evo_raw kernel module (real hardware control instead of DEMO)"
      if [[ $dev == evo8 && ! -f /etc/udev/rules.d/99-evo8-capture.rules ]]; then
        printf '%s\n' "EVO 8 USB capture udev rule (mic capture in every app, DAW included)"
      fi
      if command -v mixbay-audio-foundation >/dev/null 2>&1; then
        mixbay-audio-foundation --needs "$dev" 2>/dev/null || true
      fi
      ;;
    ssl12)
      [[ -f /etc/udev/rules.d/70-douze.rules ]] || printf '%s\n' "SSL 12 control udev rule (31e9:0024, TAG+=uaccess before 73)"
      [[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/pipewire/pipewire.conf.d/99-ssl12-sinks.conf" ]] \
        || printf '%s\n' "PipeWire playback-pair split (ssl12.pb12 … pb78)"
      ;;
    move)
      [[ -x "$HOME/.local/bin/move-audio" ]] \
        || printf '%s\n' "Move profile (Mixbay's move-audio helper: 44.1 kHz offer, confirmation, go-back on unplug)"
      ;;
    fireface-ucx2)
      if command -v mixbay-audio-foundation >/dev/null 2>&1; then
        mixbay-audio-foundation --needs fireface-ucx2 2>/dev/null || true
      else
        local b
        for b in oscmix alsaseqio oscmix-gtk; do
          [[ -x "$HOME/.local/bin/$b" ]] || {
            printf '%s\n' "oscmix (engine + GTK mixer, user-local)"
            break
          }
        done
        if command -v aconnect >/dev/null 2>&1; then
          aconnect -l 2>/dev/null | grep -qi 'Fireface' \
            || printf '%s\n' "Class Compliant mode on the RME card (SETUP ▸ Options) with an ALSA sequencer client (check: aconnect -l)"
        fi
      fi
      ;;
    *) return 1 ;;
  esac
}

install_move_audio(){
  local src="$ROOT_DIR/watcher/move-audio" dst="$HOME/.local/bin/move-audio"
  mkdir -p "$HOME/.local/bin"
  if [[ -x $dst ]] && "$dst" --self-test >/dev/null 2>&1; then
    ok "Move profile already installed: $dst"
    return 0
  fi
  if [[ -z $ROOT_DIR || ! -f $src ]]; then
    warn "watcher/move-audio not found${ROOT_DIR:+ under $ROOT_DIR} — cannot install the Move profile."
    return 1
  fi
  install -m 755 "$src" "$dst" || return 1
  if "$dst" --self-test >/dev/null 2>&1; then
    ok "Move profile installed: $dst"
  else
    warn "move-audio installed but its self-test failed"
    return 1
  fi
}

apply() {
  local dev="$1"
  if [[ $dev == move ]]; then
    if command -v mosquito-mixbay-actions >/dev/null 2>&1; then
      mosquito-mixbay-actions profiles-import move >/dev/null 2>&1 \
        || warn "could not install the Move card page"
    fi
    install_move_audio || return 1
    return 0
  fi
  if command -v mosquito-mixbay-actions >/dev/null 2>&1; then
    info "Installing the $dev profile"
    mosquito-mixbay-actions profiles-import "$dev" >/dev/null 2>&1 \
      || warn "could not install the $dev profile (offline?) — continuing"
  fi
  local foundation=""
  foundation="$(command -v mixbay-audio-foundation 2>/dev/null || true)"
  [[ -n $foundation ]] || foundation="$HOME/.local/bin/mixbay-audio-foundation"
  if [[ ! -x $foundation && -n $ROOT_DIR && -f "$ROOT_DIR/foundation/audio-foundation.sh" ]]; then
    foundation="$ROOT_DIR/foundation/audio-foundation.sh"
  fi
  if [[ -z $foundation || ( ! -x $foundation && ! -f $foundation ) ]]; then
    warn "mixbay-audio-foundation not found — cannot apply the $dev setup."
    return 1
  fi
  info "Applying the audio foundation for $dev"
  if [[ -x $foundation ]]; then
    "$foundation" --apply --device "$dev" --restart \
      || warn "$dev foundation setup reported a problem"
  else
    bash "$foundation" --apply --device "$dev" --restart \
      || warn "$dev foundation setup reported a problem"
  fi
  local missing
  missing="$(needs_for "$dev")"
  if [[ -n $missing ]]; then
    warn "Still missing:"
    printf '%s\n' "$missing" | sed 's/^/    - /' >&2
    return 1
  fi
}

record() {
  local dev="$1"
  mkdir -p "$(dirname "$STATE")"
  if command -v jq >/dev/null 2>&1; then
    local tmp; tmp="$(mktemp)"
    if [[ -f $STATE ]]; then
      jq --arg dev "$dev" '.[$dev] = {accepted: true, version: 1}' "$STATE" > "$tmp"
    else
      jq -n --arg dev "$dev" '{($dev): {accepted: true, version: 1}}' > "$tmp"
    fi
    mv "$tmp" "$STATE"
  else
    printf '{"%s":{"accepted":true,"version":1}}\n' "$dev" > "$STATE"
  fi
}

MODE="" DEV=""
while (($#)); do
  case "$1" in
    --needs|--status|--prompt|--apply|--accept) MODE="${1#--}"; shift ;;
    -h|--help) usage; exit 0 ;;
    evo4|evo8|ssl12|fireface-ucx2|move) DEV="$1"; shift ;;
    *) warn "Unknown argument: $1"; usage >&2; exit 2 ;;
  esac
done
[[ -n $MODE && -n $DEV ]] || { usage >&2; exit 2; }

if ! usb_present "$DEV"; then
  [[ $MODE == status ]] && echo offline
  [[ $DEV == move && $MODE == apply ]] || exit 1
fi

missing="$(needs_for "$DEV" || true)"
if accepted "$DEV"; then
  case $MODE in
    status) echo ok; exit 0 ;;
    needs) exit 0 ;;
    prompt) exit 1 ;;
  esac
fi

case $MODE in
  needs)
    if [[ -n $missing ]]; then
      printf '%s\n' "$missing"
      exit 1
    fi
    exit 0
    ;;
  status)
    if [[ -n $missing ]]; then printf 'missing: %s\n' "$(tr '\n' ';' <<< "$missing")"; else echo ok; fi
    ;;
  apply)
    [[ -n $missing ]] || { ok "Nothing to install for $DEV"; exit 0; }
    if ! lm_guard_check "the $DEV setup"; then exit 1; fi
    apply "$DEV" && { record "$DEV"; ok "$DEV setup recorded"; }
    ;;
  prompt)
    [[ -n $missing ]] || exit 1
    if ! lm_guard_check "the $DEV setup"; then exit 1; fi
    info "$DEV is connected and needs a one-time setup:"
    printf '%s\n' "$missing" | sed 's/^/    - /'
    echo "    The prompt comes back on every launch until this is accepted."
    answer=0
    if command -v gum >/dev/null 2>&1; then
      gum confirm "Set up $DEV now?" \
        --affirmative "Set up" --negative "Later" --default=true && answer=1
    else
      read -rp "Set up $DEV now? [Y/n] " r
      [[ ${r:-y} =~ ^[oOyY] ]] && answer=1
    fi
    if (( answer )); then
      apply "$DEV" && { record "$DEV"; ok "$DEV setup recorded"; exit 0; }
      exit 1
    fi
    warn "Later — $DEV stays without its one-time setup; you will be asked again next launch."
    exit 1
    ;;
  accept)
    record "$DEV"; ok "$DEV marked as set up"
    ;;
esac

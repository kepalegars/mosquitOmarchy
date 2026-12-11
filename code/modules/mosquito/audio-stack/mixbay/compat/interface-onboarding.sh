#!/usr/bin/env bash
# =============================================================================
# mosquito-mixbay-compat — first-connection setup prompt for an interface
# =============================================================================
# Mixbay can drive an interface over ALSA/USB, but some interfaces need a
# one-time system step before their real controls work (EVO: the evo_raw
# kernel module + the USB capture udev rule). This helper makes that step
# visible at the moment the interface is first used, instead of leaving the
# bay silently in DEMO mode:
#
#   mosquito-mixbay-compat --needs evo8     # pending? print why, exit 0
#   mosquito-mixbay-compat --prompt evo8    # gum/read prompt until accepted
#   mosquito-mixbay-compat --apply evo8     # install what is missing
#   mosquito-mixbay-compat --status evo8    # ok | offline | missing: …
#   mosquito-mixbay-compat --accept evo8    # stop asking for this interface
#
# State lives in ~/.config/mosquitomixbay/onboarding.json. "Later" is not
# recorded, so the prompt comes back on the next launch — by design.
#
# The patterns worth keeping for future interfaces (douze/SSL 12, RME, …):
#   • a udev rule must be numbered < 73 if it uses TAG+="uaccess",
#   • a Pro Audio 8-channel sink is split into stereo loopbacks with
#     libpipewire-module-loopback + target.object + node.passive,
#   • a WirePlumber rule keeps the card from suspending (passive loopbacks),
#   • the device must be present before writing a node-name-specific config.
# =============================================================================
set -euo pipefail

# Baked by setup-mosquitomixbay.sh; the fallback keeps the script runnable
# straight from the repo checkout.
ROOT_DIR="${MOSQUITOMIXBAY_ROOT:-@MIXBAY_ROOT@}"
if [[ ! -d $ROOT_DIR ]]; then
  ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fi
STATE="${XDG_CONFIG_HOME:-$HOME/.config}/mosquitomixbay/onboarding.json"

# live-mode guard: a one-time setup writes udev rules and PipeWire config.
_lm_guard="${LIVE_MODE_GUARD_LIB:-$HOME/.local/lib/mosquitomarchy/live-mode-guard.bash}"
[[ -r $_lm_guard ]] || _lm_guard="$ROOT_DIR/../live-mode/live-mode-guard.bash"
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
      # Same USB vendor as Push/Note (2982); only the Move exposes an ALSA
      # card named after itself, so the card is the proof.
      grep -qi 'ableton move' /proc/asound/cards 2>/dev/null && return 0
      return 1 ;;
    evo8) vid=2708; pid=0007 ;;
    evo4) vid=2708; pid=0006 ;;
    # 3fd9 = class-compliant (oscmix), 3f82 = Windows-driver mode.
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
      # The capture rule is EVO 8-specific (six capture channels, EU51).
      if [[ $dev == evo8 && ! -f /etc/udev/rules.d/99-evo8-capture.rules ]]; then
        printf '%s\n' "EVO 8 USB capture udev rule (mic capture in every app, DAW included)"
      fi
      # The audio foundation owns udev seat access, WirePlumber rules, the
      # EVO 8 split and the default sink/source. Reuse its answer here so the
      # onboarding prompt and the foundation can never disagree.
      if command -v mixbay-audio-foundation >/dev/null 2>&1; then
        mixbay-audio-foundation --needs "$dev" 2>/dev/null || true
      fi
      ;;
    ssl12)
      # Control surface is the douze daemon (drivers/douze.go, a native card):
      # these are only its system-side pieces, which the foundation owns.
      [[ -f /etc/udev/rules.d/70-douze.rules ]] || printf '%s\n' "SSL 12 control udev rule (31e9:0024, TAG+=uaccess before 73)"
      [[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/pipewire/pipewire.conf.d/99-ssl12-sinks.conf" ]] \
        || printf '%s\n' "PipeWire playback-pair split (ssl12.pb12 … pb78)"
      ;;
    move)
      # Not a mixer: the profile is the audio-interface helper (offer on plug,
      # pin 44.1 kHz, put the previous devices/rate back on unplug).
      [[ -x "$HOME/.local/bin/move-audio" ]] \
        || printf '%s\n' "Move profile (Mixbay's move-audio helper: 44.1 kHz offer, confirmation, go-back on unplug)"
      ;;
    fireface-ucx2)
      # oscmix owns the TotalMix-like surface; the foundation installs it and
      # never writes to the card. Delegate to the foundation so the shared
      # system floor and the card-specific step report the same answer.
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

# The Move profile is one script from this module: deploy it, check it, done.
# Nothing is downloaded, so the profile works offline.
install_move_audio(){
  local src="$ROOT_DIR/watcher/move-audio" dst="$HOME/.local/bin/move-audio"
  if [[ ! -f $src ]]; then
    warn "watcher/move-audio not found under $ROOT_DIR — cannot install the Move profile."
    return 1
  fi
  mkdir -p "$HOME/.local/bin"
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
    # The Move profile is two halves: the card page in Mixbay (install/uninstall
    # from the library like any other profile) and the audio helper. Both come
    # from this module, offline.
    if command -v mosquito-mixbay-actions >/dev/null 2>&1; then
      mosquito-mixbay-actions profiles-import move >/dev/null 2>&1 \
        || warn "could not install the Move card page"
    fi
    install_move_audio || return 1
    return 0
  fi
  # The UCX II's card-specific step is oscmix only. The foundation applies the
  # shared system floor and delegates the card to oscmix; it never writes to
  # the interface. Other cards keep the full Mixbay installer.
  if [[ $dev == fireface-ucx2 ]]; then
    if [[ -f "$ROOT_DIR/foundation/audio-foundation.sh" ]]; then
      info "Applying the audio foundation for $dev (system floor + oscmix)"
      bash "$ROOT_DIR/foundation/audio-foundation.sh" --apply --device "$dev" --restart
    else
      warn "foundation/audio-foundation.sh not found under $ROOT_DIR — cannot apply."
      return 1
    fi
  elif [[ -f "$ROOT_DIR/setup-mosquitomixbay.sh" ]]; then
    # The card profile owns its integration now (evo_raw for the EVO, oscmix
    # for the RME). Install the profile first so setup can fetch it; the
    # foundation floor is still applied by the installer.
    if command -v mosquito-mixbay-actions >/dev/null 2>&1; then
      info "Installing the $dev profile"
      mosquito-mixbay-actions profiles-import "$dev" >/dev/null 2>&1 \
        || warn "could not install the $dev profile (offline?) — continuing"
    fi
    info "Running the Mixbay installer for $dev (one-time system steps)"
    bash "$ROOT_DIR/setup-mosquitomixbay.sh" -y
    if command -v mixbay-audio-foundation >/dev/null 2>&1; then
      # The base installer no longer applies the foundation: this first
      # connection is exactly when the shared floor + card step belong.
      mixbay-audio-foundation --apply --device "$dev" --restart \
        || warn "$dev foundation setup reported a problem"
    fi
  else
    warn "setup-mosquitomixbay.sh not found under $ROOT_DIR — cannot apply."
    return 1
  fi
  # Re-check: a failed kmod install must not be recorded as accepted.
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
  # The Move profile is a file from this module, not a one-time system step:
  # installing it does not need the hardware plugged (a re-run can fix a
  # deleted helper). Every other device's apply does.
  [[ $DEV == move && $MODE == apply ]] || exit 1
fi

missing="$(needs_for "$DEV" || true)"
if accepted "$DEV"; then
  # "Accepted" only silences the asking modes. An explicit --apply must still
  # run: after an uninstall the helper is gone even though the old acceptance
  # is still on record, and skipping it made a successful reinstall look like
  # a failure (exit 1).
  case $MODE in
    status) echo ok; exit 0 ;;
    needs|prompt) exit 1 ;;
  esac
fi

case $MODE in
  needs)
    [[ -n $missing ]] || exit 1
    printf '%s\n' "$missing"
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

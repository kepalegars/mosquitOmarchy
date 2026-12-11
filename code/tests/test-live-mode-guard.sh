#!/usr/bin/env bash
# test-live-mode-guard.sh — the live-mode audio-cut guard.
#
# Pure shell checks: the guard library, its settings semantics, and the
# privileged detector mq_sudo uses. No root, no live session, no audio change.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GUARD="$REPO/code/modules/mosquito/audio-stack/live-mode/live-mode-guard.bash"
ELEVATE="$REPO/code/lib/elevate.bash"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
unset SUDO_USER LOGNAME 2>/dev/null || true
mkdir -p "$HOME"

# Guard functions only reach the user's own state tree.
mkdir -p "$HOME/.local/state/live-mode" "$HOME/.config/live-mode"
# shellcheck source=/dev/null
source "$GUARD"

fail=0
pass=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$*" >&2; }
check_blocked() { if lm_guard_command_blocked "$@"; then ok "blocked: $*"; else bad "should block: $*"; fi; }
check_allowed() { if lm_guard_command_blocked "$@"; then bad "should allow: $*"; else ok "allowed: $*"; fi; }

# ── active state + setting ──────────────────────────────────────────────────
if lm_guard_active; then bad "guard active without a live session"; else ok "off without a session"; fi

: > "$HOME/.local/state/live-mode/active"
if ! lm_guard_active; then bad "guard off while a session is active (default must be on)"; else ok "on by default while active"; fi

printf 'GUARD_AUDIO="no"\n' > "$HOME/.config/live-mode/settings"
if lm_guard_active; then bad 'GUARD_AUDIO="no" ignored'; else ok 'GUARD_AUDIO="no" turns the guard off'; fi

printf 'GUARD_AUDIO="yes"\n' > "$HOME/.config/live-mode/settings"
if ! lm_guard_active; then bad 'GUARD_AUDIO="yes" ignored'; else ok 'GUARD_AUDIO="yes" keeps it on'; fi

# ── refusal, log, and the message the TUI recap keys on ─────────────────────
set +e
out=$(lm_guard_check "the audio foundation" 2>&1)
rc=$?
set -e
if (( rc != 1 )); then bad "lm_guard_check did not refuse (rc=$rc)"; else ok "lm_guard_check refuses"; fi
case $out in
  *"✗"*"live-mode off"*) ok "refusal names the exit" ;;
  *) bad "refusal message is not actionable: $out" ;;
esac
if grep -q "BLOCKED: the audio foundation" "$HOME/.local/state/live-mode/guard.log"; then
  ok "refusal is logged"
else
  bad "refusal was not logged"
fi

# ── cutting commands the privileged boundary must catch ─────────────────────
check_blocked udevadm trigger
check_blocked udevadm trigger --action=change --subsystem-match=misc
check_blocked systemctl restart pipewire
check_blocked systemctl --user restart wireplumber
check_blocked systemctl stop bluetooth
check_blocked pkill -f pipewire
check_blocked modprobe -r snd_usb_audio
check_blocked omarchy restart audio
check_blocked pacman -Syu
check_blocked yay -Syu
check_blocked pacman -S pipewire
check_blocked pacman -R pipewire
check_blocked pacman -U /tmp/pipewire-1.4.pkg.tar.zst
check_blocked install -m 0644 /tmp/70.rules /etc/udev/rules.d/70-douze.rules
check_blocked rm -f /etc/udev/rules.d/70-douze.rules
check_blocked sed -i 's/a/b/' /etc/udev/rules.d/70-douze.rules
check_blocked bash -c 'install /tmp/rule /etc/udev/rules.d/70.rules; udevadm trigger'

# The shell body of `bash -c` is inspected, including the ones the repo uses.
if lm_guard_command_blocked bash -c 'rm -f /etc/udev/rules.d/99-evo8-capture.rules; udevadm control --reload-rules'; then
  ok "bash -c udev rule removal is blocked"
else
  bad "bash -c udev rule removal went through"
fi

# ── read-only and unrelated commands must pass ──────────────────────────────
check_allowed udevadm info /dev/snd
check_allowed udevadm monitor
check_allowed udevadm control --reload-rules
check_allowed systemctl status pipewire
check_allowed systemctl daemon-reload
check_allowed pkill -f live-mode-watch
check_allowed pkill -f systemd-inhibit
check_allowed pacman -S --needed --noconfirm qpwgraph
check_allowed pacman -Q pipewire
check_allowed wpctl status
check_allowed wpctl set-volume @DEFAULT_AUDIO_SINK@ 40%
check_allowed test -f /etc/udev/rules.d/70-douze.rules
check_allowed omarchy restart shell

# ── mq_sudo refuses before elevation ────────────────────────────────────────
# A blocked privileged command must never reach sudo. `mq_sudo -n` is used so a
# mistake can only fail here, never prompt or change the machine.
set +e
MQ_LIVE_GUARD_LIB="$GUARD" bash -c '
  set -e
  source "$0"
  mq_sudo -n udevadm trigger >/dev/null 2>&1
' "$ELEVATE" >/dev/null 2>&1
rc=$?
set -e
if (( rc == 0 )); then bad "mq_sudo -n let udevadm trigger through"; else ok "mq_sudo -n refuses udevadm trigger"; fi

printf '\n%s passing, %s failing\n' "$pass" "$fail"
(( fail == 0 ))

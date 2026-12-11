#!/usr/bin/env bash
# live-mode-guard.bash — the audio-cut guard for an active live session.
#
# Sourced (never executed) by live-mode, mq_sudo, the Mixbay audio foundation,
# Douze, Move Manager, Levels Guard, the Bluetooth fix and the interface
# onboarding helper. There is deliberately no per-call override: the only way
# to let these actions run is `live-mode off`, because a guard the guarded
# script can waive protects nothing.
#
# The guard is ON by default and only an explicit GUARD_AUDIO="no" in the Live
# Manager settings turns it off.
[[ -n ${LM_GUARD_SOURCED:-} ]] && return 0
LM_GUARD_SOURCED=1

# Real user's home even when a setup script runs under sudo. Do not use
# LOGNAME: it is the real user in a desktop session but root in a root shell,
# and the guard tests point HOME at a temporary tree.
lm_guard_home() {
  local u="${SUDO_USER:-}" h
  if [[ -n $u ]]; then
    h=$(eval echo "~$u" 2>/dev/null) || h=""
    if [[ -n $h && -d $h ]]; then
      printf '%s\n' "$h"
      return 0
    fi
  fi
  printf '%s\n' "${HOME:-}"
}

# lm_guard_setting <file> <KEY> — read one KEY="value" without sourcing the
# file. The settings file is user-writable; the privileged path must never
# execute it.
lm_guard_setting() {
  [[ -r $1 ]] || return 0
  sed -n "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*[\"']\{0,1\}\([^\"'#[:space:]]*\)[\"']\{0,1\}.*$/\1/p" "$1" | tail -n 1
}

lm_guard_paths() {
  local home
  home=$(lm_guard_home)
  LM_GUARD_HOME="$home"
  LM_GUARD_STATE_DIR="$home/.local/state/live-mode"
  LM_GUARD_SETTINGS_FILE="$home/.config/live-mode/settings"
}

# True while a live session is active AND the guard is enabled. A missing
# settings file (fresh install, or a file from an older version) means ON.
lm_guard_active() {
  local v
  lm_guard_paths
  [[ -n $LM_GUARD_HOME && -f "$LM_GUARD_STATE_DIR/active" ]] || return 1
  v=$(lm_guard_setting "$LM_GUARD_SETTINGS_FILE" GUARD_AUDIO)
  [[ ${v,,} == no ]] && return 1
  return 0
}

lm_guard_log() {
  lm_guard_paths
  [[ -n $LM_GUARD_HOME ]] || return 0
  mkdir -p "$LM_GUARD_STATE_DIR" 2>/dev/null || return 0
  printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z' 2>/dev/null || date)" "$*" \
    >> "$LM_GUARD_STATE_DIR/guard.log" 2>/dev/null || true
}

# lm_guard_deny <what> — print the refusal and log it. The leading ✗ is what
# the shared TUI error recap keys on, so a module that fails this way shows up
# in the recap instead of only in the scrollback.
lm_guard_deny() {
  local label="${1:-an audio change}"
  lm_guard_log "BLOCKED: $label"
  printf '\033[1;31m✗\033[0m Live mode: %s is blocked while a session is active.\n' "$label" >&2
  printf '  It would cut or rewrite the audio graph and stop every stream.\n' >&2
  printf '  Stop live mode first:  live-mode off\n' >&2
  return 1
}

# lm_guard_check <what> — 0 when the action may run, 1 after refusing. Scripts
# call this at the entry of a mutating branch, never on a read-only one.
lm_guard_check() {
  lm_guard_active || return 0
  lm_guard_deny "${1:-an audio change}"
}

# lm_guard_command_blocked CMD [ARGS...] — pure detector used by mq_sudo. It
# inspects the actual argv, including the body of `bash -c '…'`, and matches
# subcommands rather than the mere word "pipewire" (a wpctl status must pass).
lm_guard_command_blocked() {
  local text re
  text="$(printf '%s ' "$@")"
  text="${text//$'\n'/ }"

  # Re-enumerating udev replays every rule, audio cards included.
  re='(^|[[:space:];&|])udevadm[[:space:]]+trigger([[:space:]]|$)'
  [[ $text =~ $re ]] && return 0

  # Writing/removing a udev rule changes the next trigger or boot.
  re='(^|[[:space:];&|])(install|cp|mv|rm|tee|dd|ln|unlink|truncate)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+(/etc|/usr/lib|/run)/udev/rules\.d(/|[[:space:]]|$)'
  [[ $text =~ $re ]] && return 0
  re='sed[[:space:]]+-i[^;&|]*(/etc|/usr/lib|/run)/udev/rules\.d'
  [[ $text =~ $re ]] && return 0

  # Restarting/stopping an audio service cuts every stream it owns.
  re='(^|[[:space:];&|])systemctl([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+(start|stop|restart|try-restart|reload|reload-or-restart|force-reload)[[:space:]]+[^;&|]*(pipewire|wireplumber|mixbay|levels-guard|douze|bluetooth)'
  [[ $text =~ $re ]] && return 0

  # Signals to the audio daemons.
  re='(^|[[:space:];&|])(pkill|killall)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+[^;&|]*(pipewire|wireplumber|mixbay|levels-guard|douze)'
  [[ $text =~ $re ]] && return 0

  # Unloading a sound kernel module re-enumerates the card under the session.
  re='(^|[[:space:];&|])(modprobe[[:space:]]+(-r|--remove)|rmmod)[^;&|]*(snd|sound)'
  [[ $text =~ $re ]] && return 0

  # Omarchy's own audio restart helper.
  re='(^|[[:space:];&|])(omarchy[[:space:]]+restart[[:space:]]+(audio|pipewire|wireplumber)|omarchy-restart-(audio|pipewire|wireplumber))'
  [[ $text =~ $re ]] && return 0

  # Full system upgrade: package hooks restart services mid-session.
  re='(^|[[:space:];&|])(pacman|yay|paru)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+-[A-Za-z]*S[A-Za-z]*u[A-Za-z]*([[:space:]]|$)'
  [[ $text =~ $re ]] && return 0
  re='(^|[[:space:];&|])(pacman|yay|paru)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+--sysupgrade([[:space:]]|$)'
  [[ $text =~ $re ]] && return 0

  # Replacing/removing the audio stack itself (PipeWire, WirePlumber, ALSA).
  re='(^|[[:space:];&|])(pacman|yay|paru)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+-(S|U|R|Rs)([[:space:]]|$)[^;&|]*(pipewire|wireplumber|pulseaudio|alsa|jack|snd)'
  [[ $text =~ $re ]] && return 0

  return 1
}

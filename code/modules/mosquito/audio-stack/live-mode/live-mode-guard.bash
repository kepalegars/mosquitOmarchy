#!/usr/bin/env bash
[[ -n ${LM_GUARD_SOURCED:-} ]] && return 0
LM_GUARD_SOURCED=1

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

lm_guard_deny() {
  local label="${1:-an audio change}"
  lm_guard_log "BLOCKED: $label"
  printf '\033[1;31m✗\033[0m Live mode: %s is blocked while a session is active.\n' "$label" >&2
  printf '  It would cut or rewrite the audio graph and stop every stream.\n' >&2
  printf '  Stop live mode first:  live-mode off\n' >&2
  return 1
}

lm_guard_check() {
  lm_guard_active || return 0
  lm_guard_deny "${1:-an audio change}"
}

lm_guard_command_blocked() {
  local text re
  text="$(printf '%s ' "$@")"
  text="${text//$'\n'/ }"

  re='(^|[[:space:];&|])udevadm[[:space:]]+trigger([[:space:]]|$)'
  [[ $text =~ $re ]] && return 0

  re='(^|[[:space:];&|])(install|cp|mv|rm|tee|dd|ln|unlink|truncate)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+(/etc|/usr/lib|/run)/udev/rules\.d(/|[[:space:]]|$)'
  [[ $text =~ $re ]] && return 0
  re='sed[[:space:]]+-i[^;&|]*(/etc|/usr/lib|/run)/udev/rules\.d'
  [[ $text =~ $re ]] && return 0

  re='(^|[[:space:];&|])systemctl([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+(start|stop|restart|try-restart|reload|reload-or-restart|force-reload)[[:space:]]+[^;&|]*(pipewire|wireplumber|mixbay|levels-guard|douze|bluetooth)'
  [[ $text =~ $re ]] && return 0

  re='(^|[[:space:];&|])(pkill|killall)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+[^;&|]*(pipewire|wireplumber|mixbay|levels-guard|douze)'
  [[ $text =~ $re ]] && return 0

  re='(^|[[:space:];&|])(modprobe[[:space:]]+(-r|--remove)|rmmod)[^;&|]*(snd|sound)'
  [[ $text =~ $re ]] && return 0

  re='(^|[[:space:];&|])(omarchy[[:space:]]+restart[[:space:]]+(audio|pipewire|wireplumber)|omarchy-restart-(audio|pipewire|wireplumber))'
  [[ $text =~ $re ]] && return 0

  re='(^|[[:space:];&|])(pacman|yay|paru)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+-[A-Za-z]*S[A-Za-z]*u[A-Za-z]*([[:space:]]|$)'
  [[ $text =~ $re ]] && return 0
  re='(^|[[:space:];&|])(pacman|yay|paru)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+--sysupgrade([[:space:]]|$)'
  [[ $text =~ $re ]] && return 0

  re='(^|[[:space:];&|])(pacman|yay|paru)([[:space:]]+[^;&|[:space:]]+)*[[:space:]]+-(S|U|R|Rs)([[:space:]]|$)[^;&|]*(pipewire|wireplumber|pulseaudio|alsa|jack|snd)'
  [[ $text =~ $re ]] && return 0

  return 1
}

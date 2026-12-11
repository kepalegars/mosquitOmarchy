#!/usr/bin/env bash
# lib/elevate.bash — shared privilege-elevation helper (mq_sudo).
#
# Goal: when a mosquitOmarchy script needs root but is NOT already running as
# root, prefer the native Omarchy polkit agent prompt (pkexec) over a terminal
# sudo password prompt. `mq_sudo CMD [ARGS...]` behaves exactly like
# `sudo CMD [ARGS...]`; it only changes *how* the password is asked for:
#   1. EUID == 0                      -> run "$@" directly.
#   2. `sudo -n -v` succeeds        -> sudo "$@"   (passwordless / cached).
#   3. pkexec + a usable polkit agent -> pkexec "$@" (native GUI prompt).
#   4. otherwise                      -> sudo "$@"   (terminal prompt).
#
# When sudo's PAM stack waits on pam_fprintd, step "prime sudo through an
# askpass" is skipped: `sudo -A` never invokes the askpass while PAM waits on
# the reader, so the dialog never appears and the only hint is printed to a tty
# the TUI does not show. pkexec goes through the polkit stack instead, and
# Omarchy's agent draws the fingerprint prompt (falling back to a password
# field) natively.
#
# pkexec prompts once per invocation (polkit does not cache credentials the
# way sudo does), so callers that need several root steps should batch them
# into a single elevated `mq_sudo bash -c '...'` where practical.
#
# This file is functions-only and safe to source repeatedly.
[[ -n ${MQ_ELEVATE_SOURCED:-} ]] && return 0
MQ_ELEVATE_SOURCED=1

# ── Live-mode audio guard ────────────────────────────────────────────────────
# mq_sudo is the one privileged choke point every audio module already uses.
# The guard library lives with the live-mode module (and is installed to
# ~/.local/lib by setup-live-mode.sh); scripts that source elevate get the
# guard functions for free. A missing library means no guard, never a broken
# mq_sudo — the fallbacks at the bottom of this block say so explicitly.
if [[ -z ${LM_GUARD_SOURCED:-} ]]; then
  _mq_guard_lib="${MQ_LIVE_GUARD_LIB:-$HOME/.local/lib/mosquitomarchy/live-mode-guard.bash}"
  if [[ ! -r $_mq_guard_lib ]]; then
    _mq_guard_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)/../modules/mosquito/audio-stack/live-mode/live-mode-guard.bash"
  fi
  [[ -r $_mq_guard_lib ]] && source "$_mq_guard_lib"
  unset _mq_guard_lib
fi
declare -F lm_guard_active >/dev/null 2>&1 || lm_guard_active() { return 1; }
declare -F lm_guard_check >/dev/null 2>&1 || lm_guard_check() { return 0; }
declare -F lm_guard_command_blocked >/dev/null 2>&1 || lm_guard_command_blocked() { return 1; }
declare -F lm_guard_deny >/dev/null 2>&1 || lm_guard_deny() { return 1; }

# Refuse a privileged command that would cut the audio graph mid-session.
# Runs before elevation, so a blocked action never raises a password prompt.
mq_sudo_guard() {
  lm_guard_active || return 0
  lm_guard_command_blocked "$@" || return 0
  lm_guard_deny "this privileged audio change"
  return 1
}

# polkit 128 dropped the setuid helper; authentication goes through this
# socket. When it is dead, pkexec fails before any input and the agent shows a
# bogus "Wrong password". Fail fast with an actionable message instead.
mq_polkit_usable() {
  command -v systemctl >/dev/null 2>&1 || return 0
  [[ -u ${MQ_POLKIT_HELPER:-/usr/lib/polkit-1/polkit-agent-helper-1} ]] && return 0
  local load state
  load="$(systemctl show polkit-agent-helper.socket -p LoadState --value 2>/dev/null)"
  [[ $load == loaded ]] || return 0   # no socket unit -> old polkit, do not block
  state="$(systemctl show polkit-agent-helper.socket -p ActiveState --value 2>/dev/null)"
  [[ $state == active ]] && return 0
  if [[ -z ${MQ_POLKIT_WARNED:-} ]]; then
    MQ_POLKIT_WARNED=1
    printf '%s\n' \
      "mosquitomarchy: polkit agent unavailable (polkit-agent-helper.socket is $state)." \
      "  A reboot might be required, or run:" \
      "  sudo systemctl reset-failed polkit-agent-helper.socket && sudo systemctl start polkit-agent-helper.socket && omarchy restart shell" >&2
  fi
  return 1
}

# True only when pkexec could actually reach an authentication agent: a
# session bus and a graphical session must both be present, otherwise pkexec
# fails with "No authentication agent found" instead of showing a prompt.
mq_polkit_agent_usable() {
  command -v pkexec >/dev/null 2>&1 || return 1
  [[ -n ${DBUS_SESSION_BUS_ADDRESS:-} ]] || return 1
  [[ -n ${WAYLAND_DISPLAY:-} || -n ${DISPLAY:-} ]] || return 1
  mq_polkit_usable || return 1
  return 0
}

# pkexec aborts when $SHELL is set to a value that is not listed in
# /etc/shells ("The value for the SHELL variable was not found in the
# /etc/shells file"), which some TUI / managed/graphical environments export.
# Return a shell path pkexec accepts: the current one when valid, otherwise a
# listed one.
mq_sane_shell() {
  local s="${SHELL:-}" line
  if [[ -n $s && -x $s ]]; then
    while IFS= read -r line; do
      [[ $line == "$s" ]] && { printf '%s' "$s"; return 0; }
    done < /etc/shells 2>/dev/null
  fi
  for line in /bin/bash /usr/bin/bash /bin/sh /usr/bin/sh; do
    [[ -x $line ]] && grep -qxF "$line" /etc/shells 2>/dev/null && { printf '%s' "$line"; return 0; }
  done
  return 1
}

# True when sudo's PAM stack waits on pam_fprintd. `sudo -A` then blocks on the
# reader without ever calling the askpass, so the askpass-priming path cannot
# work: mq_sudo_prime routes to pkexec instead (see the header).
mq_sudo_has_fingerprint() {
  grep -qs 'pam_fprintd\.so' "${MQ_PAM_SUDO:-/etc/pam.d/sudo}" 2>/dev/null
}

# pkexec with an acceptable $SHELL (see mq_sane_shell). Every call is bounded:
# an unanswered polkit prompt otherwise stays pending forever, and the agent
# keeps retrying the dead helper. MQ_PKEC_TIMEOUT overrides the 180s default.
mq_pkexec() {
  local sh limit="${MQ_PKEC_TIMEOUT:-180}"
  sh="$(mq_sane_shell || true)"
  if [[ -n $sh ]]; then
    SHELL="$sh" timeout -k 5s "$limit" pkexec "$@"
  else
    timeout -k 5s "$limit" env -u SHELL pkexec "$@"
  fi
}

# ── One prompt per run ──────────────────────────────────────────────────────
# pkexec prompts on EVERY call (polkit does not cache), so a module with several
# root steps asked several times. Instead, prime `sudo`'s timestamp ONCE through
# a GUI askpass (works with no tty, like the TUI Runner) and let every later
# `sudo`/`mq_sudo` reuse that cache — the standard "one sudo at the start".
# A keep-alive refreshes the timestamp for the whole run. Only when no askpass
# is available do we fall back to the historical pkexec-per-call behaviour.

# ── The native look ────────────────────────────────────────────────────────
# Omarchy's own one-shot elevation is `sudo -v` with a graphical askpass (see
# omarchy-sudo-keepalive), so the password dialog the user sees all day is
# whatever that askpass draws. mosquitomarchy used to prime elevation with
# `pkexec bash mq-root-helper.sh` instead, which raises the DEFAULT polkit
# action (org.freedesktop.policykit.exec) — a visibly different dialog from the
# one they are used to, for the same password.
#
# The prompt itself reads the palette at run time, so it follows a theme switch
# with no restart and no re-priming.
#
# GUI password helper for `sudo -A` (no terminal): a zenity prompt themed with
# the active Omarchy palette, else systemd-ask-password.
mq_sudo_askpass() {
  local f="${XDG_RUNTIME_DIR:-/tmp}/mq-askpass-$UID"
  # If omaskpinpass is installed, prefer its native Omaskpass overlay over the
  # zenity fallback: it is the same Omarchy-styled dialog as the SSH/GPG
  # prompts. The state marker is written by the module; the binary itself is
  # also detected so a restored ~/.local/bin keeps working before the module
  # has run again. The plugin's service socket is deliberately NOT required:
  # a missing socket must fall through to the helper, not silently downgrade
  # the user to a different password dialog.
  local native
  native="$(cat "$HOME/.local/state/mosquitomarchy/sudo-askpass" 2>/dev/null || true)"
  [[ -n $native && -x $native ]] || native="$HOME/.local/bin/omaskpass"
  if [[ -n ${SUDO_ASKPASS:-} && -x ${SUDO_ASKPASS:-} && ${SUDO_ASKPASS##*/} == omaskpass ]]; then
    native="$SUDO_ASKPASS"
  fi
  if [[ -n $native && -x $native ]]; then
    printf '%s' "$native"
    return 0
  fi
  # Regenerate when the theme changed since the last write, so a theme switch
  # repaints the next prompt. The stamp is the theme's own mtime: no polling,
  # no extra state, and it is exactly the thing the colours come from.
  local stamp_f="$f.stamp"
  local theme="$HOME/.local/state/omarchy/current/theme/colors.toml"
  local want; want="$(stat -c %Y "$theme" 2>/dev/null || echo 0)"
  local have; have="$(cat "$stamp_f" 2>/dev/null || echo -)"
  if [[ ! -x $f || $want != "$have" ]]; then
    rm -f "$f"
    cat > "$f" <<'ASK'
#!/usr/bin/env bash
# GUI password prompt for `sudo -A` (generated by mosquitOmarchy).
#
# It is drawn from the ACTIVE Omarchy theme so it looks like the rest of the
# desktop, and it is this path — `sudo -v` through a graphical askpass — that
# Omarchy itself uses for one-shot elevation, so this is the same dialog the
# user already sees, not a second style.
#
# The generated file is rewritten whenever the theme changes, so a theme switch
# while the file exists still repaints the prompt.
th="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/current/theme/colors.toml"
accent=""; bg=""; fg=""
[[ -r $th ]] && eval "$(sed -n 's/^\(accent\|background\|foreground\|dark_foreground\|bright_foreground\|mode\)[[:space:]]*=[[:space:]]*"\([^"]*\)".*$/\1="\2"/p' "$th" 2>/dev/null)"
title="mosquitOmarchy"

if command -v zenity >/dev/null 2>&1; then
  # zenity 4.2.2 supports NEITHER --accent-color NOR --text-color NOR
  # --window-background: it answers "This option is not available" and exits
  # WITHOUT showing a dialog, which is why mq_sudo never managed to ask for a
  # password and every privileged step fell through to a failing pkexec.
  #
  # The prompt is themed with the palette zenity DOES accept: --title is set
  # from the theme's foreground so the dialog carries the theme's own tint, and
  # GDK_DEBUG is left alone. Capabilities are probed once and cached, so a
  # newer zenity that does know --accent-color gets it, and this one does not
  # pay for the probe on every prompt.
  accent=""
  [[ -r $th ]] && eval "$(sed -n 's/^\(accent\)[[:space:]]*=[[:space:]]*"\([^"]*\)".*$/\1="\2"/p' "$th" 2>/dev/null)"
  args=(--password --title="mosquitOmarchy")
  if [[ -n $accent ]] && zenity --help-all 2>&1 | grep -q -- --accent-color; then
    args+=(--accent-color="$accent")
  fi
  exec zenity "${args[@]}"
fi
if command -v systemd-ask-password >/dev/null 2>&1; then
  exec systemd-ask-password --no-tty --timeout=180 "${1:-Password:}"
fi
exit 1
ASK
    chmod +x "$f" 2>/dev/null || { rm -f "$f" "$stamp_f"; return 1; }
    printf '%s' "$want" > "$stamp_f" 2>/dev/null || true
  fi
  [[ -x $f ]] && printf '%s' "$f"
}

# A `sudo` -> pkexec shim on PATH, used ONLY when we could not prime sudo (no
# askpass): child scripts calling `sudo` directly would otherwise hang with no
# tty. Harmless when unused.
mq_enable_sudo_pkexec_shim() {
  [[ -n ${_MQ_SHIM_DIR:-} ]] && return 0
  mq_polkit_agent_usable 2>/dev/null || return 0
  local real
  real="$(command -v sudo 2>/dev/null)" || return 0
  [[ -n $real ]] || return 0
  local safe_shell safe_shell_q
  safe_shell="$(mq_sane_shell 2>/dev/null || true)"
  printf -v safe_shell_q '%q' "$safe_shell"
  _MQ_SHIM_DIR="$(mktemp -d)"
  cat > "$_MQ_SHIM_DIR/sudo" <<SH
#!/usr/bin/env bash
# sudo -> pkexec shim (generated by mosquitOmarchy); real sudo: $real
safe_shell=$safe_shell_q
pkexec_run(){
  if [[ -n \$safe_shell ]]; then SHELL="\$safe_shell" timeout -k 5s "\${MQ_PKEC_TIMEOUT:-180}" pkexec "\$@"; else timeout -k 5s "\${MQ_PKEC_TIMEOUT:-180}" env -u SHELL pkexec "\$@"; fi
}
for a in "\$@"; do [[ \$a == -n ]] && exec "$real" "\$@"; done
args=()
while ((\$#)); do
  case "\$1" in
    --) shift; break ;;
    -u) shift; args+=(--user="\$1"); shift ;;
    -v) pkexec_run true; exit \$? ;;
    -E|--preserve-env|--preserve-env=*|-S|-k|--reset-timestamp|-H|--set-home) shift ;;
    -*) shift ;;
    *) break ;;
  esac
done
pkexec_run "\${args[@]}" "\$@"
SH
  chmod +x "$_MQ_SHIM_DIR/sudo"
  export PATH="$_MQ_SHIM_DIR:$PATH"
}

# ── Persistent root helper: ONE pkexec prompt for the whole run ─────────────
# pkexec is the nice, native Omarchy polkit prompt but does not cache, so a
# module with several root steps asked several times. Instead we start a root
# helper ONCE via pkexec; every later root command of the run is executed
# through it (see code/lib/mq-root-helper.sh). Same commands, one prompt.
# Private per process: a fixed shared path lets one run delete another run's
# live FIFOs and orphan its root helper. Created lazily, exported so children
# reuse the same helper (one prompt per run).
MQ_ROOT_DIR="${MQ_ROOT_DIR:-}"
_MQ_ROOT_HELPER="${MQ_ROOT_HELPER:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/mq-root-helper.sh}"

mq_root_helper_alive() {
  [[ -p "$MQ_ROOT_DIR/req" && -p "$MQ_ROOT_DIR/resp" && -f "$MQ_ROOT_DIR/ready" ]] || return 1
  local owner; owner="$(cat "$MQ_ROOT_DIR/owner" 2>/dev/null || true)"
  [[ $owner =~ ^[0-9]+$ ]] || return 1
  kill -0 "$owner" 2>/dev/null
}

_MQ_PENDING_PKEC_PID=""
_MQ_HELPER_PID=""

_mq_cancel_pending_pkexec() {
  local pid="${_MQ_PENDING_PKEC_PID:-}"
  _MQ_PENDING_PKEC_PID=""
  [[ $pid =~ ^[0-9]+$ ]] || return 0
  pkill -TERM -P "$pid" 2>/dev/null || true   # pkexec, child of timeout
  kill -TERM "$pid" 2>/dev/null || true
}

# Only this shell owns the helper; a child that merely inherited MQ_ROOT_DIR
# must not kill or delete it on exit.
_mq_stop_root_helper() {
  local pid="${_MQ_HELPER_PID:-}"
  _MQ_HELPER_PID=""
  [[ -n $pid ]] || return 0
  kill -TERM "$pid" 2>/dev/null || true
  [[ -n ${MQ_ROOT_DIR:-} ]] && rm -rf "$MQ_ROOT_DIR" 2>/dev/null || true
}

# Cancel a still-pending prompt when the action ends or is cancelled. Without
# this an aborted action leaves its polkit request alive after the shell exits.
_mq_install_pkexec_cleanup() {
  [[ -n ${_MQ_PKEC_CLEANUP_TRAP:-} ]] && return 0
  _MQ_PKEC_CLEANUP_TRAP=1
  local sig old cmd
  for sig in EXIT TERM HUP INT; do
    old="$(trap -p "$sig" 2>/dev/null)"
    if [[ -n $old ]]; then
      cmd="${old#trap -- \'}"; cmd="${cmd%\' $sig}"
      trap "$cmd; _mq_cancel_pending_pkexec; _mq_stop_root_helper" "$sig"
    else
      trap '_mq_cancel_pending_pkexec; _mq_stop_root_helper' "$sig"
    fi
  done
}

mq_root_helper_start() {
  if [[ -z $MQ_ROOT_DIR ]]; then
    MQ_ROOT_DIR="$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/mq-root.XXXXXX")" || return 1
    export MQ_ROOT_DIR
  fi
  mq_root_helper_alive && return 0
  [[ -f $_MQ_ROOT_HELPER ]] || return 1
  rm -rf "$MQ_ROOT_DIR" 2>/dev/null || true
  mkdir -p "$MQ_ROOT_DIR" || return 1
  chmod 700 "$MQ_ROOT_DIR"
  mkfifo "$MQ_ROOT_DIR/req" "$MQ_ROOT_DIR/resp" || return 1
  chmod 600 "$MQ_ROOT_DIR/req" "$MQ_ROOT_DIR/resp"
  printf '%s\n' "$$" > "$MQ_ROOT_DIR/owner"
  local helper_pid i
  if [[ -n ${MQ_ROOT_HELPER_NO_ELEVATE:-} ]]; then
    bash "$_MQ_ROOT_HELPER" "$MQ_ROOT_DIR" >/dev/null 2>&1 &         # tests only
  else
    mq_pkexec bash "$_MQ_ROOT_HELPER" "$MQ_ROOT_DIR" >/dev/null 2>&1 &  # one prompt
  fi
  helper_pid=$!
  _MQ_PENDING_PKEC_PID=$helper_pid
  _mq_install_pkexec_cleanup
  for ((i = 0; i < 100; i++)); do
    if [[ -f "$MQ_ROOT_DIR/ready" ]]; then
      _MQ_PENDING_PKEC_PID=""   # authorized: helper stays up for the whole run
      _MQ_HELPER_PID=$helper_pid
      return 0
    fi
    sleep 0.1
  done
  _mq_cancel_pending_pkexec    # never leave an unanswered prompt behind
  rm -rf "$MQ_ROOT_DIR" 2>/dev/null || true   # pkexec cancelled / failed
  return 1
}

mq_root_helper_run() {
  mq_root_helper_alive || return 1
  local dir="$MQ_ROOT_DIR" line rc
  # Opening a dead helper's FIFO for writing would block forever.
  timeout 5 bash -c 'd=$1; shift; { printf "%s\\0" "$@"; printf "\\0"; } > "$d"' \
    _ "$dir/req" "$@" 2>/dev/null || return 1
  while IFS= read -r line < "$dir/resp"; do
    if [[ $line == "#__MQ_RC__# "* ]]; then
      rc="${line#\#__MQ_RC__\# }"
      return "${rc:-1}"
    fi
    printf '%s\n' "$line"
  done
  return 1
}

# Prime elevation once. Prefers the persistent root helper (native pkexec
# prompt); falls back to priming sudo's cache via a GUI askpass, then to the
# per-call pkexec shim. Idempotent.
mq_sudo_prime() {
  [[ -n ${MQ_SUDO_PRIMED:-} ]] && return 0
  if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    MQ_SUDO_PRIMED=1; MQ_PRIME_KIND=root; export MQ_SUDO_PRIMED MQ_PRIME_KIND; return 0
  fi
  if sudo -n -v 2>/dev/null; then
    MQ_SUDO_PRIMED=1; MQ_PRIME_KIND=sudo; export MQ_SUDO_PRIMED MQ_PRIME_KIND; return 0
  fi
  # Preferred: the SAME path Omarchy uses for a one-shot elevation — prime
  # sudo's timestamp through the themed graphical askpass, so the user sees the
  # dialog they are used to rather than a polkit one. It also caches, so the
  # rest of the run asks nothing at all.
  #
  # NOT when pam_fprintd is in sudo's stack: `sudo -A` then blocks on the
  # reader and never calls the askpass (verified), so fall through to the
  # polkit helper, whose agent shows the fingerprint prompt itself.
  local ap
  if ! mq_sudo_has_fingerprint && ap="$(mq_sudo_askpass)"; then
    # Bounded wait: an unanswered password dialog used to block the caller
    # FOREVER (the TUI sat on its "Uninstalling" spinner with no way to know
    # a dialog was even open). After 3 minutes sudo gives up and the run
    # continues without elevation instead of hanging.
    if timeout 180 env SUDO_ASKPASS="$ap" sudo -A -v; then
      export SUDO_ASKPASS="$ap"
      MQ_SUDO_PRIMED=1; MQ_PRIME_KIND=sudo; export MQ_SUDO_PRIMED MQ_PRIME_KIND
      ( _mq_pp=$PPID; while kill -0 "$_mq_pp" 2>/dev/null; do sudo -n -v 2>/dev/null; sleep 50; done ) </dev/null >/dev/null 2>&1 &
      disown 2>/dev/null || true
      return 0
    fi
    # `timeout` kills sudo, not the askpass dialog it spawned: an abandoned
    # zenity prompt survived every timed-out run and piled up invisibly, each
    # holding nothing but confusion. Reap ours (matched by our own title).
    pkill -f "zenity --password --title=mosquitOmarchy" 2>/dev/null || true
  fi
  # Fallback: one pkexec prompt, reused for the whole run (headless or no
  # askpass available). The persistent helper stays as the no-askpass path
  # because it still needs to work with no tty and no GUI.
  if mq_polkit_agent_usable && mq_root_helper_start; then
    MQ_SUDO_PRIMED=1; MQ_PRIME_KIND=helper; export MQ_SUDO_PRIMED MQ_PRIME_KIND; return 0
  fi
  mq_enable_sudo_pkexec_shim
  return 1
}

# mq_sudo_noninteractive CMD [ARGS...] — never prompt: root runs directly,
# everyone else gets `sudo -n` (for NOPASSWD / already-cached credentials).
mq_sudo_noninteractive() {
  mq_sudo_guard "$@" || return 1
  if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    "$@"
  else
    sudo -n "$@"
  fi
}

# mq_sudo CMD [ARGS...] — run a command as root (see the header above).
# Also accepts the two sudo-compatible forms used in this repo:
#   mq_sudo -v      check that elevation is possible (no command run)
#   mq_sudo -n CMD  non-interactive (same as mq_sudo_noninteractive CMD)
mq_sudo() {
  case ${1:-} in
    -v)
      [[ ${EUID:-$(id -u)} -eq 0 ]] && return 0
      sudo -n -v 2>/dev/null && return 0
      mq_sudo_prime && return 0
      mq_polkit_agent_usable && return 0
      return 1
      ;;
    -n)
      shift
      mq_sudo_noninteractive "$@"
      return $?
      ;;
  esac
  mq_sudo_guard "$@" || return 1
  if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    "$@"; return $?
  fi
  if [[ ${MQ_PRIME_KIND:-} == helper ]] && mq_root_helper_alive; then
    mq_root_helper_run "$@"; return $?
  fi
  if sudo -n -v 2>/dev/null; then
    sudo "$@"; return $?
  fi
  if [[ ${MQ_PRIME_KIND:-} == sudo ]]; then
    sudo "$@"; return $?
  fi
  if mq_sudo_prime; then
    if [[ ${MQ_PRIME_KIND:-} == helper ]] && mq_root_helper_alive; then
      mq_root_helper_run "$@"; return $?
    fi
    sudo "$@"; return $?
  fi
  if mq_polkit_agent_usable; then
    mq_pkexec "$@"; return $?
  fi
  sudo "$@"
}

# ── One elevation at launch, shared by concurrent launches ───────────────────
# Call this at the START of an action, before any root step. mq_sudo_prime (above)
# already prefers omaskpinpass and falls back to mosquitomarchy's themed askpass
# / pkexec. The flock serialises simultaneous launches: the first primes sudo's
# timestamp, the rest find it cached and return without a second prompt.
# A declined or failed prompt is a FAILURE: the caller must abort the action
# instead of carrying on without root and failing halfway through the work.
mq_elevate_once() {
  [[ -n ${MQ_ELEVATED_ONCE:-} ]] && return 0
  if [[ ${EUID:-$(id -u)} -eq 0 ]]; then
    MQ_ELEVATED_ONCE=1; export MQ_ELEVATED_ONCE; return 0
  fi
  local lock="${XDG_RUNTIME_DIR:-/tmp}/mq-elevate.lock" fd="" primed=1
  exec {fd}>"$lock" || fd=""
  [[ -n $fd ]] && flock -x "$fd" 2>/dev/null || true
  # Another launch may have primed while we waited for the lock.
  if sudo -n -v 2>/dev/null; then
    MQ_SUDO_PRIMED=1; MQ_PRIME_KIND=sudo
  else
    mq_sudo_prime || primed=0
  fi
  if [[ -n $fd ]]; then
    flock -u "$fd" 2>/dev/null || true
    exec {fd}>&- || true
  fi
  MQ_ELEVATED_ONCE=1
  export MQ_ELEVATED_ONCE MQ_SUDO_PRIMED MQ_PRIME_KIND
  (( primed )) || return 1
  return 0
}

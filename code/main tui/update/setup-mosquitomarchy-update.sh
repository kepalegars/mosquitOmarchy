#!/usr/bin/env bash

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../lib/gui-run.bash"  # gui-run: reopen in a terminal when launched from a file manager
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
HOOKS_DIR="$CONFIG_HOME/omarchy/hooks"
DEST_DIR="$HOOKS_DIR/post-boot.d"
DEST="$DEST_DIR/zzz-mosquitomarchy-update-check"
POST_DIR="$HOOKS_DIR/post-update.d"
POST_DEST="$POST_DIR/zzz-mosquitomarchy-plugin-clones"
POST_SRC="$SCRIPT_DIR/zzz-mosquitomarchy-plugin-clones"

YES=0
for a in "$@"; do case "$a" in
  -y|--yes) YES=1 ;;
  -h|--help) sed -n '2,40p' "$0"; exit 0 ;;
  *) echo "Unknown option: $a (supported: -y)" >&2; exit 1 ;;
esac; done

G='\033[1;32m'; B='\033[1;34m'; Y='\033[1;33m'; R='\033[1;31m'; N='\033[0m'
msg(){ printf "${B}==>${N} %s\n" "$*"; }
ok(){ printf " ${G}✓${N} %s\n" "$*"; }
warn(){ printf " ${Y}!${N} %s\n" "$*"; }
hr(){ printf '%.0s─' {1..72}; echo; }

ask(){
  local q="$1" def="${2:-y}" r
  ((YES)) && return 0
  read -rp "$q [$([ "$def" = y ] && echo Y/n || echo y/N)] " r
  r="${r:-$def}"; [[ "$r" =~ ^[oOyY] ]]
}

write_hook(){
  cat > "$DEST" <<'HOOK'
#!/usr/bin/env bash
# Omarchy update watchdog (mosquitOmarchy — module "mosquitomarchy-update").
# Installed by mosquitomarchy-update/setup-mosquitomarchy-update.sh. At each desktop
# start, in priority order:
#   1. GitHub has a newer version of the mosquitOmarchy repo → notify
#      (OWNER: update ASAP — commit + push; USERS: --update-repo in emergency;
#      RECOMMENDED: wait for the owner's update).
#   2. Omarchy-related packages have pending updates → PERSISTENT notification
#      until "omarchy update" is run. "Review with opencode" runs opencode to
#      review the update for conflicts with the customizations.
# Safe to delete.
set -u

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-update-check"
mkdir -p "$STATE_DIR"

# Weekly best-effort DB refresh (fakeroot, no password) so a stale local
# database still detects a proposed update. Runs at most once every 7 days.
LAST="$STATE_DIR/last-refresh"
NOW="$(date +%s)"
if [[ ! -f "$LAST" ]] || (( NOW - $(date -r "$LAST" +%s 2>/dev/null || echo 0) > 604800 )); then
  if command -v fakeroot >/dev/null 2>&1; then
    fakeroot -- pacman -Syu --print >/dev/null 2>&1 || true
  fi
  touch "$LAST"
fi

# ── 1. mosquitOmarchy repo update (priority) ──
REPO_DIR="${OMARCHY_SCRIPTS_REPO:-$HOME/mosquitOmarchy}"
REPO_REMOTE="origin"
REPO_BRANCH="master"
SCRIPTS_FLAG="$STATE_DIR/scripts-update.txt"
if command -v git >/dev/null 2>&1 && [[ -d "$REPO_DIR/.git" ]]; then
  local_head="$(git -C "$REPO_DIR" rev-parse HEAD 2>/dev/null || true)"
  if [[ -n "$local_head" ]]; then
    remote_head="$(timeout 15 git -C "$REPO_DIR" ls-remote "$REPO_REMOTE" "refs/heads/$REPO_BRANCH" 2>/dev/null | head -1 | awk '{print $1}')"
    if [[ -n "$remote_head" && "$remote_head" != "$local_head" ]]; then
      cat > "$SCRIPTS_FLAG.msg" <<M
Scripts update available (mosquitOmarchy repo).
  • OWNER       : push this version as soon as possible (recommended).
  • EMERGENCY   : auto-update via ./mosquitomarchy-setup.sh --update-repo
                   (before pulling yourself, see the "Updating" section).
  • RECOMMENDED : wait for the owner's update.
M
      printf '%s' "$(cat "$SCRIPTS_FLAG.msg")" > "$SCRIPTS_FLAG"
      # Short on purpose: long bodies get clipped by the notification daemon.
      # Clicking opens the TUI straight on its Update page. Same fa-bug glyph
      # as the mosquitOmarchy menu entry so the source is recognizable.
      if command -v omarchy-notification-send >/dev/null 2>&1; then
        omarchy-notification-send --app-name="Omarchy scripts" --urgency=normal -g "" \
          "update available for mosquitomarchy" "click this to open the update page" \
          --exec mosquitomarchy --update >/dev/null 2>&1 || true
      elif command -v notify-send >/dev/null 2>&1; then
        notify-send --app-name="Omarchy scripts" --urgency=normal --expire-time=0 \
          "update available for mosquitomarchy" "click this to open the update page" >/dev/null 2>&1 || true
      fi
      exit 0
    fi
  fi
fi
rm -f "$SCRIPTS_FLAG" "$SCRIPTS_FLAG.msg"

# ── 2. Omarchy-related package updates ──
# Pending updates (pacman -Qu on the synced databases, no network).
PENDING="$STATE_DIR/pending.txt"
pacman -Qu 2>/dev/null > "$PENDING" || true

# Relevant packages = the Omarchy / Hyprland / Quickshell stack that this
# package customizes.
REL="$STATE_DIR/relevant.txt"
rg -i '^(omarchy|omarchy-[a-z0-9-]+|quickshell|hypr[a-z0-9-]*|qt6-[a-z0-9-]+|qtbase|waybar|mako|kanshi)' "$PENDING" 2>/dev/null > "$REL" || true
[[ -s "$REL" ]] || exit 0

COUNT="$(wc -l < "$REL")"
LIST="$(sed 's/^/     • /' "$REL")"

# ── opencode review prompt ──
PROMPT="$STATE_DIR/review.txt"
{
  printf 'An Omarchy update covers %s pending package(s):\n%s\n\n' "$COUNT" "$LIST"
  cat <<'EOF'
Context: this system uses the mosquitOmarchy package (~/mosquitOmarchy),
which customizes files that may change with this update:
- ~/.config/hypr/bindings.lua                     (-- >>> mosquitOmarchy_… blocks)
- ~/.config/hypr/hyprland.lua                      (Handbrake / Touchpad blocks)
- ~/.config/omarchy/extensions/omarchy-menu.jsonc  (// >>> mosquitOmarchy blocks)
- ~/.config/omarchy/plugins/                        (mosquito.battery, custom.lock/<user>.lock clones)
- ~/.config/hypr/touchpad.lua
- ~/.local/bin/                                     (backlight, power-helper,
                                                     mega-caffeine, guitarpro, …)
- system: /etc/udev/rules.d/99-lenovo-charge-threshold.rules,
            /usr/local/bin/power-helper, /opt/resolve (libav patch)

Check the pending update for possible conflicts:
1. SIMPLE CASE (renamed paths/keys, broken references in our blocks)
   → suggest fixes for the affected mosquitOmarchy scripts.
2. DEEP CASE (duplicated features, e.g. battery stay-awake / mega-caffeine,
   bar or idle rework) → do NOT apply directly: suggest adjustments and only
   integrate them after discussion.

Produce a short report: affected packages, files of this package that may be
affected, proposed fixes.
EOF
} > "$PROMPT"

# ── Notification (persistent until installed) ──
TERM=""
for t in foot alacritty kitty ghostty xterm; do
  command -v "$t" >/dev/null 2>&1 && TERM="$t" && break
done
ACTION=""
if [[ -n "$TERM" ]]; then
  ACTION="review=$TERM -e bash -lc 'echo; echo \"Review Omarchy update conflicts (opencode) — context: $PROMPT\"; echo; exec opencode'"
fi

TITLE="Omarchy update: $COUNT pending package(s)"
BODY="Installed via 'omarchy update'. Subsequent startups: a new notification as long as they are not installed.
$LIST"

if command -v notify-send >/dev/null 2>&1; then
  if [[ -n "$ACTION" ]]; then
    notify-send --app-name="Omarchy update" --urgency=normal --expire-time=0 \
      --action="$ACTION" "$TITLE" "$BODY" >/dev/null 2>&1 || true
  else
    notify-send --app-name="Omarchy update" --urgency=normal --expire-time=0 \
      "$TITLE" "$BODY" >/dev/null 2>&1 || true
  fi
fi
exit 0
HOOK
  chmod +x "$DEST"
}

hr
msg "Update watchdog (scripts repo first, then Omarchy updates) + plugin clones"
mkdir -p "$DEST_DIR"
if [[ -f "$DEST" ]] && rg -q -e 'mosquitomarchy' "$DEST"; then
  warn "The post-boot hook is already installed: $DEST"
  if ask "Re-install it (refresh the hook code)?" n; then write_hook; else ok "Kept as-is."; fi
else
  write_hook
fi

if [[ ! -f $POST_SRC ]]; then
  warn "post-update hook source missing: $POST_SRC"
else
  mkdir -p "$POST_DIR"
  install -m 755 "$POST_SRC" "$POST_DEST"
fi

ok "Hooks installed:"
ok "  $DEST"
ok "  $POST_DEST"
ok "At each boot: scripts-repo update check first, then pending Omarchy update → persistent notification + opencode review action."
ok "After each 'omarchy update': drifted plugin clones are rebuilt (only untouched ones)."
echo
echo "  Debug/state (transient): ${XDG_STATE_HOME:-$HOME/.local/state}/omarchy-update-check/"
echo "  Clone refresh log:       ${XDG_STATE_HOME:-$HOME/.local/state}/mosquitomarchy/plugin-clones.log"
echo "  Uninstall:                ./mosquitomarchy-setup.sh --uninstall  (module: mosquitomarchy-update)"
hr

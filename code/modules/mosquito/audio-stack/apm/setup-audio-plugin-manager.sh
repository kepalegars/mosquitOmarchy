#!/usr/bin/env bash
set -euo pipefail
[[ -f "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/go-build-env.bash" ]] && source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/go-build-env.bash"  # contained Go caches (no ~/go)
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/elevate.bash"  # mq_sudo: native pkexec prompt when not root
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../../../../lib/wine-menu.bash"  # wine-menu: drop the Start-Menu shortcuts Wine republishes

info()  { echo -e "\033[1;34m==>\033[0m $*"; }
ok()    { echo -e "\033[1;32m ✓\033[0m $*"; }
warn()  { echo -e "\033[1;33m !\033[0m $*"; }
die()   { warn "$*"; exit 1; }

YES=0 UNINSTALL=0
for a in "$@"; do case "$a" in
  -y|--yes) YES=1 ;;
  --uninstall|--remove) UNINSTALL=1 ;;
esac; done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="$HOME/.local/bin"
APPS_DIR="$HOME/.local/share/applications"
if ((UNINSTALL)); then
  info "Uninstalling mosquito Audio Plugin Manager"
  rm -f "$BIN_DIR/mosquito-audio-plugin-manager" \
        "$BIN_DIR/mosquito-audio-plugin-manager-actions" \
        "$BIN_DIR/mosquito-audio-plugin-manager-tui" \
        "$BIN_DIR/lib-audio-plugin-manager-core.sh" \
        "$BIN_DIR/mosquito-wine-installer-bg" \
        "$BIN_DIR/known-plugins.tsv"
  rm -f "$APPS_DIR/mosquito-audio-plugin-manager.desktop" \
        "$HOME/.local/share/icons/hicolor/256x256/apps/mosquito-audio-plugin-manager.png"
  sed -i '/-- >>> mosquito-audio-plugin-manager-tui-setup >>>/,/-- <<< mosquito-audio-plugin-manager-tui-setup <<</d' \
    "$HOME/.config/hypr/hyprland.lua" 2>/dev/null || true
  sed -i '/-- >>> mosquito-wine-tray-setup >>>/,/-- <<< mosquito-wine-tray-setup <<</d' \
    "$HOME/.config/hypr/hyprland.lua" 2>/dev/null || true
  hyprctl reload >/dev/null 2>&1 || true
  omarchy plugin disable mosquito.audio-plugin-manager >/dev/null 2>&1 || true
  rm -rf "$HOME/.config/omarchy/plugins/mosquito.audio-plugin-manager"
  ok "manager removed (plugin state and install history kept)"
  exit 0
fi

DESKTOP="$APPS_DIR/mosquito-audio-plugin-manager.desktop"
VST_ICON_SRC="$SCRIPT_DIR/audio-plugin-manager-icon.png"
VST_ICON_DST="$HOME/.local/share/icons/hicolor/256x256/apps/mosquito-audio-plugin-manager.png"

info "Runtime dependencies (wine, yabridge build tools, Python, winetricks)"
missing_deps=()
command -v wine >/dev/null 2>&1 || missing_deps+=("wine-staging")
for p in yabridgectl meson ninja git jq winetricks \
         python python-numpy gcc pkgconf \
         libxcb xcb-util xcb-util-wm xcb-util-cursor xcb-util-keysyms \
         libxkbcommon tomlplusplus realtime-privileges; do
  pacman -Q "$p" &>/dev/null || missing_deps+=("$p")
done
if ((${#missing_deps[@]})); then
  mq_sudo -v || die "Password required to install package(s): ${missing_deps[*]}"
  mq_sudo pacman -S --needed --noconfirm "${missing_deps[@]}" \
    || die "Installation failed: ${missing_deps[*]}"
  ok "Installed: ${missing_deps[*]}"
else
  ok "Runtime dependencies already present"
fi

if ! getent group realtime 2>/dev/null | grep -qw "$USER"; then
  mq_sudo -v || die "Password required to add $USER to the realtime group"
  mq_sudo gpasswd -a "$USER" realtime || die "Could not add $USER to the realtime group"
  warn "Added $USER to the realtime group — log out and back in (or reboot) for the memlock limit to apply."
else
  ok "realtime group: member (memlock limit applies after login)"
fi

if pacman -Q yabridge &>/dev/null; then
  warn "Removing the distro yabridge package (it shadows the fixed build; yabridgectl stays)."
  mq_sudo -v || die "Password required to remove yabridge"
  mq_sudo pacman -R --noconfirm yabridge || die "Could not remove yabridge"
  ok "Removed the distro yabridge package"
fi

deploy_one() {
  local name="$1" src="$SCRIPT_DIR/$1" dst="$BIN_DIR/$1"
  [[ -f $src ]] || die "$name not found next to this script ($src)"
  cp "$src" "$dst"
  chmod +x "$dst"
  bash -n "$dst" || die "Invalid syntax: $name"
  ok "$name deployed: $dst"
}
deploy_one "lib-audio-plugin-manager-core.sh"
deploy_one "mosquito-audio-plugin-manager-actions"
install -m 0755 "$SCRIPT_DIR/../../../../lib/wine-installer-bg.sh" "$BIN_DIR/mosquito-wine-installer-bg" \
  && ok "mosquito-wine-installer-bg deployed: $BIN_DIR/mosquito-wine-installer-bg" \
  || warn "wine-installer-bg helper not found — the blank Wine Setup window will stay visible"

deploy_data() {
  local name="$1" src="$SCRIPT_DIR/$1" dst="$BIN_DIR/$1"
  [[ -f $src ]] || die "$name not found next to this script ($src)"
  cp "$src" "$dst"
  ok "$name deployed: $dst"
}
deploy_data "known-plugins.tsv"

if ! command -v go >/dev/null 2>&1; then
  warn "go not found — mosquito-audio-plugin-manager-tui (Go/Bubble Tea) won't be built. The TUI is the ONLY interface, so the menu can't launch until it is. Install go (e.g. via mise, or sudo pacman -S go) and re-run this installer."
else
  TUI_TMP_OUT="$(mktemp "$BIN_DIR/.mosquito-audio-plugin-manager-tui.XXXXXX")"
  if (cd "$SCRIPT_DIR/tui-go" && go build -o "$TUI_TMP_OUT" .); then
    chmod +x "$TUI_TMP_OUT"
    mv -f "$TUI_TMP_OUT" "$BIN_DIR/mosquito-audio-plugin-manager-tui"
    ok "mosquito-audio-plugin-manager-tui built and deployed ($BIN_DIR/mosquito-audio-plugin-manager-tui)"
  else
    rm -f "$TUI_TMP_OUT"
    warn "mosquito-audio-plugin-manager-tui build failed — the menu can't launch until it builds (re-run this installer after fixing the cause)."
  fi
fi
deploy_one "mosquito-audio-plugin-manager"

PLUGIN_SRC="$SCRIPT_DIR/omarchy-plugins/mosquito.audio-plugin-manager"
PLUGIN_DST="$HOME/.config/omarchy/plugins/mosquito.audio-plugin-manager"
if [[ -d $PLUGIN_SRC ]]; then
  mkdir -p "$PLUGIN_DST"
  cp -a "$PLUGIN_SRC/." "$PLUGIN_DST/"
  omarchy plugin enable mosquito.audio-plugin-manager >/dev/null 2>&1 || true
  ok "Omarchy overlay mosquito.audio-plugin-manager installed/updated (APM-owned Yes/No card)"
elif [[ -d $PLUGIN_DST ]]; then
  ok "Omarchy overlay mosquito.audio-plugin-manager already present (repo source not found to re-sync from)"
else
  warn "mosquito.audio-plugin-manager sources not found — prompts will use the zenity fallback."
fi

if [[ -f $VST_ICON_SRC ]]; then
  if [[ -f $VST_ICON_DST ]] && cmp -s "$VST_ICON_SRC" "$VST_ICON_DST"; then
    ok "icon already in place ($VST_ICON_DST)"
  else
    mkdir -p "$(dirname "$VST_ICON_DST")"
    cp "$VST_ICON_SRC" "$VST_ICON_DST"
    ok "icon installed ($VST_ICON_DST)"
  fi
  command -v gtk-update-icon-cache >/dev/null 2>&1 \
    && gtk-update-icon-cache -f -t "$HOME/.local/share/icons/hicolor" >/dev/null 2>&1 || true
else
  warn "icon not found ($VST_ICON_SRC) — menu entry will fall back to a generic icon."
fi

HYPR_CONF="$HOME/.config/hypr/hyprland.lua"
mkdir -p "$HOME/.config/hypr"
touch "$HYPR_CONF"
HYPRLAND_CONFIG="$HYPR_CONF" bash "$(dirname "${BASH_SOURCE[0]}")/../../../../lib/hypr-tui.sh" \
  install "org.omarchy.mosquito-audio-plugin-manager-tui" "mosquito-audio-plugin-manager-tui-setup" \
  || warn "could not install the TUI float rule"
ok "Hyprland float rule for the TUI window installed/updated ($HYPR_CONF)"

sed -i '/-- >>> mosquito-wine-tray-setup >>>/,/-- <<< mosquito-wine-tray-setup <<</d' "$HYPR_CONF"
cat >>"$HYPR_CONF" <<'EOF'
-- >>> mosquito-wine-tray-setup >>> hide Wine's standalone "System Tray" window
o.window({ class = "(?i)^explorer\\.exe$" }, { workspace = "special:wine-tray", no_focus = true, no_anim = true, no_blur = true })
-- <<< mosquito-wine-tray-setup <<<
EOF
hyprctl reload >/dev/null 2>&1 || true
ok "Hyprland rule hiding Wine's System Tray window installed/updated ($HYPR_CONF)"


rm -f "$APPS_DIR/mosquito-audio-plugin-manager.desktop" \
      "$APPS_DIR/vst-install.desktop" "$APPS_DIR/vst-manager.desktop"
command -v update-desktop-database >/dev/null && update-desktop-database "$APPS_DIR" 2>/dev/null || true
ok "menu: manager lives in Setup ▸ mosquito (no apps .desktop)"

bootstrap_dir_readme() {
  local dir="$HOME/.config/audio-plugin-manager"
  local dl="$HOME/Downloads" fp="Default"
  if [[ -f "$dir/prefs" ]]; then
    local k v
    while IFS='=' read -r k v; do
      case "$k" in
        DOWNLOADS_DIR) dl="${v//\"/}" ;;
      esac
    done < "$dir/prefs"
  fi
  [[ -f "$dir/file-picker" && $(cat "$dir/file-picker" 2>/dev/null) == superfile ]] && fp="Superfile"
  mkdir -p "$dir" 2>/dev/null || true
  cat > "$dir/README.md" <<EOF
# mosquito Audio Plugin Manager

This file is regenerated automatically whenever you change a preference
via the TUI (Main menu → Settings).

## Current configuration

- **Default plugin installation file directory**: \`${dl}\`
- **Windows plugins**: the wine prefix's standard VST2/VST3/CLAP folders (bridged by yabridge into \`~/.vst\`, \`~/.vst3\`, \`~/.clap\`)
- **Native plugins**: \`~/.vst\`, \`~/.vst3\`, \`~/.clap\`, \`~/.lv2\`
- **File picker**: ${fp}

EOF
  ok "deployed README reflecting current settings ($dir/README.md)"
}
bootstrap_dir_readme

clean_wine_menu(){
  local pfx n=0
  info "Wine menu — removing the installer shortcuts from the VST prefixes"
  for pfx in "$HOME"/.wine-vst*; do
    [[ -d $pfx/drive_c ]] || continue
    mosquitomarchy_wine_menu_sweep "$pfx" >/dev/null
    n=$((n + 1))
  done
  if (( n == 0 )); then
    ok "no dedicated VST prefix yet — nothing to clean"
  else
    ok "VST prefix(es) cleaned: $n"
  fi
  local left
  left="$(mosquitomarchy_wine_menu_report | head -5)"
  if [[ -n $left ]]; then
    warn "entries published by prefixes this module does not own (left alone on purpose):"
    while IFS= read -r _l; do [[ -n $_l ]] && printf '     %s\n' "$_l" >&2; done <<< "$left"
  else
    ok "no Wine-published launcher entry left"
  fi
}
clean_wine_menu

if [[ -x "$BIN_DIR/mosquito-audio-plugin-manager-actions" ]] && command -v yabridgectl >/dev/null 2>&1; then
  info "yabridge — preparing the fixed runtime (first run can take a few minutes)"
  "$BIN_DIR/mosquito-audio-plugin-manager-actions" yabridge-ensure force >/dev/null 2>&1 || true
  if [[ -f "$HOME/.local/share/yabridge/libyabridge-chainloader-vst2.so" ]]; then
    ok "yabridge runtime ready ($HOME/.local/share/yabridge)"
  else
    warn "yabridge runtime not installed — open the manager and install a plugin, or see $BIN_DIR/yabridge-build.log"
  fi
fi

info "mosquito Audio Plugin Manager ready (see the Omarchy launcher, Audio category — search 'mosquito')."

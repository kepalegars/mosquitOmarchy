# Shared versioning helpers: path -> script id mapping, semver bumps, commit
# importance parsing. Sourced by mosquitomarchy-setup.sh and bump-versions.sh.

# Print the script ids owning a repo-relative path (space-separated, may be
# several when one file drives two rows, e.g. Wires WL + X11).
version_ids_for_path(){
  local root="$1" p="$2" id
  case "$p" in
    VERSIONS|VERSION|README.md|TODO.md|JOURNAL.md|LICENSE|TESTING*.md|.gitignore|.mise.toml|archive-mosquitomarchy.sh) return 0 ;;
    code/tests/*|code/dev/*|mosquitomarchy-backups/*|.local/*) return 0 ;;
    code/modules/Fixes/test-*|code/modules/Tweaks/*_test.py|code/modules/Tweaks/*/tests/*) return 0 ;;

    code/modules/VMs/windows-vm/*) echo windows-vm ;;
    code/modules/VMs/omarchy-vm/*) echo omarchy-vm ;;

    code/modules/Apps/ableton/wires/*) echo "ableton-wires-wl ableton-wires-x11" ;;
    code/modules/Apps/ableton/native/*) echo ableton-native ;;
    code/modules/Apps/reaper/*) echo reaper ;;
    code/modules/Apps/bitwig/*) echo bitwig ;;
    code/modules/Apps/guitarpro/*) echo guitarpro ;;
    code/modules/Apps/davinci/*) echo davinci-resolve ;;
    code/modules/Apps/spektrafilm/*) echo spektrafilm ;;
    code/modules/Apps/handbrake/*) echo handbrake ;;
    code/modules/Apps/signal/*) echo signal ;;
    code/modules/Apps/betterbird/*) echo betterbird ;;
    code/modules/Apps/whatsapp-native/*) echo whatsapp-native ;;
    code/modules/Apps/extracto/*) echo extracto ;;
    code/modules/Apps/douze/*) echo douze ;;
    code/modules/Apps/tidal/*) echo tidal ;;
    code/modules/Apps/flea/*) echo flea ;;
    code/modules/Apps/keepassxc/*) echo keepassxc ;;
    code/modules/Apps/superfile/*) echo superfile ;;
    code/modules/Apps/luciole/*) echo luciole ;;
    code/modules/Apps/strata/*) echo strata ;;
    code/modules/Apps/zen/*) echo zen ;;
    code/modules/Apps/*) echo apps ;;

    code/modules/Plugins/battery-management/*) echo battery-management ;;
    code/modules/Plugins/omaskpinpass/*) echo omaskpinpass ;;
    code/modules/Plugins/omarchy-downloads/*) echo downloads ;;
    code/modules/Plugins/better-pip/*) echo better-pip ;;
    code/modules/Plugins/reboot-into-windows/*) echo reboot-into-windows ;;
    code/modules/Plugins/touchpad/*) echo touchpad ;;

    code/modules/Themes/*) echo achraf67 ;;

    code/modules/TUIs/lib-tui.sh|code/modules/TUIs/setup-*-menu.sh) echo apps ;;
    code/modules/TUIs/setup-*.sh)
      id="$(sed -n 's/^tui_main "\([^"]*\)".*/\1/p' "$root/$p" 2>/dev/null | head -n1)"
      if [[ -n $id ]]; then printf '%s\n' "$id"; else echo apps; fi ;;
    code/modules/TUIs/*) echo apps ;;

    code/modules/Fixes/fix-*.sh)
      id="${p##*/}"; id="${id#fix-}"; id="${id%.sh}"; echo "$id" ;;
    code/modules/Tweaks/nautilus-audio/*) echo nautilus-audio ;;
    code/modules/Tweaks/colors-unifier*|code/modules/Tweaks/tweak-colors-unifier.sh) echo colors-unifier ;;
    code/modules/Tweaks/tweak-*.sh)
      id="${p##*/}"; id="${id#tweak-}"; id="${id%.sh}"; echo "$id" ;;

    code/modules/mosquito/mega-caffeine/*) echo mega-caffeine ;;
    code/modules/mosquito/move-manager/*) echo ableton-move-manager ;;
    code/modules/mosquito/jamjamjam/*) echo jamjamjam-plugin ;;
    code/modules/mosquito/audio-stack/apm/*) echo audio-plugin-manager ;;
    code/modules/mosquito/audio-stack/mixbay/*) echo mixbay ;;
    code/modules/mosquito/audio-stack/levels-guard/*) echo levels-guard ;;
    code/modules/mosquito/audio-stack/live-mode/*) echo live-mode ;;
    code/modules/mosquito/audio-stack/pipewire/*) echo pipewire-settings ;;
    code/modules/mosquito/audio-stack/*) echo audio ;;

    code/lib/wine-installer-bg.sh) echo "audio-plugin-manager wine-bg" ;;
    code/lib/daw-wine-runtime-install.sh) echo audio-plugin-manager ;;

    "code/main tui/update/"*) echo mosquitomarchy-update ;;
    "code/main tui/"*|mosquitomarchy-setup.sh|bootstrap.sh|code/lib/*) echo mosquitomarchy ;;
  esac
  return 0
}

# Bump a X.Y.Z version by major (X+1.0.0), minor (X.Y+1.0) or patch (X.Y.Z+1).
version_bump_semver(){
  local ver="$1" level="$2" major minor patch
  [[ $ver =~ ^([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || return 1
  major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[3]}
  case "$level" in
    major) major=$((major + 1)); minor=0; patch=0 ;;
    minor) minor=$((minor + 1)); patch=0 ;;
    patch) patch=$((patch + 1)) ;;
    *) return 1 ;;
  esac
  printf '%s.%s.%s\n' "$major" "$minor" "$patch"
}

# Commit importance from the message: default patch; `major:`/`breaking:`/
# `feat!:` or a `BREAKING CHANGE:` footer -> major; `minor:`/`feat:` -> minor.
# An explicit `Version-Bump: major|minor|patch` trailer wins.
version_bump_level_from_message(){
  local msg="$1" subject body trailer
  subject="$(printf '%s\n' "$msg" | sed -e '/^#/d' -e '/^[[:space:]]*$/d' | head -n1)"
  body="$(printf '%s\n' "$msg" | sed -e '/^#/d' -e '1d')"
  trailer="$(printf '%s\n' "$msg" | sed -n 's/^[Vv]ersion-[Bb]ump:[[:space:]]*\(major\|minor\|patch\)[[:space:]]*$/\1/p' | head -n1)"
  if [[ -n $trailer ]]; then printf '%s\n' "$trailer"; return 0; fi
  if [[ $subject =~ ^(major|breaking)(\([^\)]*\))?!?: ]] \
     || [[ $subject =~ ^[A-Za-z0-9_-]+(\([^\)]*\))?!: ]] \
     || printf '%s\n' "$body" | grep -qE '^BREAKING[ -]CHANGE:'; then
    echo major; return 0
  fi
  if [[ $subject =~ ^(minor|feat|feature)(\([^\)]*\))?: ]]; then
    echo minor; return 0
  fi
  echo patch
}

# Bump VERSIONS lines for the given ids (in place) and keep VERSION in sync
# with mosquitomarchy. Returns 0 even when no id matched.
version_bump_files(){
  local root="$1" level="$2"; shift 2
  local -A want=()
  local id
  for id in "$@"; do [[ -n $id && $id != default ]] && want[$id]=1; done
  ((${#want[@]})) || return 0
  local file="$root/VERSIONS" line tmp old new
  [[ -f $file ]] || return 1
  tmp="$(mktemp "${file}.XXXXXX")"
  while IFS= read -r line || [[ -n $line ]]; do
    if [[ $line =~ ^([A-Za-z0-9._-]+)=([0-9]+\.[0-9]+\.[0-9]+)$ ]] \
       && [[ -n ${want[${BASH_REMATCH[1]}]:-} ]]; then
      id=${BASH_REMATCH[1]}; old=${BASH_REMATCH[2]}
      new="$(version_bump_semver "$old" "$level")" || { rm -f "$tmp"; return 1; }
      printf '%s=%s\n' "$id" "$new"
    else
      printf '%s\n' "$line"
    fi
  done < "$file" > "$tmp"
  chmod --reference="$file" "$tmp" 2>/dev/null || true
  mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
  if [[ -n ${want[mosquitomarchy]:-} && -f $root/VERSION ]]; then
    old="$(tr -d '[:space:]' < "$root/VERSION")"
    new="$(version_bump_semver "$old" "$level")" || return 1
    tmp="$(mktemp "$root/VERSION.XXXXXX")" || return 1
    printf '%s\n' "$new" > "$tmp"
    chmod --reference="$root/VERSION" "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$root/VERSION" || { rm -f "$tmp"; return 1; }
  fi
}

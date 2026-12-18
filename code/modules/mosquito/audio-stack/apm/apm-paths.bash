#!/usr/bin/env bash
# Shared path resolution for the audio plugin manager, its setup scripts and
# the DAW runtime wrappers. Source this; do not copy these paths elsewhere.

apm_wine_prefix_dir() {
  local p="${APM_WINE_PREFIX:-${MOSQUITOMARCHY_VST_PREFIX:-$HOME/.wine-vst}}"
  printf '%s\n' "${p%/}"
}

# Resolved once at source time so every consumer in a process agrees.
APM_PATH_WINE_PREFIX="$(apm_wine_prefix_dir)"
APM_PATH_VST2="$APM_PATH_WINE_PREFIX/drive_c/Program Files/Steinberg/VSTPlugins"
APM_PATH_VST3="$APM_PATH_WINE_PREFIX/drive_c/Program Files/Common Files/VST3"
APM_PATH_CLAP="$APM_PATH_WINE_PREFIX/drive_c/Program Files/Common Files/CLAP"

apm_plugin_dirs_tsv() {
  printf 'vst\t%s\n'  "$(apm_wine_prefix_dir)/drive_c/Program Files/Steinberg/VSTPlugins"
  printf 'vst3\t%s\n' "$(apm_wine_prefix_dir)/drive_c/Program Files/Common Files/VST3"
  printf 'clap\t%s\n' "$(apm_wine_prefix_dir)/drive_c/Program Files/Common Files/CLAP"
  printf 'vst\t%s\n'  "$HOME/.vst"
  printf 'vst3\t%s\n' "$HOME/.vst3"
  printf 'clap\t%s\n' "$HOME/.clap"
  printf 'lv2\t%s\n'  "$HOME/.lv2"
}

apm_state_dir() {
  local d="${VST_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/audio-plugin-manager}"
  printf '%s\n' "${d%/}"
}

apm_state_file_path() { printf '%s/audio-plugin-manager-state.json\n' "$(apm_state_dir)"; }

apm_quarantine_root() {
  printf '%s\n' "${APM_QUARANTINE_ROOT:-$HOME/.cache/audio-plugin-manager-quarantine}"
}

# Pre-unification quarantine tree: still counted and emptied, never written.
apm_legacy_quarantine_root() { printf '%s\n' "$HOME/.cache/vst-quarantine"; }
